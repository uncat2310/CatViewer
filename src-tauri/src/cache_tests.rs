use super::*;
use std::hint::black_box;

fn measure(name: &str, mut work: impl FnMut()) {
    work();
    let mut samples = [Duration::ZERO; 21];
    for t in &mut samples {
        let before = Instant::now();
        work();
        *t = before.elapsed();
    }
    samples.sort_unstable();
    eprintln!("{name}: median {:?}, p95 {:?}", samples[10], samples[19]);
}

#[test]
#[ignore = "manual release benchmark on synthetic local data"]
fn offline_hot_paths() {
    let (_dir, engine) = fixture();
    let book = engine.cache_pages_dir.join("42");
    fs::create_dir_all(&book).unwrap();
    for page in 1..=5000 {
        fs::write(book.join(format!("{page}.bin")), [42]).unwrap();
    }
    for pending in [1, 9] {
        measure(
            &format!("prefetch filter, 5000 cached, {pending} pending"),
            || {
                let missing = engine.missing_pages(42, (3800..3800 + pending).collect(), false);
                assert!(black_box(missing).is_empty());
            },
        );
    }
    measure("cache stats, 5000 files", || {
        assert_eq!(black_box(engine.stats()).disk_files, 5000);
    });

    let bytes = vec![0xab; 4 * 1024 * 1024];
    let mut zip = Vec::with_capacity(bytes.len() + 1024);
    measure("ZIP, 4 MiB in memory", || {
        zip.clear();
        crate::export::write_zip_entries(&mut zip, &[("001.jpg", black_box(&bytes))]).unwrap();
        black_box(&zip);
    });
}

fn fixture() -> (tempfile::TempDir, Arc<ImageCacheEngine>) {
    let root = tempfile::tempdir().unwrap();
    let config = Arc::new(ConfigStore::open(root.path()).unwrap());
    let net = Arc::new(Network::new(config.clone()).unwrap());
    let engine = ImageCacheEngine::new(root.path(), net, config).unwrap();
    (root, Arc::new(engine))
}

#[test]
fn cached_ranges_observe_file_changes_quality_and_boundaries() {
    let (_dir, cache) = fixture();
    let ordinary = cache.disk_page_path(42, 2, false);
    let original = cache.disk_page_path(42, 4, true);
    let offline = cache.download_page_path(42, 8);
    for path in [&ordinary, &original, &offline] {
        atomic_write_bytes(path, &[42]).unwrap();
    }
    atomic_write_bytes(&cache.disk_page_path(42, 1, false), &[]).unwrap();
    atomic_write_bytes(&cache.disk_page_path(42, 4, false), &[42]).unwrap();
    atomic_write_bytes(&cache.disk_page_path(42, 5001, true), &[42]).unwrap();
    assert_eq!(cache.cached_pages_list(42, 5001), [2, 4, 8]);
    assert_eq!(cache.cached_pages_list(42, 2), [2]);
    assert!(cache.cached_pages_list(42, 0).is_empty());
    assert_eq!(
        cache.missing_pages(42, vec![1, 2, 4, 8, 5001], true),
        [1, 2]
    );
    assert_eq!(cache.missing_pages(42, vec![1, 2, 4, 8], false), [1]);
    assert!(cache.missing_pages(42, vec![2], false).is_empty());
    fs::remove_file(ordinary).unwrap();
    assert_eq!(cache.missing_pages(42, vec![2], false), [2]);
    let stats = cache.prune_disk_cache_if_needed();
    assert_eq!((stats.disk_files, stats.disk_bytes), (4, 3));
    cache.clear_cache().unwrap();
    assert_eq!(cache.cached_pages_list(42, 10), [8]);
}

#[tokio::test]
async fn downloads_share_cached_pages_and_limit_lookahead() {
    let (_dir, cache) = fixture();
    let url = "https://e-hentai.org/g/42/abcdef1234/";
    let page = cache.disk_page_path(42, 7, true);
    atomic_write_bytes(&page, &[1, 2, 3]).unwrap();
    let hit = cache.download_page(url, 7, false).await.unwrap();
    assert_eq!(*hit.bytes, [1, 2, 3]);
    assert!(Arc::ptr_eq(&hit.bytes, &cache.get_page(url, 7, false, false).await.unwrap().bytes));
    let limit = cache.download_concurrency();
    assert!(cache.download_window() <= limit + 4);
    assert_eq!(cache.prefetch_slots.read().unwrap().available_permits(), 6);
}

#[tokio::test]
async fn parallel_disk_hits_share_one_image() {
    let (_dir, cache) = fixture();
    let url = "https://e-hentai.org/g/42/abcdef1234/";
    atomic_write_bytes(&cache.disk_page_path(42, 1, false), &[1]).unwrap();
    atomic_write_bytes(&cache.disk_page_path(42, 1, true), &[2]).unwrap();
    let (a, b) = tokio::join!(
        cache.get_page(url, 1, false, true),
        cache.get_page(url, 1, false, false)
    );
    let a = a.unwrap();
    assert_eq!(*a.bytes, [2]);
    assert!(Arc::ptr_eq(&a.bytes, &b.unwrap().bytes));
    let thumb = "https://ehgt.org/example.jpg";
    atomic_write_bytes(&cache.disk_thumb_path(thumb), &[3]).unwrap();
    let (a, b) = tokio::join!(
        cache.get_thumbnail(thumb, None),
        cache.get_thumbnail(thumb, None)
    );
    assert!(Arc::ptr_eq(&a.unwrap().bytes, &b.unwrap().bytes));
}

#[tokio::test]
async fn cached_preview_links_rehydrate_but_do_not_overwrite_newer_links() {
    let (_dir, cache) = fixture();
    let url = "https://e-hentai.org/g/42/abcdef1234/";
    let base = Url::parse(url).unwrap();
    let html = r#"<h1 id="gn">Sample</h1><div id="gdt">
        <a href="/s/aa/42-1"><img src="https://ehgt.org/one.jpg"></a>
        <div style="background:url(https://ehgt.org/two.jpg) -50px 0px"><a href="/s/bb/42-2"></a></div>
        <a href="/s/dd/99-3"></a><a href="/s/ee/42-4/extra"></a></div>"#;
    let mut detail = crate::gallery::parse_detail(&base, html, 0).unwrap();
    assert_eq!(detail.previews.len(), 2);
    assert_eq!(detail.previews[&2].sprite_x, Some(-50));
    fs::write(
        cache.meta_disk_path("d", url),
        serde_json::to_vec(&detail).unwrap(),
    )
    .unwrap();
    cache.get_cached_detail(url).await.unwrap();
    let rt = cache.get_or_create_runtime(42);
    assert_eq!(rt.read().await.ptokens[&1], "aa");
    detail.previews.get_mut(&1).unwrap().ptoken = "cc".into();
    cache.seed_detail(&detail).await;
    cache.get_cached_detail(url).await.unwrap();
    assert_eq!(rt.read().await.ptokens[&1], "cc");
}

#[tokio::test]
async fn switching_to_strict_quality_ignores_a_pending_standard_page() {
    let (_dir, cache) = fixture();
    let (standard, _guard) =
        acquire_inflight(&cache.inflight_pages, (42, 1, PageQuality::Standard), false);
    assert!(standard.set(Err("wrong quality".into())).is_ok());
    let mut settings = cache.config.get_settings();
    settings.image_quality = "strict_original".into();
    cache.config.save_settings(settings).unwrap();
    atomic_write_bytes(&cache.disk_page_path(42, 1, true), &[42]).unwrap();
    let page = cache
        .get_page("https://e-hentai.org/g/42/abcd/", 1, false, false)
        .await
        .unwrap();
    assert_eq!(*page.bytes, [42]);
}

#[tokio::test]
async fn queued_prefetch_does_not_claim_the_visible_page() {
    let (_dir, cache) = fixture();
    let url = "https://e-hentai.org/g/42/abcdef1234/";
    cache.apply_concurrency(1);
    let slot = cache.background_slots().unwrap().acquire_owned().await.unwrap();
    let background = cache.get_page(url, 25, false, true);
    tokio::pin!(background);
    assert!(tokio::time::timeout(Duration::from_millis(30), &mut background).await.is_err());
    assert!(cache.inflight_pages.lock().unwrap().is_empty());

    // The foreground request must be able to finish before the queued task starts.
    atomic_write_bytes(&cache.disk_page_path(42, 25, false), &[25]).unwrap();
    let visible = tokio::time::timeout(Duration::from_secs(1), cache.get_page(url, 25, false, false))
        .await.unwrap().unwrap();
    drop(slot);
    assert!(Arc::ptr_eq(&visible.bytes, &background.await.unwrap().bytes));
}

#[tokio::test]
async fn preferred_fallback_is_reused_without_weakening_strict_original() {
    let (_dir, cache) = fixture();
    let url = "https://e-hentai.org/g/42/abcdef1234/";
    let mut settings = cache.config.get_settings();
    settings.image_quality = "prefer_original".into();
    cache.config.save_settings(settings.clone()).unwrap();
    cache.page_mem.lock().unwrap().insert(
        "p:42:25:fallback".into(),
        CachedImage { bytes: Arc::new(vec![1]), mime: "image/jpeg".into() },
    );
    assert_eq!(*cache.get_page(url, 25, false, false).await.unwrap().bytes, [1]);
    settings.image_quality = "strict_original".into();
    cache.config.save_settings(settings).unwrap();
    atomic_write_bytes(&cache.disk_page_path(42, 25, true), &[2]).unwrap();
    assert_eq!(*cache.get_page(url, 25, false, false).await.unwrap().bytes, [2]);
}

#[test]
fn large_originals_limit_speculative_work() {
    assert_eq!(PageQuality::Standard.lookahead(8), 6);
    assert_eq!(PageQuality::PreferOriginal.lookahead(8), 2);
    assert_eq!(PageQuality::StrictOriginal.lookahead(8), 1);
    assert_eq!(PageQuality::PreferOriginal.lookahead(1), 1);
}

#[tokio::test]
async fn original_predecode_excludes_standard_files_and_foreign_quality() {
    let (_dir, cache) = fixture();
    for (page, original) in [(1, false), (2, true)] {
        atomic_write_bytes(&cache.disk_page_path(42, page, original), &[1]).unwrap();
    }
    atomic_write_bytes(&cache.download_page_path(42, 5), &[5]).unwrap();
    for key in ["p:42:3", "p:42:4:fallback", "p:42:6:o"] {
        cache.page_mem.lock().unwrap().insert(
            key.to_owned(),
            CachedImage { bytes: Arc::new(vec![42]), mime: "image/jpeg".into() },
        );
    }
    let mut settings = cache.config.get_settings();
    settings.image_quality = "prefer_original".into();
    cache.config.save_settings(settings.clone()).unwrap();
    assert_eq!(cache.cached_pages_list(42, 6), [2, 4, 5, 6]);
    settings.image_quality = "strict_original".into();
    cache.config.save_settings(settings).unwrap();
    assert_eq!(cache.cached_pages_list(42, 6), [2, 5, 6]);
}
