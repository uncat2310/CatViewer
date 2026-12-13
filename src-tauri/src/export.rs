use crate::gallery::detect_image_mime;
use serde::Serialize;
use std::{
    fs::{self, File},
    io::{BufWriter, Write},
    path::{Path, PathBuf},
    sync::LazyLock,
};

#[derive(Clone, Debug, Serialize)]
pub struct ExportResult {
    pub path: String,
    pub pages: usize,
    pub bytes: u64,
}

pub fn mime_to_ext(mime: &str) -> &'static str {
    match mime {
        "image/png" => "png",
        "image/webp" => "webp",
        "image/gif" => "gif",
        "image/avif" => "avif",
        _ => "jpg",
    }
}

pub fn sanitize_filename(name: &str) -> String {
    let cleaned: String = name
        .chars()
        .map(|c| match c {
            '<' | '>' | ':' | '"' | '/' | '\\' | '|' | '?' | '*' => '_',
            c if c.is_control() => ' ',
            _ => c,
        })
        .collect();
    let trimmed = cleaned.trim().trim_matches('.');
    let mut out: String = trimmed.chars().take(96).collect();
    if out.is_empty() {
        out = "CatViewer_Gallery".to_string();
    }
    out
}

static CRC32_TABLE: LazyLock<[u32; 256]> = LazyLock::new(|| {
    let mut table = [0u32; 256];
    for (i, slot) in table.iter_mut().enumerate() {
        let mut c = i as u32;
        for _ in 0..8 {
            c = if c & 1 != 0 {
                0xEDB8_8320 ^ (c >> 1)
            } else {
                c >> 1
            };
        }
        *slot = c;
    }
    table
});

fn crc32_ieee(data: &[u8]) -> u32 {
    let table = &*CRC32_TABLE;
    let mut crc = 0xFFFF_FFFFu32;
    for &b in data {
        crc = table[((crc ^ b as u32) & 0xFF) as usize] ^ (crc >> 8);
    }
    !crc
}

/// Scans `dir` in a single `read_dir` pass for non-empty `{page}.bin` files within `1..=total.max(1)`.
pub fn scan_downloaded_pages(dir: &Path, total: usize) -> Vec<(usize, PathBuf)> {
    let max_page = total.max(1);
    let Ok(entries) = fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut found: Vec<(usize, PathBuf)> = entries
        .flatten()
        .filter_map(|entry| {
            let name = entry.file_name();
            let stem = name.to_str()?.strip_suffix(".bin")?;
            let page = stem.parse::<usize>().ok()?;
            if page < 1 || page > max_page {
                return None;
            }
            entry
                .metadata()
                .is_ok_and(|m| m.len() > 0)
                .then(|| (page, entry.path()))
        })
        .collect();
    found.sort_unstable_by_key(|(page, _)| *page);
    found
}

struct CentralMeta {
    name: Vec<u8>,
    crc: u32,
    size: u32,
    offset: u32,
}

fn zip32_limit_err() -> std::io::Error {
    std::io::Error::new(
        std::io::ErrorKind::InvalidInput,
        "压缩包大小或文件数量超过标准 ZIP32（4 GiB / 65535 文件）上限",
    )
}

/// Streaming PKZIP (Store / Method 0, UTF-8 filenames) writer with checked ZIP32 bounds.
pub struct ZipStreamWriter<W: Write> {
    writer: W,
    offset: u64,
    central: Vec<CentralMeta>,
}

impl<W: Write> ZipStreamWriter<W> {
    pub fn new(writer: W) -> Self {
        Self {
            writer,
            offset: 0,
            central: Vec::new(),
        }
    }

    pub fn write_entry(&mut self, name_str: &str, data: &[u8]) -> std::io::Result<()> {
        if self.central.len() >= u16::MAX as usize {
            return Err(zip32_limit_err());
        }
        let name = name_str.as_bytes();
        let name_len = u16::try_from(name.len()).map_err(|_| zip32_limit_err())?;
        let size = u32::try_from(data.len()).map_err(|_| zip32_limit_err())?;
        let local_offset = u32::try_from(self.offset).map_err(|_| zip32_limit_err())?;
        let next_offset = self
            .offset
            .checked_add(30)
            .and_then(|v| v.checked_add(name.len() as u64))
            .and_then(|v| v.checked_add(data.len() as u64))
            .ok_or_else(zip32_limit_err)?;
        if next_offset > u32::MAX as u64 {
            return Err(zip32_limit_err());
        }

        let crc = crc32_ieee(data);

        // Local File Header (30 bytes + name)
        self.writer.write_all(&0x0403_4B50u32.to_le_bytes())?; // signature
        self.writer.write_all(&20u16.to_le_bytes())?; // version needed (2.0)
        self.writer.write_all(&0x0800u16.to_le_bytes())?; // general purpose flag: UTF-8
        self.writer.write_all(&0u16.to_le_bytes())?; // compression: Store (0)
        self.writer.write_all(&0u16.to_le_bytes())?; // mod time
        self.writer.write_all(&0x5421u16.to_le_bytes())?; // mod date
        self.writer.write_all(&crc.to_le_bytes())?;
        self.writer.write_all(&size.to_le_bytes())?; // compressed size
        self.writer.write_all(&size.to_le_bytes())?; // uncompressed size
        self.writer.write_all(&name_len.to_le_bytes())?;
        self.writer.write_all(&0u16.to_le_bytes())?; // extra len
        self.writer.write_all(name)?;
        self.writer.write_all(data)?;

        self.offset = next_offset;
        self.central.push(CentralMeta {
            name: name.to_vec(),
            crc,
            size,
            offset: local_offset,
        });
        Ok(())
    }

    pub fn finish(mut self) -> std::io::Result<u64> {
        let cd_start = self.offset;
        let cd_start_u32 = u32::try_from(cd_start).map_err(|_| zip32_limit_err())?;
        let count = u16::try_from(self.central.len()).map_err(|_| zip32_limit_err())?;

        for meta in &self.central {
            let name_len = u16::try_from(meta.name.len()).map_err(|_| zip32_limit_err())?;
            self.writer.write_all(&0x0201_4B50u32.to_le_bytes())?; // central dir signature
            self.writer.write_all(&20u16.to_le_bytes())?; // version made by
            self.writer.write_all(&20u16.to_le_bytes())?; // version needed
            self.writer.write_all(&0x0800u16.to_le_bytes())?; // UTF-8 flag
            self.writer.write_all(&0u16.to_le_bytes())?; // compression: Store
            self.writer.write_all(&0u16.to_le_bytes())?; // mod time
            self.writer.write_all(&0x5421u16.to_le_bytes())?; // mod date
            self.writer.write_all(&meta.crc.to_le_bytes())?;
            self.writer.write_all(&meta.size.to_le_bytes())?;
            self.writer.write_all(&meta.size.to_le_bytes())?;
            self.writer.write_all(&name_len.to_le_bytes())?;
            self.writer.write_all(&0u16.to_le_bytes())?; // extra len
            self.writer.write_all(&0u16.to_le_bytes())?; // comment len
            self.writer.write_all(&0u16.to_le_bytes())?; // disk start
            self.writer.write_all(&0u16.to_le_bytes())?; // internal attrs
            self.writer.write_all(&0u32.to_le_bytes())?; // external attrs
            self.writer.write_all(&meta.offset.to_le_bytes())?;
            self.writer.write_all(&meta.name)?;
            self.offset = self
                .offset
                .checked_add(46)
                .and_then(|v| v.checked_add(meta.name.len() as u64))
                .ok_or_else(zip32_limit_err)?;
        }

        let cd_size = u32::try_from(self.offset - cd_start).map_err(|_| zip32_limit_err())?;
        // End of Central Directory (22 bytes)
        self.writer.write_all(&0x0605_4B50u32.to_le_bytes())?;
        self.writer.write_all(&0u16.to_le_bytes())?;
        self.writer.write_all(&0u16.to_le_bytes())?;
        self.writer.write_all(&count.to_le_bytes())?;
        self.writer.write_all(&count.to_le_bytes())?;
        self.writer.write_all(&cd_size.to_le_bytes())?;
        self.writer.write_all(&cd_start_u32.to_le_bytes())?;
        self.writer.write_all(&0u16.to_le_bytes())?;
        self.offset = self
            .offset
            .checked_add(22)
            .ok_or_else(zip32_limit_err)?;

        self.writer.flush()?;
        Ok(self.offset)
    }
}

/// Writes a standards-compliant PKZIP (Store / Method 0, UTF-8 filenames) archive.
/// Ideal for JPEG/PNG/WebP/AVIF manga archives: zero recompression CPU overhead and 10x faster.
#[cfg(test)]
pub fn write_zip_entries<W: Write>(
    writer: W,
    entries: &[(&str, &[u8])],
) -> std::io::Result<u64> {
    let mut zip = ZipStreamWriter::new(writer);
    for &(name_str, data) in entries {
        zip.write_entry(name_str, data)?;
    }
    zip.finish()
}

/// Exports all offline-downloaded pages of `gid` into a .zip / .cbz file at `dest_path`,
/// streaming one page at a time to keep memory usage bounded even for large galleries.
pub fn export_downloaded_gallery_zip(
    downloads_dir: &Path,
    gid: u64,
    total: usize,
    title: &str,
    url: &str,
    dest_path: &Path,
) -> Result<ExportResult, String> {
    let dir = downloads_dir.join(gid.to_string());
    if !dir.exists() {
        return Err("尚未找到该画廊的离线下载文件。".into());
    }

    let pad_width = if total >= 1000 { 4 } else { 3 };
    let page_files = scan_downloaded_pages(&dir, total);

    if page_files.is_empty() {
        return Err("离线目录中没有可导出的图片文件。".into());
    }

    let file = File::create(dest_path).map_err(|e| format!("无法创建导出文件：{e}"))?;
    let mut zip = ZipStreamWriter::new(BufWriter::new(file));
    let mut pages = 0usize;

    let write_result = (|| -> std::io::Result<u64> {
        for (page, bin) in &page_files {
            let Ok(bytes) = fs::read(bin) else {
                continue;
            };
            if bytes.is_empty() {
                continue;
            }
            let mime = detect_image_mime(&bytes).unwrap_or("image/jpeg");
            let ext = mime_to_ext(mime);
            let fname = format!("{page:0pad_width$}.{ext}");
            zip.write_entry(&fname, &bytes)?;
            pages += 1;
        }
        let info_txt = format!(
            "Title: {title}\r\nURL: {url}\r\nGID: {gid}\r\nPages: {pages}\r\nExported by CatViewer Desktop\r\n"
        );
        zip.write_entry("info.txt", info_txt.as_bytes())?;
        zip.finish()
    })();

    let bytes = match write_result {
        Ok(b) if pages > 0 => b,
        Ok(_) => {
            let _ = fs::remove_file(dest_path);
            return Err("离线目录中没有可导出的图片文件。".into());
        }
        Err(e) => {
            let _ = fs::remove_file(dest_path);
            return Err(format!("写入压缩包失败：{e}"));
        }
    };

    Ok(ExportResult {
        path: dest_path.to_string_lossy().into_owned(),
        pages,
        bytes,
    })
}

/// Opens the native Windows Save File Dialog and returns the chosen path (or None if cancelled).
#[cfg(target_os = "windows")]
pub fn pick_save_file(
    default_name: &str,
    filter_pairs: &[(&str, &str)],
    default_ext: &str,
) -> Option<PathBuf> {
    use core::ffi::c_void;
    use std::os::windows::ffi::OsStrExt;

    #[repr(C)]
    #[allow(non_snake_case)]
    struct OpenFileNameW {
        lStructSize: u32,
        hwndOwner: *mut c_void,
        hInstance: *mut c_void,
        lpstrFilter: *const u16,
        lpstrCustomFilter: *mut u16,
        nMaxCustFilter: u32,
        nFilterIndex: u32,
        lpstrFile: *mut u16,
        nMaxFile: u32,
        lpstrFileTitle: *mut u16,
        nMaxFileTitle: u32,
        lpstrInitialDir: *const u16,
        lpstrTitle: *const u16,
        Flags: u32,
        nFileOffset: u16,
        nFileExtension: u16,
        lpstrDefExt: *const u16,
        lCustData: usize,
        lpfnHook: *const c_void,
        lpTemplateName: *const u16,
        pvReserved: *mut c_void,
        dwReserved: u32,
        FlagsEx: u32,
    }

    #[link(name = "comdlg32")]
    unsafe extern "system" {
        fn GetSaveFileNameW(lpofn: *mut OpenFileNameW) -> i32;
    }

    let mut filter_w: Vec<u16> = Vec::new();
    for (label, pattern) in filter_pairs {
        filter_w.extend(std::ffi::OsStr::new(label).encode_wide());
        filter_w.push(0);
        filter_w.extend(std::ffi::OsStr::new(pattern).encode_wide());
        filter_w.push(0);
    }
    filter_w.push(0);

    let mut file_buf = vec![0u16; 1024];
    let default_w: Vec<u16> = std::ffi::OsStr::new(default_name).encode_wide().collect();
    let copy_len = default_w.len().min(file_buf.len() - 1);
    file_buf[..copy_len].copy_from_slice(&default_w[..copy_len]);

    let initial_dir_path = std::env::var_os("USERPROFILE")
        .map(|p| PathBuf::from(p).join("Downloads"))
        .filter(|p| p.exists());
    let initial_dir_w: Option<Vec<u16>> = initial_dir_path.map(|p| {
        let mut v: Vec<u16> = p.as_os_str().encode_wide().collect();
        v.push(0);
        v
    });

    let mut title_w: Vec<u16> = std::ffi::OsStr::new("选择保存位置").encode_wide().collect();
    title_w.push(0);

    let mut def_ext_w: Vec<u16> = std::ffi::OsStr::new(default_ext).encode_wide().collect();
    def_ext_w.push(0);

    const OFN_OVERWRITEPROMPT: u32 = 0x0000_0002;
    const OFN_NOCHANGEDIR: u32 = 0x0000_0008;
    const OFN_PATHMUSTEXIST: u32 = 0x0000_0800;

    let mut ofn = OpenFileNameW {
        lStructSize: std::mem::size_of::<OpenFileNameW>() as u32,
        hwndOwner: std::ptr::null_mut(),
        hInstance: std::ptr::null_mut(),
        lpstrFilter: filter_w.as_ptr(),
        lpstrCustomFilter: std::ptr::null_mut(),
        nMaxCustFilter: 0,
        nFilterIndex: 1,
        lpstrFile: file_buf.as_mut_ptr(),
        nMaxFile: file_buf.len() as u32,
        lpstrFileTitle: std::ptr::null_mut(),
        nMaxFileTitle: 0,
        lpstrInitialDir: initial_dir_w
            .as_ref()
            .map_or(std::ptr::null(), |v| v.as_ptr()),
        lpstrTitle: title_w.as_ptr(),
        Flags: OFN_OVERWRITEPROMPT | OFN_NOCHANGEDIR | OFN_PATHMUSTEXIST,
        nFileOffset: 0,
        nFileExtension: 0,
        lpstrDefExt: def_ext_w.as_ptr(),
        lCustData: 0,
        lpfnHook: std::ptr::null(),
        lpTemplateName: std::ptr::null(),
        pvReserved: std::ptr::null_mut(),
        dwReserved: 0,
        FlagsEx: 0,
    };

    let ok = unsafe { GetSaveFileNameW(&mut ofn) };
    if ok == 0 {
        return None;
    }
    let nul_pos = file_buf.iter().position(|&c| c == 0).unwrap_or(file_buf.len());
    let chosen = String::from_utf16_lossy(&file_buf[..nul_pos]);
    if chosen.is_empty() {
        None
    } else {
        Some(PathBuf::from(chosen))
    }
}

#[cfg(not(target_os = "windows"))]
pub fn pick_save_file(
    _default_name: &str,
    _filter_pairs: &[(&str, &str)],
    _default_ext: &str,
) -> Option<PathBuf> {
    None
}
