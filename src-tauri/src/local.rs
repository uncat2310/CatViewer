//! Local reading never passes a filesystem path through the image protocol.
#[cfg(test)]
mod tests;
use crate::{config::atomic_write_json, gallery::detect_image_mime};
use serde::Serialize;
use std::{
    fs::{self, File},
    hash::{DefaultHasher, Hash, Hasher},
    io::{BufReader, Read, Seek, SeekFrom},
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};
use tauri::{AppHandle, Manager};
use zip::{CompressionMethod, ZipArchive};

const LIMIT: u64 = 64 * 1024 * 1024;
const BAD_ZIP: &str = "压缩包损坏或格式不支持。请使用未加密的标准 ZIP 或 CBZ。";
const EXTENSIONS: &[&str] = &[
    "png", "jpg", "jpeg", "webp", "gif", "bmp", "avif", "heic", "heif", "tif", "tiff", "jxl",
];

fn ext(path: &Path) -> String {
    path.extension()
        .unwrap_or_default()
        .to_string_lossy()
        .to_ascii_lowercase()
}
fn image(path: &Path) -> bool {
    EXTENSIONS.contains(&ext(path).as_str())
}

fn read_bounded(reader: impl Read, expected: u64) -> Result<Vec<u8>, String> {
    if !(1..=LIMIT).contains(&expected) {
        return Err("图片为空或超过 64 MiB。".into());
    }
    let mut bytes = Vec::with_capacity(expected as usize);
    reader
        .take(expected + 1)
        .read_to_end(&mut bytes)
        .map_err(|e| format!("读取图片失败：{e}"))?;
    if bytes.len() as u64 != expected {
        return Err("图片大小与记录不符。".into());
    }
    Ok(bytes)
}

enum Source {
    Files(Vec<PathBuf>),
    Zip {
        archive: Mutex<ZipArchive<BufReader<File>>>,
        indices: Vec<usize>,
    },
}

fn check_zip(file: &mut File) -> Result<(), String> {
    // Bound the central directory before the ZIP reader allocates its index.
    let len = file.metadata().map_err(|_| BAD_ZIP)?.len();
    if !(22..=u32::MAX as u64).contains(&len) {
        return Err(BAD_ZIP.into());
    }
    let mut tail = vec![0; len.min(65535 + 22) as usize];
    file.seek(SeekFrom::End(-(tail.len() as i64)))
        .map_err(|_| BAD_ZIP)?;
    file.read_exact(&mut tail).map_err(|_| BAD_ZIP)?;
    let (offset, rec) = tail
        .windows(22)
        .enumerate()
        .rev()
        .find(|(i, r)| {
            r.starts_with(b"PK\x05\x06")
                && i + 22 + u16::from_le_bytes([r[20], r[21]]) as usize == tail.len()
        })
        .ok_or(BAD_ZIP)?;
    let size = u32::from_le_bytes(rec[12..16].try_into().unwrap());
    let start = u32::from_le_bytes(rec[16..20].try_into().unwrap());
    if rec[4..8] != [0; 4]
        || rec[8..10] != rec[10..12]
        || size > 32 * 1024 * 1024
        || u64::from(start) + u64::from(size) != len - tail.len() as u64 + offset as u64
    {
        return Err(BAD_ZIP.into());
    }
    Ok(())
}

impl Source {
    fn open(path: &Path) -> Result<Self, String> {
        let source = if path.is_dir() {
            let mut files = Vec::new();
            for entry in fs::read_dir(path)
                .map_err(|e| format!("无法打开文件夹：{e}"))?
                .flatten()
            {
                let p = entry.path();
                if !image(&p) || entry.file_name().to_string_lossy().starts_with('.') {
                    continue;
                }
                let Ok(meta) = entry.metadata() else { continue };
                if !meta.is_file() || meta.is_symlink() {
                    continue;
                }
                #[cfg(windows)]
                {
                    use std::os::windows::fs::MetadataExt;
                    if meta.file_attributes() & (0x2 | 0x400) != 0 {
                        continue;
                    }
                }
                files.push(p);
            }
            files.sort_by(|a, b| {
                natord::compare_ignore_case(&a.to_string_lossy(), &b.to_string_lossy())
            });
            Self::Files(files)
        } else if !path.is_file() {
            return Err("找不到文件，请检查文件位置或磁盘连接。".into());
        } else if image(path) {
            Self::Files(vec![path.to_owned()])
        } else if matches!(ext(path).as_str(), "zip" | "cbz") {
            let mut file = File::open(path).map_err(|e| e.to_string())?;
            check_zip(&mut file)?;
            let mut archive = ZipArchive::new(BufReader::new(file)).map_err(|_| BAD_ZIP)?;
            let mut entries = Vec::new();
            for i in 0..archive.len() {
                let item = archive.by_index_raw(i).map_err(|_| BAD_ZIP)?;
                let name = item.name().map_err(|_| BAD_ZIP)?.replace('\\', "/");
                if !item.is_file()
                    || item.is_symlink()
                    || !image(Path::new(&name))
                    || name
                        .split('/')
                        .any(|part| part.starts_with('.') || part == "__MACOSX" || part.is_empty())
                {
                    continue;
                }
                if item.encrypted()
                    || !matches!(
                        item.compression(),
                        CompressionMethod::Stored | CompressionMethod::Deflated
                    )
                {
                    return Err(BAD_ZIP.into());
                }
                if !(1..=LIMIT).contains(&item.size())
                    || !(1..=LIMIT).contains(&item.compressed_size())
                {
                    return Err("压缩包内存在空图片或单页超过 64 MiB。".into());
                }
                entries.push((name, i));
            }
            entries.sort_by(|a, b| natord::compare_ignore_case(&a.0, &b.0));
            Self::Zip {
                archive: Mutex::new(archive),
                indices: entries.into_iter().map(|(_, i)| i).collect(),
            }
        } else {
            return Err("请选择图片、图片文件夹、CBZ 或 ZIP。".into());
        };
        if source.len() == 0 {
            return Err("没有找到可阅读的图片。".into());
        }
        Ok(source)
    }

    fn len(&self) -> usize {
        match self {
            Self::Files(v) => v.len(),
            Self::Zip { indices, .. } => indices.len(),
        }
    }

    fn read(&self, page: usize) -> Result<Vec<u8>, String> {
        if !(1..=self.len()).contains(&page) {
            return Err("页码超出范围。".into());
        }
        match self {
            Self::Files(paths) => {
                let path = &paths[page - 1];
                let file = File::open(path).map_err(|e| e.to_string())?;
                let size = file.metadata().map_err(|e| e.to_string())?.len();
                read_bounded(file, size)
            }
            Self::Zip { archive, indices } => {
                let mut zip = archive.lock().map_err(|_| BAD_ZIP)?;
                let item = zip.by_index(indices[page - 1]).map_err(|_| BAD_ZIP)?;
                let size = item.size();
                read_bounded(item, size)
            }
        }
    }
}

fn identity(path: &Path) -> String {
    let mut hash = DefaultHasher::new();
    path.hash(&mut hash);
    format!("{:016x}", hash.finish())
}
#[derive(Serialize)]
pub struct Info {
    id: String,
    title: String,
    total: usize,
}
impl Info {
    fn new(path: &Path, total: usize) -> Self {
        Self {
            id: identity(path),
            title: path
                .file_name()
                .unwrap_or(path.as_os_str())
                .to_string_lossy()
                .into_owned(),
            total,
        }
    }
}

pub struct LocalFiles {
    pending: Mutex<Option<PathBuf>>,
    recent_path: PathBuf,
    current: Mutex<Option<(String, Arc<Source>)>>,
    pub permits: tokio::sync::Semaphore,
}
impl LocalFiles {
    pub fn new(dir: &Path) -> Self {
        let pending = std::env::args_os()
            .nth(1)
            .filter(|arg| !arg.to_string_lossy().starts_with('-'))
            .map(PathBuf::from);
        Self {
            pending: Mutex::new(pending),
            recent_path: dir.join("recent-files.json"),
            current: Mutex::new(None),
            permits: tokio::sync::Semaphore::new(2),
        }
    }
    pub fn drop_path(&self, path: PathBuf) {
        *self.pending.lock().unwrap() = Some(path);
    }
    fn recent(&self) -> Vec<PathBuf> {
        fs::read(&self.recent_path)
            .ok()
            .and_then(|b| serde_json::from_slice(&b).ok())
            .unwrap_or_default()
    }
    fn open(&self, path: &Path) -> Result<Info, String> {
        let path = path
            .canonicalize()
            .map_err(|e| format!("无法打开本地文件：{e}"))?;
        let book = Source::open(&path)?;
        let info = Info::new(&path, book.len());
        let mut recent = self.recent();
        if recent.first() != Some(&path) {
            recent.retain(|p| p != &path);
            recent.insert(0, path);
            recent.truncate(12);
            let _ = atomic_write_json(&self.recent_path, &recent);
        }
        *self.current.lock().unwrap() = Some((info.id.clone(), Arc::new(book)));
        Ok(info)
    }
    pub fn page(
        &self,
        id: &str,
        page: usize,
        preview: bool,
    ) -> Result<(Vec<u8>, &'static str), String> {
        let book = self
            .current
            .lock()
            .unwrap()
            .as_ref()
            .filter(|(key, _)| key == id)
            .map(|(_, source)| source.clone())
            .ok_or("文档已关闭。")?;
        let bytes = book.read(page)?;
        let mime =
            detect_image_mime(&bytes).or_else(|| bytes.starts_with(b"BM").then_some("image/bmp"));
        #[cfg(windows)]
        if (preview || mime.is_none())
            && let Ok(png) = crate::wic::decode(&bytes, preview)
        {
            return Ok((png, "image/png"));
        }
        Ok((bytes, mime.ok_or("无法解码，请检查图片格式或系统解码器。")?))
    }
}

#[tauri::command]
pub fn local_recent(files: tauri::State<'_, LocalFiles>, clear: bool) -> Result<Vec<Info>, String> {
    if clear {
        atomic_write_json(&files.recent_path, &Vec::<PathBuf>::new())?;
        return Ok(vec![]);
    }
    Ok(files.recent().iter().map(|p| Info::new(p, 0)).collect())
}

#[tauri::command]
pub fn local_close(files: tauri::State<'_, LocalFiles>, id: String) {
    let mut current = files.current.lock().unwrap();
    if current.as_ref().is_some_and(|(key, _)| *key == id) {
        *current = None;
    }
}

#[tauri::command]
pub async fn local_open(app: AppHandle, kind: String) -> Result<Option<Info>, String> {
    tokio::task::spawn_blocking(move || {
        let files = app.state::<LocalFiles>();
        let path = match kind.as_str() {
            "pending" => files.pending.lock().unwrap().take(),
            #[cfg(windows)]
            "file" | "folder" => {
                let parent = app.get_webview_window("main").ok_or("找不到主窗口。")?;
                let picker = rfd::FileDialog::new().set_parent(&parent);
                if kind == "folder" {
                    picker.set_title("打开图片文件夹").pick_folder()
                } else {
                    picker
                        .set_title("打开本地画册")
                        .add_filter("图片和画册", &[EXTENSIONS, &["zip", "cbz"]].concat())
                        .pick_file()
                }
            }
            id => Some(
                files
                    .recent()
                    .into_iter()
                    .find(|p| identity(p) == id)
                    .ok_or("最近打开记录已失效。")?,
            ),
        };
        path.map(|p| files.open(&p)).transpose()
    })
    .await
    .map_err(|e| e.to_string())?
}
