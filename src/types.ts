export interface Gallery {
  url: string;
  gid: number;
  token: string;
  title: string;
  cover: string | null;
  category: string;
  posted: string;
  pages: number;
  rating: number;
  uploader: string;
  language: string;
  tags: string[];
  highlights?: number[];
  list_tags?: { key: string; label: string; color: number | null }[];
}

export interface CloudFavFolder {
  slot: number;
  name: string;
  count: number;
  color: string;
}

export interface CloudFavSlot {
  slot: number;
  name: string;
  color: string;
}

export interface CloudFavOptions {
  slots: CloudFavSlot[];
  current_slot: number | null;
  default_slot: number;
  note: string;
}

export interface CloudFavUpdateResult {
  cloud_fav_slot: number | null;
  cloud_fav_name: string;
}

export interface Catalog {
  galleries: Gallery[];
  first: string | null;
  previous: string | null;
  next: string | null;
  last: string | null;
  total_hint: string;
  total_results: number | null;
  current_url: string;
  fav_folders: CloudFavFolder[];
}

export interface CatalogJumpResult {
  catalog: Catalog;
  actual_page: number;
  approximate: boolean;
  discovered: Array<[number, string]>;
}

export interface TagGroup {
  namespace: string;
  label: string;
  tags: string[];
  translations?: Record<string, string>;
  colors?: Record<string, number>;
}

export interface PreviewItem {
  page: number;
  page_url: string;
  ptoken: string;
  thumb_url: string | null;
  sprite_x: number | null;
  sprite_y: number | null;
  width: number | null;
  height: number | null;
}

export interface Detail {
  gallery: Gallery;
  original_title: string;
  file_size: string;
  rating_count: string;
  favorited_count: string;
  total: number;
  page_size: number;
  tag_groups: TagGroup[];
  comments: Array<{ author: string; posted: string; body: string }>;
  previews: Record<string, PreviewItem>;
  current_overview_page: number;
  total_overview_pages: number;
  cloud_fav_slot: number | null;
  cloud_fav_name: string;
  archiver_url: string | null;
}

export interface ImageQuotaInfo {
  mode: 'account' | 'ip_unrestricted' | 'ip_restricted' | string;
  current: number;
  limit: number;
  regen_per_min: number;
  reset_cost_gp: number;
  remaining: number;
  percent_used: number;
  summary: string;
}

export interface ArchiveOption {
  dltype: 'org' | 'res' | string;
  label: string;
  cost: string;
  size: string;
  dlcheck: string;
  is_free: boolean;
}

export interface ArchiveInfo {
  archiver_url: string;
  funds: string;
  options: ArchiveOption[];
}

export interface ArchiveProgressEvent {
  stage: 'requesting' | 'downloading' | 'done' | 'error' | string;
  downloaded: number;
  total: number;
  percent: number;
  message: string;
}

export interface ArchiveDownloadResult {
  path: string;
  bytes: number;
}

export interface Entry {
  gallery: Gallery;
  favorite: boolean;
  page: number;
  total: number;
  visited: number;
}

export interface DownloadItem {
  gallery: Gallery;
  total: number;
  completed: number;
  status: 'queued' | 'downloading' | 'paused' | 'completed' | 'failed';
  error: string;
  updated_at: number;
}

export interface SessionSummary {
  logged_in: boolean;
  member_id: string;
  has_pass_hash: boolean;
  has_igneous: boolean;
  igneous_preview: string;
  ex_status: 'unlocked' | 'mystery' | 'none' | 'error' | string;
  ex_message: string;
}

export interface ExProbeResult {
  status: string;
  igneous: string;
  message: string;
}

export interface BrowserSyncInfo {
  port: number;
  token: string;
  eh_url: string;
  bookmarklet: string;
  console_snippet: string;
}

export interface LocalBook {
  id: string;
  title: string;
  total: number;
}

export interface AppSettings {
  site: 'public' | 'private';
  proxy_url: string;
  preload_count: number;
  concurrency: number;
  reader_mode: 'single' | 'double-rtl' | 'double-ltr' | 'webtoon';
  fit_mode: 'contain' | 'width' | 'original';
  page_turn: 'slide' | 'cover' | 'curl' | 'none';
  theme: 'dark' | 'light' | 'system';
  cache_limit_mb: number;
  mem_cache_mb: number;
  meta_cache_minutes: number;
  auto_check_updates: boolean;
  image_quality: 'standard' | 'prefer_original' | 'strict_original';
  continuous_scroll: boolean;
}

export interface UpdateInfo {
  current_version: string;
  latest_version: string;
  has_update: boolean;
  asset_name: string;
  download_url: string;
  asset_size: number;
  release_url: string;
  release_notes: string;
  published_at: string;
}

export interface UpdateProgressEvent {
  stage: 'downloading' | 'verifying' | 'installing' | 'error' | string;
  downloaded: number;
  total: number;
  percent: number;
  message: string;
}

export interface CacheStats {
  disk_bytes: number;
  disk_files: number;
  memory_bytes: number;
  memory_items: number;
}

export type Section =
  | 'front'
  | 'popular'
  | 'top'
  | 'watched'
  | 'cloud_favorites'
  | 'favorites'
  | 'downloads'
  | 'history'
  | 'settings';

export type View = Section | 'detail' | 'reader';
export type Site = 'public' | 'private';

export const EH_CATEGORIES: Array<{ key: string; label: string; bit: number; color: string }> = [
  { key: 'Doujinshi', label: '同人志', bit: 2, color: '#e05252' },
  { key: 'Manga', label: '漫画', bit: 4, color: '#e68a35' },
  { key: 'Artist CG', label: '画师 CG', bit: 8, color: '#d4b42a' },
  { key: 'Game CG', label: '游戏 CG', bit: 16, color: '#45a858' },
  { key: 'Western', label: '西方', bit: 512, color: '#78b83a' },
  { key: 'Non-H', label: '非 H', bit: 256, color: '#399ed9' },
  { key: 'Image Set', label: '图集', bit: 32, color: '#4a7be0' },
  { key: 'Cosplay', label: 'Cosplay', bit: 64, color: '#8f5ce6' },
  { key: 'Asian Porn', label: '亚洲', bit: 128, color: '#c45cc4' },
  { key: 'Misc', label: '杂项', bit: 1, color: '#858894' },
];
