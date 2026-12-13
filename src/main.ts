import { listen } from '@tauri-apps/api/event';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { api, pageSrc, thumbSrc } from './api';
import appLogoUrl from './assets/app-logo.png';
import {
  EH_CATEGORIES,
  type AppSettings,
  type ArchiveInfo,
  type ArchiveProgressEvent,
  type BrowserSyncInfo,
  type CacheStats,
  type Catalog,
  type CloudFavOptions,
  type CloudFavSlot,
  type Detail,
  type DownloadItem,
  type Entry,
  type Gallery,
  type ImageQuotaInfo,
  type PreviewItem,
  type Section,
  type SessionSummary,
  type Site,
  type UpdateInfo,
  type UpdateProgressEvent,
  type View,
} from './types';
import './style.css';

const APP_VERSION = '2.1.7';
const FAV_SLOT_COLORS = [
  '#8c8c94',
  '#e05252',
  '#e68a35',
  '#d4b42a',
  '#45a858',
  '#78b83a',
  '#399ed9',
  '#4a7be0',
  '#8f5ce6',
  '#c45cc4',
] as const;

function favSlotColor(slot: number | null): string {
  if (slot === null || slot < 0 || slot >= FAV_SLOT_COLORS.length) return '#8c8c94';
  return FAV_SLOT_COLORS[slot];
}

const app = document.querySelector<HTMLDivElement>('#app')!;

const DISCOVER_ITEMS: Array<{ id: Section; label: string; icon: string }> = [
  { id: 'front', label: '首页画廊', icon: 'grid' },
  { id: 'popular', label: '热门排行', icon: 'flame' },
  { id: 'watched', label: '关注列表', icon: 'eye' },
];

const LIBRARY_ITEMS: Array<{ id: Section; label: string; icon: string }> = [
  { id: 'favorites', label: '我的收藏', icon: 'bookmark' },
  { id: 'downloads', label: '离线下载', icon: 'download' },
  { id: 'history', label: '阅读历史', icon: 'clock' },
];

// Unified 1.7px SF-Symbol-inspired vector icon set
const ICONS: Record<string, string> = {
  sidebar: '<rect x="3" y="4" width="18" height="16" rx="3"/><path d="M9 4v16"/>',
  grid: '<rect x="3.5" y="3.5" width="7" height="7" rx="1.6"/><rect x="13.5" y="3.5" width="7" height="7" rx="1.6"/><rect x="3.5" y="13.5" width="7" height="7" rx="1.6"/><rect x="13.5" y="13.5" width="7" height="7" rx="1.6"/>',
  flame: '<path d="M12 2.5c.6 4-3 6-3 9.7a5 5 0 0 0 10 0c0-3.1-1.9-5.3-3.1-6.8-.2 1.7-1.4 2.9-2.5 3.1.2-1.9-.1-4.3-1.4-6Z"/>',
  eye: '<path d="M2.5 12s3.5-6.5 9.5-6.5S21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12Z"/><circle cx="12" cy="12" r="2.8"/>',
  bookmark: '<path d="M6.5 4.5h11v15.5l-5.5-3.8-5.5 3.8V4.5Z"/>',
  cloud: '<path d="M7.5 18.5h9.2a4.3 4.3 0 0 0 .8-8.5A5.8 5.8 0 0 0 6.3 8.5 3.9 3.9 0 0 0 7.5 18.5Z"/>',
  download: '<path d="M12 3.5v11.5m0 0-3.8-3.8M12 15l3.8-3.8M4.5 16.5v2a2 2 0 0 0 2 2h11a2 2 0 0 0 2-2v-2"/>',
  clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v4.8l3 1.8"/>',
  gear: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.6 1.6 0 0 0 .3 1.8l.1.1a2 2 0 0 1-2.8 2.8l-.1-.1a1.6 1.6 0 0 0-1.8-.3 1.6 1.6 0 0 0-1 1.5V21a2 2 0 0 1-4 0v-.2a1.6 1.6 0 0 0-1-1.5 1.6 1.6 0 0 0-1.8.3l-.1.1a2 2 0 0 1-2.8-2.8l.1-.1a1.6 1.6 0 0 0 .3-1.8 1.6 1.6 0 0 0-1.5-1H3a2 2 0 0 1 0-4h.2a1.6 1.6 0 0 0 1.5-1 1.6 1.6 0 0 0-.3-1.8l-.1-.1a2 2 0 0 1 2.8-2.8l.1.1a1.6 1.6 0 0 0 1.8.3h.1a1.6 1.6 0 0 0 1-1.5V3a2 2 0 0 1 4 0v.2a1.6 1.6 0 0 0 1 1.5 1.6 1.6 0 0 0 1.8-.3l.1-.1a2 2 0 0 1 2.8 2.8l-.1.1a1.6 1.6 0 0 0-.3 1.8v.1a1.6 1.6 0 0 0 1.5 1H21a2 2 0 0 1 0 4h-.2a1.6 1.6 0 0 0-1.4 1Z"/>',
  search: '<circle cx="10.5" cy="10.5" r="5.8"/><path d="m15 15 4.8 4.8"/>',
  filter: '<path d="M4 6h16M7 12h10M10 18h4"/>',
  left: '<path d="m14.5 6.5-5.5 5.5 5.5 5.5"/>',
  right: '<path d="m9.5 6.5 5.5 5.5-5.5 5.5"/>',
  first: '<path d="M6.5 6.5v11M17.5 6.5l-5.5 5.5 5.5 5.5"/>',
  last: '<path d="M17.5 6.5v11M6.5 6.5l5.5 5.5-5.5 5.5"/>',
  refresh: '<path d="M20 12a8 8 0 1 1-2.3-5.7L20 8.5m0-4.5v4.5h-4.5"/>',
  book: '<path d="M4.5 19A2.5 2.5 0 0 1 7 16.5h12.5"/><path d="M7 3h12.5v18H7a2.5 2.5 0 0 1-2.5-2.5v-13A2.5 2.5 0 0 1 7 3Z"/>',
  expand: '<path d="M8.5 3.5H3.5v5m12-5h5v5m-17 7v5h5m12-5v5h-5"/>',
  lock: '<rect x="5.5" y="11" width="13" height="9.5" rx="2"/><path d="M8.5 11V7.5a3.5 3.5 0 0 1 7 0V11"/>',
  unlock: '<rect x="5.5" y="11" width="13" height="9.5" rx="2"/><path d="M8.5 11V7.5a3.5 3.5 0 0 1 6.7-1.3"/>',
  globe: '<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5a13 13 0 0 1 0 17M12 3.5a13 13 0 0 0 0 17"/>',
  copy: '<rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/>',
  check: '<path d="m5 12.5 4.5 4.5L19 7.5"/>',
  alert: '<circle cx="12" cy="12" r="8.5"/><path d="M12 8v4.5m0 3.2h.01"/>',
  info: '<circle cx="12" cy="12" r="8.5"/><path d="M12 11v5m0-8h.01"/>',
  close: '<path d="m6 6 12 12M18 6 6 18"/>',
  star: '<path d="m12 3.2 2.6 5.3 5.8.8-4.2 4.1 1 5.8L12 16.4 6.8 19.2l1-5.8-4.2-4.1 5.8-.8L12 3.2Z" fill="currentColor" stroke="none"/>',
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2.5v2.2m0 14.6v2.2M4.9 4.9l1.6 1.6m11 11 1.6 1.6M2.5 12h2.2m14.6 0h2.2M4.9 19.1l1.6-1.6m11-11 1.6-1.6"/>',
  moon: '<path d="M20.2 14.4A8.5 8.5 0 1 1 9.6 3.8a6.8 6.8 0 0 0 10.6 10.6Z"/>',
  monitor: '<rect x="3" y="4" width="18" height="12.5" rx="2"/><path d="M8.5 20h7M12 16.5V20"/>',
  eyeOff: '<path d="M3 3l18 18M10.6 10.6a2.8 2.8 0 0 0 3.8 3.8M9.9 5.3A9.7 9.7 0 0 1 12 5c6 0 9.5 7 9.5 7a17 17 0 0 1-3.3 4.3M6.2 6.8A16.8 16.8 0 0 0 2.5 12s3.5 7 9.5 7c1.4 0 2.7-.3 3.8-.8"/>',
  trash: '<path d="M4 7h16M9.5 7V5a1.5 1.5 0 0 1 1.5-1.5h2A1.5 1.5 0 0 1 14.5 5v2m-8 0 .8 11.5a2 2 0 0 0 2 1.8h5.4a2 2 0 0 0 2-1.8L17.5 7"/>',
  share: '<path d="M4 12v6.5A2 2 0 0 0 6 20.5h12a2 2 0 0 0 2-2V12M12 3.5v11.5m0-11.5-4 4m4-4 4 4"/>',
  archive: '<rect x="3.5" y="4" width="17" height="4.5" rx="1.2"/><path d="M5 8.5v10a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-10M10 13h4"/>',
  link: '<path d="M10.5 13.5a4.2 4.2 0 0 0 6 .3l2.3-2.3a4.2 4.2 0 0 0-6-6l-1.3 1.3M13.5 10.5a4.2 4.2 0 0 0-6-.3L5.2 12.5a4.2 4.2 0 0 0 6 6l1.3-1.3"/>',
  save: '<path d="M5 4.5h11.5L19.5 7.5V19a1.5 1.5 0 0 1-1.5 1.5H6A1.5 1.5 0 0 1 4.5 19V6A1.5 1.5 0 0 1 6 4.5Z"/><path d="M8 4.5v5h7v-5M8 20.5v-6h8v6"/>',
  pause: '<rect x="6.5" y="5" width="3.8" height="14" rx="1"/><rect x="13.7" y="5" width="3.8" height="14" rx="1"/>',
  play: '<path d="M7.5 5.5 18.5 12l-11 6.5V5.5Z"/>',
  winMin: '<path d="M5 12h14"/>',
  winMax: '<rect x="5.5" y="5.5" width="13" height="13" rx="1.6"/>',
  winRestore: '<rect x="5" y="8" width="11" height="11" rx="1.5"/><path d="M8.5 8V6.5A1.5 1.5 0 0 1 10 5h7.5A1.5 1.5 0 0 1 19 6.5V14a1.5 1.5 0 0 1-1.5 1.5H16"/>',
  winClose: '<path d="m6.5 6.5 11 11M17.5 6.5l-11 11"/>',
};

function icon(name: string, size = 16): string {
  return `<svg aria-hidden="true" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${ICONS[name] ?? ''}</svg>`;
}

function esc(value: unknown): string {
  return String(value ?? '').replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  })[ch]!);
}

function errMsg(e: unknown): string {
  return typeof e === 'string' ? e : e instanceof Error ? e.message : '发生了未知错误。';
}

function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

function catColor(category: string): string {
  const found = EH_CATEGORIES.find((c) => c.key.toLowerCase() === category.toLowerCase());
  return found?.color ?? '#8e8e93';
}

function catLabel(category: string): string {
  const found = EH_CATEGORIES.find((c) => c.key.toLowerCase() === category.toLowerCase());
  return found ? found.label : category || '画廊';
}

// ---------- Per-Tab Progress & Scroll Memory ----------
interface FeedTabState {
  catalog: Catalog | null;
  cursor: string | null;
  page: number;
  pageHistory: Map<number, string>;
  query: string;
  excludedMask: number;
  favcat: number | null;
  scrollTop: number;
}

const tabStates = new Map<string, FeedTabState>();
const sectionScrolls = new Map<string, number>();

function tabKey(site: Site, sec: Section): string {
  return `${site}:${sec}`;
}

// ---------- App State ----------
let section: Section = 'front';
let view: View = 'front';
let sidebarCollapsed = false;
let winMaximized = false;

let settings: AppSettings = {
  site: 'public',
  proxy_url: '',
  preload_count: 8,
  concurrency: 6,
  reader_mode: 'single',
  fit_mode: 'contain',
  theme: 'system',
  cache_limit_mb: 1024,
  mem_cache_mb: 96,
  meta_cache_minutes: 15,
  auto_check_updates: true,
  image_quality: 'standard',
};

let session: SessionSummary = {
  logged_in: false,
  member_id: '',
  has_pass_hash: false,
  has_igneous: false,
  igneous_preview: '',
  display_name: '',
  ex_status: 'none',
  ex_message: '',
};

let browserSync: BrowserSyncInfo | null = null;
let cacheStatsData: CacheStats = {
  disk_bytes: 0,
  disk_files: 0,
  memory_bytes: 0,
  memory_items: 0,
};
let excludedCats = new Set<number>();
let filterOpenMask = 0;
let filterAppliedExplicitly = false;

let query = '';
let cursor: string | null = null;
let currentPage = 1;
let pageHistory = new Map<number, string>();
let cloudFavCat: number | null = null;
let preferredFavSection: 'cloud_favorites' | 'favorites' = 'favorites';
let cloudFavSlotsCache: CloudFavSlot[] | null = null;

// Auto-update state
let updateInfo: UpdateInfo | null = null;
let updateChecking = false;
let updateInstalling = false;
let updateProgress: UpdateProgressEvent | null = null;
let updateError = '';

// Real-time E-Hentai image limit quota state
let imageQuota: ImageQuotaInfo | null = null;
let imageQuotaLoading = false;
let imageQuotaError = '';

// Official archive download dialog state
interface ArchiveDialogState {
  url: string;
  gid: number;
  title: string;
  archiverUrl: string | null;
  loading: boolean;
  downloading: boolean;
  error: string;
  info: ArchiveInfo | null;
  progress: ArchiveProgressEvent | null;
  opener: HTMLElement | null;
}
let archiveDialog: ArchiveDialogState | null = null;
let archiveSeq = 0;

// Cloud favorite picker dialog state
interface CloudFavDialogState {
  url: string;
  title: string;
  loading: boolean;
  saving: boolean;
  error: string;
  options: CloudFavOptions | null;
  selectedSlot: number;
  userPickedSlot: boolean;
  note: string;
  opener: HTMLElement | null;
}
let cloudFavDialog: CloudFavDialogState | null = null;
let cloudFavSeq = 0;

let catalog: Catalog | null = null;
let detail: Detail | null = null;
let detailUrl = '';
let loading = false;
let errorText = '';
let settingsNotice: { kind: 'ok' | 'warn' | 'error'; text: string } | null = null;
let statusMessage: string | null = null;
let statusAction: { label: string; onClick: () => void } | null = null;
let statusTimer: number | null = null;
let armedDestructive: string | null = null;
let armedTimer: number | null = null;
let modalReturnFocusSelector: string | null = null;
let osTheme: 'light' | 'dark' = window.matchMedia('(prefers-color-scheme: dark)').matches
  ? 'dark'
  : 'light';
let lastViewKey = '';
let pendingProgress: { gallery: Gallery; page: number; total: number } | null = null;
let progressSaveTimer: number | null = null;
let hoverPrefetchTimer: number | null = null;
let skeletonTimer: number | null = null;
const prefetchedDetailUrls = new Set<string>();

function clearSkeletonTimer() {
  if (skeletonTimer !== null) {
    window.clearTimeout(skeletonTimer);
    skeletonTimer = null;
  }
}

let entries = new Map<string, Entry>();
let downloads = new Map<number, DownloadItem>();
let requestSeq = 0;
let savedScroll = 0;

// Reader state (in-place updates, never nuking DOM on page flips)
let readerPage = 1;
let readerHudHidden = false;
let readerFullscreen = false;
let readerCachedCount = 0;
let readerReturnView: 'detail' | 'downloads' | 'list' = 'detail';
let readerCacheTimer: number | null = null;
let webtoonObserver: IntersectionObserver | null = null;
let webtoonScrollCleanup: (() => void) | null = null;
let webtoonIgnoreScrollUntil = 0;
let settingsSaveSeq = 0;
const predecodedUrls = new Set<string>();
const pageReloadNonces = new Map<number, number>();
let progressQueue = Promise.resolve();

function clearStatusTimer() {
  if (statusTimer !== null) {
    window.clearTimeout(statusTimer);
    statusTimer = null;
  }
}

function scheduleStatusDismiss(ms = 4200) {
  clearStatusTimer();
  statusTimer = window.setTimeout(() => {
    dismissStatus();
  }, ms);
}

function showStatus(
  text: string,
  action: { label: string; onClick: () => void } | null = null,
  durationMs = 4200,
) {
  statusMessage = text;
  statusAction = action;
  renderStatusToast();
  scheduleStatusDismiss(durationMs);
}

function dismissStatus() {
  clearStatusTimer();
  statusMessage = null;
  statusAction = null;
  document.querySelector('.status-toast')?.remove();
}

function armDestructive(key: string) {
  armedDestructive = key;
  if (armedTimer !== null) window.clearTimeout(armedTimer);
  armedTimer = window.setTimeout(() => {
    const expiredKey = armedDestructive;
    armedDestructive = null;
    armedTimer = null;
    if (expiredKey === 'reset-quota' && view === 'settings') {
      patchQuotaRowInPlace();
    } else if (view !== 'reader') {
      renderShell(false, false);
    }
  }, 4000);
}

function clearArmedDestructive() {
  armedDestructive = null;
  if (armedTimer !== null) {
    window.clearTimeout(armedTimer);
    armedTimer = null;
  }
}

function renderStatusToast() {
  document.querySelector('.status-toast')?.remove();
  if (!statusMessage) return;
  const el = document.createElement('div');
  el.className = 'status-toast';
  el.setAttribute('role', 'status');
  el.setAttribute('aria-live', 'polite');
  el.setAttribute('aria-atomic', 'true');
  el.innerHTML = `<span>${esc(statusMessage)}</span>${
    statusAction
      ? `<button type="button" class="status-toast-action">${esc(statusAction.label)}</button>`
      : ''
  }<button type="button" class="status-toast-close" aria-label="关闭提示">${icon('close', 13)}</button>`;
  el.addEventListener('pointerenter', clearStatusTimer);
  el.addEventListener('focusin', clearStatusTimer);
  el.addEventListener('pointerleave', () => scheduleStatusDismiss(2500));
  el.addEventListener('focusout', () => scheduleStatusDismiss(2500));
  if (statusAction) {
    const fn = statusAction.onClick;
    el.querySelector('.status-toast-action')?.addEventListener('click', () => {
      dismissStatus();
      fn();
    });
  }
  el.querySelector('.status-toast-close')?.addEventListener('click', dismissStatus);
  document.body.appendChild(el);
}

function isReaderActive(): boolean {
  return view === 'reader';
}

function isFeedSection(s: Section): boolean {
  return s === 'front' || s === 'popular' || s === 'watched' || s === 'cloud_favorites';
}

function feedParam(s: Section): string {
  if (s === 'popular') return 'popular';
  if (s === 'watched') return 'watched';
  if (s === 'cloud_favorites') return 'favorites';
  return 'front';
}

function syncWindowTitle() {
  try {
    void getCurrentWindow().setTitle('CatViewer Desktop');
  } catch {
    // ignore
  }
}

function excludedCatMask(): number {
  let mask = 0;
  for (const bit of excludedCats) mask |= bit;
  return mask;
}

function restoreExcludedCatsFromMask(mask: number) {
  excludedCats.clear();
  for (const c of EH_CATEGORIES) {
    if ((mask & c.bit) !== 0) excludedCats.add(c.bit);
  }
}

function saveCurrentTabState() {
  const scrollerTop = document.querySelector('#content-scroller')?.scrollTop ?? 0;
  if (view === section) {
    if (isFeedSection(section)) {
      if (catalog) {
        tabStates.set(tabKey(settings.site, section), {
          catalog,
          cursor,
          page: currentPage,
          pageHistory: new Map(pageHistory),
          query,
          excludedMask: excludedCatMask(),
          favcat: section === 'cloud_favorites' ? cloudFavCat : null,
          scrollTop: scrollerTop,
        });
      }
    } else {
      sectionScrolls.set(section, scrollerTop);
    }
  }
}

function persistLiveFeedState() {
  if (!isFeedSection(section) || !catalog) return;
  const scrollerTop = document.querySelector('#content-scroller')?.scrollTop ?? 0;
  tabStates.set(tabKey(settings.site, section), {
    catalog,
    cursor,
    page: currentPage,
    pageHistory: new Map(pageHistory),
    query,
    excludedMask: excludedCatMask(),
    favcat: section === 'cloud_favorites' ? cloudFavCat : null,
    scrollTop: scrollerTop,
  });
}

function estimateTotalPages(cat: Catalog | null): number | null {
  if (!cat) return null;
  if (cat.total_results !== null && cat.total_results > 0) {
    return Math.max(currentPage, Math.ceil(cat.total_results / 25));
  }
  if (!cat.previous && !cat.next) return 1;
  return null;
}

function buildPageNumbers(current: number, total: number | null, hasNext: boolean): Array<number | '...'> {
  if (total !== null && total > 1) {
    if (total <= 7) {
      return Array.from({ length: total }, (_, i) => i + 1);
    }
    const pages = new Set<number>([1, total]);
    for (let p = Math.max(1, current - 2); p <= Math.min(total, current + 2); p++) {
      pages.add(p);
    }
    const sorted = [...pages].sort((a, b) => a - b);
    const out: Array<number | '...'> = [];
    for (let i = 0; i < sorted.length; i++) {
      if (i > 0 && sorted[i] - sorted[i - 1] > 1) out.push('...');
      out.push(sorted[i]);
    }
    return out;
  }

  const out: Array<number | '...'> = [];
  if (current > 2) out.push(1);
  if (current > 3) out.push('...');
  if (current > 1) out.push(current - 1);
  out.push(current);
  if (hasNext) out.push(current + 1);
  return out;
}

// ---------- Data Loaders (Zero-flicker deferred skeleton on fast cache hits) ----------
async function loadCatalog(
  nextCursor: string | null = null,
  forceRefresh = false,
  targetPage = 1,
) {
  const seq = ++requestSeq;
  clearSkeletonTimer();
  if (!isFeedSection(section)) section = 'front';
  view = section;
  cursor = nextCursor;
  currentPage = Math.max(1, targetPage);
  if (nextCursor === null && currentPage === 1) {
    pageHistory = new Map();
  }
  errorText = '';
  skeletonTimer = window.setTimeout(() => {
    if (seq === requestSeq && !isReaderActive()) {
      loading = true;
      renderShell(false, false);
    }
  }, 140);
  try {
    const data = await api.catalog({
      site: settings.site,
      feed: feedParam(section),
      query,
      cats: section === 'front' || section === 'watched' ? excludedCatMask() : 0,
      favcat: section === 'cloud_favorites' ? cloudFavCat : null,
      cursor: nextCursor,
      forceRefresh,
    });
    if (seq !== requestSeq) return;
    catalog = data;
    if (data.fav_folders.length > 0) {
      cloudFavSlotsCache = data.fav_folders.map((f) => ({
        slot: f.slot,
        name: f.name,
        color: f.color,
      }));
    }
    cursor = data.current_url || nextCursor;
    if (cursor) pageHistory.set(currentPage, cursor);
    if (data.first) pageHistory.set(1, data.first);
    if (data.previous && currentPage > 1) pageHistory.set(currentPage - 1, data.previous);
    if (data.next) pageHistory.set(currentPage + 1, data.next);
    persistLiveFeedState();
  } catch (e) {
    if (seq !== requestSeq) return;
    errorText = errMsg(e);
    if (catalog) {
      showStatus(`翻页或刷新失败：${errorText}`);
    }
  } finally {
    if (seq === requestSeq) {
      clearSkeletonTimer();
      loading = false;
      if (!isReaderActive()) renderShell(false, true);
    }
  }
}

async function goToCatalogPage(rawTarget: number) {
  if (!catalog || !isFeedSection(section)) return;
  const totalPages = estimateTotalPages(catalog);
  let targetPage = Math.max(1, Math.floor(rawTarget));
  if (totalPages !== null) targetPage = Math.min(totalPages, targetPage);
  if (targetPage === currentPage) return;

  if (targetPage === 1) {
    void loadCatalog(catalog.first ?? null, false, 1);
    return;
  }
  if (targetPage === currentPage - 1 && catalog.previous) {
    void loadCatalog(catalog.previous, false, targetPage);
    return;
  }
  if (targetPage === currentPage + 1 && catalog.next) {
    void loadCatalog(catalog.next, false, targetPage);
    return;
  }
  const knownUrl = pageHistory.get(targetPage);
  if (knownUrl) {
    void loadCatalog(knownUrl, false, targetPage);
    return;
  }
  if (totalPages !== null && targetPage === totalPages && catalog.last) {
    void loadCatalog(catalog.last, false, totalPages);
    return;
  }

  const seq = ++requestSeq;
  clearSkeletonTimer();
  errorText = '';
  skeletonTimer = window.setTimeout(() => {
    if (seq === requestSeq && !isReaderActive()) {
      loading = true;
      renderShell(false, false);
    }
  }, 140);

  try {
    const res = await api.catalogJump({
      site: settings.site,
      feed: feedParam(section),
      query,
      cats: section === 'front' || section === 'watched' ? excludedCatMask() : 0,
      favcat: section === 'cloud_favorites' ? cloudFavCat : null,
      startCursor: cursor ?? catalog.current_url,
      startPage: currentPage,
      targetPage,
      totalPages,
      lastUrl: catalog.last,
    });
    if (seq !== requestSeq) return;
    catalog = res.catalog;
    currentPage = Math.max(1, res.actual_page);
    cursor = res.catalog.current_url || cursor;
    for (const [p, u] of res.discovered) {
      if (p >= 1 && u) pageHistory.set(p, u);
    }
    if (cursor) pageHistory.set(currentPage, cursor);
    if (res.catalog.first) pageHistory.set(1, res.catalog.first);
    if (res.catalog.previous && currentPage > 1) pageHistory.set(currentPage - 1, res.catalog.previous);
    if (res.catalog.next) pageHistory.set(currentPage + 1, res.catalog.next);
    persistLiveFeedState();
    if (res.approximate) {
      showStatus(`已定位至第 ${currentPage} 页附近`);
    }
  } catch (e) {
    if (seq !== requestSeq) return;
    errorText = errMsg(e);
    if (catalog) {
      showStatus(`翻页或刷新失败：${errorText}`);
    }
  } finally {
    if (seq === requestSeq) {
      clearSkeletonTimer();
      loading = false;
      if (!isReaderActive()) renderShell(false, true);
    }
  }
}

async function openDetail(url: string, overviewPage = 0, forceRefresh = false) {
  const seq = ++requestSeq;
  clearSkeletonTimer();
  if (view !== 'detail' && view !== 'reader') {
    saveCurrentTabState();
    savedScroll = document.querySelector('#content-scroller')?.scrollTop ?? 0;
  }
  detailUrl = url;
  if (overviewPage === 0) detail = null;
  view = 'detail';
  errorText = '';
  skeletonTimer = window.setTimeout(() => {
    if (seq === requestSeq && !isReaderActive()) {
      loading = true;
      renderShell(false, false);
    }
  }, 140);
  try {
    const data = await api.detail(url, overviewPage, forceRefresh);
    if (seq !== requestSeq) return;
    detail = data;
  } catch (e) {
    if (seq !== requestSeq) return;
    errorText = errMsg(e);
    if (detail) {
      showStatus(`加载画廊预览失败：${errorText}`);
    }
  } finally {
    if (seq === requestSeq) {
      clearSkeletonTimer();
      loading = false;
      if (!isReaderActive()) renderShell(false, overviewPage === 0);
    }
  }
}

function applyTheme(theme: AppSettings['theme'], resolvedOverride?: 'light' | 'dark') {
  const resolved: 'light' | 'dark' = resolvedOverride ?? (theme === 'system' ? osTheme : theme);
  const root = document.documentElement;
  if (root.dataset.theme === resolved) return;
  root.classList.add('theme-switching');
  root.dataset.theme = resolved;
  void root.offsetHeight;
  requestAnimationFrame(() => {
    root.classList.remove('theme-switching');
  });
}

function themeButtonMeta(): { iconName: string; title: string; label: string } {
  if (settings.theme === 'system') {
    const cur = osTheme === 'dark' ? '深色' : '浅色';
    return {
      iconName: 'monitor',
      title: `主题：跟随系统（当前${cur}，点击切换至浅色）`,
      label: '当前跟随系统主题，点击切换至浅色',
    };
  }
  if (settings.theme === 'light') {
    return {
      iconName: 'sun',
      title: '主题：浅色模式（点击切换至深色）',
      label: '当前浅色主题，点击切换至深色',
    };
  }
  return {
    iconName: 'moon',
    title: '主题：深色模式（点击切换至跟随系统）',
    label: '当前深色主题，点击切换至跟随系统',
  };
}

async function persistSettingPatch(patch: Partial<AppSettings>) {
  const seq = ++settingsSaveSeq;
  const themeChanged = patch.theme !== undefined && patch.theme !== settings.theme;
  settings = { ...settings, ...patch };
  if (themeChanged) {
    try {
      const resolved = await api.applyThemeNow(settings.theme);
      if (settings.theme === 'system') osTheme = resolved;
      applyTheme(settings.theme, resolved);
    } catch {
      applyTheme(settings.theme);
    }
    syncThemeUiInPlace();
  }
  try {
    const saved = await api.saveSettings(settings);
    if (seq === settingsSaveSeq) {
      settings = saved;
    }
  } catch (e) {
    showStatus(`保存设置失败：${errMsg(e)}`);
  }
}

function flushReadProgress(): Promise<void> {
  if (progressSaveTimer !== null) {
    window.clearTimeout(progressSaveTimer);
    progressSaveTimer = null;
  }
  const job = pendingProgress;
  if (!job) return progressQueue;
  pendingProgress = null;
  progressQueue = progressQueue.then(async () => {
    try {
      const updated = await api.libraryUpdate({
        gallery: job.gallery,
        favorite: null,
        page: job.page,
        total: job.total,
      });
      entries.set(job.gallery.url, updated);
    } catch {
      // non-fatal
    }
  });
  return progressQueue;
}

function saveReadProgress(gallery: Gallery, page: number, total: number) {
  pendingProgress = { gallery, page, total };
  if (progressSaveTimer !== null) window.clearTimeout(progressSaveTimer);
  progressSaveTimer = window.setTimeout(flushReadProgress, 1200);
}

const MAX_GALLERY_INDEX = 1500;
const galleryIndex = new Map<string, Gallery>();

function indexGallery(g: Gallery) {
  if (galleryIndex.has(g.url)) {
    galleryIndex.delete(g.url);
  }
  galleryIndex.set(g.url, g);
  while (galleryIndex.size > MAX_GALLERY_INDEX) {
    const oldest = galleryIndex.keys().next().value;
    if (oldest === undefined) break;
    galleryIndex.delete(oldest);
  }
}

async function shareGallery(gallery: Gallery, urlOnly = false) {
  const payload = urlOnly ? gallery.url : `《${gallery.title}》\n${gallery.url}`;
  try {
    await navigator.clipboard.writeText(payload);
    showStatus(urlOnly ? '已复制画廊链接。' : '已复制画廊标题与链接，可直接粘贴分享。');
  } catch {
    showStatus('复制失败，请检查剪贴板权限。');
  }
}

function openOfflineReader(item: DownloadItem, returnTo: 'downloads' | 'list' = 'downloads') {
  saveCurrentTabState();
  savedScroll = document.querySelector('#content-scroller')?.scrollTop ?? savedScroll;
  const entry = entries.get(item.gallery.url);
  const startPage = entry && entry.page > 0 && entry.page <= item.total ? entry.page : 1;
  detailUrl = item.gallery.url;
  detail = {
    gallery: item.gallery,
    original_title: '',
    file_size: '',
    rating_count: '',
    favorited_count: '',
    total: item.total,
    page_size: 20,
    tag_groups: [],
    previews: {},
    current_overview_page: 0,
    total_overview_pages: 1,
    cloud_fav_slot: null,
    cloud_fav_name: '',
    archiver_url: null,
  };
  openReader(startPage, returnTo);
}

async function handleExportZip(gid: number) {
  showStatus('正在选择保存位置并打包压缩包…');
  try {
    const res = await api.exportDownloadZip(gid);
    if (!res) {
      dismissStatus();
      return;
    }
    const fileName = res.path.split(/[\\/]/).pop() ?? res.path;
    showStatus(`已导出 ${res.pages} 页（${formatBytes(res.bytes)}）至 ${fileName}`);
  } catch (e) {
    showStatus(`导出压缩包失败：${errMsg(e)}`);
  }
}

async function handleSaveReaderPage(url: string, page: number, title: string) {
  try {
    const saved = await api.saveReaderPage(url, page, title);
    if (!saved) return;
    const fileName = saved.split(/[\\/]/).pop() ?? saved;
    showStatus(`已保存第 ${page} 页至 ${fileName}`);
  } catch (e) {
    showStatus(`保存图片失败：${errMsg(e)}`);
  }
}

// ---------- Floating Liquid Glass Category Filter Popover (viewport-aware-dropdowns + natural-interactions) ----------
function filterPopoverBodyHtml(): string {
  const excludedCount = excludedCats.size;
  const statusText = excludedCount > 0 ? `已排除 ${excludedCount} 项分类` : '显示全部 10 项分类';
  return `<div class="filter-pop-head">
      <span class="filter-pop-title">排除分类</span>
      ${excludedCount > 0 ? `<button type="button" class="filter-pop-reset" data-filter-action="reset">全部恢复</button>` : ''}
    </div>
    <div class="filter-pop-grid">
      ${EH_CATEGORIES.map(
        (c) => `<button type="button" class="scope-chip ${excludedCats.has(c.bit) ? 'excluded' : ''}" data-filter-cat="${c.bit}" aria-pressed="${excludedCats.has(c.bit)}">
          <span class="scope-swatch" aria-hidden="true" style="background:${c.color}"></span><span>${c.label}</span>
        </button>`,
      ).join('')}
    </div>
    <div class="filter-pop-foot">
      <span class="filter-pop-status">${statusText}</span>
      <button type="button" class="btn prominent compact" data-filter-action="apply">应用筛选</button>
    </div>`;
}

function syncFilterTriggerBadge() {
  const btn = document.querySelector<HTMLButtonElement>('#filter-trigger-btn');
  if (!btn) return;
  const count = excludedCats.size;
  btn.classList.toggle('has-badge', count > 0);
  const existing = btn.querySelector('.icon-badge-dot');
  if (count > 0) {
    if (existing) existing.textContent = String(count);
    else {
      const dot = document.createElement('span');
      dot.className = 'icon-badge-dot';
      dot.textContent = String(count);
      btn.appendChild(dot);
    }
  } else {
    existing?.remove();
  }
}

function positionFilterPopoverFallback(pop: HTMLDivElement) {
  if (CSS.supports('position-area', 'block-end')) return;
  const trigger = document.querySelector<HTMLElement>('#filter-trigger-btn');
  if (!trigger) return;
  const tr = trigger.getBoundingClientRect();
  const width = Math.min(326, window.innerWidth - 24);
  const left = Math.max(12, Math.min(tr.right - width, window.innerWidth - width - 12));
  const top = Math.min(tr.bottom + 8, window.innerHeight - 260);
  pop.style.position = 'fixed';
  pop.style.inset = 'auto';
  pop.style.margin = '0';
  pop.style.left = `${left}px`;
  pop.style.top = `${top}px`;
}

function ensureFilterPopover(): HTMLDivElement {
  let pop = document.querySelector<HTMLDivElement>('#filter-popover');
  if (!pop) {
    pop = document.createElement('div');
    pop.id = 'filter-popover';
    pop.setAttribute('popover', 'auto');
    pop.setAttribute('aria-label', '分类筛选');
    pop.innerHTML = filterPopoverBodyHtml();
    document.body.appendChild(pop);

    pop.addEventListener('beforetoggle', (e) => {
      const ev = e as ToggleEvent;
      if (ev.newState === 'open') {
        filterOpenMask = excludedCatMask();
        filterAppliedExplicitly = false;
        pop!.innerHTML = filterPopoverBodyHtml();
        positionFilterPopoverFallback(pop!);
        document.querySelector('#filter-trigger-btn')?.classList.add('filter-open');
      }
    });

    pop.addEventListener('toggle', (e) => {
      const ev = e as ToggleEvent;
      if (ev.newState === 'closed') {
        document.querySelector('#filter-trigger-btn')?.classList.remove('filter-open');
        if (
          !filterAppliedExplicitly &&
          excludedCatMask() !== filterOpenMask &&
          view === section &&
          (section === 'front' || section === 'watched')
        ) {
          void loadCatalog(null, false, 1);
        }
        filterAppliedExplicitly = false;
      }
    });

    pop.addEventListener('click', (e) => {
      const btn = (e.target as HTMLElement | null)?.closest<HTMLButtonElement>('button');
      if (!btn) return;
      if (btn.dataset.filterCat) {
        const bit = Number(btn.dataset.filterCat);
        if (excludedCats.has(bit)) excludedCats.delete(bit);
        else excludedCats.add(bit);
        pop!.innerHTML = filterPopoverBodyHtml();
        syncFilterTriggerBadge();
        return;
      }
      if (btn.dataset.filterAction === 'reset') {
        excludedCats.clear();
        pop!.innerHTML = filterPopoverBodyHtml();
        syncFilterTriggerBadge();
        return;
      }
      if (btn.dataset.filterAction === 'apply') {
        filterAppliedExplicitly = true;
        try {
          pop!.hidePopover();
        } catch {
          // ignore
        }
        void loadCatalog(null, false, 1);
      }
    });
  }
  return pop;
}

function hideFilterPopoverIfOpen() {
  const pop = document.querySelector<HTMLDivElement>('#filter-popover');
  if (pop && pop.matches(':popover-open')) {
    filterAppliedExplicitly = true;
    try {
      pop.hidePopover();
    } catch {
      // ignore
    }
  }
}

// ---------- View Renderers ----------
function renderCards(items: Gallery[], eagerCount = 16, removableHistory = false): string {
  for (const g of items) indexGallery(g);
  return `<div class="gallery-grid">${items
    .map((item, idx) => {
      const entry = entries.get(item.url);
      const dl = downloads.get(item.gid);
      const imgUrl = item.cover ? thumbSrc(item.cover, item.url) : '';
      const loadAttr = idx < eagerCount ? 'loading="eager"' : 'loading="lazy"';
      const pct =
        entry && entry.page > 0 && item.pages > 0
          ? Math.min(100, Math.round((entry.page / item.pages) * 100))
          : 0;
      const cardBtn = `<button type="button" class="gallery-card" data-open="${esc(item.url)}">
        <span class="cover-plate">
          ${imgUrl ? `<img src="${esc(imgUrl)}" alt="" ${loadAttr} decoding="async" />` : icon('book', 26)}
          ${dl && dl.status === 'completed' ? `<span class="cover-offline-badge">已离线</span>` : ''}
          ${item.pages ? `<span class="cover-pill">${item.pages} 页</span>` : ''}
          ${pct > 0 ? `<span class="cover-progress-track"><span class="cover-progress-fill" style="width:${pct}%"></span></span>` : ''}
        </span>
        <span class="card-info">
          <span class="card-title" title="${esc(item.title)}">${esc(item.title)}</span>
          <span class="card-sub">
            <span class="card-cat-dot" style="background:${catColor(item.category)}"></span>
            <span>${esc(catLabel(item.category))}${item.language ? ` · ${esc(item.language)}` : ''}</span>
            ${item.rating > 0 ? `<span class="card-rating">${icon('star', 11)}<span>${item.rating.toFixed(1)}</span></span>` : ''}
          </span>
        </span>
      </button>`;
      if (!removableHistory) return cardBtn;
      return `<div class="gallery-card-wrap">
        ${cardBtn}
        <button type="button" class="card-remove-btn" data-remove-history="${esc(item.url)}" aria-label="从阅读历史移除 ${esc(item.title)}" title="移出阅读历史">${icon('close', 13)}</button>
      </div>`;
    })
    .join('')}</div>`;
}

function renderPagination(): string {
  if (!catalog) return '';
  const hasPrev = Boolean(catalog.previous) || currentPage > 1;
  const hasNext = Boolean(catalog.next);
  const totalPages = estimateTotalPages(catalog);
  if (!hasPrev && !hasNext && currentPage <= 1) return '';

  const numbers = buildPageNumbers(currentPage, totalPages, hasNext);
  const numButtons = numbers
    .map((item) => {
      if (item === '...') return `<span class="page-ellipsis" aria-hidden="true">…</span>`;
      const isCur = item === currentPage;
      return `<button type="button" class="page-btn${isCur ? ' active' : ''}" data-page-go="${item}"${isCur ? ' aria-current="page"' : ''}>${item}</button>`;
    })
    .join('');

  const canLast = Boolean(catalog.last) && hasNext && (totalPages === null || currentPage < totalPages);

  return `<nav class="pagination" aria-label="画廊分页">
    <button type="button" class="page-btn" data-action="page-first-cat"${currentPage <= 1 ? ' disabled' : ''} title="回到首页">${icon('first', 14)}<span>首页</span></button>
    <button type="button" class="page-btn icon-only" data-action="page-prev-cat"${!hasPrev ? ' disabled' : ''} aria-label="上一页" title="上一页">${icon('left', 15)}</button>
    ${numButtons}
    <button type="button" class="page-btn icon-only" data-action="page-next-cat"${!hasNext ? ' disabled' : ''} aria-label="下一页" title="下一页">${icon('right', 15)}</button>
    <button type="button" class="page-btn" data-action="page-last-cat"${!canLast ? ' disabled' : ''} title="前往尾页"><span>尾页</span>${icon('last', 14)}</button>
    <form id="page-jump-form" class="page-jump-form">
      <label class="page-jump-label" for="page-jump-input">跳至</label>
      <input id="page-jump-input" class="page-jump-input" name="page" type="number" min="1"${totalPages ? ` max="${totalPages}"` : ''} value="${currentPage}" aria-label="输入目标页码" />
      ${totalPages ? `<span class="page-jump-label">/ ${totalPages}</span>` : ''}
      <button type="submit" class="page-jump-go">前往</button>
    </form>
  </nav>`;
}

function renderCatalogView(): string {
  const pills: string[] = [];
  if (query) {
    pills.push(
      `<button type="button" class="filter-active-pill" data-action="clear-search" title="点击清除搜索"><span>搜索：${esc(query)}</span>${icon('close', 11)}</button>`,
    );
  }
  if ((section === 'front' || section === 'watched') && excludedCats.size > 0) {
    pills.push(
      `<button type="button" class="filter-active-pill" data-action="clear-cats" title="点击恢复全部分类"><span>已排除 ${excludedCats.size} 类</span>${icon('close', 11)}</button>`,
    );
  }

  const favSwitch =
    section === 'cloud_favorites'
      ? `<div class="segmented" role="tablist" aria-label="收藏来源">
          <button type="button" role="tab" aria-selected="true" class="seg-btn active" data-fav-tab="cloud_favorites">云端收藏</button>
          <button type="button" role="tab" aria-selected="false" class="seg-btn" data-fav-tab="favorites">本地收藏</button>
        </div>`
      : '';

  const showStrip = Boolean(favSwitch || pills.length > 0);
  const stripHtml = showStrip
    ? `<div class="view-strip">
        <div class="view-strip-meta">
          ${favSwitch}
          ${pills.join('')}
        </div>
        ${catalog?.total_results ? `<span class="view-strip-meta">${catalog.total_results.toLocaleString()} 部</span>` : ''}
      </div>`
    : '';

  if (section === 'cloud_favorites' && !session.logged_in) {
    return `${stripHtml}<div class="empty-state">
      <h2>登录后查看云端收藏</h2>
      <p>同步 E-Hentai 账号后，即可在这里按分类浏览、搜索并管理云端收藏夹。</p>
      <button type="button" class="btn prominent" data-action="open-settings">前往账号与设置</button>
    </div>`;
  }

  const folderBarHtml =
    section === 'cloud_favorites' && catalog && catalog.fav_folders.length > 0
      ? `<div class="fav-folder-bar" role="tablist" aria-label="云端收藏分类">
          <button type="button" role="tab" aria-selected="${cloudFavCat === null}" class="fav-folder-pill${cloudFavCat === null ? ' active' : ''}" data-fav-folder="all"><span>全部</span></button>
          ${catalog.fav_folders
            .map(
              (f) => `<button type="button" role="tab" aria-selected="${cloudFavCat === f.slot}" class="fav-folder-pill${cloudFavCat === f.slot ? ' active' : ''}" data-fav-folder="${f.slot}">
                <span class="card-cat-dot" style="background:${esc(f.color)}"></span>
                <span>${esc(f.name)}</span>
                <span class="fav-folder-count">${f.count}</span>
              </button>`,
            )
            .join('')}
        </div>`
      : '';

  if (loading && !catalog) {
    const skeletons = Array.from(
      { length: 15 },
      () => `<div class="gallery-card" aria-hidden="true"><div class="skel skel-plate"></div><div class="skel skel-line"></div><div class="skel skel-line-sm"></div></div>`,
    ).join('');
    return `${stripHtml}${folderBarHtml}<div class="gallery-grid" role="status" aria-label="正在加载画廊">${skeletons}</div>`;
  }
  if (errorText && !catalog) {
    return `${stripHtml}${folderBarHtml}<div class="empty-state">
      <h2>无法加载画廊</h2>
      <p>${esc(errorText)}</p>
      <div class="actions">
        <button type="button" class="btn prominent" data-action="refresh-catalog">重试</button>
        ${settings.site === 'private' || section === 'cloud_favorites' ? `<button type="button" class="btn" data-action="open-settings">打开账号设置</button>` : ''}
      </div>
    </div>`;
  }
  if (!catalog || catalog.galleries.length === 0) {
    return `${stripHtml}${folderBarHtml}<div class="empty-state">
      <h2>${section === 'cloud_favorites' ? '当前分类暂无云端收藏' : '没有找到匹配的画廊'}</h2>
      <p>${section === 'cloud_favorites' ? '在任意画廊详情页或右键菜单点击「云端收藏」即可同步到这里。' : '更换关键词、恢复已排除的分类，或直接粘贴画廊网址。'}</p>
    </div>`;
  }

  return `${stripHtml}${folderBarHtml}${renderCards(catalog.galleries)}${renderPagination()}`;
}

function renderDetailView(): string {
  if (loading && !detail) {
    return `<div class="centered-column detail-col"><div class="detail-hero" role="status" aria-label="正在加载画廊详情">
      <div class="skel skel-plate skel-cover-lg"></div>
      <div class="detail-copy">
        <div class="skel skel-h1"></div>
        <div class="skel skel-sub"></div>
        <div class="skel skel-meta"></div>
        <div class="actions skel-actions">
          <div class="skel skel-btn-lg"></div>
          <div class="skel skel-btn-md"></div>
          <div class="skel skel-btn-lg"></div>
        </div>
      </div>
    </div></div>`;
  }
  if (errorText && !detail) {
    return `<div class="empty-state">
      <h2>画廊打开失败</h2>
      <p>${esc(errorText)}</p>
      <button type="button" class="btn prominent" data-action="retry-detail">重试</button>
    </div>`;
  }
  if (!detail) return '';

  const d = detail;
  const g = d.gallery;
  const entry = entries.get(g.url);
  const dl = downloads.get(g.gid);
  const resumePage = entry && entry.page > 0 && entry.page <= d.total ? entry.page : 1;
  const coverUrl = g.cover ? thumbSrc(g.cover, g.url) : '';
  const previewsList = Object.values(d.previews).sort((a, b) => a.page - b.page);

  const dlButton = !dl
    ? `<button type="button" class="btn" data-action="start-download">${icon('download', 15)}<span>离线下载全本</span></button>`
    : dl.status === 'downloading'
      ? `<button type="button" class="btn" id="detail-dl-btn" data-action="pause-download" data-gid="${g.gid}">下载中 ${dl.completed}/${dl.total} · 暂停</button>`
      : dl.status === 'completed'
        ? `<button type="button" class="btn" disabled>${icon('check', 15)}<span>已离线保存 (${dl.total} 页)</span></button>`
        : `<button type="button" class="btn" data-action="start-download">${icon('download', 15)}<span>继续下载 (${dl.completed}/${dl.total})</span></button>`;

  const renderPreview = (item: PreviewItem, idx: number) => {
    let media = `<span class="preview-index">#${item.page}</span>`;
    if (item.thumb_url) {
      const tUrl = thumbSrc(item.thumb_url, g.url);
      if (item.sprite_x !== null && item.sprite_y !== null && item.width && item.height) {
        const scale = Math.min(100 / item.width, 144 / item.height, 1);
        const transformCss = scale < 1 ? `;transform:scale(${scale.toFixed(4)});flex:none` : '';
        media = `<div class="preview-sprite" style="width:${item.width}px;height:${item.height}px;background-image:url('${esc(tUrl)}');background-position:${item.sprite_x}px ${item.sprite_y}px${transformCss}"></div>`;
      } else {
        const loadAttr = idx < 20 ? 'loading="eager"' : 'loading="lazy"';
        media = `<img src="${esc(tUrl)}" alt="第 ${item.page} 页" ${loadAttr} decoding="async" />`;
      }
    }
    return `<button type="button" class="preview-tile" data-read-page="${item.page}">
      <span class="preview-box">${media}</span>
      <span class="preview-index">${item.page}</span>
    </button>`;
  };

  return `<div class="centered-column detail-col"><article class="detail-hero">
      <div class="detail-cover">
        ${coverUrl ? `<img src="${esc(coverUrl)}" alt="" fetchpriority="high" />` : ''}
      </div>
      <div class="detail-copy">
        <h1>${esc(g.title)}</h1>
        ${d.original_title && d.original_title !== g.title ? `<p class="detail-orig">${esc(d.original_title)}</p>` : ''}
        <div class="meta-strip">
          <span class="meta-cat"><span class="card-cat-dot" style="background:${catColor(g.category)}"></span><span>${esc(catLabel(g.category))}</span></span>
          ${g.language ? `<span>${esc(g.language)}</span>` : ''}
          <span>${d.total} 页</span>
          ${d.file_size ? `<span>${esc(d.file_size)}</span>` : ''}
          ${g.rating > 0 ? `<span class="meta-rating">${icon('star', 12)}<span>${g.rating.toFixed(2)}${d.rating_count ? ` (${esc(d.rating_count)})` : ''}</span></span>` : ''}
          ${d.favorited_count ? `<span>收藏 ${esc(d.favorited_count.replace(/\s*times$/i, ' 次'))}</span>` : ''}
          ${g.posted ? `<span>${esc(g.posted)}</span>` : ''}
          ${g.uploader ? `<span>上传者 <button type="button" class="meta-link" data-search-tag="uploader:&quot;${esc(g.uploader)}&quot;">${esc(g.uploader)}</button></span>` : ''}
        </div>
        <div class="actions detail-actions-primary">
          ${d.total > 0 ? `<button type="button" class="btn prominent" data-read-page="${resumePage}">${icon('book', 15)}<span>${resumePage > 1 ? `继续阅读 · 第 ${resumePage} 页` : '开始阅读'}</span></button>` : ''}
          <button type="button" class="btn${d.cloud_fav_slot !== null ? ' fav-active' : ''}" data-action="open-cloud-fav" title="${d.cloud_fav_slot !== null ? '管理云端收藏分类与备注' : '添加到 E-Hentai 云端收藏'}">${
            d.cloud_fav_slot !== null
              ? `<span class="card-cat-dot" style="background:${favSlotColor(d.cloud_fav_slot)}"></span><span>${esc(d.cloud_fav_name || '已云端收藏')}</span>`
              : `${icon('cloud', 15)}<span>云端收藏</span>`
          }</button>
          ${d.total > 0 ? dlButton : ''}
          ${d.total > 0 ? `<button type="button" class="btn" data-action="open-archive-modal" title="通过 E-Hentai 官方归档直接下载整本原图压缩包">${icon('archive', 14)}<span>官方原包</span></button>` : ''}
        </div>
        <div class="detail-actions-secondary">
          ${resumePage > 1 ? `<button type="button" class="btn plain" data-read-page="1">从第 1 页读</button>` : ''}
          <button type="button" class="btn plain${entry?.favorite ? ' fav-active' : ''}" data-action="toggle-favorite" title="仅保存在本机，支持离线查看">${icon('bookmark', 13)}<span>${entry?.favorite ? '已本地收藏' : '本地收藏'}</span></button>
          ${dl && dl.completed > 0 ? `<button type="button" class="btn plain" data-action="export-zip" data-gid="${g.gid}">${icon('archive', 13)}<span>导出压缩包</span></button>` : ''}
          <button type="button" class="btn plain" data-action="share-detail">${icon('share', 13)}<span>分享</span></button>
          <button type="button" class="btn plain" data-open-external="${esc(g.url)}">${icon('globe', 13)}<span>在浏览器打开</span></button>
        </div>
      </div>
    </article>

    ${d.tag_groups.length ? `<section class="detail-section">
      <div class="detail-section-head"><h2>标签</h2></div>
      <div class="tag-groups">
        ${d.tag_groups
          .map(
            (group) => `<div class="tag-group-row">
            <span class="tag-ns">${esc(group.label)}</span>
            <div class="tag-chips">
              ${group.tags
                .map((tag) => {
                  const full = group.namespace ? `${group.namespace}:"${tag}$"` : `"${tag}$"`;
                  return `<button type="button" class="tag-chip" data-search-tag="${esc(full)}">${esc(tag)}</button>`;
                })
                .join('')}
            </div>
          </div>`,
          )
          .join('')}
      </div>
    </section>` : ''}

    <section class="detail-section">
      <div class="detail-section-head">
        <h2>预览（第 ${d.current_overview_page + 1} / ${Math.max(1, d.total_overview_pages)} 组${loading ? ' · 加载中…' : ''}）</h2>
        <div class="actions">
          ${d.current_overview_page > 0 ? `<button type="button" class="btn" data-overview-page="${d.current_overview_page - 1}">上一组</button>` : ''}
          ${d.current_overview_page + 1 < d.total_overview_pages ? `<button type="button" class="btn" data-overview-page="${d.current_overview_page + 1}">下一组</button>` : ''}
        </div>
      </div>
      <div class="preview-grid">${previewsList.map(renderPreview).join('')}</div>
    </section></div>`;
}

const LOCAL_PAGE_SIZE = 60;
let localFavPage = 1;
let localHistoryPage = 1;

function renderLocalPagination(kind: 'favorites' | 'history', page: number, totalPages: number): string {
  if (totalPages <= 1) return '';
  const numbers = buildPageNumbers(page, totalPages, page < totalPages);
  const numButtons = numbers
    .map((item) => {
      if (item === '...') return `<span class="page-ellipsis" aria-hidden="true">…</span>`;
      const isCur = item === page;
      return `<button type="button" class="page-btn${isCur ? ' active' : ''}" data-local-kind="${kind}" data-local-page="${item}"${isCur ? ' aria-current="page"' : ''}>${item}</button>`;
    })
    .join('');

  return `<nav class="pagination" aria-label="本地列表分页">
    <button type="button" class="page-btn" data-local-kind="${kind}" data-local-page="1"${page <= 1 ? ' disabled' : ''} title="回到首页">${icon('first', 14)}<span>首页</span></button>
    <button type="button" class="page-btn icon-only" data-local-kind="${kind}" data-local-page="${Math.max(1, page - 1)}"${page <= 1 ? ' disabled' : ''} aria-label="上一页" title="上一页">${icon('left', 15)}</button>
    ${numButtons}
    <button type="button" class="page-btn icon-only" data-local-kind="${kind}" data-local-page="${Math.min(totalPages, page + 1)}"${page >= totalPages ? ' disabled' : ''} aria-label="下一页" title="下一页">${icon('right', 15)}</button>
    <button type="button" class="page-btn" data-local-kind="${kind}" data-local-page="${totalPages}"${page >= totalPages ? ' disabled' : ''} title="前往尾页"><span>尾页</span>${icon('last', 14)}</button>
  </nav>`;
}

function renderLocalCollection(kind: 'favorites' | 'history'): string {
  const list = [...entries.values()]
    .filter((e) => (kind === 'favorites' ? e.favorite : e.page > 0))
    .sort((a, b) => b.visited - a.visited);

  const totalPages = Math.max(1, Math.ceil(list.length / LOCAL_PAGE_SIZE));
  let page = kind === 'favorites' ? localFavPage : localHistoryPage;
  page = Math.min(Math.max(1, page), totalPages);
  if (kind === 'favorites') localFavPage = page;
  else localHistoryPage = page;

  const pageSlice = list.slice((page - 1) * LOCAL_PAGE_SIZE, page * LOCAL_PAGE_SIZE);
  const pageHint = totalPages > 1 ? ` · 第 ${page}/${totalPages} 页` : '';

  const stripHtml =
    kind === 'favorites'
      ? `<div class="view-strip">
          <div class="segmented" role="tablist" aria-label="收藏来源">
            <button type="button" role="tab" aria-selected="false" class="seg-btn" data-fav-tab="cloud_favorites">云端收藏</button>
            <button type="button" role="tab" aria-selected="true" class="seg-btn active" data-fav-tab="favorites">本地收藏</button>
          </div>
          <span class="view-strip-meta">共 ${list.length.toLocaleString()} 部${pageHint}</span>
        </div>`
      : list.length > 0
        ? `<div class="view-strip">
            <span class="view-strip-meta">共 ${list.length.toLocaleString()} 条记录${pageHint}</span>
            <button type="button" class="btn destructive ${armedDestructive === 'clear-history' ? 'armed' : ''}" data-action="clear-history">${icon('trash', 14)}<span>${
              armedDestructive === 'clear-history' ? '确认清空历史？' : '清空历史'
            }</span></button>
          </div>`
        : '';

  if (!list.length) {
    return `${stripHtml}<div class="empty-state">
      <h2>${kind === 'favorites' ? '暂无本地收藏' : '暂无阅读记录'}</h2>
      <p>${kind === 'favorites' ? '在画廊详情页或右键菜单点击「加入收藏」即可保存到这里。' : '开始阅读后，进度会自动保存在这里。'}</p>
      <button type="button" class="btn prominent" data-nav="front">浏览首页画廊</button>
    </div>`;
  }
  return `${stripHtml}${renderCards(pageSlice.map((e) => e.gallery), 16, kind === 'history')}${renderLocalPagination(kind, page, totalPages)}`;
}

const DL_STATUS_MAP: Record<string, string> = {
  downloading: '正在下载',
  completed: '已完成',
  paused: '已暂停',
  failed: '下载失败',
  queued: '排队中',
};

function renderDownloadStatusInner(item: DownloadItem, pct: number): string {
  const canArchiveRecover =
    item.status === 'failed' && /509|配额|限流|降级/.test(item.error);
  return `<span class="download-status-text">${esc(DL_STATUS_MAP[item.status] ?? item.status)} · ${item.completed}/${item.total} 页 (${pct}%)</span>${
    item.error ? `<span class="download-err-text" title="${esc(item.error)}">${esc(item.error)}</span>` : ''
  }${
    canArchiveRecover
      ? `<button type="button" class="inline-recovery-btn" data-action="dl-open-archive" data-gid="${item.gallery.gid}">改下官方原包 →</button>`
      : ''
  }`;
}

function renderDownloadsView(): string {
  const list = [...downloads.values()].sort((a, b) => b.updated_at - a.updated_at);
  if (!list.length) {
    return `<div class="centered-column wide"><div class="empty-state">
      <h2>暂无离线下载</h2>
      <p>在画廊详情页或右键菜单点击「离线下载全本」，即可离线阅读或导出压缩包。</p>
      <button type="button" class="btn prominent" data-nav="front">浏览画廊</button>
    </div></div>`;
  }

  const activeCount = list.filter((d) => d.status === 'downloading').length;
  const doneCount = list.filter((d) => d.status === 'completed').length;
  const summaryText =
    activeCount > 0
      ? `下载中 ${activeCount} · 已完成 ${doneCount} · 共 ${list.length} 项`
      : `已完成 ${doneCount} · 共 ${list.length} 项`;

  return `<div class="centered-column wide">
    <div class="view-strip">
      <span class="view-strip-meta" id="dl-summary-text">${summaryText}</span>
    </div>
    <div class="download-list">${list
      .map((item) => {
        indexGallery(item.gallery);
        const pct = item.total > 0 ? Math.min(100, Math.round((item.completed / item.total) * 100)) : 0;
        const cov = item.gallery.cover ? thumbSrc(item.gallery.cover, item.gallery.url) : '';
        const armed = armedDestructive === `del-${item.gallery.gid}`;
        const slot3 =
          item.status === 'downloading'
            ? `<button type="button" class="dl-slot-btn" data-action="pause-download" data-gid="${item.gallery.gid}" aria-label="暂停下载" title="暂停下载">${icon('pause', 13)}</button>`
            : item.status === 'completed'
              ? `<span class="dl-done-slot" title="已完成离线下载" aria-label="已完成">${icon('check', 14)}</span>`
              : `<button type="button" class="dl-slot-btn" data-action="resume-download" data-gid="${item.gallery.gid}" aria-label="继续下载" title="继续下载">${icon('play', 13)}</button>`;

        const fillState =
          item.status === 'completed' ? ' done' : item.status === 'failed' ? ' danger' : '';

        return `<div class="download-row" data-dl-gid="${item.gallery.gid}">
          <div class="download-thumb">${cov ? `<img src="${esc(cov)}" alt="" loading="lazy" />` : ''}</div>
          <div class="download-meta">
            <div class="download-title" title="${esc(item.gallery.title)}">${esc(item.gallery.title)}</div>
            <div class="progress-bar"><div class="progress-bar-fill${fillState}" style="width:${pct}%"></div></div>
            <div class="download-status-line">${renderDownloadStatusInner(item, pct)}</div>
          </div>
          <div class="download-actions">
            <button type="button" class="btn prominent" data-action="read-offline" data-gid="${item.gallery.gid}"${item.completed > 0 ? '' : ' disabled'}>${icon('book', 13)}<span>阅读</span></button>
            <button type="button" class="btn" data-action="export-zip" data-gid="${item.gallery.gid}"${item.completed > 0 ? '' : ' disabled'}>${icon('archive', 13)}<span>导出</span></button>
            ${slot3}
            <button type="button" class="dl-slot-btn" data-open="${esc(item.gallery.url)}" aria-label="画廊详情" title="查看详情">${icon('info', 14)}</button>
            <button type="button" class="dl-slot-btn danger${armed ? ' armed' : ''}" data-action="delete-download" data-gid="${item.gallery.gid}" aria-label="${armed ? '再次点击确认删除' : '删除离线文件'}" title="${armed ? '再次点击确认删除' : '删除'}">${icon(armed ? 'check' : 'trash', 14)}</button>
          </div>
        </div>`;
      })
      .join('')}</div>
  </div>`;
}

function renderSettingsView(): string {
  const noticeHtml = settingsNotice
    ? `<div class="callout ${settingsNotice.kind}" role="status">${icon(settingsNotice.kind === 'ok' ? 'check' : 'alert', 16)}<span>${esc(settingsNotice.text)}</span></div>`
    : '';

  const ehBadge = session.logged_in
    ? `<span class="status-badge ok">${icon('check', 13)}<span>ID ${esc(session.member_id)}</span></span>`
    : `<span class="status-badge off">未登录</span>`;
  const exBadge =
    session.ex_status === 'unlocked'
      ? `<span class="status-badge ok">${icon('check', 13)}<span>已解锁 (${esc(session.igneous_preview)})</span></span>`
      : session.ex_status === 'mystery'
        ? `<span class="status-badge warn">${icon('alert', 13)}<span>IP 受限</span></span>`
        : `<span class="status-badge off">未解锁</span>`;

  const syncGuide = browserSync
    ? `<div class="sync-band">
        <div class="row-copy">
          <span class="row-title">已在默认浏览器打开 E-Hentai（端口 ${browserSync.port}）</span>
          <span class="row-desc">拖动书签到书签栏点一下，或按 <code>F12</code> 在控制台粘贴下方指令回车即可同步：</span>
        </div>
        <div class="actions">
          <button type="button" class="btn prominent" data-action="copy-sync-snippet">${icon('copy', 14)}<span>复制同步指令</span></button>
          <a class="bookmarklet-pill" href="${esc(browserSync.bookmarklet)}" title="拖动到浏览器书签栏">${icon('bookmark', 14)}<span>拖到书签栏同步</span></a>
          <button type="button" class="btn plain" data-action="stop-browser-sync">取消</button>
        </div>
      </div>`
    : '';

  return `<div class="centered-column">
  <div class="settings-wrap">
    ${noticeHtml}

    <section class="group-section">
      <div class="group-label">账号与里站</div>
      <div class="inset-card">
        <div class="inset-row">
          <div class="row-copy">
            <span class="row-title">E-Hentai 表站</span>
            <span class="row-desc">解锁云端收藏、关注列表与更高图片配额</span>
          </div>
          ${ehBadge}
        </div>
        <div class="inset-row">
          <div class="row-copy">
            <span class="row-title">ExHentai 里站</span>
            <span class="row-desc">${esc(session.ex_message || '使用清洁代理节点点击刷新即可自动获取 igneous')}</span>
          </div>
          ${exBadge}
        </div>
        ${session.logged_in ? `<div id="quota-row" class="inset-row column">${renderQuotaRowInner()}</div>` : ''}
        <div class="inset-row">
          <div class="row-copy">
            <span class="row-title">账号同步</span>
            <span class="row-desc">复用默认浏览器登录态，或内置登录 / 粘贴 Cookie</span>
          </div>
          <div class="actions">
            ${
              session.logged_in
                ? `<button type="button" class="btn prominent" data-action="refresh-igneous">${icon('refresh', 14)}<span>刷新里站通行证</span></button>
                   <button type="button" class="btn" data-action="start-browser-sync">重新同步</button>
                   <button type="button" class="btn destructive" data-action="logout">退出登录</button>`
                : `<button type="button" class="btn prominent" data-action="start-browser-sync">${icon('globe', 14)}<span>浏览器同步</span></button>
                   <button type="button" class="btn" data-action="open-login">内置登录</button>
                   <button type="button" class="btn" data-action="open-cookie-modal">粘贴 Cookie</button>`
            }
          </div>
        </div>
        ${syncGuide}
      </div>
    </section>

    <form id="settings-all-form" class="settings-stack">
      <section class="group-section">
        <div class="group-label">外观与阅读</div>
        <div class="inset-card">
          <div class="inset-row">
            <div class="row-copy">
              <span class="row-title">外观主题</span>
              <span class="row-desc">跟随 Windows 系统或固定浅色 / 深色</span>
            </div>
            <div class="segmented" role="group" aria-label="外观主题">
              <button type="button" class="seg-btn ${settings.theme === 'system' ? 'active' : ''}" aria-pressed="${settings.theme === 'system'}" data-theme-choice="system">跟随系统</button>
              <button type="button" class="seg-btn ${settings.theme === 'light' ? 'active' : ''}" aria-pressed="${settings.theme === 'light'}" data-theme-choice="light">浅色</button>
              <button type="button" class="seg-btn ${settings.theme === 'dark' ? 'active' : ''}" aria-pressed="${settings.theme === 'dark'}" data-theme-choice="dark">深色</button>
            </div>
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <span class="row-title">图片画质与原图保护</span>
              <span class="row-desc" id="quality-desc">${esc(imageQualityDesc(settings.image_quality))}</span>
            </div>
            <div class="segmented" role="group" aria-label="图片画质">
              <button type="button" class="seg-btn ${settings.image_quality === 'standard' ? 'active' : ''}" aria-pressed="${settings.image_quality === 'standard'}" data-quality-choice="standard">标准</button>
              <button type="button" class="seg-btn ${settings.image_quality === 'prefer_original' ? 'active' : ''}" aria-pressed="${settings.image_quality === 'prefer_original'}" data-quality-choice="prefer_original">优先原图</button>
              <button type="button" class="seg-btn ${settings.image_quality === 'strict_original' ? 'active' : ''}" aria-pressed="${settings.image_quality === 'strict_original'}" data-quality-choice="strict_original">严格原图</button>
            </div>
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <label class="row-title" for="s-reader-mode">默认阅读与缩放</label>
              <span class="row-desc">阅读器顶部胶囊内也可随时切换</span>
            </div>
            <div class="actions">
              <select id="s-reader-mode" name="reader_mode" class="ui-select w-md">
                <option value="single" ${settings.reader_mode === 'single' ? 'selected' : ''}>单页</option>
                <option value="double-rtl" ${settings.reader_mode === 'double-rtl' ? 'selected' : ''}>双页 · 日漫</option>
                <option value="double-ltr" ${settings.reader_mode === 'double-ltr' ? 'selected' : ''}>双页 · 左至右</option>
                <option value="webtoon" ${settings.reader_mode === 'webtoon' ? 'selected' : ''}>条漫长图</option>
              </select>
              <select id="s-fit-mode" name="fit_mode" class="ui-select w-sm">
                <option value="contain" ${settings.fit_mode === 'contain' ? 'selected' : ''}>适应窗口</option>
                <option value="width" ${settings.fit_mode === 'width' ? 'selected' : ''}>适应宽度</option>
                <option value="original" ${settings.fit_mode === 'original' ? 'selected' : ''}>原始尺寸</option>
              </select>
            </div>
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <label class="row-title" for="s-proxy">自定义代理</label>
              <span class="row-desc">留空跟随系统代理 / TUN，支持 HTTP 与 SOCKS5</span>
            </div>
            <input id="s-proxy" name="proxy_url" class="field-control" type="text" placeholder="http://127.0.0.1:7890" value="${esc(settings.proxy_url)}" />
          </div>
        </div>
      </section>

      <section class="group-section">
        <div class="group-label">缓存与性能</div>
        <div class="inset-card">
          <div class="inset-row">
            <div class="row-copy">
              <label class="row-title" for="s-meta-ttl">列表与详情缓存</label>
              <span class="row-desc">减少重复请求，点顶部刷新可强制拉取最新</span>
            </div>
            <select id="s-meta-ttl" name="meta_cache_minutes" class="ui-select w-md">
              <option value="5" ${settings.meta_cache_minutes === 5 ? 'selected' : ''}>5 分钟</option>
              <option value="15" ${settings.meta_cache_minutes === 15 ? 'selected' : ''}>15 分钟（推荐）</option>
              <option value="30" ${settings.meta_cache_minutes === 30 ? 'selected' : ''}>30 分钟</option>
              <option value="60" ${settings.meta_cache_minutes === 60 ? 'selected' : ''}>60 分钟</option>
            </select>
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <label class="row-title" for="s-disk-cap">磁盘缓存上限</label>
              <span class="row-desc">超限时自动 LRU 清理，不影响离线下载</span>
            </div>
            <select id="s-disk-cap" name="cache_limit_mb" class="ui-select w-md">
              <option value="256" ${settings.cache_limit_mb === 256 ? 'selected' : ''}>256 MB</option>
              <option value="512" ${settings.cache_limit_mb === 512 ? 'selected' : ''}>512 MB</option>
              <option value="1024" ${settings.cache_limit_mb === 1024 ? 'selected' : ''}>1 GB（推荐）</option>
              <option value="2048" ${settings.cache_limit_mb === 2048 ? 'selected' : ''}>2 GB</option>
              <option value="4096" ${settings.cache_limit_mb === 4096 ? 'selected' : ''}>4 GB</option>
            </select>
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <label class="row-title" for="s-mem-cap">内存缓存上限</label>
              <span class="row-desc">封面与阅读页热缓存，二次访问即开</span>
            </div>
            <select id="s-mem-cap" name="mem_cache_mb" class="ui-select w-md">
              <option value="64" ${settings.mem_cache_mb === 64 ? 'selected' : ''}>64 MB（省内存）</option>
              <option value="96" ${settings.mem_cache_mb === 96 ? 'selected' : ''}>96 MB（推荐）</option>
              <option value="192" ${settings.mem_cache_mb === 192 ? 'selected' : ''}>192 MB（流畅）</option>
            </select>
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <label class="row-title" for="s-preload">预加载页数 / 并发数</label>
              <span class="row-desc">阅读翻页预热与离线下载并发拉取</span>
            </div>
            <div class="actions">
              <input id="s-preload" name="preload_count" class="field-control narrow" type="number" min="0" max="15" value="${settings.preload_count}" aria-label="预加载页数" title="预加载页数 (0-15)" />
              <input id="s-conc" name="concurrency" class="field-control narrow" type="number" min="1" max="10" value="${settings.concurrency}" aria-label="并发线程数" title="并发线程数 (1-10)" />
            </div>
          </div>
          ${(() => {
            const limitBytes = Math.max(1, settings.cache_limit_mb) * 1024 * 1024;
            const diskPct = Math.min(100, Math.round((cacheStatsData.disk_bytes / limitBytes) * 100));
            return `<div class="inset-row column">
              <div class="cache-meter-head">
                <span class="row-title">缓存占用</span>
                <span id="cache-meter-nums" class="cache-meter-nums">磁盘 ${formatBytes(cacheStatsData.disk_bytes)} / ${settings.cache_limit_mb >= 1024 ? `${(settings.cache_limit_mb / 1024).toFixed(0)} GB` : `${settings.cache_limit_mb} MB`}（${cacheStatsData.disk_files} 项） · 内存 ${formatBytes(cacheStatsData.memory_bytes)} / ${settings.mem_cache_mb} MB</span>
              </div>
              <div id="cache-meter-bar" class="progress-bar" role="progressbar" aria-label="磁盘缓存占比" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${diskPct}">
                <div id="cache-meter-fill" class="progress-bar-fill" style="width:${diskPct}%"></div>
              </div>
              <div class="actions actions-end">
                <button type="button" class="btn" data-action="prune-cache">按上限整理</button>
                <button type="button" class="btn ${armedDestructive === 'clear-cache' ? 'destructive armed' : ''}" data-action="clear-cache">${
                  armedDestructive === 'clear-cache' ? '确认清空？' : '清空缓存'
                }</button>
              </div>
            </div>`;
          })()}
        </div>
      </section>

      <div class="settings-footer">
        <button type="submit" class="btn prominent">保存设置</button>
      </div>
    </form>

    ${(() => {
      const curVer = updateInfo?.current_version || APP_VERSION;
      const hasNew = Boolean(updateInfo?.has_update);
      const statusBadge = updateChecking
        ? `<span class="status-badge off">检查中…</span>`
        : hasNew && updateInfo
          ? `<span class="status-badge accent">新版本 v${esc(updateInfo.latest_version)}</span>`
          : updateInfo && !updateError
            ? `<span class="status-badge ok">${icon('check', 12)}<span>已是最新</span></span>`
            : '';

      const verDesc = updateInstalling
        ? esc(updateProgress?.message || '正在下载更新包…')
        : hasNew && updateInfo
          ? `发现新版 v${esc(updateInfo.latest_version)}${updateInfo.asset_size > 0 ? ` · ${formatBytes(updateInfo.asset_size)}` : ''} · 自动原地替换并重启`
          : updateInfo && !updateError
            ? '当前已是 GitHub 最新发布版本'
            : '绿色单文件版，支持自动检测并一键原地更新';

      const updateActions = updateInstalling
        ? `<button type="button" class="btn prominent" disabled>正在更新…</button>`
        : hasNew && updateInfo?.download_url
          ? `<button type="button" class="btn prominent" data-action="install-update">${icon('download', 14)}<span>立即更新并重启</span></button>
             <button type="button" class="btn plain" data-open-external="${esc(updateInfo.release_url)}">发布页</button>`
          : `<button type="button" class="btn" data-action="check-update"${updateChecking ? ' disabled' : ''}>${icon('refresh', 14)}<span>${updateChecking ? '检查中…' : '检查更新'}</span></button>`;

      let updateBand = '';
      if (updateInstalling) {
        const pct = updateProgress?.percent ?? 0;
        const nums =
          updateProgress && updateProgress.total > 0
            ? `${formatBytes(updateProgress.downloaded)} / ${formatBytes(updateProgress.total)} (${pct}%)`
            : `${pct}%`;
        updateBand = `<div class="sync-band">
          <div class="update-progress-head">
            <strong id="update-progress-msg">${esc(updateProgress?.message || '正在准备下载…')}</strong>
            <span id="update-progress-nums">${esc(nums)}</span>
          </div>
          <div class="progress-bar" role="progressbar" aria-label="更新下载进度" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${pct}">
            <div id="update-progress-fill" class="progress-bar-fill${updateProgress?.stage === 'installing' ? ' done' : ''}" style="width:${pct}%"></div>
          </div>
        </div>`;
      } else if (updateError) {
        updateBand = `<div class="sync-band">
          <div class="update-err-row">
            <span>${esc(updateError)}</span>
            <button type="button" class="btn" data-action="check-update">重试</button>
          </div>
        </div>`;
      } else if (hasNew && updateInfo?.release_notes) {
        updateBand = `<div class="sync-band">
          <div class="row-copy">
            <span class="row-title">v${esc(updateInfo.latest_version)} 更新内容</span>
          </div>
          <pre class="update-notes">${esc(updateInfo.release_notes)}</pre>
        </div>`;
      }

      return `<section id="update-section" class="group-section">
        <div class="group-label">软件更新</div>
        <div class="inset-card">
          <div class="inset-row">
            <div class="row-copy">
              <span class="row-title">启动时自动检测更新</span>
              <span class="row-desc">后台静默查询 GitHub 新版本，不影响启动速度</span>
            </div>
            <div class="segmented" role="group" aria-label="启动时自动检测更新">
              <button type="button" class="seg-btn ${settings.auto_check_updates ? 'active' : ''}" aria-pressed="${settings.auto_check_updates}" data-auto-update="true">开启</button>
              <button type="button" class="seg-btn ${!settings.auto_check_updates ? 'active' : ''}" aria-pressed="${!settings.auto_check_updates}" data-auto-update="false">关闭</button>
            </div>
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <span class="row-title-line">
                <span class="row-title">当前版本 v${esc(curVer)}</span>
                ${statusBadge}
              </span>
              <span class="row-desc">${verDesc}</span>
            </div>
            <div class="actions">${updateActions}</div>
          </div>
          ${updateBand}
        </div>
      </section>`;
    })()}
  </div></div>

  <dialog id="cookie-modal" closedby="any" aria-labelledby="cookie-modal-title">
    <h1 id="cookie-modal-title">粘贴浏览器 Cookie</h1>
    <p class="row-desc">粘贴整条 <code>document.cookie</code> 或填写字段；若省略 <code>igneous</code> 将自动向里站干净申请。</p>
    <div id="cookie-modal-error" class="modal-error" role="alert" aria-live="assertive"></div>
    <form id="cookie-import-form" class="modal-form">
      <div class="modal-field">
        <label for="c-raw">整行粘贴（推荐）</label>
        <textarea id="c-raw" name="raw" rows="2" autofocus placeholder="ipb_member_id=...; ipb_pass_hash=...; igneous=..."></textarea>
      </div>
      <div class="modal-field"><label for="c-id">ipb_member_id</label><input id="c-id" name="memberId" type="text" autocomplete="off" /></div>
      <div class="modal-field">
        <label for="c-hash">ipb_pass_hash</label>
        <div class="password-wrap">
          <input id="c-hash" name="passHash" type="password" autocomplete="off" />
          <button type="button" class="password-toggle" data-action="toggle-pass-vis" aria-label="显示或隐藏 pass_hash" aria-pressed="false">${icon('eye', 15)}</button>
        </div>
      </div>
      <div class="modal-field"><label for="c-ig">igneous（可留空自动申请）</label><input id="c-ig" name="igneous" type="text" autocomplete="off" /></div>
      <div class="actions modal-form-actions">
        <button type="button" class="btn" data-action="close-cookie-modal">取消</button>
        <button type="submit" class="btn prominent" id="cookie-submit-btn">验证并保存</button>
      </div>
    </form>
  </dialog>`;
}

function attachDialogBackdropFallback(
  dialog: HTMLDialogElement,
  canClose: () => boolean = () => true,
) {
  if ('closedBy' in HTMLDialogElement.prototype) return;
  const outside = (e: PointerEvent) => {
    const r = dialog.getBoundingClientRect();
    return e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom;
  };
  let pressedOutside = false;
  dialog.addEventListener('pointerdown', (e) => {
    pressedOutside = outside(e);
  });
  dialog.addEventListener('pointerup', (e) => {
    if (pressedOutside && outside(e) && canClose()) dialog.close();
  });
}

function wireDialogFallbacks() {
  const dialog = document.querySelector<HTMLDialogElement>('#cookie-modal');
  if (!dialog) return;
  dialog.addEventListener('close', () => {
    dialog.returnValue = '';
    const errBox = document.querySelector('#cookie-modal-error');
    if (errBox) errBox.textContent = '';
    if (modalReturnFocusSelector) {
      const target = document.querySelector<HTMLElement>(modalReturnFocusSelector);
      modalReturnFocusSelector = null;
      target?.focus();
    }
  });
  attachDialogBackdropFallback(dialog);
}

function wireSmoothImages(container: ParentNode) {
  container.querySelectorAll<HTMLImageElement>('img').forEach((img) => {
    if (img.complete && img.naturalWidth > 0) {
      img.classList.add('img-ready');
    } else {
      img.addEventListener('load', () => img.classList.add('img-ready'), { once: true });
      img.addEventListener('error', () => img.classList.add('img-ready'), { once: true });
    }
  });
}

function toggleSidebarInPlace() {
  sidebarCollapsed = !sidebarCollapsed;
  const shell = document.querySelector('.app-shell');
  if (!shell) {
    renderShell(false, false);
    return;
  }
  shell.classList.toggle('sidebar-collapsed', sidebarCollapsed);
  const btn = shell.querySelector<HTMLButtonElement>('[data-action="toggle-sidebar"]');
  if (btn) btn.setAttribute('aria-expanded', String(!sidebarCollapsed));
}

function syncSiteUiInPlace() {
  document.querySelectorAll<HTMLButtonElement>('[data-site]').forEach((el) => {
    const active = el.dataset.site === settings.site;
    el.classList.toggle('active', active);
    el.setAttribute('aria-pressed', String(active));
  });
}

function syncThemeUiInPlace() {
  const tm = themeButtonMeta();
  const btn = document.querySelector<HTMLButtonElement>('[data-action="cycle-theme"]');
  if (btn) {
    btn.setAttribute('aria-label', tm.label);
    btn.title = tm.title;
    btn.innerHTML = icon(tm.iconName, 15);
  }
  document.querySelectorAll<HTMLButtonElement>('[data-theme-choice]').forEach((el) => {
    const active = el.dataset.themeChoice === settings.theme;
    el.classList.toggle('active', active);
    el.setAttribute('aria-pressed', String(active));
  });
}

function syncWindowControlsInPlace() {
  const btns = document.querySelectorAll<HTMLButtonElement>('[data-action="win-max"]');
  btns.forEach((btn) => {
    btn.innerHTML = icon(winMaximized ? 'winRestore' : 'winMax', 13);
    btn.title = winMaximized ? '向下还原' : '最大化';
    btn.setAttribute('aria-label', winMaximized ? '向下还原窗口' : '最大化窗口');
  });
}

function syncSidebarDownloadBadge() {
  const activeCount = [...downloads.values()].filter((d) => d.status === 'downloading').length;
  const navBtn = document.querySelector<HTMLButtonElement>('.nav-item[data-nav="downloads"]');
  if (!navBtn) return;
  const existing = navBtn.querySelector('.nav-count');
  if (activeCount > 0) {
    if (existing) existing.textContent = String(activeCount);
    else {
      const badge = document.createElement('span');
      badge.className = 'nav-count';
      badge.textContent = String(activeCount);
      navBtn.appendChild(badge);
    }
  } else {
    existing?.remove();
  }
}

function syncSidebarUpdateDot() {
  const gear = document.querySelector<HTMLSpanElement>('.account-gear');
  if (!gear) return;
  const existing = gear.querySelector('.update-dot');
  if (updateInfo?.has_update) {
    if (!existing) {
      const dot = document.createElement('span');
      dot.className = 'update-dot';
      dot.setAttribute('aria-hidden', 'true');
      gear.appendChild(dot);
    }
  } else {
    existing?.remove();
  }
}

function syncAutoUpdateUiInPlace() {
  document.querySelectorAll<HTMLButtonElement>('[data-auto-update]').forEach((el) => {
    const active = (el.dataset.autoUpdate === 'true') === settings.auto_check_updates;
    el.classList.toggle('active', active);
    el.setAttribute('aria-pressed', String(active));
  });
}

function patchUpdateProgressInPlace(ev: UpdateProgressEvent) {
  const fill = document.querySelector<HTMLDivElement>('#update-progress-fill');
  const msg = document.querySelector<HTMLElement>('#update-progress-msg');
  const nums = document.querySelector<HTMLElement>('#update-progress-nums');
  if (!fill || !msg || !nums) {
    if (view === 'settings') renderShell(false, false);
    return;
  }
  fill.style.width = `${ev.percent}%`;
  fill.classList.toggle('done', ev.stage === 'installing');
  msg.textContent = ev.message;
  nums.textContent =
    ev.total > 0
      ? `${formatBytes(ev.downloaded)} / ${formatBytes(ev.total)} (${ev.percent}%)`
      : `${ev.percent}%`;
}

async function runUpdateCheck(silent = false) {
  if (updateChecking || updateInstalling) return;
  updateChecking = true;
  if (!silent) {
    updateError = '';
    if (view === 'settings') renderShell(false, false);
  }
  try {
    const info = await api.checkUpdate();
    updateInfo = info;
    updateError = '';
    syncSidebarUpdateDot();
    if (info.has_update) {
      if (silent) {
        showStatus(
          `发现新版本 v${info.latest_version}`,
          {
            label: '前往更新',
            onClick: () => {
              openSettingsPage();
              window.setTimeout(() => {
                document.querySelector('#update-section')?.scrollIntoView({ behavior: 'smooth', block: 'center' });
              }, 80);
            },
          },
          7000,
        );
      } else {
        showStatus(`发现新版本 v${info.latest_version}，点击「立即更新并重启」即可自动完成。`);
      }
    } else if (!silent) {
      showStatus(`当前 v${info.current_version} 已是最新版本。`);
    }
  } catch (e) {
    if (!silent) {
      updateError = errMsg(e);
    }
  } finally {
    updateChecking = false;
    const cookieOpen = document.querySelector<HTMLDialogElement>('#cookie-modal')?.open === true;
    if (view === 'settings' && !cookieOpen && (!silent || updateInfo?.has_update)) {
      renderShell(false, false);
    }
  }
}

async function runUpdateInstall() {
  if (!updateInfo || !updateInfo.has_update || !updateInfo.download_url || updateInstalling) return;
  updateInstalling = true;
  updateError = '';
  updateProgress = {
    stage: 'downloading',
    downloaded: 0,
    total: updateInfo.asset_size,
    percent: 0,
    message: '正在连接下载服务器…',
  };
  if (view === 'settings') renderShell(false, false);
  try {
    await api.installUpdate({
      downloadUrl: updateInfo.download_url,
      version: updateInfo.latest_version,
      expectedSize: updateInfo.asset_size,
    });
    showStatus('新版本下载校验完成，即将自动替换并重启…', null, 6000);
  } catch (e) {
    updateInstalling = false;
    updateProgress = null;
    updateError = errMsg(e);
    showStatus(updateError);
    if (view === 'settings') renderShell(false, false);
  }
}

function defaultCloudFavSlots(): CloudFavSlot[] {
  if (cloudFavSlotsCache && cloudFavSlotsCache.length === 10) return cloudFavSlotsCache;
  return Array.from({ length: 10 }, (_, i) => ({
    slot: i,
    name: `Favorites ${i}`,
    color: favSlotColor(i),
  }));
}

function ensureCloudFavDialog(): HTMLDialogElement {
  let dialog = document.querySelector<HTMLDialogElement>('#cloud-fav-modal');
  if (!dialog) {
    dialog = document.createElement('dialog');
    dialog.id = 'cloud-fav-modal';
    dialog.setAttribute('closedby', 'any');
    dialog.setAttribute('aria-labelledby', 'cloud-fav-title');
    document.body.appendChild(dialog);

    dialog.addEventListener('cancel', (e) => {
      if (cloudFavDialog?.saving) e.preventDefault();
    });

    dialog.addEventListener('close', () => {
      const opener = cloudFavDialog?.opener ?? null;
      cloudFavDialog = null;
      if (opener && opener.isConnected) opener.focus({ preventScroll: true });
    });

    attachDialogBackdropFallback(dialog, () => !cloudFavDialog?.saving);

    dialog.addEventListener('click', (e) => {
      const btn = (e.target as HTMLElement | null)?.closest<HTMLButtonElement>('button');
      if (!btn || !cloudFavDialog || cloudFavDialog.saving) return;
      if (btn.dataset.favSlotPick !== undefined) {
        cloudFavDialog.selectedSlot = Number(btn.dataset.favSlotPick);
        cloudFavDialog.userPickedSlot = true;
        dialog!.querySelectorAll<HTMLButtonElement>('[data-fav-slot-pick]').forEach((el) => {
          const on = Number(el.dataset.favSlotPick) === cloudFavDialog!.selectedSlot;
          el.classList.toggle('selected', on);
          el.setAttribute('aria-checked', String(on));
        });
        return;
      }
      if (btn.dataset.favAction === 'close') {
        dialog!.close();
        return;
      }
      if (btn.dataset.favAction === 'remove') {
        void submitCloudFavUpdate(true);
      }
    });

    dialog.addEventListener('submit', (e) => {
      e.preventDefault();
      if (!cloudFavDialog || cloudFavDialog.saving) return;
      const input = dialog!.querySelector<HTMLInputElement>('#cloud-fav-note');
      if (input) cloudFavDialog.note = input.value;
      void submitCloudFavUpdate(false);
    });
  }
  return dialog;
}

function renderCloudFavDialogBody() {
  const dialog = document.querySelector<HTMLDialogElement>('#cloud-fav-modal');
  if (!dialog || !cloudFavDialog) return;
  const st = cloudFavDialog;
  dialog.setAttribute('closedby', st.saving ? 'none' : 'any');
  const slots = st.options?.slots ?? defaultCloudFavSlots();
  const isFavorited = st.options?.current_slot !== null && st.options?.current_slot !== undefined;

  dialog.innerHTML = `<h1 id="cloud-fav-title">云端收藏</h1>
    <p class="row-desc modal-subtitle" title="${esc(st.title)}">${esc(st.title)}</p>
    ${st.error ? `<div class="modal-error" role="alert">${esc(st.error)}</div>` : ''}
    <form id="cloud-fav-form" class="modal-form">
      <div class="fav-slot-grid" role="radiogroup" aria-label="选择云端收藏夹">
        ${slots
          .map((s) => {
            const selected = st.selectedSlot === s.slot;
            return `<button type="button" role="radio" aria-checked="${selected}" class="fav-slot-option${selected ? ' selected' : ''}" data-fav-slot-pick="${s.slot}"${st.saving ? ' disabled' : ''}>
              <span class="card-cat-dot" style="background:${esc(s.color)}"></span>
              <span class="fav-slot-name">${esc(s.name)}</span>
              <span class="fav-slot-idx">${s.slot}</span>
            </button>`;
          })
          .join('')}
      </div>
      <div class="modal-field">
        <label for="cloud-fav-note">备注（可选，最多 200 字）</label>
        <input id="cloud-fav-note" type="text" maxlength="200" autocomplete="off" placeholder="${st.loading ? '正在读取云端收藏状态…' : '为这部画廊添加云端备注'}" value="${esc(st.note)}"${st.saving ? ' disabled' : ''} />
      </div>
      <div class="fav-modal-footer">
        ${
          isFavorited
            ? `<button type="button" class="btn destructive" data-fav-action="remove"${st.saving ? ' disabled' : ''}>移出云端</button>`
            : '<span></span>'
        }
        <div class="fav-modal-footer-right">
          <button type="button" class="btn" data-fav-action="close"${st.saving ? ' disabled' : ''}>取消</button>
          <button type="submit" class="btn prominent"${st.saving || st.loading ? ' disabled' : ''}>${
            st.saving ? '保存中…' : isFavorited ? '更新收藏' : '保存到云端'
          }</button>
        </div>
      </div>
    </form>`;
}

async function openCloudFavModal(
  galleryUrl: string,
  title: string,
  opener: HTMLElement | null = null,
) {
  if (!session.logged_in) {
    showStatus('云端收藏需要先登录 E-Hentai 账号', {
      label: '前往登录',
      onClick: () => openSettingsPage(),
    });
    return;
  }
  const seq = ++cloudFavSeq;
  const preSlot = detail && detail.gallery.url === galleryUrl && detail.cloud_fav_slot !== null
    ? detail.cloud_fav_slot
    : 0;
  cloudFavDialog = {
    url: galleryUrl,
    title,
    loading: true,
    saving: false,
    error: '',
    options: null,
    selectedSlot: preSlot,
    userPickedSlot: false,
    note: '',
    opener,
  };
  const dialog = ensureCloudFavDialog();
  renderCloudFavDialogBody();
  if (!dialog.open) dialog.showModal();

  try {
    const opts = await api.cloudFavoriteOptions(galleryUrl);
    if (seq !== cloudFavSeq || !cloudFavDialog) return;
    cloudFavSlotsCache = opts.slots;
    cloudFavDialog.loading = false;
    cloudFavDialog.options = opts;
    if (!cloudFavDialog.userPickedSlot) {
      cloudFavDialog.selectedSlot = opts.current_slot ?? opts.default_slot;
    }
    const existingInput = dialog.querySelector<HTMLInputElement>('#cloud-fav-note');
    cloudFavDialog.note = existingInput && existingInput.value ? existingInput.value : opts.note;
    renderCloudFavDialogBody();
  } catch (e) {
    if (seq !== cloudFavSeq || !cloudFavDialog) return;
    cloudFavDialog.loading = false;
    cloudFavDialog.error = errMsg(e);
    renderCloudFavDialogBody();
  }
}

async function submitCloudFavUpdate(remove: boolean) {
  if (!cloudFavDialog || cloudFavDialog.saving) return;
  const seq = cloudFavSeq;
  const st = cloudFavDialog;
  const targetUrl = st.url;
  const chosenSlot = remove ? null : st.selectedSlot;
  const chosenName =
    chosenSlot !== null
      ? (st.options?.slots.find((s) => s.slot === chosenSlot)?.name ?? `Favorites ${chosenSlot}`)
      : '';

  st.saving = true;
  st.error = '';
  renderCloudFavDialogBody();

  try {
    const res = await api.cloudFavoriteUpdate({
      url: targetUrl,
      favcat: chosenSlot,
      note: remove ? '' : st.note,
      slotName: chosenName,
    });
    if (detail && detail.gallery.url === targetUrl) {
      detail.cloud_fav_slot = res.cloud_fav_slot;
      detail.cloud_fav_name = res.cloud_fav_name;
    }
    // Clear cached cloud_favorites tab states so counts and list stay fresh
    tabStates.delete(tabKey('public', 'cloud_favorites'));
    tabStates.delete(tabKey('private', 'cloud_favorites'));

    if (seq !== cloudFavSeq) return;
    document.querySelector<HTMLDialogElement>('#cloud-fav-modal')?.close();
    showStatus(
      res.cloud_fav_slot !== null
        ? `已保存到云端收藏「${res.cloud_fav_name}」。`
        : '已从云端收藏移除。',
    );
    if (view === 'cloud_favorites') {
      void loadCatalog(cursor, true, currentPage);
    } else if (view === 'detail') {
      renderShell(false, false);
    }
  } catch (e) {
    if (seq === cloudFavSeq && cloudFavDialog) {
      cloudFavDialog.saving = false;
      cloudFavDialog.error = errMsg(e);
      renderCloudFavDialogBody();
    }
  }
}

function imageQualityDesc(q: AppSettings['image_quality']): string {
  if (q === 'strict_original') {
    return '强制拉取无损原图并温和防限流，遇限流暂停绝不降级成低清图';
  }
  if (q === 'prefer_original') {
    return '自动拉取无损原图并温和防限流，单张受限时平滑回退标准图';
  }
  return '跟随账号画质（已解锁「原始之力」自动直出原图，普通账号高速省配额）';
}

function syncQualityUiInPlace() {
  document.querySelectorAll<HTMLButtonElement>('[data-quality-choice]').forEach((el) => {
    const active = el.dataset.qualityChoice === settings.image_quality;
    el.classList.toggle('active', active);
    el.setAttribute('aria-pressed', String(active));
  });
  const desc = document.querySelector<HTMLElement>('#quality-desc');
  if (desc) desc.textContent = imageQualityDesc(settings.image_quality);
}

function renderQuotaRowInner(): string {
  const q = imageQuota;
  const isAccount = q?.mode === 'account';
  const fillClass =
    q && q.percent_used >= 90 ? ' danger' : q && q.percent_used >= 70 ? ' warn' : '';

  const statusHtml = imageQuotaLoading
    ? '<span>查询中…</span>'
    : !q
      ? '<span>未查询</span>'
      : isAccount
        ? `<span>${q.current.toLocaleString()} / ${q.limit.toLocaleString()}（${q.percent_used}%）</span>`
        : q.mode === 'ip_unrestricted'
          ? `<span class="status-badge ok">${icon('check', 12)}<span>IP 限额 · 无限制</span></span>`
          : `<span class="status-badge warn">${icon('alert', 12)}<span>IP 限额 · 已受限</span></span>`;

  const quotaDesc = imageQuotaLoading
    ? '正在查询当前账号与出口 IP 的实时图片配额…'
    : q
      ? isAccount
        ? `剩余 ${q.remaining.toLocaleString()} · 每分钟恢复 ${q.regen_per_min}${q.reset_cost_gp > 0 ? ` · 重置需 ${q.reset_cost_gp.toLocaleString()} GP` : ''}`
        : q.summary || '当前按出口 IP 计额'
      : imageQuotaError || '点击右侧刷新即可查询当前出口 IP 的实时图片配额';

  const resetArmed = armedDestructive === 'reset-quota';
  const extraQuotaBtn =
    q && isAccount && q.current > 0 && q.reset_cost_gp > 0
      ? `<button type="button" class="btn compact ${resetArmed ? 'destructive armed' : 'plain'}" data-action="reset-quota"${imageQuotaLoading ? ' disabled' : ''}>${
          resetArmed ? `确认花 ${q.reset_cost_gp.toLocaleString()} GP？` : 'GP 重置'
        }</button>`
      : q && !isAccount
        ? `<button type="button" class="btn plain compact" data-open-external="https://e-hentai.org/home.php">网页配额</button>`
        : '';

  return `<div class="cache-meter-head">
      <span class="row-title">图片配额</span>
      <span class="quota-head-right">
        ${statusHtml}
        ${extraQuotaBtn}
        <button type="button" class="btn plain compact" data-action="refresh-quota"${imageQuotaLoading ? ' disabled' : ''}>${icon('refresh', 12)}<span>${imageQuotaLoading ? '查询中' : '刷新'}</span></button>
      </span>
    </div>
    ${
      q && isAccount
        ? `<div class="progress-bar" role="progressbar" aria-label="图片配额已用占比" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${q.percent_used}"><div class="progress-bar-fill${fillClass}" style="width:${q.percent_used}%"></div></div>`
        : ''
    }
    <span class="row-desc">${esc(quotaDesc)}</span>`;
}

function patchQuotaRowInPlace() {
  const row = document.querySelector<HTMLDivElement>('#quota-row');
  if (row) row.innerHTML = renderQuotaRowInner();
}

function patchCacheMeterInPlace() {
  const nums = document.querySelector<HTMLElement>('#cache-meter-nums');
  const fill = document.querySelector<HTMLDivElement>('#cache-meter-fill');
  const bar = document.querySelector<HTMLDivElement>('#cache-meter-bar');
  if (!nums || !fill || !bar) return;
  const limitBytes = Math.max(1, settings.cache_limit_mb) * 1024 * 1024;
  const diskPct = Math.min(100, Math.round((cacheStatsData.disk_bytes / limitBytes) * 100));
  nums.textContent = `磁盘 ${formatBytes(cacheStatsData.disk_bytes)} / ${settings.cache_limit_mb >= 1024 ? `${(settings.cache_limit_mb / 1024).toFixed(0)} GB` : `${settings.cache_limit_mb} MB`}（${cacheStatsData.disk_files} 项） · 内存 ${formatBytes(cacheStatsData.memory_bytes)} / ${settings.mem_cache_mb} MB`;
  fill.style.width = `${diskPct}%`;
  bar.setAttribute('aria-valuenow', String(diskPct));
}

async function refreshImageQuota(silent = false) {
  if (!session.logged_in || imageQuotaLoading) return;
  imageQuotaLoading = true;
  if (!silent) {
    imageQuotaError = '';
    if (view === 'settings') patchQuotaRowInPlace();
  }
  try {
    imageQuota = await api.getImageQuota();
    imageQuotaError = '';
    if (!silent) {
      showStatus(
        imageQuota.mode === 'account'
          ? `图片配额已更新：已用 ${imageQuota.current.toLocaleString()} / ${imageQuota.limit.toLocaleString()}`
          : imageQuota.mode === 'ip_unrestricted'
            ? '图片配额已更新：当前 IP 限额无限制。'
            : '图片配额已更新：当前出口 IP 已触发限制。',
      );
    }
  } catch (e) {
    const msg = errMsg(e);
    if (!silent) {
      imageQuotaError = msg;
      showStatus(msg);
    }
  } finally {
    imageQuotaLoading = false;
    if (view === 'settings') patchQuotaRowInPlace();
  }
}

function ensureArchiveDialog(): HTMLDialogElement {
  let dialog = document.querySelector<HTMLDialogElement>('#archive-modal');
  if (!dialog) {
    dialog = document.createElement('dialog');
    dialog.id = 'archive-modal';
    dialog.setAttribute('closedby', 'any');
    dialog.setAttribute('aria-labelledby', 'archive-modal-title');
    document.body.appendChild(dialog);

    dialog.addEventListener('cancel', (e) => {
      if (archiveDialog?.downloading) e.preventDefault();
    });

    dialog.addEventListener('close', () => {
      const opener = archiveDialog?.opener ?? null;
      archiveDialog = null;
      if (opener && opener.isConnected) opener.focus({ preventScroll: true });
    });

    attachDialogBackdropFallback(dialog, () => !archiveDialog?.downloading);

    dialog.addEventListener('click', (e) => {
      const btn = (e.target as HTMLElement | null)?.closest<HTMLButtonElement>('button');
      if (!btn || !archiveDialog) return;
      if (btn.dataset.archiveAction === 'close' && !archiveDialog.downloading) {
        dialog!.close();
        return;
      }
      if (btn.dataset.archiveAction === 'retry' && !archiveDialog.loading) {
        void openArchiveModal(
          archiveDialog.url,
          archiveDialog.gid,
          archiveDialog.title,
          archiveDialog.archiverUrl,
          archiveDialog.opener,
        );
        return;
      }
      if (btn.dataset.archiveDltype && !archiveDialog.downloading && archiveDialog.info) {
        const opt = archiveDialog.info.options.find((o) => o.dltype === btn.dataset.archiveDltype);
        if (opt) void runArchiveDownload(opt);
      }
    });
  }
  return dialog;
}

function patchArchiveProgressInPlace(ev: ArchiveProgressEvent) {
  const fill = document.querySelector<HTMLDivElement>('#archive-progress-fill');
  const msg = document.querySelector<HTMLElement>('#archive-progress-msg');
  const nums = document.querySelector<HTMLElement>('#archive-progress-nums');
  if (!fill || !msg || !nums) {
    renderArchiveDialogBody();
    return;
  }
  fill.style.width = `${ev.percent}%`;
  fill.classList.toggle('done', ev.stage === 'done');
  msg.textContent = ev.message;
  nums.textContent =
    ev.total > 0
      ? `${formatBytes(ev.downloaded)} / ${formatBytes(ev.total)} (${ev.percent}%)`
      : ev.downloaded > 0
        ? formatBytes(ev.downloaded)
        : '';
}

function renderArchiveDialogBody() {
  const dialog = document.querySelector<HTMLDialogElement>('#archive-modal');
  if (!dialog || !archiveDialog) return;
  const st = archiveDialog;
  dialog.setAttribute('closedby', st.downloading ? 'none' : 'any');

  let bodyHtml = '';
  if (st.downloading) {
    const p = st.progress;
    const pct = p?.percent ?? 0;
    const nums =
      p && p.total > 0
        ? `${formatBytes(p.downloaded)} / ${formatBytes(p.total)} (${pct}%)`
        : p && p.downloaded > 0
          ? formatBytes(p.downloaded)
          : '';
    bodyHtml = `<div class="modal-progress">
      <div class="update-progress-head">
        <strong id="archive-progress-msg">${esc(p?.message || '正在向 E-Hentai 申请官方归档…')}</strong>
        <span id="archive-progress-nums">${esc(nums)}</span>
      </div>
      <div class="progress-bar" role="progressbar" aria-label="官方归档下载进度" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${pct}">
        <div id="archive-progress-fill" class="progress-bar-fill${p?.stage === 'done' ? ' done' : ''}" style="width:${pct}%"></div>
      </div>
      <p class="row-desc">直接由 E-Hentai 官方归档服务器高速流式写入本地 ZIP，请勿关闭窗口。</p>
    </div>`;
  } else if (st.loading) {
    bodyHtml = `<div class="modal-loading">
      <div class="spinner"></div>
      <span class="row-desc">正在读取画廊官方归档体积与所需 GP / 额度…</span>
    </div>`;
  } else if (st.error) {
    bodyHtml = `<div class="modal-error" role="alert">${esc(st.error)}</div>
      <div class="actions actions-end">
        <button type="button" class="btn" data-archive-action="retry">重试</button>
        <button type="button" class="btn" data-archive-action="close">关闭</button>
      </div>`;
  } else if (st.info) {
    bodyHtml = `<div class="archive-option-list">
      ${st.info.options
        .map(
          (opt) => `<div class="archive-option-row">
            <div class="row-copy">
              <span class="row-title">${esc(opt.label)}</span>
              <div class="archive-option-meta">
                ${opt.size ? `<span>${esc(opt.size)}</span>` : ''}
                <span class="status-badge ${opt.is_free ? 'ok' : 'accent'}">${esc(opt.is_free ? '免费' : opt.cost)}</span>
              </div>
            </div>
            <button type="button" class="btn${opt.dltype === 'org' ? ' prominent' : ''}" data-archive-dltype="${esc(opt.dltype)}">${icon('download', 14)}<span>${opt.dltype === 'org' ? '下载原包' : '下载重采样'}</span></button>
          </div>`,
        )
        .join('')}
    </div>
    <p class="row-desc">点击下载后会先弹出「另存为」窗口，取消保存不会扣除任何 GP 或 Credits。</p>
    <div class="actions actions-end">
      <button type="button" class="btn" data-archive-action="close">关闭</button>
    </div>`;
  }

  dialog.innerHTML = `<div class="archive-head-row">
      <h1 id="archive-modal-title">官方归档下载</h1>
      ${st.info?.funds ? `<span class="archive-funds-pill">${esc(st.info.funds)}</span>` : ''}
    </div>
    <p class="row-desc modal-subtitle" title="${esc(st.title)}">${esc(st.title)}</p>
    ${bodyHtml}`;
}

async function openArchiveModal(
  galleryUrl: string,
  gid: number,
  title: string,
  archiverUrl: string | null = null,
  opener: HTMLElement | null = null,
) {
  if (!session.logged_in) {
    showStatus('官方原图归档需要先登录 E-Hentai 账号', {
      label: '前往登录',
      onClick: () => openSettingsPage(),
    });
    return;
  }
  const seq = ++archiveSeq;
  archiveDialog = {
    url: galleryUrl,
    gid,
    title,
    archiverUrl,
    loading: true,
    downloading: false,
    error: '',
    info: null,
    progress: null,
    opener,
  };
  const dialog = ensureArchiveDialog();
  renderArchiveDialogBody();
  if (!dialog.open) dialog.showModal();

  try {
    const info = await api.archiveInfo(galleryUrl, archiverUrl);
    if (seq !== archiveSeq || !archiveDialog) return;
    archiveDialog.loading = false;
    archiveDialog.info = info;
    renderArchiveDialogBody();
  } catch (e) {
    if (seq !== archiveSeq || !archiveDialog) return;
    archiveDialog.loading = false;
    archiveDialog.error = errMsg(e);
    renderArchiveDialogBody();
  }
}

async function runArchiveDownload(opt: { dltype: string; dlcheck: string; label: string }) {
  const st = archiveDialog;
  if (!st || !st.info || st.downloading) return;
  const archiverUrl = st.info.archiver_url;
  st.downloading = true;
  st.error = '';
  st.progress = {
    stage: 'requesting',
    downloaded: 0,
    total: 0,
    percent: 0,
    message: '请选择保存位置…',
  };
  renderArchiveDialogBody();

  try {
    const res = await api.archiveDownload({
      archiverUrl,
      dltype: opt.dltype,
      dlcheck: opt.dlcheck,
      title: st.title,
      gid: st.gid,
    });
    if (!archiveDialog) return;
    archiveDialog.downloading = false;
    if (!res) {
      // User cancelled save dialog — 0 GP spent
      archiveDialog.progress = null;
      renderArchiveDialogBody();
      return;
    }
    document.querySelector<HTMLDialogElement>('#archive-modal')?.close();
    showStatus(`官方归档已保存（${formatBytes(res.bytes)}）：${res.path}`, null, 6000);
  } catch (e) {
    if (archiveDialog) {
      archiveDialog.downloading = false;
      archiveDialog.progress = null;
      archiveDialog.error = errMsg(e);
      renderArchiveDialogBody();
    }
  }
}

function renderShell(restoreScroll = false, animate = false) {
  stopReaderTimers();
  syncWindowTitle();
  ensureFilterPopover();

  const activeDownloads = [...downloads.values()].filter((d) => d.status === 'downloading').length;
  const pageHtml =
    view === 'detail'
      ? renderDetailView()
      : view === 'settings'
        ? renderSettingsView()
        : view === 'downloads'
          ? renderDownloadsView()
          : view === 'favorites' || view === 'history'
            ? renderLocalCollection(view)
            : renderCatalogView();

  const acctName = session.logged_in ? `ID ${session.member_id}` : '登录账号';
  const dotClass = session.has_igneous ? 'unlocked' : session.logged_in ? 'logged' : '';
  const updateHint = updateInfo?.has_update ? ` · 发现新版本 v${updateInfo.latest_version}` : '';
  const acctTooltip = (session.logged_in
    ? session.has_igneous
      ? `ID ${session.member_id} · 表站与里站均已解锁 · 打开账号与设置`
      : `ID ${session.member_id} · 已登表站 · 点击解锁里站与设置`
    : '未登录 · 点击登录账号与设置') + updateHint;

  const renderNavBtn = (item: { id: Section; label: string; icon: string }) => {
    const count =
      item.id === 'downloads' && activeDownloads > 0
        ? `<span class="nav-count">${activeDownloads}</span>`
        : '';
    const isCurrent =
      (section === item.id || (item.id === 'favorites' && section === 'cloud_favorites')) &&
      view !== 'detail';
    return `<button type="button" class="nav-item" data-nav="${item.id}"${isCurrent ? ' aria-current="page"' : ''}>
      ${icon(item.icon, 16)}<span>${item.label}</span>${count}
    </button>`;
  };

  const siteSegmented = `<div class="segmented" role="group" aria-label="站点切换">
          <button type="button" class="seg-btn ${settings.site === 'public' ? 'active' : ''}" aria-pressed="${settings.site === 'public'}" data-site="public">表站</button>
          <button type="button" class="seg-btn ${settings.site === 'private' ? 'active' : ''}" aria-pressed="${settings.site === 'private'}" data-site="private">${icon(session.has_igneous ? 'unlock' : 'lock', 12)}<span>里站</span></button>
        </div>`;

  const sidebarHtml = `<button type="button" class="account-header" data-action="open-settings"${view === 'settings' ? ' aria-current="page"' : ''} title="${esc(acctTooltip)}">
        <span class="account-avatar${session.logged_in ? '' : ' guest'}" aria-hidden="true">
          <img class="account-avatar-img" src="${appLogoUrl}" alt="" draggable="false" />
          <span class="account-status-dot${dotClass ? ` ${dotClass}` : ''}"></span>
        </span>
        <span class="account-meta">
          <span class="account-name">${esc(acctName)}</span>
        </span>
        <span class="account-gear" aria-hidden="true">${icon('gear', 15)}${updateInfo?.has_update ? '<span class="update-dot"></span>' : ''}</span>
      </button>

      <div class="sidebar-site-wrap">${siteSegmented}</div>

      <div class="sidebar-group">
        <div class="sidebar-group-title">发现</div>
        ${DISCOVER_ITEMS.map(renderNavBtn).join('')}
      </div>

      <div class="sidebar-group">
        <div class="sidebar-group-title">资料库</div>
        ${LIBRARY_ITEMS.map(renderNavBtn).join('')}
      </div>`;

  const tm = themeButtonMeta();
  const isFeed = isFeedSection(view as Section);
  const canFilterCats = view === 'front' || view === 'watched';
  const exclCount = excludedCats.size;
  const toolbarHtml = `<div class="toolbar-leading" data-tauri-drag-region>
        <button type="button" class="brand-logo-btn" data-action="go-home" aria-label="CatViewer 首页" title="CatViewer Desktop · 返回首页">
          <img class="brand-logo-img" src="${appLogoUrl}" alt="" draggable="false" />
        </button>
        <button type="button" class="icon-btn" data-action="toggle-sidebar" aria-label="显示或隐藏侧边栏" aria-expanded="${!sidebarCollapsed}" title="切换侧边栏 (Ctrl+B)">${icon('sidebar', 17)}</button>
        ${view === 'detail' ? `<button type="button" class="icon-btn" data-action="back-list" aria-label="返回上一页" title="返回 (Alt+←)">${icon('left', 18)}</button>` : ''}
      </div>

      <div class="toolbar-center" data-tauri-drag-region>${siteSegmented}</div>

      <div class="toolbar-trailing" data-tauri-drag-region>
        <form id="search-form" class="search-form" role="search">
          <label class="search-field">
            ${icon('search', 14)}
            <input id="search-input" name="q" type="search" value="${esc(query)}" placeholder="搜索标题、标签或粘贴链接" aria-label="搜索画廊" />
            ${query ? `<button type="button" class="search-clear" data-action="clear-search" aria-label="清除搜索">${icon('close', 11)}</button>` : ''}
          </label>
        </form>
        ${
          canFilterCats
            ? `<button type="button" id="filter-trigger-btn" class="icon-btn${exclCount > 0 ? ' has-badge' : ''}" popovertarget="filter-popover" aria-label="分类筛选" title="分类筛选">${icon('filter', 16)}${exclCount > 0 ? `<span class="icon-badge-dot">${exclCount}</span>` : ''}</button>`
            : ''
        }
        ${
          isFeed
            ? `<button type="button" class="icon-btn" data-action="refresh-catalog" aria-label="刷新列表" title="刷新当前页">${icon('refresh', 15)}</button>`
            : ''
        }
        <button type="button" class="icon-btn" data-action="cycle-theme" aria-label="${esc(tm.label)}" title="${esc(tm.title)}">${icon(tm.iconName, 15)}</button>
        <span class="toolbar-divider" aria-hidden="true"></span>
        <div class="win-controls">
          <button type="button" class="win-btn" data-action="win-min" aria-label="最小化窗口" title="最小化">${icon('winMin', 13)}</button>
          <button type="button" class="win-btn" data-action="win-max" aria-label="${winMaximized ? '向下还原窗口' : '最大化窗口'}" title="${winMaximized ? '向下还原' : '最大化'}">${icon(winMaximized ? 'winRestore' : 'winMax', 13)}</button>
          <button type="button" class="win-btn close" data-action="win-close" aria-label="关闭窗口" title="关闭">${icon('winClose', 13)}</button>
        </div>
      </div>`;

  let shell = document.querySelector<HTMLDivElement>('.app-shell');
  if (!shell) {
    app.innerHTML = `<div class="app-shell ${sidebarCollapsed ? 'sidebar-collapsed' : ''}">
      <a class="skip-link" href="#content-scroller">跳到主内容</a>
      <aside id="sidebar-root" class="sidebar" aria-label="侧边导航">${sidebarHtml}</aside>
      <header id="toolbar-root" class="toolbar" data-tauri-drag-region>${toolbarHtml}</header>
      <main id="content-scroller" class="content-scroller" tabindex="-1">
        <div id="content-inner" class="content-inner"></div>
      </main>
    </div>`;
    shell = document.querySelector<HTMLDivElement>('.app-shell')!;
  } else {
    shell.classList.toggle('sidebar-collapsed', sidebarCollapsed);
    const sb = document.querySelector('#sidebar-root');
    if (sb) sb.innerHTML = sidebarHtml;
    const tb = document.querySelector('#toolbar-root');
    const searchActive = document.activeElement?.id === 'search-input';
    if (tb && !searchActive) tb.innerHTML = toolbarHtml;
  }

  if (!canFilterCats) hideFilterPopoverIfOpen();

  const inner = document.querySelector<HTMLDivElement>('#content-inner');
  if (inner) {
    const viewKey = `${view}:${section}:${detailUrl}:${cursor ?? ''}:${currentPage}:${section === 'cloud_favorites' ? (cloudFavCat ?? 'all') : ''}`;
    const shouldAnimate = animate || viewKey !== lastViewKey;
    lastViewKey = viewKey;
    inner.innerHTML = pageHtml;
    wireSmoothImages(inner);
    if (shouldAnimate && !loading) {
      inner.classList.remove('view-enter');
      void inner.offsetWidth;
      inner.classList.add('view-enter');
    } else {
      inner.classList.remove('view-enter');
    }
  }

  const scroller = document.querySelector('#content-scroller');
  if (scroller) {
    if (restoreScroll) scroller.scrollTop = savedScroll;
    else if (animate && !loading) scroller.scrollTop = 0;
  }
  wireDialogFallbacks();
  renderStatusToast();
}

// ---------- Detached Clear-Glass Multi-Mode Reader ----------
function readerStride(mode: AppSettings['reader_mode']): number {
  return mode === 'double-rtl' || mode === 'double-ltr' ? 2 : 1;
}

function readerSpreadStart(page: number, total: number, mode: AppSettings['reader_mode']): number {
  const safeTotal = Math.max(1, total);
  const clamped = Math.max(1, Math.min(safeTotal, Math.floor(page) || 1));
  const stride = readerStride(mode);
  return Math.floor((clamped - 1) / stride) * stride + 1;
}

function readerSpreadPages(page: number, total: number, mode: AppSettings['reader_mode']): number[] {
  const safeTotal = Math.max(1, total);
  const stride = readerStride(mode);
  const first = readerSpreadStart(page, safeTotal, mode);
  const last = Math.min(safeTotal, first + stride - 1);
  const pages: number[] = [];
  for (let p = first; p <= last; p++) pages.push(p);
  if (mode === 'double-rtl' && pages.length === 2) {
    pages.reverse();
  }
  return pages;
}

function readerStepDestination(
  page: number,
  delta: number,
  total: number,
  mode: AppSettings['reader_mode'],
): number | null {
  const safeTotal = Math.max(1, total);
  const stride = readerStride(mode);
  const groupStart = readerSpreadStart(page, safeTotal, mode);
  const dest = groupStart + delta * stride;
  return dest >= 1 && dest <= safeTotal ? dest : null;
}

function stopWebtoonTrackers() {
  if (webtoonObserver) {
    webtoonObserver.disconnect();
    webtoonObserver = null;
  }
  if (webtoonScrollCleanup) {
    webtoonScrollCleanup();
    webtoonScrollCleanup = null;
  }
}

function stopReaderTimers() {
  if (readerCacheTimer) {
    window.clearInterval(readerCacheTimer);
    readerCacheTimer = null;
  }
  stopWebtoonTrackers();
}

function predecodeUpcoming(galleryUrl: string, current: number, total: number) {
  const count = Math.min(2, Math.max(0, settings.preload_count));
  if (count <= 0) return;
  void api.prefetchPages(galleryUrl, current, total).catch(() => {});
  for (let offset = 1; offset <= count; offset++) {
    const p = current + offset;
    if (p > total) break;
    const url = pageSrc(galleryUrl, p, total, undefined, true);
    if (predecodedUrls.has(url)) continue;
    predecodedUrls.add(url);
    if (predecodedUrls.size > 40) {
      const first = predecodedUrls.values().next().value;
      if (first) predecodedUrls.delete(first);
    }
    const img = new Image();
    img.decoding = 'async';
    img.src = url;
  }
}

function openReader(startPage: number, returnTo: 'detail' | 'downloads' | 'list' = 'detail') {
  if (!detail || detail.total < 1) return;
  ++requestSeq;
  clearSkeletonTimer();
  loading = false;
  hideFilterPopoverIfOpen();
  readerReturnView = returnTo;
  view = 'reader';
  readerPage = Math.max(1, Math.min(detail.total, startPage));
  readerHudHidden = false;
  readerCachedCount = 0;
  pageReloadNonces.clear();
  void api.syncReaderChrome(true).catch(() => {});
  mountReaderDom();
  updateReaderStage();
  startReaderCachePoll();
}

function startReaderCachePoll() {
  if (readerCacheTimer) {
    window.clearInterval(readerCacheTimer);
    readerCacheTimer = null;
  }
  const refresh = async () => {
    if (view !== 'reader' || !detail) return;
    try {
      const list = await api.cachedPages(detail.gallery.url, detail.total);
      readerCachedCount = list.length;
      const textEl = document.querySelector('#reader-cache-text');
      const dotEl = document.querySelector('#reader-cache-dot');
      if (textEl) textEl.textContent = `${readerCachedCount}/${detail.total}`;
      if (dotEl) dotEl.classList.toggle('ready', readerCachedCount >= detail.total);
    } catch {
      // ignore
    }
  };
  void refresh();
  readerCacheTimer = window.setInterval(refresh, 2000);
}

function sliderPct(page: number, total: number): string {
  if (total <= 1) return '100%';
  return `${Math.max(0, Math.min(100, ((page - 1) / (total - 1)) * 100)).toFixed(2)}%`;
}

function mountReaderDom() {
  if (!detail) return;
  const d = detail;
  const pct = sliderPct(readerPage, d.total);
  const backTip = readerReturnView === 'downloads' ? '返回离线下载 (Esc)' : readerReturnView === 'list' ? '返回列表 (Esc)' : '返回详情 (Esc)';

  app.innerHTML = `<div class="reader-root ${readerHudHidden ? 'hud-hidden' : ''}" id="reader-root">
    <div class="reader-top-scrim" aria-hidden="true"></div>
    <div class="reader-bottom-scrim" aria-hidden="true"></div>

    <div class="reader-hud-top">
      <div class="glass-capsule reader-title-capsule">
        <button type="button" class="reader-hud-btn" data-action="close-reader" aria-label="${backTip}" title="${backTip}">${icon('left', 17)}</button>
        <span class="reader-title-text" title="${esc(d.gallery.title)}">${esc(d.gallery.title)}</span>
      </div>

      <div class="reader-drag-spacer" data-tauri-drag-region></div>

      <div class="reader-hud-right">
        <div class="glass-capsule">
          <select id="reader-mode-sel" name="reader_mode" class="reader-select" aria-label="阅读模式">
            <option value="single" ${settings.reader_mode === 'single' ? 'selected' : ''}>单页</option>
            <option value="double-rtl" ${settings.reader_mode === 'double-rtl' ? 'selected' : ''}>双页 · 日漫</option>
            <option value="double-ltr" ${settings.reader_mode === 'double-ltr' ? 'selected' : ''}>双页 · 左至右</option>
            <option value="webtoon" ${settings.reader_mode === 'webtoon' ? 'selected' : ''}>条漫长图</option>
          </select>
          <span class="capsule-sep" aria-hidden="true"></span>
          <select id="reader-fit-sel" name="fit_mode" class="reader-select" aria-label="缩放模式">
            <option value="contain" ${settings.fit_mode === 'contain' ? 'selected' : ''}>适应窗口</option>
            <option value="width" ${settings.fit_mode === 'width' ? 'selected' : ''}>适应宽度</option>
            <option value="original" ${settings.fit_mode === 'original' ? 'selected' : ''}>原始尺寸</option>
          </select>
          <span class="capsule-sep" aria-hidden="true"></span>
          <button type="button" class="reader-hud-btn" data-action="reload-page" aria-label="换源重载当前页" title="换源重载 (R)">${icon('refresh', 14)}</button>
          <button type="button" class="reader-hud-btn" data-action="toggle-fullscreen" aria-label="切换全屏" title="全屏 (F)">${icon('expand', 14)}</button>
        </div>

        <div class="glass-capsule" id="reader-win-capsule"${readerFullscreen ? ' style="display:none"' : ''}>
          <button type="button" class="reader-hud-btn" data-action="win-min" aria-label="最小化窗口" title="最小化">${icon('winMin', 13)}</button>
          <button type="button" class="reader-hud-btn" data-action="win-max" aria-label="${winMaximized ? '向下还原窗口' : '最大化窗口'}" title="${winMaximized ? '向下还原' : '最大化'}">${icon(winMaximized ? 'winRestore' : 'winMax', 13)}</button>
          <button type="button" class="reader-hud-btn close" data-action="win-close" aria-label="关闭窗口" title="关闭">${icon('winClose', 13)}</button>
        </div>
      </div>
    </div>

    <div class="reader-stage" id="reader-stage"></div>

    <div class="reader-hud-bottom">
      <div class="glass-capsule reader-bottom-capsule" title="方向键 / 滚轮翻页 · Home/End 首尾页 · H 隐藏栏 · R 换源 · F 全屏">
        <button type="button" class="reader-hud-btn" id="reader-prev-btn" data-action="reader-prev" aria-label="上一页">${icon('left', 16)}</button>
        <div class="reader-scrubber">
          <input id="reader-slider" class="reader-slider" type="range" min="1" max="${d.total}" value="${readerPage}" style="--pct:${pct}" aria-label="阅读进度" aria-valuetext="第 ${readerPage} 页，共 ${d.total} 页" />
          <span id="reader-counter-slot">
            <button type="button" class="reader-counter-btn" id="reader-counter" data-action="reader-open-jump" title="点击输入页码跳转">${readerPage} / ${d.total}</button>
          </span>
          <span class="reader-cache-pill" title="已预加载页数">
            <span class="reader-cache-dot${readerCachedCount >= d.total ? ' ready' : ''}" id="reader-cache-dot"></span>
            <span id="reader-cache-text">${readerCachedCount}/${d.total}</span>
          </span>
        </div>
        <button type="button" class="reader-hud-btn" id="reader-next-btn" data-action="reader-next" aria-label="下一页">${icon('right', 16)}</button>
      </div>
    </div>
  </div>`;
  renderStatusToast();
}

function openReaderInlineJump() {
  if (!detail) return;
  const slot = document.querySelector<HTMLSpanElement>('#reader-counter-slot');
  if (!slot) return;
  const total = detail.total;
  slot.innerHTML = `<input id="reader-jump-input" class="reader-jump-input" type="number" min="1" max="${total}" value="${readerPage}" aria-label="跳转页码" />`;
  const input = slot.querySelector<HTMLInputElement>('#reader-jump-input')!;
  input.focus();
  input.select();

  let finished = false;
  const finish = (commit: boolean) => {
    if (finished) return;
    finished = true;
    const target = commit
      ? Math.max(1, Math.min(total, Math.floor(Number(input.value) || readerPage)))
      : readerPage;
    slot.innerHTML = `<button type="button" class="reader-counter-btn" id="reader-counter" data-action="reader-open-jump" title="点击输入页码跳转">${readerPage} / ${total}</button>`;
    if (commit && target !== readerPage) {
      jumpReaderTo(target);
    } else {
      updateReaderHud();
    }
  };

  input.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      finish(true);
    } else if (e.key === 'Escape') {
      e.preventDefault();
      finish(false);
    }
  });
  input.addEventListener('blur', () => finish(false), { once: true });
}

function updateReaderHud() {
  if (!detail) return;
  const counter = document.querySelector('#reader-counter');
  const slider = document.querySelector<HTMLInputElement>('#reader-slider');
  const prevBtn = document.querySelector<HTMLButtonElement>('#reader-prev-btn');
  const nextBtn = document.querySelector<HTMLButtonElement>('#reader-next-btn');
  const mode = settings.reader_mode;
  const isRtl = mode === 'double-rtl';
  const canBack = readerStepDestination(readerPage, -1, detail.total, mode) !== null;
  const canForward = readerStepDestination(readerPage, 1, detail.total, mode) !== null;
  if (counter) counter.textContent = `${readerPage} / ${detail.total}`;
  if (slider) {
    slider.dir = isRtl ? 'rtl' : 'ltr';
    slider.value = String(readerPage);
    slider.style.setProperty('--pct', sliderPct(readerPage, detail.total));
    slider.setAttribute('aria-valuetext', `第 ${readerPage} 页，共 ${detail.total} 页`);
  }
  if (prevBtn) {
    prevBtn.disabled = isRtl ? !canForward : !canBack;
    prevBtn.setAttribute('aria-label', isRtl ? '下一页' : '上一页');
    prevBtn.title = isRtl ? '下一页' : '上一页';
  }
  if (nextBtn) {
    nextBtn.disabled = isRtl ? !canBack : !canForward;
    nextBtn.setAttribute('aria-label', isRtl ? '上一页' : '下一页');
    nextBtn.title = isRtl ? '上一页' : '下一页';
  }
}

function makeReaderImageNode(galleryUrl: string, pageNum: number, total: number): HTMLDivElement {
  const box = document.createElement('div');
  box.className = 'reader-img-box';
  box.dataset.page = String(pageNum);

  const overlay = document.createElement('div');
  overlay.className = 'reader-overlay-msg';
  overlay.innerHTML = `<div class="spinner"></div><span>正在加载第 ${pageNum} 页…</span>`;
  box.appendChild(overlay);

  const img = document.createElement('img');
  img.className = 'reader-img';
  img.alt = `第 ${pageNum} 页`;
  img.setAttribute('fetchpriority', 'high');
  img.decoding = 'async';
  img.style.opacity = '0';
  const nonce = pageReloadNonces.get(pageNum);
  img.src = pageSrc(galleryUrl, pageNum, total, nonce);

  img.addEventListener('load', () => {
    if (nonce !== undefined && pageReloadNonces.get(pageNum) === nonce) {
      pageReloadNonces.delete(pageNum);
    }
    overlay.remove();
    img.style.opacity = '1';
  });
  img.addEventListener('error', () => {
    overlay.innerHTML = `<span class="reader-err-text">第 ${pageNum} 页加载失败（节点可能繁忙）</span>
      <button type="button" class="btn prominent" data-reload-specific="${pageNum}">换源重试</button>`;
  });

  box.appendChild(img);
  return box;
}

function loadWebtoonSlotImage(
  slot: HTMLDivElement,
  galleryUrl: string,
  pageNum: number,
  total: number,
) {
  slot.dataset.loaded = '1';
  slot.innerHTML = `<span class="webtoon-page-tag">${pageNum} / ${total}</span><div class="spinner"></div>`;
  const img = document.createElement('img');
  img.alt = `第 ${pageNum} 页`;
  img.decoding = 'async';
  const nonce = pageReloadNonces.get(pageNum);
  img.src = pageSrc(galleryUrl, pageNum, total, nonce);
  img.addEventListener('load', () => {
    if (nonce !== undefined && pageReloadNonces.get(pageNum) === nonce) {
      pageReloadNonces.delete(pageNum);
    }
    slot.querySelector('.spinner')?.remove();
    slot.style.minHeight = 'auto';
  });
  img.addEventListener('error', () => {
    slot.querySelector('.spinner')?.remove();
    img.remove();
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'btn prominent';
    btn.textContent = `第 ${pageNum} 页加载失败 · 换源重试`;
    btn.dataset.reloadSpecific = String(pageNum);
    slot.appendChild(btn);
  });
  slot.appendChild(img);
}

function reloadReaderPage(pageNum: number) {
  if (!detail) return;
  pageReloadNonces.set(pageNum, Date.now());
  if (settings.reader_mode === 'webtoon') {
    const slot = document.querySelector<HTMLDivElement>(`.webtoon-slot[data-page="${pageNum}"]`);
    if (slot) {
      loadWebtoonSlotImage(slot, detail.gallery.url, pageNum, detail.total);
    }
  } else {
    updateReaderStage();
  }
  showStatus(`正在为第 ${pageNum} 页切换 H@H 节点重新加载…`);
}

function reloadActiveReaderSpread() {
  if (!detail) return;
  const pages = readerSpreadPages(readerPage, detail.total, settings.reader_mode);
  const now = Date.now();
  for (const p of pages) {
    pageReloadNonces.set(p, now);
  }
  if (settings.reader_mode === 'webtoon') {
    const slot = document.querySelector<HTMLDivElement>(`.webtoon-slot[data-page="${readerPage}"]`);
    if (slot) {
      loadWebtoonSlotImage(slot, detail.gallery.url, readerPage, detail.total);
    }
  } else {
    updateReaderStage();
  }
  const label = pages.length > 1 ? `第 ${Math.min(...pages)}–${Math.max(...pages)} 页` : `第 ${pages[0]} 页`;
  showStatus(`正在为${label}切换 H@H 节点重新加载…`);
}

function updateReaderStage() {
  if (!detail) return;
  const d = detail;
  const stage = document.querySelector<HTMLDivElement>('#reader-stage');
  if (!stage) return;

  stopWebtoonTrackers();

  const mode = settings.reader_mode;
  const fit = settings.fit_mode;
  readerPage = Math.max(1, Math.min(d.total, Math.floor(readerPage) || 1));
  stage.className = 'reader-stage';
  if (fit === 'width') stage.classList.add('fit-width');
  if (fit === 'original') stage.classList.add('fit-original');
  if (mode === 'double-rtl' || mode === 'double-ltr') stage.classList.add('double-mode');

  updateReaderHud();
  saveReadProgress(d.gallery, readerPage, d.total);
  predecodeUpcoming(d.gallery.url, readerSpreadStart(readerPage, d.total, mode), d.total);

  if (mode === 'webtoon') {
    stage.classList.add('webtoon-mode');
    stage.innerHTML = '';
    const frag = document.createDocumentFragment();
    for (let p = 1; p <= d.total; p++) {
      const slot = document.createElement('div');
      slot.className = 'webtoon-slot';
      slot.dataset.page = String(p);
      slot.innerHTML = `<span class="webtoon-page-tag">${p} / ${d.total}</span><div class="spinner"></div>`;
      frag.appendChild(slot);
    }
    stage.appendChild(frag);

    // Observer is strictly for lazy-loading images, never for clobbering readerPage.
    webtoonObserver = new IntersectionObserver(
      (recs) => {
        for (const rec of recs) {
          if (!rec.isIntersecting) continue;
          const slot = rec.target as HTMLDivElement;
          const p = Number(slot.dataset.page);
          if (!slot.dataset.loaded) {
            loadWebtoonSlotImage(slot, d.gallery.url, p, d.total);
          }
        }
      },
      { root: stage, rootMargin: '900px 0px' },
    );
    const slots = Array.from(stage.querySelectorAll<HTMLDivElement>('.webtoon-slot'));
    slots.forEach((el) => webtoonObserver?.observe(el));

    // Jump directly to current page before enabling user scroll tracking.
    webtoonIgnoreScrollUntil = performance.now() + 260;
    stage
      .querySelector<HTMLDivElement>(`.webtoon-slot[data-page="${readerPage}"]`)
      ?.scrollIntoView({ behavior: 'instant' as ScrollBehavior });

    let scrollRaf: number | null = null;
    const onWebtoonScroll = () => {
      if (performance.now() < webtoonIgnoreScrollUntil) return;
      if (scrollRaf !== null) return;
      scrollRaf = window.requestAnimationFrame(() => {
        scrollRaf = null;
        if (view !== 'reader' || settings.reader_mode !== 'webtoon' || !detail) return;
        const atBottom = stage.scrollTop + stage.clientHeight >= stage.scrollHeight - 8;
        let detected = readerPage;
        if (atBottom) {
          detected = d.total;
        } else {
          const anchorY = stage.scrollTop + Math.min(180, stage.clientHeight * 0.25);
          for (const slot of slots) {
            const top = slot.offsetTop;
            const bottom = top + slot.offsetHeight;
            if (bottom > anchorY) {
              detected = Number(slot.dataset.page) || detected;
              break;
            }
          }
        }
        if (detected !== readerPage) {
          readerPage = detected;
          updateReaderHud();
          saveReadProgress(d.gallery, readerPage, d.total);
          predecodeUpcoming(d.gallery.url, readerPage, d.total);
        }
      });
    };
    stage.addEventListener('scroll', onWebtoonScroll, { passive: true });
    webtoonScrollCleanup = () => {
      stage.removeEventListener('scroll', onWebtoonScroll);
      if (scrollRaf !== null) {
        window.cancelAnimationFrame(scrollRaf);
        scrollRaf = null;
      }
    };
    return;
  }

  stage.innerHTML = '';
  stage.scrollTop = 0;
  stage.scrollLeft = 0;
  const spread = document.createElement('div');
  spread.className = 'reader-spread';
  const pagesToShow = readerSpreadPages(readerPage, d.total, mode);
  for (const p of pagesToShow) {
    spread.appendChild(makeReaderImageNode(d.gallery.url, p, d.total));
  }
  stage.appendChild(spread);
}

function jumpReaderTo(page: number) {
  if (!detail) return;
  const next = Math.max(1, Math.min(detail.total, Math.floor(page) || 1));
  if (next === readerPage) return;
  readerPage = next;
  if (settings.reader_mode === 'webtoon') {
    webtoonIgnoreScrollUntil = performance.now() + 500;
    document
      .querySelector<HTMLDivElement>(`.webtoon-slot[data-page="${readerPage}"]`)
      ?.scrollIntoView({ behavior: 'smooth' });
    updateReaderHud();
    saveReadProgress(detail.gallery, readerPage, detail.total);
    predecodeUpcoming(detail.gallery.url, readerPage, detail.total);
  } else {
    updateReaderStage();
  }
}

function stepReader(delta: number) {
  if (!detail) return;
  const dest = readerStepDestination(readerPage, delta, detail.total, settings.reader_mode);
  if (dest !== null) {
    jumpReaderTo(dest);
  }
}

async function toggleFullscreen() {
  try {
    readerFullscreen = !readerFullscreen;
    await getCurrentWindow().setFullscreen(readerFullscreen);
    const winCap = document.querySelector<HTMLElement>('#reader-win-capsule');
    if (winCap) winCap.style.display = readerFullscreen ? 'none' : '';
  } catch {
    // ignore
  }
}

async function exitReader() {
  if (view !== 'reader') return;
  stopReaderTimers();
  if (readerFullscreen) {
    readerFullscreen = false;
    try {
      await getCurrentWindow().setFullscreen(false);
    } catch {
      // ignore
    }
  }
  if (readerReturnView === 'downloads') {
    section = 'downloads';
    view = 'downloads';
  } else if (readerReturnView === 'list') {
    view = section;
  } else {
    view = 'detail';
  }
  await flushReadProgress();
  try {
    await api.syncReaderChrome(false);
  } catch {
    // ignore
  }
  renderShell(readerReturnView !== 'detail', true);
}

function returnFromDetail() {
  document.querySelector<HTMLInputElement>('#search-input')?.blur();
  ++requestSeq;
  clearSkeletonTimer();
  view = section;
  errorText = '';
  loading = false;
  if (isFeedSection(section) && !catalog && !(section === 'cloud_favorites' && !session.logged_in)) {
    void loadCatalog(null, false, 1);
    return;
  }
  renderShell(true, true);
}

function navigateToSection(nextSec: Section) {
  if (view === nextSec && section === nextSec) {
    document.querySelector('#content-scroller')?.scrollTo({ top: 0, behavior: 'smooth' });
    return;
  }
  ++requestSeq;
  clearSkeletonTimer();
  saveCurrentTabState();
  section = nextSec;
  view = nextSec;
  settingsNotice = null;
  errorText = '';
  loading = false;
  clearArmedDestructive();

  if (isFeedSection(nextSec)) {
    const saved = tabStates.get(tabKey(settings.site, nextSec));
    if (saved && saved.catalog) {
      catalog = saved.catalog;
      cursor = saved.cursor;
      currentPage = saved.page;
      pageHistory = new Map(saved.pageHistory);
      query = saved.query;
      restoreExcludedCatsFromMask(saved.excludedMask);
      if (nextSec === 'cloud_favorites') cloudFavCat = saved.favcat;
      savedScroll = saved.scrollTop;
      renderShell(true, false);
      return;
    }
    catalog = null;
    cursor = null;
    currentPage = 1;
    pageHistory = new Map();
    if (nextSec === 'cloud_favorites') cloudFavCat = null;
    if (nextSec !== 'front') query = '';
    if (nextSec === 'cloud_favorites' && !session.logged_in) {
      renderShell(false, false);
      return;
    }
    void loadCatalog(null, false, 1);
  } else {
    savedScroll = sectionScrolls.get(nextSec) ?? 0;
    renderShell(true, false);
  }
}

function openSettingsPage() {
  document.querySelector<HTMLInputElement>('#search-input')?.blur();
  ++requestSeq;
  clearSkeletonTimer();
  loading = false;
  errorText = '';
  saveCurrentTabState();
  section = 'settings';
  view = 'settings';
  savedScroll = sectionScrolls.get('settings') ?? 0;
  renderShell(true, false);
  void api
    .cacheStats()
    .then((st) => {
      cacheStatsData = st;
      if (view === 'settings') patchCacheMeterInPlace();
    })
    .catch(() => {});
  if (session.logged_in && !imageQuota && !imageQuotaLoading) {
    void refreshImageQuota(true);
  }
}

// ---------- Event Listeners ----------
app.addEventListener('submit', async (event) => {
  const form = event.target as HTMLFormElement;
  event.preventDefault();
  const fd = new FormData(form);

  if (form.id === 'search-form') {
    const raw = String(fd.get('q') ?? '').trim();
    form.querySelector<HTMLInputElement>('#search-input')?.blur();
    if (/^https?:\/\/(e-hentai|exhentai)\.org\/g\//i.test(raw)) {
      void openDetail(raw);
      return;
    }
    saveCurrentTabState();
    query = raw;
    if (!isFeedSection(section) || section === 'popular') section = 'front';
    void loadCatalog(null, false, 1);
  } else if (form.id === 'page-jump-form') {
    const num = Number(fd.get('page'));
    if (Number.isFinite(num) && num >= 1) {
      void goToCatalogPage(num);
    }
  } else if (form.id === 'settings-all-form') {
    try {
      settings = await api.saveSettings({
        ...settings,
        proxy_url: String(fd.get('proxy_url') ?? '').trim(),
        preload_count: Number(fd.get('preload_count') ?? 8),
        concurrency: Number(fd.get('concurrency') ?? 6),
        reader_mode: String(fd.get('reader_mode') ?? 'single') as AppSettings['reader_mode'],
        fit_mode: String(fd.get('fit_mode') ?? 'contain') as AppSettings['fit_mode'],
        cache_limit_mb: Number(fd.get('cache_limit_mb') ?? 1024),
        mem_cache_mb: Number(fd.get('mem_cache_mb') ?? 96),
        meta_cache_minutes: Number(fd.get('meta_cache_minutes') ?? 15),
      });
      cacheStatsData = await api.cacheStats();
      settingsNotice = { kind: 'ok', text: '设置已保存并立即生效。' };
      renderShell(false, false);
    } catch (e) {
      settingsNotice = { kind: 'error', text: errMsg(e) };
      renderShell(false, false);
    }
  } else if (form.id === 'cookie-import-form') {
    const dialog = document.querySelector<HTMLDialogElement>('#cookie-modal');
    const errBox = document.querySelector<HTMLDivElement>('#cookie-modal-error');
    const submitBtn = document.querySelector<HTMLButtonElement>('#cookie-submit-btn');
    if (errBox) errBox.textContent = '';
    if (submitBtn) {
      submitBtn.disabled = true;
      submitBtn.textContent = '验证中…';
    }
    try {
      session = await api.importCookies({
        rawCookie: String(fd.get('raw') ?? ''),
        memberId: String(fd.get('memberId') ?? ''),
        passHash: String(fd.get('passHash') ?? ''),
        igneous: String(fd.get('igneous') ?? ''),
      });
      if (session.logged_in) preferredFavSection = 'cloud_favorites';
      cloudFavSlotsCache = null;
      imageQuota = null;
      imageQuotaError = '';
      tabStates.clear();
      dialog?.close();
      settingsNotice = {
        kind: session.has_igneous ? 'ok' : 'warn',
        text: session.ex_message || 'Cookie 已保存。',
      };
      if (view === 'settings') {
        renderShell(false, false);
        if (session.logged_in) void refreshImageQuota(true);
      }
    } catch (e) {
      if (errBox) errBox.textContent = errMsg(e);
      else showStatus(errMsg(e));
    } finally {
      if (submitBtn) {
        submitBtn.disabled = false;
        submitBtn.textContent = '验证并保存';
      }
    }
  }
});

app.addEventListener('change', (event) => {
  const el = event.target as HTMLElement;
  if (el.id === 'reader-mode-sel') {
    el.blur();
    void persistSettingPatch({
      reader_mode: (el as HTMLSelectElement).value as AppSettings['reader_mode'],
    });
    updateReaderStage();
  } else if (el.id === 'reader-fit-sel') {
    el.blur();
    const nextFit = (el as HTMLSelectElement).value as AppSettings['fit_mode'];
    void persistSettingPatch({ fit_mode: nextFit });
    if (settings.reader_mode === 'webtoon') {
      const stage = document.querySelector<HTMLDivElement>('#reader-stage');
      if (stage) {
        stage.classList.toggle('fit-width', nextFit === 'width');
        stage.classList.toggle('fit-original', nextFit === 'original');
      }
    } else {
      updateReaderStage();
    }
  } else if (el.id === 'reader-slider') {
    el.blur();
    const next = Number((el as HTMLInputElement).value);
    if (next >= 1 && detail && next <= detail.total) {
      jumpReaderTo(next);
    }
  }
});

app.addEventListener('input', (event) => {
  const el = event.target as HTMLElement;
  if (el.id === 'reader-slider' && detail) {
    const slider = el as HTMLInputElement;
    const val = Number(slider.value);
    slider.style.setProperty('--pct', sliderPct(val, detail.total));
    const counter = document.querySelector('#reader-counter');
    if (counter) counter.textContent = `${val} / ${detail.total}`;
  }
});

app.addEventListener('click', async (event) => {
  const targetEl = event.target as HTMLElement;

  if (targetEl.closest('.bookmarklet-pill')) {
    event.preventDefault();
    showStatus('请用鼠标按住「拖到书签栏同步」，拖放到默认浏览器的书签栏上，再在 E-Hentai 页面点击它。');
    return;
  }

  // Reader click navigation zones (left/right flip in paged mode; click toggles HUD in webtoon mode)
  if (view === 'reader') {
    const interactive = targetEl.closest('button, select, input, .glass-capsule');
    if (!interactive) {
      const stage = document.querySelector('#reader-stage');
      if (stage && stage.contains(targetEl)) {
        if (settings.reader_mode === 'webtoon') {
          readerHudHidden = !readerHudHidden;
          document.querySelector('#reader-root')?.classList.toggle('hud-hidden', readerHudHidden);
          return;
        }
        const rect = stage.getBoundingClientRect();
        const relX = (event.clientX - rect.left) / rect.width;
        const isRtl = settings.reader_mode === 'double-rtl';
        if (relX < 0.32) stepReader(isRtl ? 1 : -1);
        else if (relX > 0.68) stepReader(isRtl ? -1 : 1);
        else {
          readerHudHidden = !readerHudHidden;
          document.querySelector('#reader-root')?.classList.toggle('hud-hidden', readerHudHidden);
        }
        return;
      }
    }
  }

  const button = targetEl.closest<HTMLButtonElement>('button');
  if (!button || button.disabled) return;

  if (button.dataset.pageGo) {
    void goToCatalogPage(Number(button.dataset.pageGo));
    return;
  }
  if (button.dataset.removeHistory) {
    const url = button.dataset.removeHistory;
    try {
      const updated = await api.libraryRemoveHistory(url);
      if (updated) entries.set(url, updated);
      else entries.delete(url);
      showStatus('已从阅读历史移除。');
      renderShell(false, false);
    } catch (e) {
      showStatus(errMsg(e));
    }
    return;
  }
  if (button.dataset.open) {
    void openDetail(button.dataset.open);
    return;
  }
  if (button.dataset.openExternal) {
    try {
      await api.openExternal(button.dataset.openExternal);
    } catch (e) {
      showStatus(errMsg(e));
    }
    return;
  }
  if (button.dataset.readPage) {
    openReader(Number(button.dataset.readPage), 'detail');
    return;
  }
  if (button.dataset.overviewPage !== undefined && detail) {
    void openDetail(detail.gallery.url, Number(button.dataset.overviewPage));
    return;
  }
  if (button.dataset.localPage !== undefined && button.dataset.localKind) {
    const nextPage = Math.max(1, Number(button.dataset.localPage) || 1);
    if (button.dataset.localKind === 'favorites') localFavPage = nextPage;
    else localHistoryPage = nextPage;
    renderShell(false, true);
    return;
  }
  if (button.dataset.searchTag) {
    saveCurrentTabState();
    query = button.dataset.searchTag;
    section = 'front';
    void loadCatalog(null, false, 1);
    return;
  }
  if (button.dataset.reloadSpecific) {
    reloadReaderPage(Number(button.dataset.reloadSpecific));
    return;
  }
  if (button.dataset.favTab) {
    const chosen = button.dataset.favTab as 'cloud_favorites' | 'favorites';
    preferredFavSection = chosen;
    navigateToSection(chosen);
    return;
  }
  if (button.dataset.favFolder !== undefined) {
    const nextCat = button.dataset.favFolder === 'all' ? null : Number(button.dataset.favFolder);
    if (nextCat === cloudFavCat && section === 'cloud_favorites') return;
    cloudFavCat = nextCat;
    void loadCatalog(null, false, 1);
    return;
  }
  if (button.dataset.autoUpdate !== undefined) {
    const enabled = button.dataset.autoUpdate === 'true';
    await persistSettingPatch({ auto_check_updates: enabled });
    syncAutoUpdateUiInPlace();
    showStatus(enabled ? '已开启启动时自动检测更新。' : '已关闭启动时自动检测更新。');
    return;
  }
  if (button.dataset.nav) {
    const targetNav = button.dataset.nav as Section;
    if (targetNav === 'favorites') {
      navigateToSection(session.logged_in ? preferredFavSection : 'favorites');
    } else {
      navigateToSection(targetNav);
    }
    return;
  }
  if (button.dataset.site) {
    const nextSite = button.dataset.site as Site;
    if (nextSite === settings.site) return;
    if (nextSite === 'private' && !session.has_igneous) {
      settingsNotice = {
        kind: 'warn',
        text: session.logged_in
          ? '尚未获取有效的里站通行证 (igneous)。切换清洁代理节点后点击「刷新里站通行证」即可。'
          : '访问里站需要先同步 E-Hentai 账号，点击下方「浏览器同步」即可完成。',
      };
      openSettingsPage();
      return;
    }
    if (view === 'detail') {
      await persistSettingPatch({ site: nextSite });
      if (isFeedSection(section)) {
        const saved = tabStates.get(tabKey(nextSite, section));
        if (saved && saved.catalog) {
          catalog = saved.catalog;
          cursor = saved.cursor;
          currentPage = saved.page;
          pageHistory = new Map(saved.pageHistory);
          query = saved.query;
          restoreExcludedCatsFromMask(saved.excludedMask);
          if (section === 'cloud_favorites') cloudFavCat = saved.favcat;
          savedScroll = saved.scrollTop;
        } else {
          catalog = null;
          cursor = null;
          currentPage = 1;
          pageHistory = new Map();
          savedScroll = 0;
        }
      }
      syncSiteUiInPlace();
      showStatus(`已切换为${nextSite === 'private' ? '里站' : '表站'}，返回列表后生效。`);
      return;
    }
    saveCurrentTabState();
    await persistSettingPatch({ site: nextSite });
    if (isFeedSection(section)) {
      const saved = tabStates.get(tabKey(nextSite, section));
      if (saved && saved.catalog) {
        ++requestSeq;
        clearSkeletonTimer();
        loading = false;
        errorText = '';
        catalog = saved.catalog;
        cursor = saved.cursor;
        currentPage = saved.page;
        pageHistory = new Map(saved.pageHistory);
        query = saved.query;
        restoreExcludedCatsFromMask(saved.excludedMask);
        if (section === 'cloud_favorites') cloudFavCat = saved.favcat;
        savedScroll = saved.scrollTop;
        renderShell(true, false);
      } else {
        catalog = null;
        cursor = null;
        currentPage = 1;
        pageHistory = new Map();
        void loadCatalog(null, false, 1);
      }
    } else {
      syncSiteUiInPlace();
    }
    return;
  }
  if (button.dataset.themeChoice) {
    const nextTheme = button.dataset.themeChoice as AppSettings['theme'];
    await persistSettingPatch({ theme: nextTheme });
    syncThemeUiInPlace();
    return;
  }
  if (button.dataset.qualityChoice) {
    const nextQ = button.dataset.qualityChoice as AppSettings['image_quality'];
    await persistSettingPatch({ image_quality: nextQ });
    syncQualityUiInPlace();
    const label =
      nextQ === 'strict_original'
        ? '严格原图（遇限流绝不降级）'
        : nextQ === 'prefer_original'
          ? '优先原图（温和并发防限流）'
          : '标准画质';
    showStatus(`图片画质：${label}`);
    return;
  }

  switch (button.dataset.action) {
    case 'go-home':
      navigateToSection('front');
      break;
    case 'win-min':
      void getCurrentWindow().minimize();
      break;
    case 'win-max':
      void getCurrentWindow().toggleMaximize();
      break;
    case 'win-close':
      await flushReadProgress();
      void getCurrentWindow().close();
      break;
    case 'toggle-sidebar':
      toggleSidebarInPlace();
      break;
    case 'cycle-theme': {
      const nextTheme: AppSettings['theme'] =
        settings.theme === 'system' ? 'light' : settings.theme === 'light' ? 'dark' : 'system';
      await persistSettingPatch({ theme: nextTheme });
      const label =
        nextTheme === 'system' ? '跟随系统' : nextTheme === 'light' ? '浅色模式' : '深色模式';
      showStatus(`外观主题：${label}`);
      syncThemeUiInPlace();
      break;
    }
    case 'clear-search':
      query = '';
      if (view === section && isFeedSection(section)) void loadCatalog(null, false, 1);
      else {
        const searchEl = document.querySelector<HTMLInputElement>('#search-input');
        if (searchEl) searchEl.value = '';
        if (view !== 'detail' && view !== 'reader') renderShell(false, false);
      }
      break;
    case 'clear-cats':
      excludedCats.clear();
      syncFilterTriggerBadge();
      if (isFeedSection(section)) void loadCatalog(null, false, 1);
      else renderShell(false, false);
      break;
    case 'refresh-catalog':
      void loadCatalog(cursor, true, currentPage);
      break;
    case 'page-first-cat':
      void goToCatalogPage(1);
      break;
    case 'page-prev-cat':
      if (catalog?.previous) void loadCatalog(catalog.previous, false, Math.max(1, currentPage - 1));
      else if (currentPage > 1) void goToCatalogPage(currentPage - 1);
      break;
    case 'page-next-cat':
      if (catalog?.next) void loadCatalog(catalog.next, false, currentPage + 1);
      break;
    case 'page-last-cat':
      if (catalog?.last) {
        const total = estimateTotalPages(catalog);
        void loadCatalog(catalog.last, false, total ?? Math.max(currentPage + 1, 2));
      }
      break;
    case 'back-list':
      returnFromDetail();
      break;
    case 'retry-detail':
      void openDetail(detailUrl, 0, true);
      break;
    case 'open-settings':
      openSettingsPage();
      break;
    case 'check-update':
      void runUpdateCheck(false);
      break;
    case 'install-update':
      void runUpdateInstall();
      break;
    case 'open-cloud-fav':
      if (detail) {
        void openCloudFavModal(detail.gallery.url, detail.gallery.title, button);
      }
      break;
    case 'open-archive-modal':
      if (detail) {
        void openArchiveModal(
          detail.gallery.url,
          detail.gallery.gid,
          detail.gallery.title,
          detail.archiver_url,
          button,
        );
      }
      break;
    case 'refresh-quota':
      clearArmedDestructive();
      void refreshImageQuota(false);
      break;
    case 'reset-quota':
      if (!imageQuota || imageQuota.mode !== 'account' || imageQuota.current <= 0) break;
      if (armedDestructive !== 'reset-quota') {
        armDestructive('reset-quota');
        patchQuotaRowInPlace();
        break;
      }
      clearArmedDestructive();
      imageQuotaLoading = true;
      patchQuotaRowInPlace();
      try {
        imageQuota = await api.resetImageQuota();
        imageQuotaError = '';
        showStatus(`图片配额已重置：当前 ${imageQuota.current.toLocaleString()} / ${imageQuota.limit.toLocaleString()}`);
      } catch (e) {
        const msg = errMsg(e);
        imageQuotaError = msg;
        showStatus(msg);
      } finally {
        imageQuotaLoading = false;
        if (view === 'settings') patchQuotaRowInPlace();
      }
      break;
    case 'dl-open-archive': {
      const gid = Number(button.dataset.gid);
      const item = downloads.get(gid);
      if (item) {
        void openArchiveModal(item.gallery.url, item.gallery.gid, item.gallery.title, null, button);
      }
      break;
    }
    case 'start-browser-sync':
      button.disabled = true;
      try {
        browserSync = await api.startBrowserSync(true);
        settingsNotice = {
          kind: 'ok',
          text: '已在系统默认浏览器打开 E-Hentai，等待同步传回 Cookie…',
        };
        renderShell(false, false);
      } catch (e) {
        button.disabled = false;
        settingsNotice = { kind: 'error', text: errMsg(e) };
        renderShell(false, false);
      }
      break;
    case 'stop-browser-sync':
      browserSync = null;
      void api.stopBrowserSync().catch(() => {});
      renderShell(false, false);
      break;
    case 'copy-sync-snippet':
      if (browserSync) {
        try {
          await navigator.clipboard.writeText(browserSync.console_snippet);
          showStatus('已复制同步指令！切到默认浏览器的 E-Hentai 页面按 F12 → Console 粘贴回车即可。');
        } catch {
          showStatus('复制失败，请重试。');
        }
      }
      break;
    case 'open-login':
      try {
        await api.openLogin(!session.logged_in);
        showStatus('已打开内置登录窗口，登录后自动捕获 Cookie 并保留登录态。');
      } catch (e) {
        showStatus(errMsg(e));
      }
      break;
    case 'refresh-igneous':
      button.disabled = true;
      settingsNotice = { kind: 'warn', text: '正在使用当前网络干净请求里站申请 igneous…' };
      if (view === 'settings') renderShell(false, false);
      try {
        const [summary, probe] = await api.refreshIgneous();
        session = summary;
        tabStates.clear();
        settingsNotice = {
          kind: probe.status === 'unlocked' ? 'ok' : 'warn',
          text: probe.message,
        };
      } catch (e) {
        settingsNotice = { kind: 'error', text: errMsg(e) };
      }
      if (view === 'settings') renderShell(false, false);
      break;
    case 'logout':
      try {
        session = await api.logout();
        browserSync = null;
        cloudFavSlotsCache = null;
        cloudFavCat = null;
        imageQuota = null;
        imageQuotaError = '';
        preferredFavSection = 'favorites';
        tabStates.clear();
        if (settings.site === 'private') await persistSettingPatch({ site: 'public' });
        settingsNotice = { kind: 'ok', text: '已退出登录并清除本地会话。' };
        renderShell(false, false);
      } catch (e) {
        showStatus(errMsg(e));
      }
      break;
    case 'open-cookie-modal':
      modalReturnFocusSelector = '[data-action="open-cookie-modal"]';
      document.querySelector<HTMLDialogElement>('#cookie-modal')?.showModal();
      break;
    case 'close-cookie-modal':
      document.querySelector<HTMLDialogElement>('#cookie-modal')?.close();
      break;
    case 'toggle-pass-vis': {
      const input = document.querySelector<HTMLInputElement>('#c-hash');
      if (input) {
        const show = input.type === 'password';
        input.type = show ? 'text' : 'password';
        button.setAttribute('aria-pressed', String(show));
        button.innerHTML = icon(show ? 'eyeOff' : 'eye', 15);
      }
      break;
    }
    case 'clear-history':
      if (armedDestructive !== 'clear-history') {
        armDestructive('clear-history');
        renderShell(false, false);
        break;
      }
      clearArmedDestructive();
      try {
        const remaining = await api.libraryClearHistory();
        entries.clear();
        for (const e of remaining) entries.set(e.gallery.url, e);
        showStatus('阅读历史已清空（本地收藏完整保留）。');
        renderShell(false, true);
      } catch (e) {
        showStatus(errMsg(e));
      }
      break;
    case 'prune-cache':
      try {
        cacheStatsData = await api.pruneCache();
        showStatus('已按设定上限整理完成。');
        if (view === 'settings') renderShell(false, false);
      } catch (e) {
        showStatus(errMsg(e));
      }
      break;
    case 'clear-cache':
      if (armedDestructive !== 'clear-cache') {
        armDestructive('clear-cache');
        renderShell(false, false);
        break;
      }
      clearArmedDestructive();
      try {
        cacheStatsData = await api.clearCache();
        predecodedUrls.clear();
        prefetchedDetailUrls.clear();
        tabStates.clear();
        showStatus('缓存已清空（离线下载完整保留）。');
        renderShell(false, false);
      } catch (e) {
        showStatus(errMsg(e));
      }
      break;
    case 'toggle-favorite':
      if (detail) {
        const wanted = !entries.get(detail.gallery.url)?.favorite;
        try {
          const updated = await api.libraryUpdate({
            gallery: detail.gallery,
            favorite: wanted,
            page: null,
            total: detail.total,
          });
          entries.set(detail.gallery.url, updated);
          showStatus(wanted ? '已加入本地收藏。' : '已移出本地收藏。');
          renderShell(false, false);
        } catch (e) {
          showStatus(errMsg(e));
        }
      }
      break;
    case 'share-detail':
      if (detail) void shareGallery(detail.gallery, false);
      break;
    case 'read-offline': {
      const gid = Number(button.dataset.gid);
      const item = downloads.get(gid);
      if (item) openOfflineReader(item, view === 'downloads' ? 'downloads' : 'list');
      break;
    }
    case 'export-zip': {
      const gid = Number(button.dataset.gid);
      if (gid) void handleExportZip(gid);
      break;
    }
    case 'start-download':
      if (detail) {
        try {
          const item = await api.downloadStart(detail.gallery, detail.total);
          downloads.set(item.gallery.gid, item);
          syncSidebarDownloadBadge();
          showStatus('已开始离线下载全本。');
          renderShell(false, false);
        } catch (e) {
          showStatus(errMsg(e));
        }
      }
      break;
    case 'pause-download':
      try {
        await api.downloadPause(Number(button.dataset.gid));
      } catch (e) {
        showStatus(errMsg(e));
      }
      break;
    case 'resume-download': {
      const gid = Number(button.dataset.gid);
      const item = downloads.get(gid);
      if (item) {
        try {
          const updated = await api.downloadStart(item.gallery, item.total);
          downloads.set(gid, updated);
          syncSidebarDownloadBadge();
          renderShell(false, false);
        } catch (e) {
          showStatus(errMsg(e));
        }
      }
      break;
    }
    case 'delete-download': {
      const gid = Number(button.dataset.gid);
      const key = `del-${gid}`;
      if (armedDestructive !== key) {
        armDestructive(key);
        renderShell(false, false);
        break;
      }
      clearArmedDestructive();
      try {
        await api.downloadDelete(gid);
        downloads.delete(gid);
        syncSidebarDownloadBadge();
        showStatus('已删除离线下载文件。');
        renderShell(false, false);
      } catch (e) {
        showStatus(errMsg(e));
      }
      break;
    }
    case 'close-reader':
      void exitReader();
      break;
    case 'reader-prev':
      stepReader(settings.reader_mode === 'double-rtl' ? 1 : -1);
      break;
    case 'reader-next':
      stepReader(settings.reader_mode === 'double-rtl' ? -1 : 1);
      break;
    case 'reader-open-jump':
      openReaderInlineJump();
      break;
    case 'reload-page':
      reloadActiveReaderSpread();
      break;
    case 'toggle-fullscreen':
      void toggleFullscreen();
      break;
  }
});

// Mouse wheel page turning in Single / Double reader modes
let lastWheelFlipAt = 0;
app.addEventListener(
  'wheel',
  (event) => {
    if (view !== 'reader' || settings.reader_mode === 'webtoon') return;
    if (event.ctrlKey || Math.abs(event.deltaY) < 4) return;
    const stage = document.querySelector<HTMLDivElement>('#reader-stage');
    if (!stage || !stage.contains(event.target as Node)) return;

    const canScrollVert = stage.scrollHeight > stage.clientHeight + 6;
    const atTop = stage.scrollTop <= 4;
    const atBottom = stage.scrollTop + stage.clientHeight >= stage.scrollHeight - 4;

    if (canScrollVert) {
      if (event.deltaY > 0 && !atBottom) return;
      if (event.deltaY < 0 && !atTop) return;
    }

    event.preventDefault();
    const now = performance.now();
    if (now - lastWheelFlipAt < 140) return;
    lastWheelFlipAt = now;
    stepReader(event.deltaY > 0 ? 1 : -1);
  },
  { passive: false },
);

// Desktop Standard Keyboard Shortcuts (keyboards.md, sidebars.md, settings.md)
document.addEventListener('keydown', (event) => {
  const activeTag = (event.target as HTMLElement | null)?.tagName;
  const inInput = activeTag === 'INPUT' || activeTag === 'TEXTAREA' || activeTag === 'SELECT';

  if (event.ctrlKey && event.key === ',') {
    event.preventDefault();
    if (view === 'reader') void exitReader().then(() => openSettingsPage());
    else openSettingsPage();
    return;
  }
  if (event.ctrlKey && (event.key.toLowerCase() === 'b' || event.key === '\\') && view !== 'reader') {
    event.preventDefault();
    toggleSidebarInPlace();
    return;
  }
  if (
    ((event.ctrlKey && (event.key.toLowerCase() === 'f' || event.key.toLowerCase() === 'k')) ||
      (!event.ctrlKey && !event.altKey && !event.metaKey && !inInput && event.key === '/')) &&
    view !== 'reader'
  ) {
    event.preventDefault();
    const input = document.querySelector<HTMLInputElement>('#search-input');
    input?.focus();
    input?.select();
    return;
  }
  if (event.altKey && event.key === 'ArrowLeft' && view === 'detail') {
    event.preventDefault();
    returnFromDetail();
    return;
  }

  if (view !== 'reader' || inInput || event.ctrlKey || event.altKey || event.metaKey) return;
  if (document.querySelector('#ctx-menu:popover-open')) return;

  const isRtl = settings.reader_mode === 'double-rtl';
  switch (event.key) {
    case 'Escape':
      event.preventDefault();
      if (readerFullscreen) void toggleFullscreen();
      else void exitReader();
      break;
    case 'Home':
      event.preventDefault();
      jumpReaderTo(1);
      break;
    case 'End':
      event.preventDefault();
      if (detail) jumpReaderTo(detail.total);
      break;
    case 'ArrowRight':
    case 'd':
    case 'D':
      event.preventDefault();
      stepReader(isRtl ? -1 : 1);
      break;
    case 'ArrowLeft':
    case 'a':
    case 'A':
      event.preventDefault();
      stepReader(isRtl ? 1 : -1);
      break;
    case 'PageDown':
      event.preventDefault();
      stepReader(1);
      break;
    case 'PageUp':
      event.preventDefault();
      stepReader(-1);
      break;
    case ' ':
      if (settings.reader_mode !== 'webtoon') {
        event.preventDefault();
        stepReader(1);
      }
      break;
    case 'r':
    case 'R':
      event.preventDefault();
      reloadActiveReaderSpread();
      break;
    case 'h':
    case 'H':
      event.preventDefault();
      readerHudHidden = !readerHudHidden;
      document.querySelector('#reader-root')?.classList.toggle('hud-hidden', readerHudHidden);
      break;
    case 'f':
    case 'F':
    case 'F11':
      event.preventDefault();
      void toggleFullscreen();
      break;
  }
});

// ---------- Bootstrap ----------
async function bootstrap() {
  try {
    const [loadedSettings, loadedSession, loadedEntries, loadedDownloads, loadedCache] =
      await Promise.all([
        api.getSettings(),
        api.getSession(),
        api.libraryList(),
        api.downloadList(),
        api.cacheStats(),
      ]);
    settings = loadedSettings;
    session = loadedSession;
    preferredFavSection = session.logged_in ? 'cloud_favorites' : 'favorites';
    cacheStatsData = loadedCache;
    try {
      const win = getCurrentWindow();
      const [winTheme, isMax] = await Promise.all([win.theme(), win.isMaximized()]);
      if (winTheme === 'dark' || winTheme === 'light') osTheme = winTheme;
      winMaximized = isMax;
      void win.onResized(async () => {
        try {
          const nextMax = await win.isMaximized();
          if (nextMax !== winMaximized) {
            winMaximized = nextMax;
            syncWindowControlsInPlace();
          }
        } catch {
          // ignore
        }
      });
    } catch {
      // fallback to defaults
    }
    applyTheme(settings.theme);
    for (const e of loadedEntries) entries.set(e.gallery.url, e);
    for (const d of loadedDownloads) downloads.set(d.gallery.gid, d);

    if (settings.site === 'private' && !session.has_igneous) {
      settings.site = 'public';
    }
  } catch (e) {
    showStatus(`初始化失败：${errMsg(e)}`);
  }

  await listen<SessionSummary>('auth-updated', (event) => {
    session = event.payload;
    if (session.logged_in) preferredFavSection = 'cloud_favorites';
    browserSync = null;
    cloudFavSlotsCache = null;
    imageQuota = null;
    imageQuotaError = '';
    tabStates.clear();
    settingsNotice = {
      kind: session.has_igneous ? 'ok' : 'warn',
      text: session.ex_message || '账号同步成功！',
    };
    showStatus(
      session.has_igneous
        ? '同步成功，表站与里站均已解锁！'
        : '表站登录态已同步成功；里站状态请查看账号页面说明。',
    );
    if (view !== 'reader') {
      renderShell(false, false);
      if (view === 'settings' && session.logged_in) void refreshImageQuota(true);
    }
  });

  await listen<DownloadItem>('download-progress', (event) => {
    const item = event.payload;
    const prev = downloads.get(item.gallery.gid);
    downloads.set(item.gallery.gid, item);
    syncSidebarDownloadBadge();

    if (view === 'downloads') {
      const row = document.querySelector<HTMLDivElement>(`.download-row[data-dl-gid="${item.gallery.gid}"]`);
      const sameLayout =
        row &&
        prev &&
        prev.status === item.status &&
        (prev.completed > 0) === (item.completed > 0);
      if (sameLayout) {
        const pct = item.total > 0 ? Math.min(100, Math.round((item.completed / item.total) * 100)) : 0;
        const fill = row.querySelector<HTMLDivElement>('.progress-bar-fill');
        if (fill) fill.style.width = `${pct}%`;
        const line = row.querySelector<HTMLDivElement>('.download-status-line');
        if (line) {
          line.innerHTML = renderDownloadStatusInner(item, pct);
        }
        return;
      }
      renderShell(false, false);
    } else if (view === 'detail' && detail?.gallery.gid === item.gallery.gid) {
      const btn = document.querySelector<HTMLButtonElement>('#detail-dl-btn');
      if (btn && prev && prev.status === 'downloading' && item.status === 'downloading') {
        btn.textContent = `下载中 ${item.completed}/${item.total} · 暂停`;
        return;
      }
      renderShell(false, false);
    }
  });

  await listen<number>('download-removed', (event) => {
    downloads.delete(event.payload);
    syncSidebarDownloadBadge();
    if (view === 'downloads') renderShell(false, false);
  });

  await listen<'light' | 'dark'>('os-theme-changed', (event) => {
    osTheme = event.payload === 'dark' ? 'dark' : 'light';
    if (settings.theme === 'system') {
      applyTheme('system');
      if (view !== 'reader') syncThemeUiInPlace();
    }
  });

  await listen<UpdateProgressEvent>('update-progress', (event) => {
    updateProgress = event.payload;
    if (view === 'settings') {
      patchUpdateProgressInPlace(event.payload);
    }
  });

  await listen<ArchiveProgressEvent>('archive-progress', (event) => {
    if (archiveDialog) {
      archiveDialog.progress = event.payload;
      patchArchiveProgressInPlace(event.payload);
    }
  });

  window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', (ev) => {
    osTheme = ev.matches ? 'dark' : 'light';
    if (settings.theme === 'system') {
      applyTheme('system');
      if (view !== 'reader') syncThemeUiInPlace();
    }
  });

  // Hover-to-prefetch gallery details & preview thumbnails after 140ms hover
  app.addEventListener('pointerover', (event) => {
    const card = (event.target as HTMLElement | null)?.closest<HTMLButtonElement>('.gallery-card[data-open]');
    const url = card?.dataset.open;
    if (!url || prefetchedDetailUrls.has(url)) return;
    if (hoverPrefetchTimer !== null) window.clearTimeout(hoverPrefetchTimer);
    hoverPrefetchTimer = window.setTimeout(() => {
      hoverPrefetchTimer = null;
      if (prefetchedDetailUrls.size > 64) {
        const first = prefetchedDetailUrls.values().next().value;
        if (first) prefetchedDetailUrls.delete(first);
      }
      prefetchedDetailUrls.add(url);
      void api.prefetchDetail(url).catch(() => {
        prefetchedDetailUrls.delete(url);
      });
    }, 140);
  });

  app.addEventListener('pointerout', (event) => {
    const card = (event.target as HTMLElement | null)?.closest<HTMLButtonElement>('.gallery-card[data-open]');
    if (card && hoverPrefetchTimer !== null) {
      window.clearTimeout(hoverPrefetchTimer);
      hoverPrefetchTimer = null;
    }
  });

  window.addEventListener('beforeunload', flushReadProgress);
  initContextMenu();
  ensureFilterPopover();

  const firstCatalog = loadCatalog(null, false, 1);
  await Promise.race([
    firstCatalog,
    new Promise<void>((resolve) => window.setTimeout(resolve, 160)),
  ]);
  if (!document.querySelector('.app-shell')) {
    loading = true;
    renderShell(false, false);
  }
  requestAnimationFrame(() => {
    requestAnimationFrame(() => {
      void api.showMainWindow().catch(() => {});
    });
  });

  if (settings.auto_check_updates) {
    window.setTimeout(() => {
      void runUpdateCheck(true);
    }, 3200);
  }
}

// ---------- Native Popover Liquid Glass Context Menu ----------
type CtxItemSpec =
  | { kind: 'sep' }
  | {
      kind: 'cmd';
      label: string;
      iconName: string;
      danger?: boolean;
      run: () => void | Promise<void>;
    };

let ctxOpener: HTMLElement | null = null;
let ctxCommands: Array<() => void | Promise<void>> = [];

function ensureContextMenuDom(): { anchor: HTMLDivElement; menu: HTMLDivElement } {
  let anchor = document.querySelector<HTMLDivElement>('#ctx-anchor');
  let menu = document.querySelector<HTMLDivElement>('#ctx-menu');
  if (!anchor) {
    anchor = document.createElement('div');
    anchor.id = 'ctx-anchor';
    anchor.setAttribute('aria-hidden', 'true');
    document.body.appendChild(anchor);
  }
  if (!menu) {
    menu = document.createElement('div');
    menu.id = 'ctx-menu';
    menu.setAttribute('popover', 'auto');
    document.body.appendChild(menu);

    menu.addEventListener('click', (e) => {
      const btn = (e.target as HTMLElement | null)?.closest<HTMLButtonElement>('button[data-ctx-idx]');
      if (!btn) return;
      const idx = Number(btn.dataset.ctxIdx);
      const fn = ctxCommands[idx];
      try {
        menu?.hidePopover();
      } catch {
        // ignore
      }
      if (fn) void fn();
    });

    menu.addEventListener('keydown', (e) => {
      const items = [...menu!.querySelectorAll<HTMLButtonElement>('button.ctx-item')];
      if (!items.length) return;
      const current = items.indexOf(document.activeElement as HTMLButtonElement);
      if (e.key === 'ArrowDown') {
        e.preventDefault();
        items[(current + 1 + items.length) % items.length]?.focus();
      } else if (e.key === 'ArrowUp') {
        e.preventDefault();
        items[(current - 1 + items.length) % items.length]?.focus();
      } else if (e.key === 'Home') {
        e.preventDefault();
        items[0]?.focus();
      } else if (e.key === 'End') {
        e.preventDefault();
        items[items.length - 1]?.focus();
      } else if (e.key === 'Tab') {
        try {
          menu?.hidePopover();
        } catch {
          // ignore
        }
      }
    });

    menu.addEventListener('toggle', (e) => {
      const ev = e as ToggleEvent;
      if (ev.newState === 'closed' && ctxOpener) {
        const prev = ctxOpener;
        ctxOpener = null;
        if (prev.isConnected) prev.focus({ preventScroll: true });
      }
    });
  }
  return { anchor, menu };
}

function showContextMenu(
  x: number,
  y: number,
  label: string,
  specs: CtxItemSpec[],
  darkSurface = false,
  opener: HTMLElement | null = null,
) {
  const { anchor, menu } = ensureContextMenuDom();
  ctxOpener = opener;
  ctxCommands = [];

  const supportsFocusgroup = 'focusgroup' in HTMLElement.prototype;
  const rowsHtml = specs
    .map((spec) => {
      if (spec.kind === 'sep') return '<hr aria-hidden="true" />';
      const idx = ctxCommands.push(spec.run) - 1;
      const roleAttr = supportsFocusgroup ? '' : ' role="menuitem"';
      return `<button type="button" class="ctx-item${spec.danger ? ' danger' : ''}" data-ctx-idx="${idx}"${roleAttr}>${icon(spec.iconName, 14)}<span>${esc(spec.label)}</span></button>`;
    })
    .join('');

  menu.classList.toggle('ctx-dark', darkSurface);
  const menuRoleAttr = supportsFocusgroup ? '' : ' role="menu"';
  menu.innerHTML = `<div class="ctx-list" focusgroup="menu nomemory"${menuRoleAttr} aria-label="${esc(label)}">${rowsHtml}</div>`;

  anchor.style.left = `${x}px`;
  anchor.style.top = `${y}px`;

  try {
    if (menu.matches(':popover-open')) menu.hidePopover();
    (menu as HTMLElement & { showPopover: (opts?: { source?: HTMLElement }) => void }).showPopover({
      source: anchor,
    });
  } catch {
    menu.showPopover();
  }

  if (!CSS.supports('position-area', 'block-end')) {
    const rect = menu.getBoundingClientRect();
    const clampedX = Math.max(8, Math.min(x, window.innerWidth - rect.width - 8));
    const clampedY = Math.max(8, Math.min(y, window.innerHeight - rect.height - 8));
    menu.style.left = `${clampedX}px`;
    menu.style.top = `${clampedY}px`;
  }
}

function initContextMenu() {
  document.addEventListener('contextmenu', (event) => {
    const target = event.target as HTMLElement | null;
    if (!target) return;

    if (target.closest('input, textarea, [contenteditable="true"]')) return;

    if (view === 'reader' && detail) {
      event.preventDefault();
      const d = detail;
      const pageEl = target.closest<HTMLElement>('[data-page]');
      const parsedPage = pageEl ? Number(pageEl.dataset.page) : NaN;
      const targetPage = Number.isFinite(parsedPage) && parsedPage > 0 ? parsedPage : readerPage;
      const dl = downloads.get(d.gallery.gid);
      const specs: CtxItemSpec[] = [
        {
          kind: 'cmd',
          label: `保存第 ${targetPage} 页图片…`,
          iconName: 'save',
          run: () => handleSaveReaderPage(d.gallery.url, targetPage, d.gallery.title),
        },
        {
          kind: 'cmd',
          label: `换源重载第 ${targetPage} 页`,
          iconName: 'refresh',
          run: () => reloadReaderPage(targetPage),
        },
        { kind: 'sep' },
        {
          kind: 'cmd',
          label: '分享画廊（复制标题与链接）',
          iconName: 'share',
          run: () => shareGallery(d.gallery, false),
        },
        {
          kind: 'cmd',
          label: '仅复制画廊链接',
          iconName: 'link',
          run: () => shareGallery(d.gallery, true),
        },
      ];
      if (dl && dl.completed > 0) {
        specs.push(
          { kind: 'sep' },
          {
            kind: 'cmd',
            label: '导出 ZIP / CBZ 压缩包…',
            iconName: 'archive',
            run: () => handleExportZip(d.gallery.gid),
          },
        );
      }
      showContextMenu(event.clientX, event.clientY, '阅读器操作', specs, true, target);
      return;
    }

    const card = target.closest<HTMLButtonElement>('.gallery-card[data-open]');
    if (card?.dataset.open) {
      event.preventDefault();
      const url = card.dataset.open;
      const g = galleryIndex.get(url) ?? entries.get(url)?.gallery;
      if (!g) return;
      const entry = entries.get(url);
      const dl = downloads.get(g.gid);
      const isFav = Boolean(entry?.favorite);
      const isOfflineReady = Boolean(dl && dl.completed > 0);
      const inHistory = view === 'history';

      const specs: CtxItemSpec[] = [
        {
          kind: 'cmd',
          label: '打开画廊详情',
          iconName: 'eye',
          run: () => openDetail(g.url),
        },
        {
          kind: 'cmd',
          label: isOfflineReady ? '直接离线阅读' : entry && entry.page > 1 ? `继续阅读 · 第 ${entry.page} 页` : '立即开始阅读',
          iconName: 'book',
          run: async () => {
            if (dl && dl.completed > 0) {
              openOfflineReader(dl, 'list');
              return;
            }
            await openDetail(g.url);
            if (view === 'detail' && detail?.gallery.url === g.url && detail.total > 0) {
              const p = entry && entry.page > 0 && entry.page <= detail.total ? entry.page : 1;
              openReader(p, 'detail');
            }
          },
        },
        {
          kind: 'cmd',
          label: '云端收藏 / 管理分类…',
          iconName: 'cloud',
          run: () => openCloudFavModal(g.url, g.title, card),
        },
        {
          kind: 'cmd',
          label: isFav ? '移出本地收藏' : '加入本地收藏',
          iconName: 'bookmark',
          run: async () => {
            try {
              const updated = await api.libraryUpdate({
                gallery: g,
                favorite: !isFav,
                page: null,
                total: g.pages || null,
              });
              entries.set(g.url, updated);
              showStatus(!isFav ? '已加入本地收藏。' : '已移出本地收藏。');
              if (view === 'favorites') renderShell(false, false);
            } catch (e) {
              showStatus(errMsg(e));
            }
          },
        },
      ];

      if (isOfflineReady && dl) {
        specs.push({
          kind: 'cmd',
          label: '导出 ZIP / CBZ 压缩包…',
          iconName: 'archive',
          run: () => handleExportZip(g.gid),
        });
      } else {
        specs.push({
          kind: 'cmd',
          label: '离线下载全本',
          iconName: 'download',
          run: async () => {
            try {
              let total = g.pages;
              if (!total) {
                const d = await api.detail(g.url, 0, false);
                total = d.total;
              }
              const item = await api.downloadStart(g, total);
              downloads.set(item.gallery.gid, item);
              syncSidebarDownloadBadge();
              showStatus('已开始后台并发离线下载。');
            } catch (e) {
              showStatus(errMsg(e));
            }
          },
        });
      }

      specs.push(
        {
          kind: 'cmd',
          label: '官方原图归档 (ZIP)…',
          iconName: 'archive',
          run: () => openArchiveModal(g.url, g.gid, g.title, null, card),
        },
        { kind: 'sep' },
        {
          kind: 'cmd',
          label: '分享画廊（复制标题与链接）',
          iconName: 'share',
          run: () => shareGallery(g, false),
        },
        {
          kind: 'cmd',
          label: '仅复制画廊链接',
          iconName: 'link',
          run: () => shareGallery(g, true),
        },
        {
          kind: 'cmd',
          label: '在浏览器打开',
          iconName: 'globe',
          run: async () => {
            try {
              await api.openExternal(g.url);
            } catch (e) {
              showStatus(errMsg(e));
            }
          },
        },
      );

      if (inHistory) {
        specs.push(
          { kind: 'sep' },
          {
            kind: 'cmd',
            label: '移出阅读历史',
            iconName: 'trash',
            danger: true,
            run: async () => {
              try {
                const updated = await api.libraryRemoveHistory(g.url);
                if (updated) entries.set(g.url, updated);
                else entries.delete(g.url);
                showStatus('已从阅读历史移除。');
                renderShell(false, false);
              } catch (e) {
                showStatus(errMsg(e));
              }
            },
          },
        );
      }

      showContextMenu(event.clientX, event.clientY, '画廊快捷操作', specs, false, card);
      return;
    }

    event.preventDefault();
  });
}

void bootstrap();
