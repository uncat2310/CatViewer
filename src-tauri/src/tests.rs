use crate::gallery::{
    detect_image_mime, gallery_url, image_url, parse_catalog, parse_detail, parse_image_page,
    parse_showpage_api,
};
use url::Url;

#[test]
fn favorite_popup_uses_sibling_cells_without_merging_neighboring_names() {
    let html = r#"<form><div class="nosel">
        <div><div><input name="favcat" value="0"></div><div></div><div>Favorites 0</div><div class="c"></div></div>
        <div><div><input name="favcat" value="2" checked></div><div></div><div>NTR</div><div class="c"></div></div>
        <div><div><input name="favcat" value="4"></div><div></div><div>A &amp; B</div><div class="c"></div></div>
        <div><input name="favcat" value="7"></div>
        <input name="favcat" value="favdel">
    </div><textarea name="favnote">note</textarea></form>"#;
    let opts = crate::gallery::parse_fav_popup(html).unwrap();
    assert_eq!(opts.slots[0].name, "Favorites 0");
    assert_eq!(opts.slots[2].name, "NTR");
    assert_eq!(opts.slots[4].name, "A & B");
    assert_eq!(opts.slots[7].name, "Favorites 7");
    assert_eq!(opts.current_slot, Some(2));
    assert_eq!(opts.note, "note");
}

#[test]
fn rankings_use_the_public_feed_without_forwarding_search_or_filters() {
    for period in ["11", "12", "13", "15"] {
        let feed = format!("top:{period}");
        let url = crate::build_feed_base_url(crate::PRIVATE, Some(&feed), "query", Some(1), None);
        assert_eq!(
            url.as_str(),
            format!("https://e-hentai.org/toplist.php?tl={period}")
        );
    }
}

#[test]
fn accepts_hath_and_direct_ip_image_urls() {
    assert!(image_url(
        &Url::parse("https://abc123.hath.network:12345/h/xyz/keystamp=1/test.jpg").unwrap()
    ));
    assert!(image_url(
        &Url::parse("https://198.51.100.42:8443/h/xyz/test.jpg").unwrap()
    ));
    assert!(image_url(
        &Url::parse("https://ehgt.org/t/ab/cd/12345_l.jpg").unwrap()
    ));
    assert!(!image_url(
        &Url::parse("https://127.0.0.1:8080/a.jpg").unwrap()
    ));
    assert!(!image_url(
        &Url::parse("https://192.168.1.1/a.jpg").unwrap()
    ));
    assert!(!image_url(&Url::parse("https://10.0.0.5/a.jpg").unwrap()));
    assert!(!image_url(&Url::parse("https://0.1.2.3/a.jpg").unwrap()));
    assert!(!image_url(&Url::parse("https://100.64.0.1/a.jpg").unwrap()));
    assert!(!image_url(
        &Url::parse("https://100.127.255.254/a.jpg").unwrap()
    ));
    assert!(image_url(
        &Url::parse("https://100.63.255.254/a.jpg").unwrap()
    ));
    assert!(image_url(&Url::parse("https://100.128.0.1/a.jpg").unwrap()));
    assert!(!image_url(
        &Url::parse("http://169.254.169.254/latest/meta-data").unwrap()
    ));
    assert!(!image_url(&Url::parse("https://[fe80::1]/a.jpg").unwrap()));
    assert!(!image_url(
        &Url::parse("https://[::ffff:127.0.0.1]/a.jpg").unwrap()
    ));
    assert!(!image_url(
        &Url::parse("https://[::ffff:10.0.0.1]/a.jpg").unwrap()
    ));
    assert!(!image_url(
        &Url::parse("https://[::ffff:169.254.169.254]/a.jpg").unwrap()
    ));
    assert!(!image_url(
        &Url::parse("https://[::ffff:100.64.0.1]/a.jpg").unwrap()
    ));
    assert!(!image_url(
        &Url::parse("https://[::ffff:0.0.0.1]/a.jpg").unwrap()
    ));
    assert!(image_url(
        &Url::parse("https://[::ffff:198.51.100.42]:8443/a.jpg").unwrap()
    ));
    assert!(!image_url(
        &Url::parse("https://evil.example.com/a.jpg").unwrap()
    ));
}

#[test]
fn session_public_summary_handles_utf8_igneous_safely() {
    use crate::config::SessionData;

    let mut s = SessionData {
        ipb_member_id: "12345".into(),
        ipb_pass_hash: "abcdef".into(),
        igneous: "猫猫通行证测试值".into(),
        ..SessionData::default()
    };
    assert_eq!(s.public_summary().igneous_preview, "猫猫通行***");

    s.igneous = "🐱🔥✨🎉🚀🌈💫".into();
    assert_eq!(s.public_summary().igneous_preview, "🐱🔥✨🎉***");

    s.igneous = "测试短".into();
    assert_eq!(s.public_summary().igneous_preview, "***");

    s.igneous = "mystery".into();
    assert_eq!(s.public_summary().igneous_preview, "mystery");
}

#[test]
fn external_browser_allowlist_and_sync_origin_rules() {
    use crate::auth::{allowed_sync_origin, is_allowed_external_url};

    assert!(is_allowed_external_url(
        &Url::parse("https://e-hentai.org/uconfig.php").unwrap()
    ));
    assert!(is_allowed_external_url(
        &Url::parse("https://exhentai.org/").unwrap()
    ));
    assert!(is_allowed_external_url(
        &Url::parse("https://forums.e-hentai.org/index.php").unwrap()
    ));
    assert!(is_allowed_external_url(
        &Url::parse("https://github.com/uncat2310/CatViewer").unwrap()
    ));
    assert!(is_allowed_external_url(
        &Url::parse("https://github.com/uncat2310/CatViewer/releases/latest").unwrap()
    ));

    assert!(!is_allowed_external_url(
        &Url::parse("http://github.com/uncat2310/CatViewer/releases").unwrap()
    ));
    assert!(!is_allowed_external_url(
        &Url::parse("https://github.com/uncat2310/CatViewerEvil/releases").unwrap()
    ));
    assert!(!is_allowed_external_url(
        &Url::parse("https://github.com/other/repo").unwrap()
    ));
    assert!(!is_allowed_external_url(
        &Url::parse("https://github.com:8443/uncat2310/CatViewer").unwrap()
    ));
    assert!(!is_allowed_external_url(
        &Url::parse("https://evil.example.com/uncat2310/CatViewer").unwrap()
    ));

    assert_eq!(
        allowed_sync_origin(Some("https://e-hentai.org")),
        Some("https://e-hentai.org")
    );
    assert_eq!(
        allowed_sync_origin(Some("https://exhentai.org")),
        Some("https://exhentai.org")
    );
    assert_eq!(
        allowed_sync_origin(Some("https://forums.e-hentai.org")),
        Some("https://forums.e-hentai.org")
    );
    assert_eq!(allowed_sync_origin(Some("https://evil.example.com")), None);
    assert_eq!(allowed_sync_origin(None), None);
}

#[tokio::test]
async fn loopback_http_reader_respects_content_length_bound() {
    use crate::auth::read_full_http_request;
    use tokio::io::AsyncWriteExt;
    use tokio::net::{TcpListener, TcpStream};

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();

    let client = tokio::spawn(async move {
        let mut s = TcpStream::connect(addr).await.unwrap();
        let req = "POST /sync HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 5\r\n\r\nhelloEXTRA_TRAILING";
        s.write_all(req.as_bytes()).await.unwrap();
        s.flush().await.unwrap();
    });

    let (mut server_stream, _) = listener.accept().await.unwrap();
    let (_method, _target, _headers, body) =
        read_full_http_request(&mut server_stream).await.unwrap();
    client.await.unwrap();
    assert_eq!(body, b"hello");
}

#[test]
fn canonicalizes_gallery_url() {
    let u = Url::parse("https://e-hentai.org/g/123456/abcdef0123/?p=2#top").unwrap();
    let canon = gallery_url(u).unwrap();
    assert_eq!(canon.as_str(), "https://e-hentai.org/g/123456/abcdef0123/");
}

#[test]
fn quota_placeholders_are_not_readable_gifs() {
    use crate::gallery::is_509_image;
    assert!(is_509_image("https://ehgt.org/g/509.gif?cached=1"));
    assert!(is_509_image("/g/509S.GIF#limit"));
    assert!(!is_509_image("https://example.org/h/1509.gif"));
    assert!(!is_509_image("https://example.org/page.gif?next=/509.gif"));
}

#[test]
fn parses_showpage_api_and_image_page() {
    let base = Url::parse("https://e-hentai.org/g/123/abcdef/").unwrap();
    let html = r#"<html><body>
        <script>var showkey="abc987xyz";</script>
        <img id="img" src="https://node1.hath.network:12345/h/test.jpg" style="width:100px" />
        <a id="loadfail" onclick="return nl('54321-123456')">Click here</a>
    </body></html>"#;
    let parsed = parse_image_page(&base, html).unwrap();
    assert_eq!(parsed.showkey.as_deref(), Some("abc987xyz"));
    assert_eq!(parsed.skip_hath_key.as_deref(), Some("54321-123456"));
    assert_eq!(
        parsed.image_url.as_str(),
        "https://node1.hath.network:12345/h/test.jpg"
    );

    let json = r##"{
        "i3": "<img id=\"img\" src=\"https://203.0.113.9:40000/h/p2.webp\" style=\"height:900px\" />",
        "i6": "<a href=\"#\" onclick=\"return nl('999-888')\">reload</a>"
    }"##;
    let api = parse_showpage_api(&base, json).unwrap();
    assert_eq!(
        api.image_url.as_str(),
        "https://203.0.113.9:40000/h/p2.webp"
    );
    assert_eq!(api.skip_hath_key.as_deref(), Some("999-888"));
}

#[test]
fn parses_catalog_and_detail_with_grouped_tags() {
    let base = Url::parse("https://e-hentai.org/").unwrap();
    let html = r#"<html><body>
        <table class="itg gltc">
          <tr>
            <td class="gl1c glcat"><div class="cn">Doujinshi</div></td>
            <td class="gl2c">
              <div class="glthumb"><img data-src="https://ehgt.org/t/11/22/cover.jpg" /></div>
              <div id="posted_1001">2026-12-01 10:00</div>
              <div class="ir" style="background-position:0px -1px"></div>
            </td>
            <td class="gl3c glname">
              <a href="https://e-hentai.org/g/1001/abcdef1234/"><div class="glink">Sample Title</div></a>
              <div class="gt" title="language:japanese">japanese</div>
              <div class="gtw" title="artist:example" style="color:#f1f1f1;border-color:#5f0000;background:radial-gradient(#5f0000,#7F0000) !important"></div>
              <div class="gt" style="color:#f1f1f1;border-color:#149B79;background:radial-gradient(#149B79,#149B79) !important" title="language:chinese">chinese</div>
            </td>
            <td class="gl4c glhide"><div><a>AuthorA</a></div><div>32 pages</div></td>
          </tr>
        </table>
        <div class="searchtext"><p>Found 1,760,701 results.</p></div>
        <div class="searchnav">
          <div><a id="dfirst" href="https://e-hentai.org/">First</a></div>
          <div><a id="dprev" href="https://e-hentai.org/?prev=1002">Prev</a></div>
          <div><a id="dnext" href="https://e-hentai.org/?next=1001">Next</a></div>
          <div><a id="dlast" href="https://e-hentai.org/?prev=1">Last</a></div>
        </div>
    </body></html>"#;

    let cat = parse_catalog(&base, html).unwrap();
    assert_eq!(cat.galleries.len(), 1);
    assert_eq!(cat.galleries[0].gid, 1001);
    assert_eq!(cat.galleries[0].highlights, [0x7f0000, 0x149b79]);
    let matches = &cat.galleries[0].list_tags;
    assert_eq!(matches[0].key, "artist:example");
    assert_eq!(matches[1].key, "language:chinese");
    assert_eq!(matches[1].label, "汉语");
    assert_eq!(matches[1].color, Some(0x149b79));
    assert_eq!(cat.galleries[0].pages, 32);
    assert_eq!(matches[2].label, "日语");
    assert_eq!(matches[2].color, None);
    assert_eq!(cat.galleries[0].language, "japanese");
    assert!(cat.next.is_some());
    assert!(cat.previous.is_some());
    assert!(cat.last.as_deref() == Some("https://e-hentai.org/?prev=1"));
    assert_eq!(cat.total_results, Some(1_760_701));
    assert_eq!(cat.current_url, "https://e-hentai.org/");

    let detail_base = Url::parse("https://e-hentai.org/g/1001/abcdef1234/").unwrap();
    let detail_html = r#"<html><body>
        <div id="gd1"><div style="background:url(https://ehgt.org/t/11/22/cover.jpg)"></div></div>
        <h1 id="gn">Sample Title</h1>
        <h1 id="gj">サンプル</h1>
        <div id="gdc"><div class="cn">Doujinshi</div></div>
        <div id="gdn">AuthorA</div>
        <div id="gdd"><table><tr><td>Length:</td><td>32 pages</td></tr><tr><td>Language:</td><td>Chinese</td></tr></table></div>
        <div id="taglist"><table><tr><td class="tc">artist:</td><td><div style="color:#fff;border-color:#333;background:radial-gradient(#333, #19a)"><a>sensei</a></div></td></tr></table></div>
        <div id="gdt">
            <a href="https://e-hentai.org/s/aa11bb22/1001-1"><div style="width:100px;height:144px;background:transparent url(https://ehgt.org/m/1.jpg) 0px 0px no-repeat"></div></a>
            <a href="https://e-hentai.org/s/cc33dd44/1001-2"><div style="width:100px;height:144px;background:transparent url(https://ehgt.org/m/1.jpg) -100px 0px no-repeat"></div></a>
        </div>
    </body></html>"#;

    let detail = parse_detail(&detail_base, detail_html, 0).unwrap();
    assert_eq!(detail.total, 32);
    assert_eq!(detail.tag_groups.len(), 1);
    assert_eq!(detail.tag_groups[0].label, "作者");
    assert_eq!(detail.tag_groups[0].colors["sensei"], 0x1199aa);
    let other = parse_detail(
        &detail_base,
        &detail_html
            .replace("artist:", "language:")
            .replace("sensei", "japanese"),
        0,
    )
    .unwrap();
    assert_eq!(other.tag_groups[0].translations["japanese"], "日语");
    assert_eq!(other.tag_groups[0].tags, ["japanese"]);
    assert_eq!(detail.previews.len(), 2);
    assert_eq!(detail.previews[&2].sprite_x, Some(-100));
    assert_eq!(detect_image_mime(b"\xff\xd8\xff\xe0"), Some("image/jpeg"));
}

#[test]
fn previews_preserve_sheet_offsets_and_standalone_images() {
    let base = Url::parse("https://e-hentai.org/g/1001/abcdef1234/").unwrap();
    let doc = scraper::Html::parse_document(
        r#"<div id="gdt">
        <a href="/s/aa11bb22/1001-1" style="width:200px;height:114px;background:url(https://ehgt.org/x.jpg) -400px 0 no-repeat"></a>
        <div style="max-width:80px;width : 100px; HEIGHT:140px;background-image:url(https://ehgt.org/x.jpg);background-position: 0 -140px">
          <a href="/s/aa11bb22/1001-2"><img src="https://ehgt.org/blank.gif"></a>
        </div>
        <a href="/s/aa11bb22/1001-3"><img src="https://ehgt.org/y.jpg"></a>
    </div>"#,
    );
    let p = crate::gallery::parse_previews(doc.root_element(), &base);
    assert_eq!((p[&1].sprite_x, p[&1].sprite_y), (Some(-400), Some(0)));
    assert_eq!((p[&2].sprite_x, p[&2].sprite_y), (Some(0), Some(-140)));
    assert_eq!((p[&2].width, p[&2].height), (Some(100), Some(140)));
    assert_eq!(p[&2].thumb_url.as_deref(), Some("https://ehgt.org/x.jpg"));
    assert_eq!(p[&3].thumb_url.as_deref(), Some("https://ehgt.org/y.jpg"));
    assert_eq!(p[&3].sprite_x, None);
}

#[test]
fn parses_pages_without_concatenating_posted_time() {
    let base = Url::parse("https://exhentai.org/").unwrap();
    // Thumbnail & Extended layout where posted timestamp and page count sit in adjacent divs
    let html = r#"<html><body>
        <div class="itg gld">
          <div class="gl1t">
            <a href="https://exhentai.org/g/2001/abcdef1234/"><span class="glink">Thumbnail Gallery</span></a>
            <div class="gl3t"><img src="https://s.exhentai.org/t/1/2/cov.jpg" /></div>
            <div class="gl5t">
              <div><div class="cs">Manga</div><div id="posted_2001">2026-12-09 19:19</div><div>203 pages</div></div>
              <div><div class="ir" style="background-position:0px -1px"></div><div>203 pages</div></div>
            </div>
          </div>
          <div class="gl1t">
            <a href="https://exhentai.org/g/2002/1234abcdef/"><span class="glink">Adjacent Time Gallery</span></a>
            <div class="gl5t">
              <div><div id="posted_2002">2026-12-09 17:17</div><div>480 pages</div></div>
            </div>
          </div>
        </div>
    </body></html>"#;

    let cat = parse_catalog(&base, html).unwrap();
    assert_eq!(cat.galleries.len(), 2);
    assert_eq!(cat.galleries[0].pages, 203);
    assert_eq!(cat.galleries[1].pages, 480);
}

#[test]
fn library_history_removal_preserves_favorites() {
    use crate::gallery::Gallery;
    use crate::library::Library;

    let tmp = tempfile::tempdir().unwrap();
    let lib = Library::open(tmp.path().join("library.json")).unwrap();
    let make_gallery = |gid: u64| Gallery {
        url: format!("https://e-hentai.org/g/{gid}/abcdef1234/"),
        gid,
        token: "abcdef1234".into(),
        title: format!("Gallery {gid}"),
        cover: None,
        category: "Manga".into(),
        posted: String::new(),
        pages: 20,
        rating: 4.5,
        uploader: String::new(),
        language: String::new(),
        tags: vec![],
        highlights: vec![],
        list_tags: vec![],
    };

    let g1 = make_gallery(101);
    let g2 = make_gallery(102);
    let g3 = make_gallery(103);
    lib.update(g1.clone(), Some(true), Some(5), Some(20))
        .unwrap();
    lib.update(g2.clone(), Some(false), Some(8), Some(20))
        .unwrap();
    lib.update(g3.clone(), Some(false), Some(3), Some(20))
        .unwrap();

    // Remove single non-favorite history item -> removed completely
    assert!(lib.remove_history(&g2.url).unwrap().is_none());
    assert_eq!(lib.list().unwrap().len(), 2);

    // Clear all history -> g3 removed, g1 kept as favorite with page reset to 0
    let remaining = lib.clear_history().unwrap();
    assert_eq!(remaining.len(), 1);
    assert_eq!(remaining[0].gallery.gid, 101);
    assert!(remaining[0].favorite);
    assert_eq!(remaining[0].page, 0);
    let reopened = Library::open(tmp.path().join("library.json")).unwrap();
    assert_eq!(reopened.list().unwrap().len(), 1);
    assert_eq!(reopened.get(&g1.url).unwrap().page, 0);

    let read = reopened
        .update(g1.clone(), None, Some(1), Some(20))
        .unwrap();
    let removed = crate::history_sync::Record::deletion(g1.url.clone(), read.visited);
    let before = reopened.list().unwrap();
    assert!(
        reopened
            .apply_sync([removed].into_iter(), &before, 0)
            .unwrap()
    );
    let kept = reopened.get(&g1.url).unwrap();
    assert!(kept.favorite && kept.page == 0);
    let second = reopened
        .update(g2.clone(), None, Some(2), Some(20))
        .unwrap();
    let base = reopened.list().unwrap();
    reopened
        .update(g3.clone(), None, Some(4), Some(20))
        .unwrap();
    assert!(
        reopened
            .apply_sync(std::iter::empty(), &base, second.visited)
            .unwrap()
    );
    assert!(reopened.get(&g2.url).is_none());
    assert_eq!(reopened.get(&g3.url).unwrap().page, 4);
}

#[test]
fn writes_valid_zip_archive_with_utf8_names() {
    use crate::export::write_zip_entries;

    let mut buf = Vec::new();
    let img1 = b"\xff\xd8\xff\xe0hello_jpeg_payload";
    let info = b"Title: \xe6\xb5\x8b\xe8\xaf\x95\xe7\x94\xbb\xe5\xbb\x8a\r\n";
    let written = write_zip_entries(&mut buf, &[("001.jpg", img1), ("info.txt", info)]).unwrap();
    assert_eq!(written as usize, buf.len());
    // Local file header PK\x03\x04
    assert_eq!(&buf[0..4], b"PK\x03\x04");
    // End of central directory PK\x05\x06 at tail - 22
    let eocd = &buf[buf.len() - 22..];
    assert_eq!(&eocd[0..4], b"PK\x05\x06");
    // Entry count = 2
    assert_eq!(u16::from_le_bytes([eocd[8], eocd[9]]), 2);
}

#[tokio::test]
async fn loopback_http_reader_handles_split_packet_post_and_text_plain() {
    use crate::auth::{extract_sync_token_and_cookie, read_full_http_request};
    use tokio::io::AsyncWriteExt;
    use tokio::net::{TcpListener, TcpStream};

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();

    let client = tokio::spawn(async move {
        let mut s = TcpStream::connect(addr).await.unwrap();
        let body = "tok123456\nipb_member_id=99999; ipb_pass_hash=0123456789abcdef0123456789abcdef; sk=abc";
        let headers = format!(
            "POST /sync HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: text/plain\r\nContent-Length: {}\r\n\r\n",
            body.len()
        );
        // Simulate Chromium splitting TCP headers and body across separate packets
        s.write_all(headers.as_bytes()).await.unwrap();
        s.flush().await.unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(30)).await;
        s.write_all(body.as_bytes()).await.unwrap();
        s.flush().await.unwrap();
    });

    let (mut server_stream, _) = listener.accept().await.unwrap();
    let (method, target, headers, body) = read_full_http_request(&mut server_stream).await.unwrap();
    client.await.unwrap();

    let (token, cookie) = extract_sync_token_and_cookie(&method, &target, &headers, &body);
    assert_eq!(token, "tok123456");
    assert!(cookie.contains("ipb_member_id=99999"));
    assert!(cookie.contains("ipb_pass_hash=0123456789abcdef0123456789abcdef"));
}

#[tokio::test]
async fn loopback_http_reader_handles_get_query_sync() {
    use crate::auth::{extract_sync_token_and_cookie, read_full_http_request};
    use tokio::io::AsyncWriteExt;
    use tokio::net::{TcpListener, TcpStream};

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();

    let client = tokio::spawn(async move {
        let mut s = TcpStream::connect(addr).await.unwrap();
        let req = "GET /sync?token=abc999&c=ipb_member_id%3D77777%3B%20ipb_pass_hash%3Dfedcba9876543210fedcba9876543210 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n";
        s.write_all(req.as_bytes()).await.unwrap();
        s.flush().await.unwrap();
    });

    let (mut server_stream, _) = listener.accept().await.unwrap();
    let (method, target, headers, body) = read_full_http_request(&mut server_stream).await.unwrap();
    client.await.unwrap();

    let (token, cookie) = extract_sync_token_and_cookie(&method, &target, &headers, &body);
    assert_eq!(token, "abc999");
    assert!(cookie.contains("ipb_member_id=77777"));
    assert!(cookie.contains("ipb_pass_hash=fedcba9876543210fedcba9876543210"));
}

#[test]
fn updater_semver_comparison_works() {
    use crate::updater::{is_newer_version, parse_semver};

    assert_eq!(parse_semver("v1.7.0"), Some((1, 7, 0, false)));
    assert_eq!(parse_semver("1.6.2-beta.1"), Some((1, 6, 2, true)));
    assert_eq!(parse_semver(""), None);

    assert!(is_newer_version("1.6.0", "v1.7.0"));
    assert!(is_newer_version("1.6.0", "2.0.0"));
    assert!(is_newer_version("1.7.0-beta.1", "1.7.0"));
    assert!(!is_newer_version("1.7.0", "1.7.0"));
    assert!(!is_newer_version("1.7.0", "1.6.9"));
    assert!(!is_newer_version("1.7.0", "1.7.0-rc.1"));
}

#[test]
fn updater_url_allowlist_blocks_untrusted_hosts() {
    use crate::updater::is_allowed_update_url;

    assert!(is_allowed_update_url(
        &Url::parse("https://api.github.com/repos/uncat2310/CatViewer/releases/latest").unwrap()
    ));
    assert!(is_allowed_update_url(
        &Url::parse("https://github.com/uncat2310/CatViewer/releases/download/v2.0.0/app.exe")
            .unwrap()
    ));
    assert!(is_allowed_update_url(
        &Url::parse("https://objects.githubusercontent.com/github-production-release-asset/123")
            .unwrap()
    ));
    assert!(is_allowed_update_url(
        &Url::parse("https://release-assets.githubusercontent.com/abc.exe").unwrap()
    ));

    assert!(!is_allowed_update_url(
        &Url::parse(
            "http://github.com/uncat2310/ehviewer-desktop/releases/download/v1.7.0/app.exe"
        )
        .unwrap()
    ));
    assert!(!is_allowed_update_url(
        &Url::parse("https://evilgithub.com/app.exe").unwrap()
    ));
    assert!(!is_allowed_update_url(
        &Url::parse("https://evilgithubusercontent.com/app.exe").unwrap()
    ));
    assert!(!is_allowed_update_url(
        &Url::parse("https://github.com:8443/app.exe").unwrap()
    ));
    assert!(!is_allowed_update_url(
        &Url::parse("https://127.0.0.1/app.exe").unwrap()
    ));
}

#[test]
fn updater_selects_portable_release_asset_only() {
    use crate::updater::{GhAsset, select_release_asset};

    let assets = vec![
        GhAsset {
            name: "CatViewer-Desktop_2.0.0_x64-setup.exe".into(),
            browser_download_url: "https://github.com/uncat2310/CatViewer/releases/download/v2.0.0/CatViewer-Desktop_2.0.0_x64-setup.exe".into(),
            size: 12_000_000,
        },
        GhAsset {
            name: "CatViewer-Desktop_2.0.0_x64_portable.exe".into(),
            browser_download_url: "https://github.com/uncat2310/CatViewer/releases/download/v2.0.0/CatViewer-Desktop_2.0.0_x64_portable.exe".into(),
            size: 11_000_000,
        },
        GhAsset {
            name: "CatViewer-Android_2.0.0.apk".into(),
            browser_download_url: "https://github.com/uncat2310/CatViewer/releases/download/v2.0.0/CatViewer-Android_2.0.0.apk".into(),
            size: 2_200_000,
        },
        GhAsset {
            name: "malicious_portable.exe".into(),
            browser_download_url: "https://evil.example.com/malicious_portable.exe".into(),
            size: 5_000_000,
        },
    ];

    let picked = select_release_asset(&assets).unwrap();
    assert_eq!(picked.name, "CatViewer-Desktop_2.0.0_x64_portable.exe");
}

#[test]
fn updater_handles_android_only_draft_and_windows_releases() {
    use crate::updater::{GhAsset, GhRelease, is_newer_version, select_desktop_release};

    let android_only = GhRelease {
        tag_name: "v2.5.0".into(),
        draft: false,
        prerelease: false,
        html_url: "https://github.com/uncat2310/CatViewer/releases/tag/v2.5.0".into(),
        body: "Android release".into(),
        published_at: "2026-12-12T00:00:00Z".into(),
        assets: vec![GhAsset {
            name: "CatViewer-Android_2.5.0.apk".into(),
            browser_download_url: "https://github.com/uncat2310/CatViewer/releases/download/v2.5.0/CatViewer-Android_2.5.0.apk".into(),
            size: 5_000_000,
        }],
    };
    let prerelease_win = GhRelease {
        tag_name: "v2.6.0-beta.1".into(),
        draft: false,
        prerelease: true,
        html_url: "https://github.com/uncat2310/CatViewer/releases/tag/v2.6.0-beta.1".into(),
        body: "Beta".into(),
        published_at: "2026-12-12T01:00:00Z".into(),
        assets: vec![GhAsset {
            name: "CatViewer-Desktop_2.6.0-beta.1_portable.exe".into(),
            browser_download_url: "https://github.com/uncat2310/CatViewer/releases/download/v2.6.0-beta.1/CatViewer-Desktop_2.6.0-beta.1_portable.exe".into(),
            size: 11_000_000,
        }],
    };
    let draft_win = GhRelease {
        tag_name: "v2.7.0".into(),
        draft: true,
        prerelease: false,
        html_url: "https://github.com/uncat2310/CatViewer/releases/tag/v2.7.0".into(),
        body: "Draft".into(),
        published_at: "2026-12-12T02:00:00Z".into(),
        assets: vec![GhAsset {
            name: "CatViewer-Desktop_2.7.0_portable.exe".into(),
            browser_download_url: "https://github.com/uncat2310/CatViewer/releases/download/v2.7.0/CatViewer-Desktop_2.7.0_portable.exe".into(),
            size: 11_000_000,
        }],
    };
    let stable_win = GhRelease {
        tag_name: "v2.2.0".into(),
        draft: false,
        prerelease: false,
        html_url: "https://github.com/uncat2310/CatViewer/releases/tag/v2.2.0".into(),
        body: "Windows stable".into(),
        published_at: "2026-12-11T00:00:00Z".into(),
        assets: vec![GhAsset {
            name: "CatViewer-Desktop_2.2.0_x64_portable.exe".into(),
            browser_download_url: "https://github.com/uncat2310/CatViewer/releases/download/v2.2.0/CatViewer-Desktop_2.2.0_x64_portable.exe".into(),
            size: 11_500_000,
        }],
    };

    // Mixed list: skips draft, prerelease, and Android-only release to find Windows stable release
    let mixed = [draft_win, prerelease_win, android_only.clone(), stable_win];
    let (rel, asset) = select_desktop_release(&mixed).unwrap();
    assert_eq!(rel.tag_name, "v2.2.0");
    assert_eq!(
        asset.as_ref().unwrap().name,
        "CatViewer-Desktop_2.2.0_x64_portable.exe"
    );
    assert!(asset.is_some() && is_newer_version("2.1.3", "2.2.0"));

    // Android-only release alone: no Windows asset -> must NOT report has_update
    let only_android = [android_only];
    let (rel_only, asset_only) = select_desktop_release(&only_android).unwrap();
    assert_eq!(rel_only.tag_name, "v2.5.0");
    assert!(asset_only.is_none());
    assert!(!(asset_only.is_some() && is_newer_version("2.1.3", "2.5.0")));
}

#[test]
fn detail_comments_are_plain_text_and_support_legacy_snapshots() {
    let base = Url::parse("https://e-hentai.org/g/101/abcdef1234/").unwrap();
    let source = r#"<h1 id="gn">Sample</h1><div id="gdd"><table><tr><td>Length:</td><td>12 pages</td></tr></table></div>
        <div id="cdiv"><div class="c1"><div class="c3">Posted on 12 May by <a>Alice</a></div>
        <div class="c6">A &amp; <b>B</b></div></div><div class="c6"></div><div class="c6">Second</div></div>"#;
    let detail = parse_detail(&base, source, 0).unwrap();
    assert_eq!(detail.comments.len(), 2);
    assert_eq!(detail.comments[0].body, "A & B");
    assert_eq!(detail.comments[0].author, "Alice");
    assert_eq!(detail.comments[0].posted, "12 May");
    assert_eq!(detail.comments[1].author, "");
    let mut legacy = serde_json::to_value(detail).unwrap();
    legacy.as_object_mut().unwrap().remove("comments");
    let restored: crate::gallery::Detail = serde_json::from_value(legacy).unwrap();
    assert!(restored.comments.is_empty());
}

#[test]
fn parses_cloud_favorite_status_folders_and_popup() {
    use crate::gallery::parse_fav_popup;

    // 1. Detail page with cloud favorite in slot 2 (-40px)
    let detail_base = Url::parse("https://e-hentai.org/g/1001/abcdef1234/").unwrap();
    let detail_html = r##"<html><body>
        <h1 id="gn">Cloud Fav Test</h1>
        <div id="gdf">
          <div id="fav" class="i" style="background-position:0px -40px;margin-left:16px"></div>
          <div><a id="favoritelink" href="#">精选画师</a></div>
        </div>
        <div id="gdd"><table><tr><td>Length:</td><td>12 pages</td></tr></table></div>
    </body></html>"##;
    let detail = parse_detail(&detail_base, detail_html, 0).unwrap();
    assert_eq!(detail.cloud_fav_slot, Some(2));
    assert_eq!(detail.cloud_fav_name, "精选画师");

    // 2. Favorites catalog page with .fp folders
    let fav_base = Url::parse("https://e-hentai.org/favorites.php").unwrap();
    let fav_html = r#"<html><body>
        <div class="nosel">
          <div class="fp" onclick="document.location='https://e-hentai.org/favorites.php?favcat=0'">
            <div style="float:right">14</div>
            <div class="i" style="background-position:0px -2px"></div>
            <div>默认收藏</div>
          </div>
          <div class="fp" onclick="document.location='https://e-hentai.org/favorites.php?favcat=2'">
            <div style="float:right">5</div>
            <div class="i" style="background-position:0px -40px"></div>
            <div>精选画师</div>
          </div>
          <div class="fp fps" onclick="document.location='https://e-hentai.org/favorites.php'">
            <div>Show All Favorites</div>
          </div>
        </div>
        <div class="itg"></div>
        <div class="searchtext"><p>No unfiltered results in this page range. You do not have any favorites.</p></div>
    </body></html>"#;
    let cat = parse_catalog(&fav_base, fav_html).unwrap();
    assert_eq!(cat.fav_folders.len(), 2);
    assert_eq!(cat.fav_folders[0].slot, 0);
    assert_eq!(cat.fav_folders[0].name, "默认收藏");
    assert_eq!(cat.fav_folders[0].count, 14);
    assert_eq!(cat.fav_folders[1].slot, 2);
    assert_eq!(cat.fav_folders[1].name, "精选画师");
    assert_eq!(cat.fav_folders[1].count, 5);

    // 3. Popup HTML (favorited in slot 2 with note)
    let popup_html = r#"<html><body><form id="galpop" method="post">
        <div class="nosel">
          <div><div class="lc"><input id="fav0" type="radio" name="favcat" value="0" /></div><div class="br"><label for="fav0">默认收藏</label></div></div>
          <div><div class="lc"><input id="fav2" type="radio" name="favcat" value="2" checked="checked" /></div><div class="br"><label for="fav2">精选画师</label></div></div>
          <div><div class="lc"><input id="favdel" type="radio" name="favcat" value="favdel" /></div></div>
        </div>
        <textarea name="favnote">画风极佳</textarea>
        <input type="submit" name="apply" value="Apply Changes" />
    </form></body></html>"#;
    let opts = parse_fav_popup(popup_html).unwrap();
    assert_eq!(opts.slots.len(), 10);
    assert_eq!(opts.current_slot, Some(2));
    assert_eq!(opts.slots[0].name, "默认收藏");
    assert_eq!(opts.slots[2].name, "精选画师");
    assert_eq!(opts.note, "画风极佳");

    // 4. Popup HTML (NOT yet favorited: fav0 checked as default, no favdel)
    let popup_new = r#"<html><body><form id="galpop" method="post">
        <div class="nosel">
          <div><div class="lc"><input id="fav0" type="radio" name="favcat" value="0" checked="checked" /></div><div class="br"><label for="fav0">Favorites 0</label></div></div>
        </div>
        <textarea name="favnote"></textarea>
        <input type="submit" name="apply" value="Add to Favorites" />
    </form></body></html>"#;
    let opts_new = parse_fav_popup(popup_new).unwrap();
    assert_eq!(opts_new.current_slot, None);
    assert_eq!(opts_new.default_slot, 0);
}

#[test]
fn parses_image_limits_and_archiver_pages() {
    use crate::gallery::{
        extract_archiver_url, parse_archiver_download_url, parse_archiver_page, parse_image_limits,
    };

    let home_html = r#"<html><body>
        <div class="homebox">
            <p>You are currently at <strong>1,240</strong> towards a limit of <strong>50,000</strong>.</p>
            <p>This regenerates at a rate of <strong>3</strong> per minute.</p>
            <p>Reset Cost: <strong>1,240</strong> GP</p>
        </div>
    </body></html>"#;
    let quota = parse_image_limits(home_html).unwrap();
    assert_eq!(quota.mode, "account");
    assert_eq!(quota.current, 1240);
    assert_eq!(quota.limit, 50000);
    assert_eq!(quota.remaining, 48760);
    assert_eq!(quota.regen_per_min, 3);
    assert_eq!(quota.reset_cost_gp, 1240);
    assert_eq!(quota.percent_used, 2);

    // IP-based limits (no restrictions currently in effect)
    let ip_ok_html = r#"<html><body>
        <div class="homebox">
            <p>Due to widespread usage of bulk downloaders, high-resolution images can be limited.</p>
            <p>You are currently using IP-based limits. No restrictions are currently in effect.</p>
            <p>Alternatively, you can unlock a high-resolution quota for 24 hours by spending <strong>20,000</strong> GP.</p>
        </div>
    </body></html>"#;
    let q_ip_ok = parse_image_limits(ip_ok_html).unwrap();
    assert_eq!(q_ip_ok.mode, "ip_unrestricted");
    assert_eq!(q_ip_ok.reset_cost_gp, 20000);

    // IP-based limits (restricted)
    let ip_lim_html = r#"<html><body>
        <div class="homebox">
            <p>You are currently using IP-based limits. High-resolution images are currently limited for your IP.</p>
            <p>Alternatively, you can unlock a high-resolution quota for 24 hours by spending <strong>20,000</strong> GP.</p>
        </div>
    </body></html>"#;
    let q_ip_lim = parse_image_limits(ip_lim_html).unwrap();
    assert_eq!(q_ip_lim.mode, "ip_restricted");
    assert_eq!(q_ip_lim.reset_cost_gp, 20000);

    let detail_base = Url::parse("https://e-hentai.org/g/12345/abcdef1234/").unwrap();
    let detail_snip = r##"<a href="#" onclick="return popUp('https://e-hentai.org/archiver.php?gid=12345&amp;token=abcdef1234&amp;or=12345--deadbeef',480,320)">Archive Download</a>"##;
    let arch_url = extract_archiver_url(&detail_base, detail_snip).unwrap();
    assert_eq!(
        arch_url,
        "https://e-hentai.org/archiver.php?gid=12345&token=abcdef1234&or=12345--deadbeef"
    );

    let arch_html = r#"<html><body><div id="db">
        <p>Current Funds: <strong>42,500 GP</strong> &nbsp; <strong>8,100 Credits</strong></p>
        <div>
            <h2>Original Archive</h2>
            <p><strong>Free!</strong></p>
            <p><strong>184.2 MiB</strong></p>
            <form method="post">
                <input type="hidden" name="dltype" value="org" />
                <input type="hidden" name="dlcheck" value="Download Original Archive" />
                <input type="submit" value="Download Original Archive" />
            </form>
        </div>
        <div>
            <h2>Resample Archive</h2>
            <p><strong>450 GP</strong></p>
            <p><strong>42.6 MiB</strong></p>
            <form method="post">
                <input type="hidden" name="dltype" value="res" />
                <input type="hidden" name="dlcheck" value="Download Resample Archive" />
                <input type="submit" value="Download Resample Archive" />
            </form>
        </div>
    </div></body></html>"#;
    let info = parse_archiver_page(&arch_url, arch_html).unwrap();
    assert!(info.funds.contains("42,500 GP"));
    assert_eq!(info.options.len(), 2);
    assert_eq!(info.options[0].dltype, "org");
    assert!(info.options[0].is_free);
    assert_eq!(info.options[0].size, "184.2 MiB");
    assert_eq!(info.options[1].dltype, "res");
    assert_eq!(info.options[1].cost, "450 GP");

    let arch_base = Url::parse(&arch_url).unwrap();
    let done_html = r#"<html><body>
        <p id="continue"><a href="https://abc123.hath.network:12345/archive/12345/abcdef/test.zip">Click Here To Start Downloading</a></p>
    </body></html>"#;
    let dl_url = parse_archiver_download_url(&arch_base, done_html).unwrap();
    assert_eq!(
        dl_url.as_str(),
        "https://abc123.hath.network:12345/archive/12345/abcdef/test.zip?start=1"
    );

    // Reject untrusted external redirect target
    let evil_html = r#"<html><body><p id="continue"><a href="https://evil.example.com/archive/bad.zip">Download</a></p></body></html>"#;
    assert!(parse_archiver_download_url(&arch_base, evil_html).is_err());
}

#[test]
fn settings_continuous_scroll_defaults_true_and_persists() {
    use crate::config::{AppSettings, ConfigStore};

    // Legacy settings.json without `continuous_scroll` must smoothly upgrade to `true`
    let legacy_json = r#"{"site":"public","theme":"dark","preload_count":6}"#;
    let parsed: AppSettings = serde_json::from_str(legacy_json).unwrap();
    assert!(parsed.continuous_scroll);
    assert_eq!(parsed.theme, "dark");

    // Round-trip saving `continuous_scroll: false` via ConfigStore
    let tmp = tempfile::tempdir().unwrap();
    let store = ConfigStore::open(tmp.path()).unwrap();
    assert!(store.get_settings().continuous_scroll);

    let mut next = store.get_settings();
    next.continuous_scroll = false;
    let saved = store.save_settings(next).unwrap();
    assert!(!saved.continuous_scroll);

    let reopened = ConfigStore::open(tmp.path()).unwrap();
    assert!(!reopened.get_settings().continuous_scroll);
}

#[tokio::test]
#[ignore]
async fn live_smoke_pagination_and_detail() {
    use crate::config::ConfigStore;
    use crate::net::Network;
    use std::sync::Arc;

    let tmp = tempfile::tempdir().unwrap();
    let config = Arc::new(ConfigStore::open(tmp.path()).unwrap());
    let network = Arc::new(Network::new(config).unwrap());

    let p1_url = Url::parse("https://e-hentai.org/").unwrap();
    let p1_html = network.html(p1_url.clone()).await.expect("page 1 fetch");
    let p1 = parse_catalog(&p1_url, &p1_html).expect("parse page 1");
    assert!(!p1.galleries.is_empty(), "page 1 empty");
    let next_url_str = p1.next.clone().expect("page 1 missing next link");
    println!(
        "LIVE_PAGE1_OK count={} next={}",
        p1.galleries.len(),
        next_url_str
    );

    let p2_url = Url::parse(&next_url_str).unwrap();
    let p2_html = network.html(p2_url.clone()).await.expect("page 2 fetch");
    let p2 = parse_catalog(&p2_url, &p2_html).expect("parse page 2");
    assert!(!p2.galleries.is_empty(), "page 2 empty");
    assert_ne!(
        p1.galleries[0].gid, p2.galleries[0].gid,
        "page 2 did not advance"
    );
    println!(
        "LIVE_PAGE2_OK count={} prev_present={} first_p1={} first_p2={}",
        p2.galleries.len(),
        p2.previous.is_some(),
        p1.galleries[0].gid,
        p2.galleries[0].gid
    );
}

#[tokio::test]
#[ignore]
async fn live_benchmark_image_speed() {
    use crate::cache::ImageCacheEngine;
    use crate::config::ConfigStore;
    use crate::net::Network;
    use std::sync::Arc;
    use std::time::Instant;

    let tmp = tempfile::tempdir().unwrap();
    let config = Arc::new(ConfigStore::open(tmp.path()).unwrap());
    let network = Arc::new(Network::new(config.clone()).unwrap());
    let cache = Arc::new(ImageCacheEngine::new(tmp.path(), network.clone(), config).unwrap());

    let t0 = Instant::now();
    let p1_url = Url::parse("https://e-hentai.org/").unwrap();
    let p1_html = network.html(p1_url.clone()).await.expect("catalog");
    let cat = parse_catalog(&p1_url, &p1_html).expect("parse catalog");
    println!(
        "BENCH catalog: {:?} ({} galleries)",
        t0.elapsed(),
        cat.galleries.len()
    );

    let g = &cat.galleries[0];
    let t1 = Instant::now();
    let d_url = Url::parse(&g.url).unwrap();
    let d_html = network.html(d_url.clone()).await.expect("detail");
    let detail = parse_detail(&d_url, &d_html, 0).expect("parse detail");
    cache.seed_detail(&detail).await;
    println!(
        "BENCH detail: {:?} (total={} previews={})",
        t1.elapsed(),
        detail.total,
        detail.previews.len()
    );

    let t2 = Instant::now();
    let img1 = cache
        .get_page(&g.url, 1, false, false)
        .await
        .expect("page 1");
    println!(
        "BENCH page1 (cold HTML + H@H): {:?} ({} KB, {})",
        t2.elapsed(),
        img1.bytes.len() / 1024,
        img1.mime
    );

    let t3 = Instant::now();
    let img2 = cache
        .get_page(&g.url, 2, false, false)
        .await
        .expect("page 2");
    println!(
        "BENCH page2 (cold showpage API + H@H): {:?} ({} KB, {})",
        t3.elapsed(),
        img2.bytes.len() / 1024,
        img2.mime
    );

    let t4 = Instant::now();
    let img2_hit = cache
        .get_page(&g.url, 2, false, false)
        .await
        .expect("page 2 cached");
    println!(
        "BENCH page2 (warm cache hit): {:?} ({} KB)",
        t4.elapsed(),
        img2_hit.bytes.len() / 1024
    );
}

#[tokio::test]
#[ignore]
async fn live_benchmark_offline_download() {
    use crate::cache::ImageCacheEngine;
    use crate::config::ConfigStore;
    use crate::net::Network;
    use std::sync::Arc;
    use std::time::Instant;

    let tmp = tempfile::tempdir().unwrap();
    let config = Arc::new(ConfigStore::open(tmp.path()).unwrap());
    let network = Arc::new(Network::new(config.clone()).unwrap());
    let cache = Arc::new(ImageCacheEngine::new(tmp.path(), network.clone(), config).unwrap());

    let p1_url = Url::parse("https://e-hentai.org/").unwrap();
    let p1_html = network.html(p1_url.clone()).await.expect("catalog");
    let cat = parse_catalog(&p1_url, &p1_html).expect("parse catalog");
    let g = cat
        .galleries
        .iter()
        .find(|x| x.pages >= 10 && x.pages <= 80)
        .unwrap_or(&cat.galleries[0]);

    let d_url = Url::parse(&g.url).unwrap();
    let d_html = network.html(d_url.clone()).await.expect("detail");
    let detail = parse_detail(&d_url, &d_html, 0).expect("parse detail");
    cache.seed_detail(&detail).await;

    let sample_pages = detail.total.min(10);
    let workers = cache.download_concurrency();
    let start = Instant::now();
    let mut set = tokio::task::JoinSet::new();
    let mut queue: std::collections::VecDeque<usize> = (1..=sample_pages).collect();
    let mut total_bytes = 0usize;

    while set.len() < workers {
        if let Some(p) = queue.pop_front() {
            let c = cache.clone();
            let u = g.url.clone();
            set.spawn(async move { c.get_page(&u, p, false, true).await });
        } else {
            break;
        }
    }
    while let Some(res) = set.join_next().await {
        let img = res.expect("join").expect("page download");
        total_bytes += img.bytes.len();
        if let Some(p) = queue.pop_front() {
            let c = cache.clone();
            let u = g.url.clone();
            set.spawn(async move { c.get_page(&u, p, false, true).await });
        }
    }
    let elapsed = start.elapsed();
    let mb = total_bytes as f64 / (1024.0 * 1024.0);
    let pps = sample_pages as f64 / elapsed.as_secs_f64();
    println!(
        "BENCH_OFFLINE_DL workers={workers} pages={sample_pages} size={mb:.2}MB elapsed={elapsed:?} speed={pps:.2} pages/s ({:.2} MB/s)",
        mb / elapsed.as_secs_f64()
    );
    assert!(total_bytes > 0);
}

#[tokio::test]
#[ignore]
async fn live_test_get_sync_and_exhentai() {
    use crate::auth::{
        extract_sync_token_and_cookie, import_cookies, read_full_http_request, write_http_response,
    };
    use crate::config::ConfigStore;
    use crate::net::Network;
    use std::path::PathBuf;
    use std::sync::Arc;
    use tokio::net::TcpListener;

    let local_app_data = std::env::var("LOCALAPPDATA").expect("LOCALAPPDATA");
    let data_dir = PathBuf::from(local_app_data).join("org.ehviewer.desktop");
    let config = Arc::new(ConfigStore::open(&data_dir).unwrap());
    let network = Arc::new(Network::new(config.clone()).unwrap());

    let listener = TcpListener::bind("127.0.0.1:47892").await.unwrap();
    println!("GET_SYNC_LISTENING_47892");

    let expected_token = "live_get_tok";
    let deadline = tokio::time::Instant::now() + std::time::Duration::from_secs(45);

    let summary = loop {
        assert!(
            tokio::time::Instant::now() < deadline,
            "Timed out waiting for GET sync"
        );
        let (mut stream, _) =
            tokio::time::timeout(std::time::Duration::from_secs(30), listener.accept())
                .await
                .expect("accept timeout")
                .unwrap();

        let Ok((method, target, headers, body)) = read_full_http_request(&mut stream).await else {
            continue;
        };
        println!(
            "RECV method={method} target_prefix={}",
            target.split('?').next().unwrap_or("")
        );
        if !target.starts_with("/sync") {
            let _ = write_http_response(&mut stream, 404, "text/plain", None, "not found").await;
            continue;
        }
        let (tok, raw_cookie) = extract_sync_token_and_cookie(&method, &target, &headers, &body);
        assert_eq!(tok, expected_token, "token mismatch");
        let summary = import_cookies(&config, &network, Some(raw_cookie), None, None, None)
            .await
            .expect("import_cookies failed");
        let html = "<!doctype html><html><body><h1>SYNC_OK</h1></body></html>";
        write_http_response(&mut stream, 200, "text/html; charset=utf-8", None, html)
            .await
            .unwrap();
        break summary;
    };

    println!(
        "LIVE_SYNC_SUMMARY logged_in={} member_id={} has_igneous={} ex_status={} ex_message={}",
        summary.logged_in,
        summary.member_id,
        summary.has_igneous,
        summary.ex_status,
        summary.ex_message
    );
    assert!(summary.logged_in, "not logged in");

    // Verify E-Hentai authenticated favorites
    let fav_url = Url::parse("https://e-hentai.org/favorites.php").unwrap();
    let fav_html = network.html(fav_url).await.expect("eh favorites");
    let eh_auth_ok = !fav_html.contains("This page requires you to log on");
    println!("EH_AUTH_OK={eh_auth_ok} len={}", fav_html.len());
    assert!(eh_auth_ok);

    // Verify ExHentai if unlocked!
    if summary.has_igneous {
        let ex_url = Url::parse("https://exhentai.org/").unwrap();
        let ex_html = network.html(ex_url.clone()).await.expect("exhentai fetch");
        let ex_cat = parse_catalog(&ex_url, &ex_html).expect("parse exhentai catalog");
        println!(
            "EXHENTAI_CATALOG_OK count={} first_title={} next_present={}",
            ex_cat.galleries.len(),
            ex_cat
                .galleries
                .first()
                .map(|g| g.title.as_str())
                .unwrap_or(""),
            ex_cat.next.is_some()
        );
        assert!(!ex_cat.galleries.is_empty());
    } else {
        println!(
            "EXHENTAI_NOT_UNLOCKED_YET status={} msg={}",
            summary.ex_status, summary.ex_message
        );
    }
}

#[test]
fn cloud_favorite_confirmation_requires_matching_readback() {
    use crate::gallery::verify_favorite;
    let saved = "<input name='favcat' value='0' checked><input name='favcat' value='favdel'>\
                 <textarea name='favnote'>A  &amp; B\nlogged in</textarea>";
    let removed = "<input name='favcat' value='0' checked>";
    assert!(verify_favorite(Some(saved), Some(0), "A  & B\r\nlogged in").is_ok());
    assert!(verify_favorite(Some(saved), Some(2), "").is_err());
    assert!(verify_favorite(Some(saved), Some(0), "old").is_err());
    assert!(verify_favorite(Some(removed), None, "").is_ok());
    assert!(verify_favorite(Some(removed), Some(0), "").is_err());
    assert!(verify_favorite(Some(&saved.replace("checked", "")), None, "").is_err());
    for page in [None, Some("<form></form>")] {
        let error = verify_favorite(page, None, "").unwrap_err();
        assert!(error.contains("暂时无法确认"));
        assert!(!error.contains("登录"));
    }
}

#[test]
fn cloud_sort_survives_folder_search_and_pagination() {
    for (feed, order) in [("favorites", "fs_f"), ("favorites:posted", "fs_p")] {
        let base = crate::build_feed_base_url(crate::PRIVATE, Some(feed), "art", None, Some(2));
        assert_eq!(
            base.as_str(),
            format!("https://exhentai.org/favorites.php?favcat=2&inline_set={order}&f_search=art")
        );
        let html = r#"<div class="itg"></div><p>You do not have any favorites.</p>
            <a id="dnext" href="/favorites.php?next=20&amp;inline_set=fs_f">Next</a>"#;
        let catalog = parse_catalog(&base, html).unwrap();
        assert_eq!(
            catalog.next.unwrap(),
            format!("https://exhentai.org/favorites.php?next=20&inline_set={order}")
        );
    }
}

#[test]
fn zip_crc_matches_standard_test_vector_in_both_headers() {
    let mut zip = Vec::new();
    crate::export::write_zip_entries(&mut zip, &[("test", b"123456789")]).unwrap();
    let checksum = 0xcbf43926u32.to_le_bytes();
    assert_eq!(&zip[14..18], checksum);
    let central = 30 + "test".len() + 9;
    assert_eq!(&zip[central + 16..central + 20], checksum);
}

#[test]
fn sync_form_fields_override_only_matching_query_fields() {
    let (token, cookie) = crate::auth::extract_sync_token_and_cookie(
        "POST",
        "/sync?token=abc&cookie=old",
        &Default::default(),
        b"c=new%3Dvalue",
    );
    assert_eq!(token, "abc");
    assert_eq!(cookie, "new=value");
}

#[test]
fn history_palette_uses_configured_color_and_disabled_sets_stay_empty() {
    let html = r##"<input id="tagset_enable" checked><div id="usertag_7">
    <div id="tagpreview_7" title="language:japanese" style="background:radial-gradient(#A58BE6,#856BC6)"></div>
    <input id="tagcolor_7" value="#A58BE6"></div>"##;
    assert_eq!(
        crate::gallery::account_palette(html).unwrap()["language:japanese"],
        0xa58be6
    );
    assert!(
        crate::gallery::account_palette(&html.replace("checked", ""))
            .unwrap()
            .is_empty()
    );
    assert!(crate::gallery::account_palette("logged out").is_err());
}

#[tokio::test]
async fn profile_lookup_preserves_imported_keys_and_skips_guests() {
    let root = tempfile::tempdir().unwrap();
    let store = crate::ConfigStore::open(root.path()).unwrap();
    let network = crate::Network::new(std::sync::Arc::new(store)).unwrap();
    let mut session = crate::config::SessionData::default();
    network.with_profile(&mut session).await.unwrap();
    assert!(session.sk.is_empty());
    session.ipb_member_id = "7".into();
    session.ipb_pass_hash = "fixtureOnly".into();
    session.sk = "imported".into();
    network.with_profile(&mut session).await.unwrap();
    assert_eq!(session.sk, "imported");
}

#[tokio::test]
async fn cookie_paste_accepts_multiline_and_rejects_bad_fields_without_overwriting() {
    use crate::{auth::import_cookies, config::ConfigStore, net::Network};
    use std::sync::Arc;
    let temp = tempfile::tempdir().unwrap();
    let config = Arc::new(ConfigStore::open(temp.path()).unwrap());
    let network = Arc::new(Network::new(config.clone()).unwrap());
    let paste =
        |raw: &str| import_cookies(&config, &network, Some(raw.to_owned()), None, None, None);
    paste(
        "Cookie: ipb_member_id=123;\nCookie: ipb_pass_hash=\"abcde123\"; igneous=fixture; sk=key12",
    )
    .await
    .unwrap();
    assert_eq!(config.get_session().sk, "key12");
    for raw in [
        "中文内容",
        "ipb_member_id=0; ipb_pass_hash=abcde123; igneous=fixture",
        "ipb_member_id=123; ipb_pass_hash=abcde123; igneous=fixture; sk=bad value",
    ] {
        assert!(paste(raw).await.is_err());
        assert_eq!(config.get_session().ipb_member_id, "123");
    }
}

#[test]
fn paste_preview_ignores_noise_and_does_not_echo_credentials() {
    let junk = "event=123; other=foo; ".repeat(250);
    let raw = format!(
        "\u{feff}Cookie：IPB_MEMBER_ID=42； ipb_pass_hash=fixtureOnly; {junk}sk=test_key; sk=test_key"
    );
    assert_eq!(
        crate::preview_cookie_input(raw.clone()).unwrap(),
        "已识别账号和登录密钥 · 站点设置"
    );
    let input = crate::auth::parse_cookie_input(&raw).unwrap();
    assert_eq!(
        input.cookie_header_for(false, false),
        "ipb_member_id=42; ipb_pass_hash=fixtureOnly; sk=test_key; nw=1"
    );
    assert!(crate::preview_cookie_input(raw + "; ipb_member_id=43").is_err());
    assert!(
        crate::preview_cookie_input("ipb_member_id=42; other=ipb_pass_hash=fixtureOnly".into())
            .is_err()
    );
}

#[test]
fn cloud_rename_preserves_other_preferences() {
    use crate::gallery::{folder_fields, folder_saved};
    let names: String = (0..10)
        .map(|slot| format!("<input name='favorite_{slot}' value='A &amp; B'>"))
        .collect();
    let html = format!(
        "<form method='post'>{names}
         <input name='enabled' type='checkbox' checked><input name='off' type='checkbox'>
         <input name='disabled' disabled><input name='token' type='hidden' value='kept'>
         <select name='co'><option>one</option><option selected value='2'>two</option></select>
         <textarea name='xu'>line &amp; next</textarea><input name='apply' type='submit' value='Apply'></form>"
    );
    let values: std::collections::HashMap<_, _> = folder_fields(&html, 9, "新名称")
        .unwrap()
        .into_iter()
        .collect();
    assert_eq!(values["favorite_9"], "新名称");
    assert_eq!(values["favorite_0"], "A & B");
    assert_eq!(values["enabled"], "on");
    assert_eq!(values["co"], "2");
    assert_eq!(values["xu"], "line & next");
    assert_eq!(values["token"], "kept");
    assert!(!values.contains_key("off"));
    assert!(!values.contains_key("disabled"));
    assert!(folder_saved(&html, 9, "A & B"));
    assert!(!folder_saved(&html, 9, "新名称"));
    assert!(folder_fields(&html.replace("favorite_5", "other"), 9, "新名称").is_err());
    assert!(folder_fields(&html, 9, &"x".repeat(21)).is_err());
}

#[test]
fn gallery_comment_requires_editor_and_reads_only_bodies() {
    let html = "<div class='c6'>first &amp; last</div><p>unrelated</p>";
    let (allowed, old) = crate::gallery::comment_bodies(html);
    assert!(!allowed);
    assert_eq!(old, ["first & last"]);
    let page =
        format!("{html}<textarea name='commenttext_new'></textarea><div class='c6'>new</div>");
    let (allowed, new) = crate::gallery::comment_bodies(&page);
    assert!(allowed);
    assert_eq!(new, ["first & last", "new"]);
}
