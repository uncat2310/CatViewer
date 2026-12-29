use super::*;
use std::io::{Cursor, Write};
use zip::{ZipWriter, write::SimpleFileOptions};

fn sample_zip(files: &[(&str, &[u8])], method: CompressionMethod) -> Vec<u8> {
    let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
    for &(name, bytes) in files {
        zip.start_file(
            name,
            SimpleFileOptions::default().compression_method(method),
        )
        .unwrap();
        zip.write_all(bytes).unwrap();
    }
    zip.finish().unwrap().into_inner()
}
#[test]
fn animated_pages_survive_offline_export_local_read_and_preview() {
    use base64::{Engine, engine::general_purpose::STANDARD};
    let dir = tempfile::tempdir().unwrap();
    let pages = dir.path().join("7");
    fs::create_dir(&pages).unwrap();
    let gif = STANDARD.decode(concat!(
        "R0lGODlhEAAQAIEAAPoUFAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQABgAAACwAAAAAEAAQAA",
        "AIHQABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFgQEBACH5BAENAAIALAAAAAAIABAAgQ/mD/oUFAAAAAAA",
        "AAgVAAEIHEiwoMGDCBMqXMiwocOHCAMCACH5BAEZAAEALAAAAAAQABAAgRYX7QAAAAAAAAAAAAgdAAEIHE",
        "iwoMGDCBMqXMiwocOHECNKnEixosWBAQEAOw==",
    )).unwrap();
    let webp = STANDARD.decode(concat!(
        "UklGRroAAABXRUJQVlA4WAoAAAACAAAADwAADwAAQU5JTQYAAAAAAAAAAABBTk1GKgAAAAAAAAAAAA8AAA",
        "8AADwAAAJWUDhMEQAAAC8PwAMAB1CK6pei/4GI6H8AAEFOTUYqAAAAAAAAAAAABwAADwAAggAAAFZQOEwR",
        "AAAALwfAAwAHUPM+9KH/gYjofwAAQU5NRioAAAAAAAAAAAAPAAAPAAD6AAAAVlA4TBEAAAAvD8ADAAfQi1",
        "q0vf+BiOh/AAA=",
    )).unwrap();
    fs::write(pages.join("1.bin"), &gif).unwrap();
    fs::write(pages.join("2.bin"), &webp).unwrap();
    let path = dir.path().join("media.cbz");
    crate::export::export_downloaded_gallery_zip(dir.path(), 7, 2, "media", "", &path).unwrap();
    let local = LocalFiles::new(dir.path());
    let book = local.open(&path).unwrap();
    #[cfg(windows)]
    assert_eq!(local.page(&book.id, 1, true).unwrap().1, "image/png");
    assert_eq!(local.page(&book.id, 1, false).unwrap(), (gif, "image/gif"));
    assert_eq!(local.page(&book.id, 2, false).unwrap(), (webp, "image/webp"));
}

#[test]
fn files_in_natural_order_skip_hidden_and_nested() {
    let dir = tempfile::tempdir().unwrap();
    for name in ["10.PNG", "2.png", ".1.png", "note.txt"] {
        fs::write(dir.path().join(name), name).unwrap();
    }
    fs::create_dir(dir.path().join("1.jpg")).unwrap();
    let book = Source::open(dir.path()).unwrap();
    assert_eq!(book.len(), 2);
    assert_eq!(book.read(1).unwrap(), b"2.png");
    assert_eq!(book.read(2).unwrap(), b"10.PNG");
    assert!(book.read(3).is_err());
    assert!(book.read(0).is_err());
    assert_eq!(Source::open(&dir.path().join("10.PNG")).unwrap().len(), 1);
}
#[test]
fn zip_and_cbz_read_only_images_without_extraction() {
    let dir = tempfile::tempdir().unwrap();
    for (name, method) in [
        ("测试.cbz", CompressionMethod::Deflated),
        ("sample.zip", CompressionMethod::Stored),
    ] {
        let path = dir.path().join(name);
        let entries: &[(&str, &[u8])] = &[
            ("章/10.webp", b"ten"),
            ("章/2.jpg", b"two"),
            ("__MACOSX/1.jpg", b"bad"),
            ("cover.txt", b"bad"),
            ("../out.png", b"bad"),
            ("章/.hidden.jpg", b"bad"),
        ];
        fs::write(&path, sample_zip(entries, method)).unwrap();
        let book = Source::open(&path).unwrap();
        assert_eq!(book.len(), 2);
        assert_eq!(book.read(2).unwrap(), b"ten");
        assert_eq!(book.read(1).unwrap(), b"two");
        assert!(!dir.path().join("章").exists());
    }
}
#[test]
fn corrupt_empty_and_oversized_archives_fail() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("bad.cbz");
    for bytes in [
        vec![0; 128],
        sample_zip(&[("test.txt", b"no")], CompressionMethod::Stored),
    ] {
        fs::write(&path, bytes).unwrap();
        assert!(Source::open(&path).is_err());
    }
    let original = sample_zip(&[("1.jpg", b"abcdef")], CompressionMethod::Stored);
    let central = original
        .windows(4)
        .position(|s| s == b"PK\x01\x02")
        .unwrap();
    for (index, value) in [(8, 1), (10, 99), (27, 5)] {
        let mut bytes = original.clone();
        bytes[central + index] = value;
        fs::write(&path, bytes).unwrap();
        assert!(Source::open(&path).is_err());
    }
    let mut bytes = original;
    bytes[central + 16] ^= 1;
    fs::write(&path, bytes).unwrap();
    assert!(Source::open(&path).unwrap().read(1).is_err());
    assert!(read_bounded(Cursor::new(vec![0; 5]), 3).is_err());
}
#[cfg(windows)]
#[test]
fn protocol_is_scoped_and_generates_png_thumbnails() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("test.png");
    let mut image = Vec::new();
    png::Encoder::new(&mut image, 400, 100)
        .write_header()
        .unwrap()
        .write_image_data(&[128; 40000])
        .unwrap();
    fs::write(&path, &image).unwrap();
    let state = LocalFiles::new(dir.path());
    let info = state.open(&path).unwrap();
    assert!(state.page("other", 1, false).is_err());
    assert_eq!(state.page(&info.id, 1, false).unwrap().0, image);
    let thumb = state.page(&info.id, 1, true).unwrap();
    assert_eq!(thumb.1, "image/png");
    let reader = png::Decoder::new(Cursor::new(thumb.0)).read_info().unwrap();
    assert_eq!((reader.info().width, reader.info().height), (200, 50));
    assert_eq!(state.recent().len(), 1);
}
