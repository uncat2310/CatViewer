use regex::Regex;
use scraper::{ElementRef, Html, Selector};
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, HashSet},
    sync::OnceLock,
};
use url::Url;

pub const PUBLIC: &str = "e-hentai.org";
pub const PRIVATE: &str = "exhentai.org";

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Gallery {
    pub url: String,
    pub gid: u64,
    pub token: String,
    pub title: String,
    pub cover: Option<String>,
    pub category: String,
    pub posted: String,
    pub pages: usize,
    pub rating: f32,
    pub uploader: String,
    pub language: String,
    pub tags: Vec<String>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct CloudFavFolder {
    pub slot: u8,
    pub name: String,
    pub count: usize,
    pub color: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct CloudFavSlot {
    pub slot: u8,
    pub name: String,
    pub color: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct CloudFavOptions {
    pub slots: Vec<CloudFavSlot>,
    pub current_slot: Option<u8>,
    pub default_slot: u8,
    pub note: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct CloudFavUpdateResult {
    pub cloud_fav_slot: Option<u8>,
    pub cloud_fav_name: String,
}

pub fn fav_slot_color(slot: u8) -> &'static str {
    match slot {
        0 => "#8c8c94",
        1 => "#e05252",
        2 => "#e68a35",
        3 => "#d4b42a",
        4 => "#45a858",
        5 => "#78b83a",
        6 => "#399ed9",
        7 => "#4a7be0",
        8 => "#8f5ce6",
        9 => "#c45cc4",
        _ => "#8c8c94",
    }
}

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
#[serde(default)]
pub struct Catalog {
    pub galleries: Vec<Gallery>,
    pub first: Option<String>,
    pub previous: Option<String>,
    pub next: Option<String>,
    pub last: Option<String>,
    pub total_hint: String,
    pub total_results: Option<u64>,
    pub current_url: String,
    pub fav_folders: Vec<CloudFavFolder>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct TagGroup {
    pub namespace: String,
    pub label: String,
    pub tags: Vec<String>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct PreviewItem {
    pub page: usize,
    pub page_url: String,
    pub ptoken: String,
    pub thumb_url: Option<String>,
    pub sprite_x: Option<i32>,
    pub sprite_y: Option<i32>,
    pub width: Option<u32>,
    pub height: Option<u32>,
}

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
pub struct ImageQuotaInfo {
    /// "account" | "ip_unrestricted" | "ip_restricted"
    pub mode: String,
    pub current: u64,
    pub limit: u64,
    pub regen_per_min: u64,
    pub reset_cost_gp: u64,
    pub remaining: u64,
    pub percent_used: u8,
    pub summary: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct ArchiveOption {
    pub dltype: String,  // "org" | "res"
    pub label: String,   // "原图归档 (Original)" | "重采样归档 (Resample)"
    pub cost: String,    // e.g. "Free!", "1,250 GP", "125 Credits"
    pub size: String,    // e.g. "184.2 MiB"
    pub dlcheck: String, // exact POST submit field value
    pub is_free: bool,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct ArchiveInfo {
    pub archiver_url: String,
    pub funds: String,
    pub options: Vec<ArchiveOption>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Detail {
    pub gallery: Gallery,
    pub original_title: String,
    pub file_size: String,
    pub rating_count: String,
    pub favorited_count: String,
    pub total: usize,
    pub page_size: usize,
    pub tag_groups: Vec<TagGroup>,
    pub previews: BTreeMap<usize, PreviewItem>,
    pub current_overview_page: usize,
    pub total_overview_pages: usize,
    #[serde(default)]
    pub cloud_fav_slot: Option<u8>,
    #[serde(default)]
    pub cloud_fav_name: String,
    #[serde(default)]
    pub archiver_url: Option<String>,
}

#[derive(Clone, Debug)]
pub struct ImagePageInfo {
    pub image_url: Url,
    pub showkey: Option<String>,
    pub skip_hath_key: Option<String>,
    pub origin_image_url: Option<Url>,
}

fn web_url(url: &Url) -> bool {
    matches!(url.scheme(), "https" | "http")
        && url.username().is_empty()
        && url.password().is_none()
}

pub fn site_url(url: &Url) -> bool {
    url.scheme() == "https"
        && url.username().is_empty()
        && url.password().is_none()
        && url.port().is_none()
        && matches!(url.host_str(), Some(PUBLIC | PRIVATE))
}

pub fn api_url(is_private: bool) -> Url {
    let raw = if is_private {
        "https://exhentai.org/api.php"
    } else {
        "https://api.e-hentai.org/api.php"
    };
    Url::parse(raw).expect("static api url")
}

fn is_public_ipv4(v4: std::net::Ipv4Addr) -> bool {
    let o = v4.octets();
    let is_this_network = o[0] == 0;
    let is_cgnat = o[0] == 100 && (o[1] & 0xC0) == 64;
    !is_this_network
        && !is_cgnat
        && !v4.is_loopback()
        && !v4.is_private()
        && !v4.is_link_local()
        && !v4.is_broadcast()
        && !v4.is_unspecified()
        && !v4.is_multicast()
}

/// Allows known E-Hentai/ExHentai CDNs, H@H hosts, and raw IPv4/IPv6 H@H nodes.
pub fn image_url(url: &Url) -> bool {
    if !web_url(url) {
        return false;
    }
    let Some(host) = url.host_str() else {
        return false;
    };
    let lower = host.to_ascii_lowercase();
    // Allow direct public IPv4 or IPv6 H@H nodes (reject loopback/private/link-local/CGNAT/mapped to prevent SSRF)
    if let Ok(ip) = lower.trim_matches(['[', ']']).parse::<std::net::IpAddr>() {
        return match ip {
            std::net::IpAddr::V4(v4) => is_public_ipv4(v4),
            std::net::IpAddr::V6(v6) => {
                if let Some(mapped_v4) = v6.to_ipv4_mapped() {
                    return is_public_ipv4(mapped_v4);
                }
                let seg0 = v6.segments()[0];
                let is_ula = (seg0 & 0xfe00) == 0xfc00;
                let is_link_local = (seg0 & 0xffc0) == 0xfe80;
                !v6.is_loopback()
                    && !v6.is_unspecified()
                    && !v6.is_multicast()
                    && !is_ula
                    && !is_link_local
            }
        };
    }
    let matches_suffix = |suffix: &str| {
        lower == suffix
            || lower
                .strip_suffix(suffix)
                .is_some_and(|prefix| prefix.ends_with('.'))
    };
    if matches_suffix("hath.network") {
        return true;
    }
    [PUBLIC, PRIVATE, "ehgt.org"]
        .into_iter()
        .any(matches_suffix)
}

fn parts(url: &Url) -> Vec<&str> {
    url.path().trim_matches('/').split('/').collect()
}

fn is_hex_token(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= 32
        && value.bytes().all(|b| b.is_ascii_hexdigit())
}

pub fn parse_gallery_id_token(url: &Url) -> Option<(u64, String)> {
    let path = parts(url);
    match path.as_slice() {
        ["g", id, key] if is_hex_token(key) => {
            let gid = id.parse::<u64>().ok().filter(|&n| n > 0)?;
            Some((gid, (*key).to_string()))
        }
        _ => None,
    }
}

pub fn gallery_url(mut url: Url) -> Option<Url> {
    if !site_url(&url) {
        return None;
    }
    let (gid, key) = parse_gallery_id_token(&url)?;
    url.set_path(&format!("/g/{gid}/{key}/"));
    url.set_query(None);
    url.set_fragment(None);
    Some(url)
}

pub fn parse_page_url(url: &Url, base: &Url) -> Option<(usize, String)> {
    if !site_url(url) || url.host_str() != base.host_str() {
        return None;
    }
    let (base_gid, _) = parse_gallery_id_token(base)?;
    let path = parts(url);
    let ["s", ptoken, id_page] = path.as_slice() else {
        return None;
    };
    if !is_hex_token(ptoken) {
        return None;
    }
    let (id, index) = id_page.split_once('-')?;
    if id.parse::<u64>().ok() != Some(base_gid) {
        return None;
    }
    let page = index.parse::<usize>().ok().filter(|&n| n > 0)?;
    Some((page, (*ptoken).to_string()))
}

pub fn make_page_url(base: &Url, gid: u64, page: usize, ptoken: &str) -> Url {
    let host = base.host_str().unwrap_or(PUBLIC);
    Url::parse(&format!("https://{host}/s/{ptoken}/{gid}-{page}")).expect("valid page url")
}

fn select(css: &str) -> Selector {
    Selector::parse(css).expect("static selector")
}

fn clean_text(element: ElementRef) -> String {
    element
        .text()
        .flat_map(str::split_whitespace)
        .collect::<Vec<_>>()
        .join(" ")
}

fn text(root: ElementRef, css: &str) -> String {
    root.select(&select(css))
        .next()
        .map(clean_text)
        .unwrap_or_default()
}

fn image_link(base: &Url, value: &str) -> Option<String> {
    let trimmed = value.trim().trim_matches(['"', '\'']);
    if trimmed.is_empty() || trimmed.starts_with("data:") {
        return None;
    }
    base.join(trimmed).ok().filter(image_url).map(Into::into)
}

fn image_element(base: &Url, element: ElementRef) -> Option<String> {
    ["data-src", "src"].iter().find_map(|attr| {
        element
            .attr(attr)
            .filter(|value| !value.is_empty())
            .and_then(|value| image_link(base, value))
    })
}

fn style_image(base: &Url, style: &str) -> Option<String> {
    let (_, tail) = style.split_once("url(")?;
    let (value, _) = tail.split_once(')')?;
    image_link(base, value)
}

fn parse_rating_from_style(style: &str) -> f32 {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| {
        Regex::new(r"background-position\s*:\s*(-?\d+)px\s+(-?\d+)px").expect("regex")
    });
    let Some(caps) = re.captures(style) else {
        return 0.0;
    };
    let x: i32 = caps.get(1).and_then(|m| m.as_str().parse().ok()).unwrap_or(0);
    let y: i32 = caps.get(2).and_then(|m| m.as_str().parse().ok()).unwrap_or(0);
    let mut stars = 5.0 + (x as f32) / 16.0;
    if y <= -20 {
        stars -= 0.5;
    }
    stars.clamp(0.0, 5.0)
}

fn parse_exact_pages_text(s: &str) -> usize {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| Regex::new(r"^\s*(\d+)\s*pages?\s*$").expect("regex"));
    re.captures(s)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().parse().ok())
        .unwrap_or(0)
}

fn parse_pages_text(s: &str) -> usize {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| Regex::new(r"\b(\d+)\s*pages?\b").expect("regex"));
    re.captures(s)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().parse().ok())
        .unwrap_or(0)
}

pub fn namespace_label(ns: &str) -> &'static str {
    match ns.to_ascii_lowercase().as_str() {
        "language" => "语言",
        "parody" => "原作",
        "character" => "角色",
        "group" => "社团",
        "artist" => "作者",
        "cosplayer" => "Coser",
        "male" => "男性",
        "female" => "女性",
        "mixed" => "混合",
        "other" => "其他",
        "reclass" => "重新分类",
        "temp" => "临时",
        _ => "标签",
    }
}

pub fn parse_catalog(base: &Url, source: &str) -> Result<Catalog, String> {
    if source.trim().is_empty() {
        if base.host_str() == Some(PRIVATE) {
            return Err(
                "里站返回了空页面（白屏），通常是 igneous 失效/为 mystery，或当前代理 IP/账号无里站权限。请在「账号与设置」中点击刷新里站通行证。"
                    .into(),
            );
        }
        return Err("站点返回了空页面，请检查网络连接或代理设置。".into());
    }

    let document = Html::parse_document(source);
    let root = document.root_element();
    let mut seen = HashSet::new();
    let mut galleries = Vec::new();

    for card in root.select(&select(".itg tr, .itg .gl1t, .itg .gl1e, .itg .gl1m")) {
        let Some((anchor, url)) = card
            .select(&select("a[href]"))
            .filter_map(|a| Some((a, gallery_url(base.join(a.attr("href")?).ok()?)?)))
            .next()
        else {
            continue;
        };
        let Some((gid, token)) = parse_gallery_id_token(&url) else {
            continue;
        };
        let mut title = text(card, ".glink");
        if title.is_empty() {
            title = clean_text(anchor);
        }
        if title.is_empty() || !seen.insert(gid) {
            continue;
        }
        let cover = card
            .select(&select(".glthumb img, .gl3t img, .gl1e img, img"))
            .find_map(|el| image_element(base, el));

        let category = text(card, ".cn, .cs");
        let posted = card
            .select(&select("[id^='posted_']"))
            .next()
            .map(clean_text)
            .unwrap_or_default();

        let rating = card
            .select(&select(".ir[style]"))
            .next()
            .and_then(|el| el.attr("style"))
            .map(parse_rating_from_style)
            .unwrap_or(0.0);

        let pages = card
            .select(&select(".gl4c div, .gl5t div, .gl3e div, td div, td"))
            .find_map(|el| {
                if el.children().any(|n| n.value().is_element()) {
                    return None;
                }
                let t = clean_text(el);
                let n = parse_exact_pages_text(&t);
                (n > 0).then_some(n)
            })
            .or_else(|| {
                card.select(&select(".gl4c div, .gl5t div, .gl3e div, td"))
                    .find_map(|el| {
                        let t = clean_text(el);
                        let n = parse_pages_text(&t);
                        (n > 0).then_some(n)
                    })
            })
            .unwrap_or(0);

        let uploader = card
            .select(&select(".gl4c a, .gl3e a[href*='uploader']"))
            .next()
            .map(clean_text)
            .unwrap_or_default();

        let mut tags = Vec::new();
        let mut language = String::new();
        for tag_el in card.select(&select(".gt, .gtl")) {
            let full = tag_el
                .attr("title")
                .map(|s| s.trim().to_string())
                .unwrap_or_else(|| clean_text(tag_el));
            if full.is_empty() {
                continue;
            }
            if let Some(lang) = full.strip_prefix("language:")
                && lang != "translated" && lang != "rewrite" && language.is_empty() {
                    language = lang.to_string();
                }
            if tags.len() < 12 {
                tags.push(full);
            }
        }

        galleries.push(Gallery {
            url: url.into(),
            gid,
            token,
            title,
            cover,
            category,
            posted,
            pages,
            rating,
            uploader,
            language,
            tags,
        });
    }

    let full_text_lower = clean_text(root).to_ascii_lowercase();
    let empty_ok = root.select(&select(".itg, .ido, .dms, .searchtext")).next().is_some()
        && (full_text_lower.contains("no hits found")
            || full_text_lower.contains("no unfiltered results")
            || full_text_lower.contains("you do not have any favorites"));

    if galleries.is_empty() && !empty_ok {
        return Err(page_error(
            root,
            "找不到画廊列表。站点可能要求登录、IP 受限或页面结构已变化。",
        ));
    }

    let cursor = |css: &str| {
        root.select(&select(css))
            .filter_map(|a| base.join(a.attr("href")?).ok())
            .find(|u| site_url(u) && u.host_str() == base.host_str() && u != base)
            .map(Into::into)
    };

    let first = cursor("#dfirst[href], #ufirst[href]").or_else(|| {
        root.select(&select(".ptt td a[href]"))
            .find(|a| clean_text(*a) == "1")
            .and_then(|a| base.join(a.attr("href")?).ok())
            .filter(|u| site_url(u) && u.host_str() == base.host_str() && u != base)
            .map(Into::into)
    });
    let next = cursor("#dnext[href], #unext[href]").or_else(|| {
        root.select(&select(".ptt td a[href]"))
            .find(|a| clean_text(*a) == ">")
            .and_then(|a| base.join(a.attr("href")?).ok())
            .filter(|u| site_url(u) && u.host_str() == base.host_str() && u != base)
            .map(Into::into)
    });
    let previous = cursor("#dprev[href], #uprev[href]").or_else(|| {
        root.select(&select(".ptt td a[href]"))
            .find(|a| clean_text(*a) == "<")
            .and_then(|a| base.join(a.attr("href")?).ok())
            .filter(|u| site_url(u) && u.host_str() == base.host_str() && u != base)
            .map(Into::into)
    });
    let last = cursor("#dlast[href], #ulast[href]");

    let total_hint = text(root, ".searchtext");
    let total_results = parse_total_results(&total_hint);
    let fav_folders = if base.path().contains("favorites.php") {
        parse_fav_folders(root)
    } else {
        Vec::new()
    };

    Ok(Catalog {
        galleries,
        first,
        previous,
        next,
        last,
        total_hint,
        total_results,
        current_url: base.as_str().to_string(),
        fav_folders,
    })
}

fn parse_fav_folders(root: ElementRef) -> Vec<CloudFavFolder> {
    static RE_CAT: OnceLock<Regex> = OnceLock::new();
    let re = RE_CAT.get_or_init(|| Regex::new(r"favcat=(\d+)").expect("regex"));
    let mut folders = BTreeMap::new();

    for fp in root.select(&select(".fp")) {
        let Some(onclick) = fp.attr("onclick") else {
            continue;
        };
        let Some(slot) = re
            .captures(onclick)
            .and_then(|c| c.get(1))
            .and_then(|m| m.as_str().parse::<u8>().ok())
            .filter(|&s| s <= 9)
        else {
            continue;
        };

        let mut count = 0usize;
        let mut name = String::new();
        for div in fp.select(&select("div")) {
            if div.children().any(|n| n.value().is_element()) {
                continue;
            }
            let t = clean_text(div);
            if t.is_empty() {
                continue;
            }
            if count == 0 && t.chars().all(|c| c.is_ascii_digit() || c == ',')
                && let Ok(n) = t.replace(',', "").parse::<usize>() {
                    count = n;
                    continue;
                }
            name = t;
        }
        if name.is_empty() {
            name = format!("Favorites {slot}");
        }
        folders.insert(
            slot,
            CloudFavFolder {
                slot,
                name,
                count,
                color: fav_slot_color(slot).to_string(),
            },
        );
    }

    folders.into_values().collect()
}

fn parse_fav_slot_from_style(style: &str) -> Option<u8> {
    static RE_POS: OnceLock<Regex> = OnceLock::new();
    let re = RE_POS.get_or_init(|| {
        Regex::new(r"background-position\s*:\s*(-?\d+)(?:px)?\s+(-?\d+)(?:px)?").expect("regex")
    });
    let y: i32 = re
        .captures(style)?
        .get(2)?
        .as_str()
        .parse()
        .ok()?;
    if y > 0 {
        return None;
    }
    let idx = ((-y).saturating_sub(2)) / 19;
    (0..=9).contains(&idx).then_some(idx as u8)
}

pub fn parse_fav_popup(source: &str) -> Result<CloudFavOptions, String> {
    if source.trim().is_empty() {
        return Err("站点返回了空页面，请检查登录状态或代理。".into());
    }
    let document = Html::parse_document(source);
    let root = document.root_element();
    let lower = clean_text(root).to_ascii_lowercase();
    if lower.contains("requires you to log on") || lower.contains("must be logged in") {
        return Err("云端收藏需要先登录 E-Hentai 账号。".into());
    }

    let mut label_by_id: BTreeMap<String, String> = BTreeMap::new();
    for lbl in root.select(&select("label[for]")) {
        if let Some(for_id) = lbl.attr("for") {
            let txt = clean_text(lbl);
            if !txt.is_empty() {
                label_by_id.insert(for_id.to_string(), txt);
            }
        }
    }

    let mut slots_map: BTreeMap<u8, CloudFavSlot> = BTreeMap::new();
    let mut checked_slot: Option<u8> = None;
    let mut has_favdel = false;

    for input in root.select(&select("input[name='favcat']")) {
        let Some(val) = input.attr("value") else {
            continue;
        };
        if val.eq_ignore_ascii_case("favdel") {
            has_favdel = true;
            continue;
        }
        let Ok(slot) = val.parse::<u8>() else {
            continue;
        };
        if slot > 9 {
            continue;
        }
        if input.attr("checked").is_some() {
            checked_slot = Some(slot);
        }

        let mut name = input
            .attr("id")
            .and_then(|id| label_by_id.get(id))
            .cloned()
            .unwrap_or_default();

        if name.is_empty() {
            // Fallback: inspect enclosing row div (two levels up from <div class="lc"><input/></div>)
            if let Some(row) = input
                .parent()
                .and_then(ElementRef::wrap)
                .and_then(|p| p.parent())
                .and_then(ElementRef::wrap)
            {
                let row_txt = clean_text(row);
                if !row_txt.is_empty() {
                    name = row_txt;
                }
            }
        }
        if name.is_empty() {
            name = format!("Favorites {slot}");
        }

        slots_map.insert(
            slot,
            CloudFavSlot {
                slot,
                name,
                color: fav_slot_color(slot).to_string(),
            },
        );
    }

    if slots_map.is_empty() {
        return Err(page_error(
            root,
            "无法读取云端收藏夹列表，请确认已登录 E-Hentai 账号。",
        ));
    }

    // Ensure all 10 slots exist in order 0..=9
    let slots: Vec<CloudFavSlot> = (0u8..=9)
        .map(|s| {
            slots_map.remove(&s).unwrap_or_else(|| CloudFavSlot {
                slot: s,
                name: format!("Favorites {s}"),
                color: fav_slot_color(s).to_string(),
            })
        })
        .collect();

    let apply_val = root
        .select(&select("input[name='apply']"))
        .next()
        .and_then(|el| el.attr("value"))
        .unwrap_or_default();
    let is_favorited = has_favdel || apply_val.eq_ignore_ascii_case("apply changes");

    let note = root
        .select(&select("textarea[name='favnote']"))
        .next()
        .map(|el| el.text().collect::<String>())
        .unwrap_or_default();

    Ok(CloudFavOptions {
        slots,
        current_slot: if is_favorited { checked_slot } else { None },
        default_slot: checked_slot.unwrap_or(0),
        note,
    })
}

fn parse_total_results(hint: &str) -> Option<u64> {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| {
        Regex::new(r"(?i)found\s+(?:about\s+)?([\d,]+)\s+results?").expect("regex")
    });
    re.captures(hint)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().replace(',', "").parse::<u64>().ok())
}

type SpriteStyle = (Option<String>, Option<i32>, Option<i32>, Option<u32>, Option<u32>);

fn parse_sprite_style(base: &Url, style: &str) -> SpriteStyle {
    static RE_POS: OnceLock<Regex> = OnceLock::new();
    static RE_W: OnceLock<Regex> = OnceLock::new();
    static RE_H: OnceLock<Regex> = OnceLock::new();

    let url = style_image(base, style);
    let pos_re = RE_POS.get_or_init(|| {
        Regex::new(r"url\([^)]+\)\s+(-?\d+)(?:px)?\s+(-?\d+)(?:px)?").expect("regex")
    });
    let w_re = RE_W.get_or_init(|| Regex::new(r"width\s*:\s*(\d+)px").expect("regex"));
    let h_re = RE_H.get_or_init(|| Regex::new(r"height\s*:\s*(\d+)px").expect("regex"));

    let (sx, sy) = pos_re
        .captures(style)
        .map(|c| {
            (
                c.get(1).and_then(|m| m.as_str().parse::<i32>().ok()),
                c.get(2).and_then(|m| m.as_str().parse::<i32>().ok()),
            )
        })
        .unwrap_or((None, None));
    let w = w_re
        .captures(style)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().parse::<u32>().ok());
    let h = h_re
        .captures(style)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().parse::<u32>().ok());

    (url, sx, sy, w, h)
}

pub fn parse_previews(root: ElementRef, base: &Url) -> BTreeMap<usize, PreviewItem> {
    let mut map = BTreeMap::new();
    for a in root.select(&select("#gdt a[href]")) {
        let Some(href) = a.attr("href") else { continue };
        let Ok(url) = base.join(href) else { continue };
        let Some((page, ptoken)) = parse_page_url(&url, base) else {
            continue;
        };

        // Case 1: New 2024+ / normal sprite preview: <a><div style="width:...;height:...;background:transparent url(...) -Xpx -Ypx no-repeat"></div></a>
        let mut thumb_url = None;
        let mut sprite_x = None;
        let mut sprite_y = None;
        let mut width = None;
        let mut height = None;

        if let Some(div) = a.select(&select("div[style*='url(']")).next() {
            if let Some(style) = div.attr("style") {
                let (u, x, y, w, h) = parse_sprite_style(base, style);
                thumb_url = u;
                sprite_x = x;
                sprite_y = y;
                width = w;
                height = h;
            }
        } else if let Some(img) = a.select(&select("img")).next() {
            thumb_url = image_element(base, img);
        } else if let Some(parent) = a.parent().and_then(ElementRef::wrap)
            && let Some(style) = parent.attr("style")
                && style.contains("url(") {
                    let (u, x, y, w, h) = parse_sprite_style(base, style);
                    thumb_url = u;
                    sprite_x = x;
                    sprite_y = y;
                    width = w;
                    height = h;
                }

        map.insert(
            page,
            PreviewItem {
                page,
                page_url: url.into(),
                ptoken,
                thumb_url,
                sprite_x,
                sprite_y,
                width,
                height,
            },
        );
    }
    map
}

pub fn parse_detail(base: &Url, source: &str, overview_page: usize) -> Result<Detail, String> {
    if source.trim().is_empty() {
        return Err("站点返回了空页面。若在里站，请检查 igneous 是否有效。".into());
    }
    let document = Html::parse_document(source);
    let root = document.root_element();
    let title = text(root, "#gn");
    let previews = parse_previews(root, base);
    if title.is_empty() {
        return Err(page_error(
            root,
            "找不到画廊详情。画廊可能已删除、仅限里站访问或需要重新登录。",
        ));
    }
    let (gid, token) = parse_gallery_id_token(base).ok_or("无效的画廊地址")?;

    let mut posted = String::new();
    let mut language = String::new();
    let mut file_size = String::new();
    let mut total = 0usize;
    let mut favorited_count = String::new();

    for row in root.select(&select("#gdd tr")) {
        let cells: Vec<_> = row.select(&select("td")).map(clean_text).collect();
        let [label, value] = cells.as_slice() else {
            continue;
        };
        match label.trim_end_matches(':') {
            "Posted" => posted = value.clone(),
            "Language" => language = value.clone(),
            "File Size" => file_size = value.clone(),
            "Length" => {
                total = value
                    .split_whitespace()
                    .next()
                    .unwrap_or("0")
                    .replace(',', "")
                    .parse()
                    .unwrap_or(0);
            }
            "Favorited" => favorited_count = value.clone(),
            _ => {}
        }
    }
    if total == 0 {
        total = previews.last_key_value().map_or(0, |(&n, _)| n);
    }

    let rating_label = text(root, "#rating_label");
    let rating = rating_label
        .split_whitespace()
        .last()
        .and_then(|s| s.parse::<f32>().ok())
        .unwrap_or(0.0);
    let rating_count = text(root, "#rating_count");

    let cover = root
        .select(&select("#gd1 [style]"))
        .find_map(|el| style_image(base, el.attr("style")?))
        .or_else(|| {
            root.select(&select("#gd1 img"))
                .find_map(|el| image_element(base, el))
        });

    let mut tag_groups = Vec::new();
    let mut flat_tags = Vec::new();
    for row in root.select(&select("#taglist tr")) {
        let ns_raw = row
            .select(&select("td.tc"))
            .next()
            .map(clean_text)
            .unwrap_or_default();
        let ns = ns_raw.trim_end_matches(':').to_string();
        let tags: Vec<String> = row
            .select(&select("td:nth-child(2) a"))
            .map(clean_text)
            .filter(|s| !s.is_empty())
            .collect();
        if !tags.is_empty() {
            for t in &tags {
                if flat_tags.len() < 16 {
                    flat_tags.push(if ns.is_empty() {
                        t.clone()
                    } else {
                        format!("{ns}:{t}")
                    });
                }
            }
            tag_groups.push(TagGroup {
                label: namespace_label(&ns).to_string(),
                namespace: ns,
                tags,
            });
        }
    }

    let page_size = if overview_page == 0 {
        previews.len().max(previews.last_key_value().map_or(0, |(&n, _)| n))
    } else if let Some((&first_page, _)) = previews.first_key_value() {
        let inferred = first_page.saturating_sub(1) / overview_page;
        inferred.max(previews.len())
    } else {
        previews.len()
    };

    let total_overview_pages = if page_size > 0 && total > 0 {
        total.div_ceil(page_size)
    } else {
        1
    };

    let uploader = text(root, "#gdn");
    let category = text(root, "#gdc .cn, #gdc .cs, #gdc");

    let raw_fav_link = text(root, "#favoritelink");
    let (cloud_fav_slot, cloud_fav_name) =
        if !raw_fav_link.is_empty() && !raw_fav_link.eq_ignore_ascii_case("add to favorites") {
            let slot = root
                .select(&select("#fav[style]"))
                .next()
                .and_then(|el| el.attr("style"))
                .and_then(parse_fav_slot_from_style)
                .or(Some(0));
            (slot, raw_fav_link)
        } else {
            (None, String::new())
        };

    let archiver_url = extract_archiver_url(base, source);

    Ok(Detail {
        gallery: Gallery {
            url: base.clone().into(),
            gid,
            token,
            title,
            cover,
            category,
            posted,
            pages: total,
            rating,
            uploader,
            language,
            tags: flat_tags,
        },
        original_title: text(root, "#gj"),
        file_size,
        rating_count,
        favorited_count,
        total,
        page_size,
        tag_groups,
        previews,
        current_overview_page: overview_page,
        total_overview_pages,
        cloud_fav_slot,
        cloud_fav_name,
        archiver_url,
    })
}

pub fn extract_archiver_url(base: &Url, source: &str) -> Option<String> {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| {
        Regex::new(r#"['"](https?://(?:e-hentai|exhentai)\.org/archiver\.php\?[^'"]+|/?archiver\.php\?[^'"]+)['"]"#)
            .expect("regex")
    });
    let raw = re
        .captures(source)
        .and_then(|c| c.get(1))
        .map(|m| unescape_html_basic(m.as_str()))?;
    let parsed = base.join(&raw).ok().filter(site_url)?;
    Some(parsed.into())
}

pub fn parse_image_limits(source: &str) -> Result<ImageQuotaInfo, String> {
    static RE_LIMIT: OnceLock<Regex> = OnceLock::new();
    static RE_REGEN: OnceLock<Regex> = OnceLock::new();
    static RE_RESET: OnceLock<Regex> = OnceLock::new();
    static RE_UNLOCK: OnceLock<Regex> = OnceLock::new();

    if source.trim().is_empty() {
        return Err("站点返回了空页面，请检查登录状态或代理。".into());
    }
    let document = Html::parse_document(source);
    let root = document.root_element();
    let full = clean_text(root);
    let lower = full.to_ascii_lowercase();
    if lower.contains("requires you to log on") || lower.contains("must be logged in") {
        return Err("查看实时配额需要先登录 E-Hentai 账号。".into());
    }

    // Prefer the first .homebox (Image Limits section) when available so later boxes don't interfere
    let box_text = root
        .select(&select(".homebox"))
        .next()
        .map(clean_text)
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| full.clone());
    let box_lower = box_text.to_ascii_lowercase();

    let limit_re = RE_LIMIT.get_or_init(|| {
        Regex::new(r"(?i)(?:currently\s+at|has\s+used)\s+([\d,]+)\s+towards\s+a\s+limit\s+of\s+([\d,]+)")
            .expect("regex")
    });
    let regen_re = RE_REGEN
        .get_or_init(|| Regex::new(r"(?i)rate\s+of\s+([\d,]+)\s+per\s+minute").expect("regex"));
    let reset_re = RE_RESET
        .get_or_init(|| Regex::new(r"(?i)reset\s+cost\s*:\s*([\d,]+)\s*gp").expect("regex"));
    let unlock_re = RE_UNLOCK
        .get_or_init(|| Regex::new(r"(?i)spending\s+([\d,]+)\s*gp").expect("regex"));

    // Case 1: Account-tied numeric quota ("currently at X towards a limit of Y")
    if let Some(caps) = limit_re.captures(&box_text).or_else(|| limit_re.captures(&full)) {
        let current = caps
            .get(1)
            .and_then(|m| m.as_str().replace(',', "").parse::<u64>().ok())
            .unwrap_or(0);
        let limit = caps
            .get(2)
            .and_then(|m| m.as_str().replace(',', "").parse::<u64>().ok())
            .unwrap_or(0);
        let regen_per_min = regen_re
            .captures(&box_text)
            .or_else(|| regen_re.captures(&full))
            .and_then(|c| c.get(1))
            .and_then(|m| m.as_str().replace(',', "").parse::<u64>().ok())
            .unwrap_or(0);
        let reset_cost_gp = reset_re
            .captures(&box_text)
            .or_else(|| reset_re.captures(&full))
            .and_then(|c| c.get(1))
            .and_then(|m| m.as_str().replace(',', "").parse::<u64>().ok())
            .unwrap_or(0);

        let remaining = limit.saturating_sub(current);
        let percent_used = current
            .saturating_mul(100)
            .checked_div(limit)
            .map_or(0, |v| v.min(100) as u8);

        return Ok(ImageQuotaInfo {
            mode: "account".into(),
            current,
            limit,
            regen_per_min,
            reset_cost_gp,
            remaining,
            percent_used,
            summary: String::new(),
        });
    }

    // Case 2: Modern E-Hentai IP-based limits (no numeric counter until account-tied perk or 24h GP unlock)
    if box_lower.contains("ip-based limits") || box_lower.contains("restrictions are currently") {
        let unlock_cost_gp = unlock_re
            .captures(&box_text)
            .and_then(|c| c.get(1))
            .and_then(|m| m.as_str().replace(',', "").parse::<u64>().ok())
            .unwrap_or(0);
        let unrestricted = box_lower.contains("no restrictions are currently in effect");
        let (mode, summary) = if unrestricted {
            (
                "ip_unrestricted".to_string(),
                if unlock_cost_gp > 0 {
                    format!(
                        "当前按出口 IP 计额，暂未触发高分辨率限制（网页端可花 {} GP 解锁 24 小时独享配额）",
                        unlock_cost_gp
                    )
                } else {
                    "当前按出口 IP 计额，暂未触发高分辨率限制".to_string()
                },
            )
        } else {
            (
                "ip_restricted".to_string(),
                if unlock_cost_gp > 0 {
                    format!(
                        "当前出口 IP 已触发高分辨率限制，建议切换清洁代理节点，或在网页端花 {} GP 解锁 24 小时配额",
                        unlock_cost_gp
                    )
                } else {
                    "当前出口 IP 已触发高分辨率限制，建议切换清洁代理节点或稍后再试".to_string()
                },
            )
        };
        return Ok(ImageQuotaInfo {
            mode,
            current: 0,
            limit: 0,
            regen_per_min: 0,
            reset_cost_gp: unlock_cost_gp,
            remaining: 0,
            percent_used: 0,
            summary,
        });
    }

    Err(page_error(
        root,
        "未能从账号主页解析到图片配额信息，请确认已登录 E-Hentai 账号。",
    ))
}

pub fn parse_archiver_page(archiver_url: &str, source: &str) -> Result<ArchiveInfo, String> {
    static RE_FUNDS: OnceLock<Regex> = OnceLock::new();
    if source.trim().is_empty() {
        return Err("归档页面返回为空，请检查登录态或代理设置。".into());
    }
    let document = Html::parse_document(source);
    let root = document.root_element();
    let full = clean_text(root);
    let lower = full.to_ascii_lowercase();
    if lower.contains("requires you to log on") || lower.contains("must be logged in") {
        return Err("官方原图归档下载需要先登录 E-Hentai 账号。".into());
    }

    let funds_re = RE_FUNDS.get_or_init(|| {
        Regex::new(r"(?i)current\s+funds\s*:\s*([\d,]+\s*GP(?:\s+[\d,]+\s*Credits)?|[\d,]+\s*Credits)")
            .expect("regex")
    });
    let funds = funds_re
        .captures(&full)
        .and_then(|c| c.get(1))
        .map(|m| m.as_str().trim().replace("  ", " · "))
        .unwrap_or_default();

    let mut options = Vec::new();
    for form in root.select(&select("form")) {
        let Some(dltype) = form
            .select(&select("input[name='dltype']"))
            .next()
            .and_then(|el| el.attr("value"))
            .map(|v| v.trim().to_ascii_lowercase())
            .filter(|v| v == "org" || v == "res")
        else {
            continue;
        };

        let dlcheck = form
            .select(&select("input[name='dlcheck']"))
            .next()
            .and_then(|el| el.attr("value"))
            .map(|v| v.trim().to_string())
            .filter(|v| !v.is_empty())
            .unwrap_or_else(|| {
                if dltype == "org" {
                    "Download Original Archive".to_string()
                } else {
                    "Download Resample Archive".to_string()
                }
            });

        // Walk up to the column container that holds <h2> + <p><strong>cost</strong></p> + <p><strong>size</strong></p>
        let container = form
            .parent()
            .and_then(ElementRef::wrap)
            .and_then(|p| {
                if p.select(&select("strong")).next().is_some() {
                    Some(p)
                } else {
                    p.parent().and_then(ElementRef::wrap)
                }
            });

        let mut strongs: Vec<String> = container
            .map(|c| {
                c.select(&select("strong"))
                    .map(clean_text)
                    .filter(|s| !s.is_empty())
                    .collect()
            })
            .unwrap_or_default();

        let mut cost = String::new();
        let mut size = String::new();
        for s in strongs.drain(..) {
            let sl = s.to_ascii_lowercase();
            if size.is_empty()
                && (sl.contains("kib")
                    || sl.contains("mib")
                    || sl.contains("gib")
                    || sl.contains("kb")
                    || sl.contains("mb")
                    || sl.contains("gb"))
            {
                size = s;
            } else if cost.is_empty() {
                cost = s;
            }
        }
        if cost.is_empty() {
            cost = "以站点实时结算为准".to_string();
        }
        let is_free = cost.to_ascii_lowercase().contains("free");
        let label = if dltype == "org" {
            "原图归档 (Original)".to_string()
        } else {
            "重采样归档 (Resample)".to_string()
        };

        options.push(ArchiveOption {
            dltype,
            label,
            cost,
            size,
            dlcheck,
            is_free,
        });
    }

    if options.is_empty() {
        return Err(page_error(
            root,
            "无法解析该画廊的官方归档选项，画廊可能不可归档或登录态失效。",
        ));
    }

    Ok(ArchiveInfo {
        archiver_url: archiver_url.to_string(),
        funds,
        options,
    })
}

pub fn parse_archiver_download_url(base: &Url, source: &str) -> Result<Url, String> {
    static RE_LOC: OnceLock<Regex> = OnceLock::new();
    if source.trim().is_empty() {
        return Err("归档服务器返回空响应，请重试。".into());
    }
    let document = Html::parse_document(source);
    let root = document.root_element();

    let raw_link = root
        .select(&select("#continue a[href], a[href*='/archive/']"))
        .next()
        .and_then(|a| a.attr("href"))
        .map(unescape_html_basic)
        .or_else(|| {
            let re = RE_LOC.get_or_init(|| {
                Regex::new(r#"document\.location\s*=\s*["']([^"']+)["']"#).expect("regex")
            });
            re.captures(source)
                .and_then(|c| c.get(1))
                .map(|m| unescape_html_basic(m.as_str()))
        });

    let Some(link) = raw_link else {
        let full = clean_text(root);
        let lower = full.to_ascii_lowercase();
        if lower.contains("insufficient") || lower.contains("not have enough") {
            return Err("账户 GP 或 Credits 余额不足，无法创建该官方归档。".into());
        }
        return Err(page_error(
            root,
            "未能获取到官方归档下载地址，请检查账户余额或稍后重试。",
        ));
    };

    let mut url = base
        .join(&link)
        .ok()
        .filter(image_url)
        .ok_or("官方归档返回了不受信任的下载服务器地址。")?;

    let has_start = url.query_pairs().any(|(k, _)| k == "start");
    if !has_start {
        url.query_pairs_mut().append_pair("start", "1");
    }
    Ok(url)
}

fn nl_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r#"return\s+nl\('([^']+)'\)"#).expect("nl regex"))
}

fn origin_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r#"href="([^"]+fullimg[^"]*)""#).expect("origin regex"))
}

pub fn parse_image_page(base: &Url, source: &str) -> Result<ImagePageInfo, String> {
    static RE_SHOWKEY: OnceLock<Regex> = OnceLock::new();

    let showkey_re = RE_SHOWKEY
        .get_or_init(|| Regex::new(r#"var\s+showkey\s*=\s*"([0-9a-zA-Z_-]+)""#).expect("showkey regex"));
    let nl_re = nl_regex();
    let origin_re = origin_regex();

    let document = Html::parse_document(source);
    let root = document.root_element();

    let img_str = root
        .select(&select("#img"))
        .find_map(|el| image_element(base, el))
        .ok_or_else(|| page_error(root, "未找到本页图片链接。"))?;

    if is_509_image(&img_str) {
        return Err("已触发 E-Hentai 509 图片配额限制，请等待恢复或登录账号/切换节点。".into());
    }

    let image_url = Url::parse(&img_str).map_err(|_| "图片地址格式无效。")?;
    let showkey = showkey_re
        .captures(source)
        .and_then(|c| c.get(1))
        .map(|m| m.as_str().to_string());
    let skip_hath_key = nl_re
        .captures(source)
        .and_then(|c| c.get(1))
        .map(|m| unescape_html_basic(m.as_str()));
    let origin_image_url = origin_re
        .captures(source)
        .and_then(|c| c.get(1))
        .map(|m| unescape_html_basic(m.as_str()))
        .and_then(|raw| base.join(&raw).ok())
        .filter(|u| site_url(u) || self::image_url(u));

    Ok(ImagePageInfo {
        image_url,
        showkey,
        skip_hath_key,
        origin_image_url,
    })
}

pub fn parse_showpage_api(base: &Url, json_text: &str) -> Result<ImagePageInfo, String> {
    static RE_IMG: OnceLock<Regex> = OnceLock::new();

    let img_re = RE_IMG.get_or_init(|| Regex::new(r#"<img[^>]*src="([^"]+)""#).expect("img regex"));
    let nl_re = nl_regex();
    let origin_re = origin_regex();

    let val: serde_json::Value =
        serde_json::from_str(json_text).map_err(|_| "showpage API 返回格式无效")?;
    if let Some(err) = val.get("error").and_then(|v| v.as_str()) {
        return Err(format!("showpage API 错误：{err}"));
    }

    let i3 = val.get("i3").and_then(|v| v.as_str()).unwrap_or_default();
    let i6 = val.get("i6").and_then(|v| v.as_str()).unwrap_or_default();
    let i7 = val.get("i7").and_then(|v| v.as_str()).unwrap_or_default();

    let raw_img = img_re
        .captures(i3)
        .and_then(|c| c.get(1))
        .map(|m| unescape_html_basic(m.as_str()))
        .ok_or("showpage API 响应中缺少图片地址")?;

    if is_509_image(&raw_img) {
        return Err("已触发 E-Hentai 509 图片配额限制，请等待恢复或切换节点。".into());
    }

    let image_url = base
        .join(&raw_img)
        .ok()
        .filter(image_url)
        .ok_or("showpage API 返回了不受支持的图片地址")?;

    let skip_hath_key = nl_re
        .captures(i6)
        .and_then(|c| c.get(1))
        .map(|m| unescape_html_basic(m.as_str()));

    let origin_image_url = origin_re
        .captures(i7)
        .or_else(|| origin_re.captures(i6))
        .and_then(|c| c.get(1))
        .map(|m| unescape_html_basic(m.as_str()))
        .and_then(|raw| base.join(&raw).ok())
        .filter(|u| site_url(u) || self::image_url(u));

    Ok(ImagePageInfo {
        image_url,
        showkey: None,
        skip_hath_key,
        origin_image_url,
    })
}

pub fn is_509_image(url: &str) -> bool {
    let lower = url.to_ascii_lowercase();
    lower.ends_with("/509.gif") || lower.ends_with("/509s.gif")
}

fn unescape_html_basic(s: &str) -> String {
    s.replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
}

fn page_error(root: ElementRef, fallback: &str) -> String {
    let title = text(root, "title").to_ascii_lowercase();
    if title.contains("just a moment") || title.contains("access denied") {
        return "站点触发 Cloudflare 验证或拒绝访问，请稍后重试或切换代理节点。".into();
    }
    let detail = text(root, ".d > p");
    if !detail.is_empty() && detail.chars().count() <= 240 {
        return format!("{fallback} ({detail})");
    }
    fallback.into()
}

pub fn detect_image_mime(bytes: &[u8]) -> Option<&'static str> {
    if bytes.starts_with(b"\xff\xd8\xff") {
        Some("image/jpeg")
    } else if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some("image/png")
    } else if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        Some("image/gif")
    } else if bytes.starts_with(b"RIFF") && bytes.get(8..12) == Some(b"WEBP") {
        Some("image/webp")
    } else if bytes.get(4..8) == Some(b"ftyp")
        && matches!(bytes.get(8..12), Some(b"avif" | b"avis"))
    {
        Some("image/avif")
    } else {
        None
    }
}
