import { releaseNotes } from './releaseNotes';
import { cachePollDelay, progressDelay } from './historyTiming';
import { bindFolderDrag, bindFolderStrip, readFolderOrder, sortFolders, moveFolder } from './folderStrip';
import { readSearches, validSearch, tagColor, tagPaint, localTags, taggedGallery, type SavedSearch } from './savedSearch';
import { listen } from '@tauri-apps/api/event';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { type HistoryProfile, api, localImage, pageSrc, thumbSrc } from './api';
import { bindReaderMotion, firstPaint, turnDirection, waitForSpread } from './readerMotion';
import { ReaderPreviews } from './readerPreview';
import { ReaderImages } from './readerImages';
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
  type Gallery,
  type LocalBook,
  type ImageQuotaInfo,
  type PreviewItem,
  type Section,
  type SessionSummary,
  type Site,
  type UpdateInfo,
  type UpdateProgressEvent,
  type View,
} from './types';
import { LibraryIndex, DownloadIndex, appendGalleries, galleryByUrl, removeGallery, lastVisibleBoundary } from './indexes';
import './style.css';

const APP_VERSION = '3.1.17';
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
  { id: 'popular', label: '热门画廊', icon: 'flame' },
  { id: 'top', label: '排行榜', icon: 'ranking' },
  { id: 'watched', label: '关注列表', icon: 'eye' },
];

const LIBRARY_ITEMS: Array<{ id: Section; label: string; icon: string }> = [
  { id: 'favorites', label: '我的收藏', icon: 'bookmark' },
  { id: 'downloads', label: '离线下载', icon: 'download' },
  { id: 'history', label: '阅读历史', icon: 'clock' },
];

// Unified 1.7px SF-Symbol-inspired vector icon set
const ICONS: Record<string, string> = {
  folderOpen: '<path d="M3 18V5a1 1 0 0 1 1-1h5l2 2h8a1 1 0 0 1 1 1v3M3 19h16l3-9H6l-3 9Z"/>',
  sidebar: '<rect x="3" y="4" width="18" height="16" rx="3"/><path d="M9 4v16"/>',
  list: '<path d="M8 5h13M8 12h13M8 19h13"/><circle cx="3" cy="5" r="1"/><circle cx="3" cy="12" r="1"/><circle cx="3" cy="19" r="1"/>',
  grid: '<rect x="3.5" y="3.5" width="7" height="7" rx="1.6"/><rect x="13.5" y="3.5" width="7" height="7" rx="1.6"/><rect x="3.5" y="13.5" width="7" height="7" rx="1.6"/><rect x="13.5" y="13.5" width="7" height="7" rx="1.6"/>',
  flame: '<path d="M12 2.5c.6 4-3 6-3 9.7a5 5 0 0 0 10 0c0-3.1-1.9-5.3-3.1-6.8-.2 1.7-1.4 2.9-2.5 3.1.3-1.9-.1-4.3-1.4-6Z"/>',
  eye: '<path d="M2.5 12s3.5-6.5 9.5-6.5S21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12Z"/><circle cx="12" cy="12" r="2.8"/>',
  bookmark: '<path d="M6.5 4.5h11v15.5l-5.5-3.8-5.5 3.8V4.5Z"/>',
  account: '<circle cx="12" cy="8" r="4"/><path d="M4 21v-1a8 6 0 0 1 16 0v1"/>',
  ranking: '<path d="M3 20h18M5 16v-5h3v5M11 16V4h3v12M17 16V8h3v8"/>',
  cloudDone: '<path d="M7.5 18.5h9.2a4.3 4.3 0 0 0 .8-8.5A5.8 5.8 0 0 0 6.3 8.5 3.9 3.9 0 0 0 7.5 18.5Z"/><path d="m9 12 2 2 4-4"/>',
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
  minus: '<path d="M5 12h14"/>',
  plus: '<path d="M5 12h14M12 5v14"/>',
  rename: '<path d="m4 16 12-12a2.8 2.8 0 0 1 4 4L8 20l-5 1 1-5Zm10-10 4 4"/>',
  folderHandle: '<path d="M4 7h16M4 12h16M4 17h16"/>',
  folderMore: '<path d="m5 6 6 6-6 6m8-12 6 6-6 6"/>',
  pagePicker: '<path d="m7 9 5-5 5 5M7 15l5 5 5-5"/>',
  arrowUp: '<path d="M12 18.5V5.5m0 0-5 5M12 5.5l5 5"/>',
  pages: '<rect x="3.5" y="5" width="7" height="14" rx="1.6"/><rect x="13.5" y="5" width="7" height="14" rx="1.6"/>',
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

const categories = new Map(EH_CATEGORIES.map(c => [c.key.toLowerCase(), c]));

function catColor(category: string): string {
  const found = categories.get(category.toLowerCase());
  return found?.color ?? '#8e8e93';
}

function catLabel(category: string): string {
  const found = categories.get(category.toLowerCase());
  return found ? found.label : category || '画廊';
}

// ---------- Per-Tab Progress & Scroll Memory ----------
interface PageBoundary {
  startIndex: number;
  page: number;
}

interface FeedTabState {
  catalog: Catalog | null;
  cursor: string | null;
  page: number;
  pageHistory: Map<number, string>;
  pageBoundaries: PageBoundary[];
  continuousMaxPage: number;
  liveVisiblePage: number;
  query: string;
  excludedMask: number;
  favcat: number | null;
  scrollTop: number;
}

const tabStates = new Map<string, FeedTabState>();
const sectionScrolls = new Map<string, number>();

function tabKey(site: Site, sec: Section): string {
  return `${site}:${sec}${sec === 'top' ? `:${rankingPeriod}` : ''}`;
}

// ---------- App State ----------
let section: Section = 'front';
let view: View = 'front';
let sidebarCollapsed = false;
const layoutKey = 'catviewer.gallery.layout';
let listMode = false;
try { listMode = localStorage.getItem(layoutKey) === 'list'; } catch { /* storage unavailable */ }
let winMaximized = false;

let settings: AppSettings = {
  site: 'public',
  proxy_url: '',
  preload_count: 8,
  concurrency: 6,
  reader_mode: 'single',
  fit_mode: 'contain',
  page_turn: 'slide',
  theme: 'system',
  cache_limit_mb: 1024,
  mem_cache_mb: 96,
  meta_cache_minutes: 15,
  auto_check_updates: true,
  image_quality: 'standard',
  continuous_scroll: true,
};

let session: SessionSummary = {
  logged_in: false,
  member_id: '',
  has_pass_hash: false,
  has_igneous: false,
  igneous_preview: '',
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
const rankingPeriods = [['15', '昨日'], ['13', '月榜'], ['12', '年榜'], ['11', '总榜']] as const;
let rankingPeriod = '15';
let cursor: string | null = null;
let currentPage = 1;
let pageHistory = new Map<number, string>();
let pageBoundaries: PageBoundary[] = [{ startIndex: 0, page: 1 }];
let continuousMaxPage = 1;
let liveVisiblePage = 1;
let appendingCatalog = false;
let appendErrorText = '';
let floatingJumpOpen = false;
let consecutiveEmptyAppends = 0;
let catalogSentinelObserver: IntersectionObserver | null = null;
let catalogScrollCleanup: (() => void) | null = null;
let cloudFavCat: number | null = null;
let cloudSortByPosted = false;
const pendingCloudRemovals = new Set<string>();

function invalidateCloudTabs() {
  tabStates.delete(tabKey('public', 'cloud_favorites'));
  tabStates.delete(tabKey('private', 'cloud_favorites'));
}
let preferredFavSection: 'cloud_favorites' | 'favorites' = 'favorites';
let cloudFavSlotsCache: (CloudFavSlot & { count?: number })[] | null = null;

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
let spreadRevision = 0;
let pendingProgress: { gallery: Gallery; page: number; total: number } | null = null;
let progressSaveTimer: number | null = null;
let hoverPrefetchTimer: number | null = null;
let skeletonTimer: number | null = null;
const prefetchedDetailUrls = new Set<string>();

function clearSkeletonTimer() {
  const outgoing = document.querySelector<HTMLElement>('#content-inner .gallery-grid[inert]');
  if (outgoing) {
    outgoing.inert = false;
    outgoing.removeAttribute('aria-busy');
  }
  if (skeletonTimer !== null) {
    window.clearTimeout(skeletonTimer);
    skeletonTimer = null;
  }
}

const entries = new LibraryIndex();
const downloads = new DownloadIndex();
let requestSeq = 0;
let savedScroll = 0;

// Reader state (in-place updates, never nuking DOM on page flips)
let readerPage = 1;
let readerHudHidden = false;
let readerFullscreen = false;
let readerCachedPages = new Set<number>();
let readerReturnView: 'detail' | 'downloads' | 'list' = 'detail';
let wakeCachePoll: (() => void) | undefined;
let cancelCachePoll: (() => void) | null = null;
let webtoonObserver: IntersectionObserver | null = null;
let webtoonScrollCleanup: (() => void) | null = null;
let webtoonIgnoreScrollUntil = 0;
let webtoonAnchor: Element | null = null;

function releaseWebtoonAnchor() {
  webtoonAnchor = null;
  webtoonIgnoreScrollUntil = 0;
}

function alignWebtoon(slot: Element) {
  webtoonAnchor = slot;
  slot.scrollIntoView({ behavior: 'instant' });
}
let savedSettings = settings;
let savingSettings = 0;
let settingsQueue = Promise.resolve();
let draftField: HTMLInputElement | undefined;
let draftTimer: number | undefined;
const preparedPages = new ReaderImages();
let previews: ReaderPreviews | undefined;
let lastPagedTurn = -Infinity;
let nextWarmup: number | undefined;
let pendingFull: number | undefined;
const deferredImages = new WeakMap<HTMLElement, () => void>();
let slowPageTimer: number | undefined;

function clearPageWait() {
  window.clearTimeout(slowPageTimer);
  document.getElementById('reader-counter-slot')?.removeAttribute('aria-busy');
}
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

function patchArmedDestructiveInPlace(key: string | null, armed: boolean): boolean {
  if (!key) return false;
  if (key === 'reset-quota') {
    if (view === 'settings') patchQuotaRowInPlace();
    return true;
  }
  if (key === 'clear-history') {
    const btn = document.querySelector<HTMLButtonElement>('[data-action="clear-history"]');
    if (!btn) return false;
    btn.classList.toggle('armed', armed);
    const span = btn.querySelector('span');
    if (span) span.textContent = armed ? '确认清空？已连接设备也会清空' : '清空历史';
    return true;
  }
  if (key === 'clear-cache') {
    const btn = document.querySelector<HTMLButtonElement>('[data-action="clear-cache"]');
    if (!btn) return false;
    btn.classList.toggle('destructive', armed);
    btn.classList.toggle('armed', armed);
    btn.textContent = armed ? '确认清空？' : '清空缓存';
    return true;
  }
  if (key.startsWith('del-')) {
    const gid = key.slice(4);
    const btn = document.querySelector<HTMLButtonElement>(
      `.dl-slot-btn[data-action="delete-download"][data-gid="${gid}"]`,
    );
    if (!btn) return false;
    btn.classList.toggle('armed', armed);
    btn.setAttribute('aria-label', armed ? '再次点击确认删除' : '删除离线文件');
    btn.title = armed ? '再次点击确认删除' : '删除';
    btn.innerHTML = icon(armed ? 'check' : 'trash', 14);
    return true;
  }
  return false;
}

function armDestructive(key: string) {
  const prev = armedDestructive;
  if (prev && prev !== key) patchArmedDestructiveInPlace(prev, false);
  armedDestructive = key;
  if (!patchArmedDestructiveInPlace(key, true) && view !== 'reader') {
    renderShell(false, false);
  }
  if (armedTimer !== null) window.clearTimeout(armedTimer);
  armedTimer = window.setTimeout(() => {
    const expiredKey = armedDestructive;
    armedDestructive = null;
    armedTimer = null;
    if (!patchArmedDestructiveInPlace(expiredKey, false) && view !== 'reader') {
      renderShell(false, false);
    }
  }, 4000);
}

function clearArmedDestructive() {
  const prev = armedDestructive;
  armedDestructive = null;
  if (armedTimer !== null) {
    window.clearTimeout(armedTimer);
    armedTimer = null;
  }
  if (prev) patchArmedDestructiveInPlace(prev, false);
}

function renderStatusToast() {
  if (!statusMessage) {
    document.querySelector('.status-toast')?.remove();
    return;
  }
  let el = document.querySelector<HTMLDivElement>('.status-toast');
  if (!el) {
    el = document.createElement('div');
    el.className = 'status-toast';
    el.setAttribute('role', 'status');
    el.setAttribute('aria-live', 'polite');
    el.setAttribute('aria-atomic', 'true');
    el.innerHTML = `<span class="status-toast-msg"></span><button type="button" class="status-toast-action" hidden></button><button type="button" class="status-toast-close" aria-label="关闭提示">${icon('close', 13)}</button>`;
    el.addEventListener('pointerenter', clearStatusTimer);
    el.addEventListener('focusin', clearStatusTimer);
    el.addEventListener('pointerleave', () => scheduleStatusDismiss(2500));
    el.addEventListener('focusout', () => scheduleStatusDismiss(2500));
    el.querySelector('.status-toast-action')?.addEventListener('click', () => {
      const fn = statusAction?.onClick;
      dismissStatus();
      fn?.();
    });
    el.querySelector('.status-toast-close')?.addEventListener('click', dismissStatus);
    document.body.appendChild(el);
  }
  const msgEl = el.querySelector<HTMLSpanElement>('.status-toast-msg');
  if (msgEl) msgEl.textContent = statusMessage;
  const actBtn = el.querySelector<HTMLButtonElement>('.status-toast-action');
  if (actBtn) {
    if (statusAction) {
      actBtn.textContent = statusAction.label;
      actBtn.hidden = false;
    } else {
      actBtn.hidden = true;
    }
  }
}

function isReaderActive(): boolean {
  return view === 'reader';
}

function isFeedSection(s: Section): boolean {
  return s === 'front' || s === 'popular' || s === 'top' || s === 'watched' || s === 'cloud_favorites';
}

function isFeedView(v: View): boolean {
  return v !== 'reader' && v !== 'detail' && isFeedSection(v);
}

function feedParam(s: Section): string {
  if (s === 'top') return `top:${rankingPeriod}`;
  if (s === 'popular') return 'popular';
  if (s === 'watched') return 'watched';
  if (s === 'cloud_favorites') return cloudSortByPosted ? 'favorites:posted' : 'favorites';
  return 'front';
}

// Keep pagination on the public ranking feed. Only gallery actions use the selected site.
function routeRankings(data: Catalog, sec: Section, site: Site): Catalog {
  if (sec !== 'top') return data;
  for (const gallery of data.galleries) {
    const url = new URL(gallery.url);
    if (url.hostname !== 'e-hentai.org' && url.hostname !== 'exhentai.org') continue;
    url.hostname = site === 'private' ? 'exhentai.org' : 'e-hentai.org';
    gallery.url = url.href;
  }
  return data;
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

function resetContinuousTracking(page = 1) {
  const safePage = Math.max(1, page);
  pageBoundaries = [{ startIndex: 0, page: safePage }];
  continuousMaxPage = safePage;
  liveVisiblePage = safePage;
  appendingCatalog = false;
  appendErrorText = '';
  floatingJumpOpen = false;
  consecutiveEmptyAppends = 0;
}

function saveTabState(forceFeed = false) {
  const scrollerTop = document.querySelector('#content-scroller')?.scrollTop ?? 0;
  if (!forceFeed && view !== section) return;
  if (isFeedSection(section)) {
    if (!catalog) return;
    tabStates.set(tabKey(settings.site, section), {
      catalog,
      cursor,
      page: currentPage,
      pageHistory: new Map(pageHistory),
      pageBoundaries: pageBoundaries.map((b) => ({ ...b })),
      continuousMaxPage,
      liveVisiblePage,
      query,
      excludedMask: excludedCatMask(),
      favcat: section === 'cloud_favorites' ? cloudFavCat : null,
      scrollTop: scrollerTop,
    });
  } else {
    sectionScrolls.set(section, scrollerTop);
  }
}

function restoreTabState(site: Site, sec: Section): boolean {
  const saved = tabStates.get(tabKey(site, sec));
  if (!saved?.catalog) return false;
  catalog = saved.catalog;
  cursor = saved.cursor;
  currentPage = saved.page;
  pageHistory = new Map(saved.pageHistory);
  pageBoundaries =
    saved.pageBoundaries.length > 0
      ? saved.pageBoundaries.map((b) => ({ ...b }))
      : [{ startIndex: 0, page: saved.page }];
  continuousMaxPage = Math.max(saved.page, saved.continuousMaxPage);
  liveVisiblePage = Math.max(1, saved.liveVisiblePage);
  appendingCatalog = false;
  appendErrorText = '';
  floatingJumpOpen = false;
  consecutiveEmptyAppends = 0;
  query = saved.query;
  restoreExcludedCatsFromMask(saved.excludedMask);
  if (sec === 'cloud_favorites') cloudFavCat = saved.favcat;
  savedScroll = saved.scrollTop;
  return true;
}

function resetFeedState(sec: Section, clearQueryIfNonFront = false) {
  catalog = null;
  cursor = null;
  currentPage = 1;
  pageHistory = new Map();
  resetContinuousTracking(1);
  if (sec === 'cloud_favorites') cloudFavCat = null;
  if (clearQueryIfNonFront && sec !== 'front') query = '';
}

function estimateTotalPages(cat: Catalog | null): number | null {
  if (!cat) return null;
  if (cat.total_results !== null && cat.total_results > 0) {
    return Math.max(continuousMaxPage, currentPage, Math.ceil(cat.total_results / 25));
  }
  if (!cat.previous && !cat.next) return Math.max(continuousMaxPage, currentPage);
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
function recordCatalogCursors(data: Catalog) {
  if (cursor) pageHistory.set(currentPage, cursor);
  if (data.first) pageHistory.set(1, data.first);
  if (data.previous && currentPage > 1) pageHistory.set(currentPage - 1, data.previous);
  if (data.next) pageHistory.set(currentPage + 1, data.next);
  saveTabState(true);
}

async function runWithDeferredSkeleton(
  seq: number,
  work: () => Promise<void>,
  onErrorToast: (msg: string) => string | null,
  animateOnDone: boolean,
) {
  clearSkeletonTimer();
  errorText = '';
  const outgoingFolders = section === 'cloud_favorites'
    && document.querySelector('.fav-folder-bar + .gallery-grid:has(.gallery-card)');
  const switching = view === section && isFeedSection(section) && !catalog && !outgoingFolders;
  if (switching) {
    loading = true;
    renderShell(false, false);
  }
  const outgoing = switching ? null : document.querySelector<HTMLElement>('#content-inner .gallery-grid:has(.gallery-card)');
  if (outgoing) {
    outgoing.inert = true;
    syncSiteUiInPlace();
    syncSegmented('data-ranking-period', rankingPeriod);
  }
  if (!switching) skeletonTimer = window.setTimeout(() => {
    if (seq === requestSeq && !isReaderActive()) {
      if (outgoing?.isConnected) {
        outgoing.setAttribute('aria-busy', 'true');
      } else {
        loading = true;
        renderShell(false, false);
      }
    }
  }, 140);
  try {
    await work();
  } catch (e) {
    if (seq !== requestSeq) return;
    errorText = errMsg(e);
    const toast = onErrorToast(errorText);
    if (toast) showStatus(toast);
  } finally {
    if (seq === requestSeq) {
      clearSkeletonTimer();
      loading = false;
      if (!isReaderActive()) renderShell(false, animateOnDone);
    }
  }
}

function catalogFilters(sec: Section, site: Site) {
  return {
    site: sec === 'top' ? 'public' as const : site,
    feed: feedParam(sec),
    query,
    cats: sec === 'front' || sec === 'watched' ? excludedCatMask() : 0,
    favcat: sec === 'cloud_favorites' ? cloudFavCat : null,
  };
}

async function loadCatalog(
  nextCursor: string | null = null,
  forceRefresh = false,
  targetPage = 1,
  initialIndexes?: Promise<unknown>,
) {
  const seq = ++requestSeq;
  if (!isFeedSection(section)) section = 'front';
  view = section;
  cursor = nextCursor;
  currentPage = Math.max(1, targetPage);
  appendingCatalog = false;
  appendErrorText = '';
  floatingJumpOpen = false;
  consecutiveEmptyAppends = 0;
  if (nextCursor === null && currentPage === 1) {
    pageHistory = new Map();
  }
  await runWithDeferredSkeleton(
    seq,
    async () => {
      const [data] = await Promise.all([
        api.catalog({ ...catalogFilters(section, settings.site), cursor: nextCursor, forceRefresh: forceRefresh || (section === 'watched' && !nextCursor) }),
        initialIndexes,
      ]);
      if (seq !== requestSeq) return;
      catalog = routeRankings(data, section, settings.site);
      if (data.fav_folders.length > 0) {
        cacheFolderNames(data.fav_folders);
      }
      cursor = data.current_url || nextCursor;
      resetContinuousTracking(currentPage);
      recordCatalogCursors(data);
    },
    (msg) => (catalog ? `翻页或刷新失败：${msg}` : null),
    true,
  );
}

async function goToCatalogPage(rawTarget: number) {
  if (!catalog || !isFeedSection(section)) return;
  const totalPages = estimateTotalPages(catalog);
  let targetPage = Math.max(1, Math.floor(rawTarget));
  if (totalPages !== null) targetPage = Math.min(totalPages, targetPage);

  if (settings.continuous_scroll) {
    const loadedBoundary = pageBoundaries.find((b) => b.page === targetPage);
    if (loadedBoundary) {
      const scroller = document.querySelector<HTMLElement>('#content-scroller');
      const grid = document.querySelector<HTMLDivElement>('#content-inner .gallery-grid');
      const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
      const behavior: ScrollBehavior = reduceMotion ? 'auto' : 'smooth';
      if (loadedBoundary.startIndex === 0 && scroller) {
        scroller.scrollTo({ top: 0, behavior });
      } else {
        const targetCard = grid?.children[loadedBoundary.startIndex] as HTMLElement | undefined;
        if (targetCard && scroller) {
          const sRect = scroller.getBoundingClientRect();
          const cRect = targetCard.getBoundingClientRect();
          const nextTop = Math.max(0, scroller.scrollTop + (cRect.top - sRect.top) - 72);
          scroller.scrollTo({ top: nextTop, behavior });
        }
      }
      liveVisiblePage = targetPage;
      patchFloatingPagerNumberInPlace();
      return;
    }
  } else if (targetPage === currentPage) {
    return;
  }

  if (targetPage === 1) {
    void loadCatalog(catalog.first ?? null, false, 1);
    return;
  }
  if (targetPage === currentPage - 1 && catalog.previous) {
    void loadCatalog(catalog.previous, false, targetPage);
    return;
  }
  if (targetPage === continuousMaxPage + 1 && catalog.next) {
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
  const curCat = catalog;
  let jumpStartPage = currentPage;
  let jumpStartCursor = cursor ?? curCat.current_url;
  if (targetPage > continuousMaxPage) {
    const maxUrl = pageHistory.get(continuousMaxPage);
    if (maxUrl) {
      jumpStartPage = continuousMaxPage;
      jumpStartCursor = maxUrl;
    }
  }
  appendingCatalog = false;
  appendErrorText = '';
  floatingJumpOpen = false;
  await runWithDeferredSkeleton(
    seq,
    async () => {
      const res = await api.catalogJump({
        ...catalogFilters(section, settings.site),
        startCursor: jumpStartCursor,
        startPage: jumpStartPage,
        targetPage,
        totalPages,
        lastUrl: curCat.last,
      });
      if (seq !== requestSeq) return;
      catalog = routeRankings(res.catalog, section, settings.site);
      currentPage = Math.max(1, res.actual_page);
      cursor = res.catalog.current_url || cursor;
      for (const [p, u] of res.discovered) {
        if (p >= 1 && u) pageHistory.set(p, u);
      }
      resetContinuousTracking(currentPage);
      recordCatalogCursors(res.catalog);
      if (res.approximate) showStatus(`已定位至第 ${currentPage} 页附近`);
    },
    (msg) => (catalog ? `翻页或刷新失败：${msg}` : null),
    true,
  );
}

// ---------- Seamless Continuous Scroll Engine (Incremental DOM Append + Scroll Tracking) ----------
function stopCatalogContinuousTrackers() {
  if (catalogSentinelObserver) {
    catalogSentinelObserver.disconnect();
    catalogSentinelObserver = null;
  }
  if (catalogScrollCleanup) {
    catalogScrollCleanup();
    catalogScrollCleanup = null;
  }
}

function shouldShowFloatingPager(): boolean {
  return (
    settings.continuous_scroll &&
    isFeedView(view) &&
    !loading &&
    Boolean(catalog && catalog.galleries.length > 0)
  );
}

function updateLiveVisiblePageFromScroll() {
  const scroller = document.querySelector<HTMLElement>('#content-scroller');
  if (!scroller || !shouldShowFloatingPager() || pageBoundaries.length === 0) return;

  const grid = document.querySelector<HTMLDivElement>('#content-inner .gallery-grid');
  let detected = pageBoundaries[0].page;

  if (grid && grid.children.length > 0) {
    const atBottom =
      scroller.scrollHeight > scroller.clientHeight + 24 &&
      scroller.scrollTop + scroller.clientHeight >= scroller.scrollHeight - 24;
    if (atBottom) {
      detected = pageBoundaries[pageBoundaries.length - 1].page;
    } else {
      const sRect = scroller.getBoundingClientRect();
      const anchorY = sRect.top + Math.min(180, sRect.height * 0.28);
      const boundary = lastVisibleBoundary(pageBoundaries.length, (i) => {
        const card = grid.children[pageBoundaries[i].startIndex];
        return !!card && card.getBoundingClientRect().top <= anchorY;
      });
      detected = pageBoundaries[boundary].page;
    }
  }

  liveVisiblePage = detected;
  patchFloatingPagerNumberInPlace(scroller.scrollTop);
}

function checkSentinelStillVisible() {
  if (
    !settings.continuous_scroll ||
    appendingCatalog ||
    loading ||
    appendErrorText ||
    !catalog?.next ||
    !isFeedView(view) ||
    consecutiveEmptyAppends >= 3
  ) {
    return;
  }
  requestAnimationFrame(() => {
    const sentinel = document.querySelector<HTMLElement>('#catalog-sentinel');
    const scroller = document.querySelector<HTMLElement>('#content-scroller');
    if (!sentinel || !scroller) return;
    const sRect = scroller.getBoundingClientRect();
    const tRect = sentinel.getBoundingClientRect();
    if (tRect.top <= sRect.bottom + 420) {
      void appendNextCatalogPage();
    }
  });
}

function setupCatalogContinuousTrackers() {
  stopCatalogContinuousTrackers();
  if (!shouldShowFloatingPager()) return;

  const scroller = document.querySelector<HTMLElement>('#content-scroller');
  const sentinel = document.querySelector<HTMLElement>('#catalog-sentinel');
  if (!scroller) return;

  if (sentinel) {
    catalogSentinelObserver = new IntersectionObserver(
      (recs) => {
        for (const rec of recs) {
          if (rec.isIntersecting && !appendErrorText && catalog?.next && !appendingCatalog) {
            void appendNextCatalogPage();
            break;
          }
        }
      },
      { root: scroller, rootMargin: '420px 0px' },
    );
    catalogSentinelObserver.observe(sentinel);
  }

  let scrollRaf: number | null = null;
  const onCatalogScroll = () => {
    if (scrollRaf !== null) return;
    scrollRaf = window.requestAnimationFrame(() => {
      scrollRaf = null;
      updateLiveVisiblePageFromScroll();
    });
  };
  scroller.addEventListener('scroll', onCatalogScroll, { passive: true });
  catalogScrollCleanup = () => {
    scroller.removeEventListener('scroll', onCatalogScroll);
    if (scrollRaf !== null) {
      window.cancelAnimationFrame(scrollRaf);
      scrollRaf = null;
    }
  };

  updateLiveVisiblePageFromScroll();
}

async function appendNextCatalogPage() {
  if (
    !settings.continuous_scroll ||
    appendingCatalog ||
    loading ||
    !catalog?.next ||
    !isFeedView(view) ||
    view !== section
  ) {
    return;
  }

  const seq = requestSeq;
  const targetSite = settings.site;
  const targetSec = section;
  const targetCatalog = catalog;
  const nextCursor = catalog.next;
  const nextPage = continuousMaxPage + 1;

  appendingCatalog = true;
  appendErrorText = '';
  patchCatalogFooterInPlace();
  patchFloatingPagerInPlace();

  try {
    const data = await api.catalog({
      ...catalogFilters(targetSec, targetSite),
      cursor: nextCursor,
      forceRefresh: false,
    });
    if (
      seq !== requestSeq ||
      catalog !== targetCatalog ||
      !settings.continuous_scroll ||
      !isFeedView(view) ||
      view !== targetSec
    ) {
      return;
    }

    routeRankings(data, targetSec, targetSite);
    const oldLen = targetCatalog.galleries.length;
    const newItems = appendGalleries(targetCatalog.galleries, data.galleries);

    if (newItems.length > 0) {
      consecutiveEmptyAppends = 0;
      pageBoundaries.push({ startIndex: oldLen, page: nextPage });
    } else {
      consecutiveEmptyAppends += 1;
    }

    const nextUrl = data.current_url || nextCursor;
    if (nextUrl) pageHistory.set(nextPage, nextUrl);
    if (data.next) pageHistory.set(nextPage + 1, data.next);

    targetCatalog.next = data.next;
    if (data.last) targetCatalog.last = data.last;
    if (data.total_results !== null) targetCatalog.total_results = data.total_results;
    continuousMaxPage = nextPage;

    // Incremental DOM append into .gallery-grid — never wipe existing cards!
    const grid = document.querySelector<HTMLDivElement>('#content-inner .gallery-grid');
    if (grid && newItems.length > 0) {
      const removableMode = targetSec === 'cloud_favorites' ? 'cloud-fav' : false;
      const newCardsHtml = renderCardItemsHtml(newItems, 16, removableMode);
      grid.insertAdjacentHTML('beforeend', newCardsHtml);
    }

    saveTabState(true);
  } catch (e) {
    if (seq !== requestSeq || catalog !== targetCatalog) return;
    appendErrorText = errMsg(e);
    showStatus(`加载第 ${nextPage} 页失败：${appendErrorText}`);
  } finally {
    if (seq === requestSeq) {
      appendingCatalog = false;
      patchCatalogFooterInPlace();
      patchFloatingPagerInPlace();
      updateLiveVisiblePageFromScroll();
      checkSentinelStillVisible();
    }
  }
}

async function openDetail(url: string, overviewPage = 0, forceRefresh = false) {
  const seq = ++requestSeq;
  if (view !== 'detail' && view !== 'reader') {
    saveTabState();
    savedScroll = document.querySelector('#content-scroller')?.scrollTop ?? 0;
  }
  detailUrl = url;
  refreshLibraryPalette();
  if (overviewPage === 0 && (!forceRefresh || detail?.gallery.url !== url)) detail = null;
  view = 'detail';
  await runWithDeferredSkeleton(
    seq,
    async () => {
      const data = await api.detail(url, overviewPage, forceRefresh);
      if (seq !== requestSeq) return;
      const seed = isFeedSection(section) && catalog && galleryByUrl(catalog.galleries).get(data.gallery.url);
      detail = { ...data, gallery: taggedGallery(data.gallery, data.tag_groups, seed || undefined, activeTagPalette()) };
    },
    (msg) => (detail ? `加载画廊预览失败：${msg}` : null),
    overviewPage === 0,
  );
  // Use the time spent on details to decode the resume page in WebView2 too.
  // This joins the native warm-up and reuses the same element on reader entry.
  if (seq === requestSeq && view === 'detail' && detail && detail.total > 0 &&
      overviewPage === 0 && settings.preload_count > 0 && settings.reader_mode !== 'webtoon') {
    const page = entries.get(detail.gallery.url)?.page ?? 1;
    const resume = page > 0 && page <= detail.total ? page : 1;
    preparePage(detail.gallery.url, resume, detail.total);
    if (Object.keys(detail.previews).length) {
      previews = new ReaderPreviews(detail);
      previews.warm(resume);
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

// Project changes into the UI immediately. Serialize disk writes against the last
// accepted settings so an invalid proxy cannot poison subsequent, unrelated edits.
function persistSettingPatch(patch: Partial<AppSettings>): Promise<boolean> {
  const keys = Object.keys(patch) as (keyof AppSettings)[];
  if (keys.every(key => settings[key] === patch[key])) return Promise.resolve(true);
  settings = { ...settings, ...patch };
  if (patch.theme !== undefined) {
    applyTheme(settings.theme);
    syncThemeUiInPlace();
  }
  savingSettings++;
  const job = settingsQueue.then(async () => {
    try {
      const saved = await api.saveSettings({ ...savedSettings, ...patch });
      savedSettings = saved;
      if (patch.theme === 'system' && settings.theme === 'system') {
        const resolved = await api.applyThemeNow('system').catch(() => osTheme);
        if (settings.theme === 'system') {
          osTheme = resolved;
          applyTheme('system', resolved);
          syncThemeUiInPlace();
        }
      }
      return true;
    } catch (error) {
      const rollback = keys.filter(key => settings[key] === patch[key]);
      settings = { ...settings, ...Object.fromEntries(rollback.map(key => [key, savedSettings[key]])) };
      for (const key of rollback) {
        const field = document.querySelector<HTMLInputElement | HTMLSelectElement>(`#settings-all-form [name="${key}"]`);
        if (field && field !== draftField) field.value = String(settings[key]);
      }
      if (rollback.includes('theme')) {
        applyTheme(settings.theme);
        syncThemeUiInPlace();
      }
      showStatus(patch.proxy_url !== undefined ? '代理地址无效，已保留原设置。' : `保存设置失败：${errMsg(error)}`);
      return false;
    } finally {
      if (--savingSettings === 0) settings = savedSettings;
    }
  });
  settingsQueue = job.then(() => {});
  return job;
}

function saveField(field: HTMLSelectElement | HTMLInputElement, final = true) {
  const key = field.name as keyof AppSettings;
  if (!Object.hasOwn(settings, key)) return;
  const value = field.value.trim();
  const numeric = typeof settings[key] === 'number';
  if (numeric && (!value || !field.validity.valid || !Number.isInteger(Number(value)))) {
    if (final && field instanceof HTMLInputElement) {
      field.value = String(settings[key]);
      showStatus(`请输入 ${field.min} 到 ${field.max} 之间的整数，已保留原设置。`);
    }
    return;
  }
  if (key === 'proxy_url' && !final && value && !/^(?:https?|socks5h?):\/\/\S+:\d+\/?$/i.test(value)) return;
  if (field === draftField) {
    window.clearTimeout(draftTimer);
    draftField = undefined;
  }
  if (final) field.value = value;
  void persistSettingPatch({ [key]: numeric ? Number(value) : value }).then(saved => {
    if (saved && view === 'settings' && (key === 'cache_limit_mb' || key === 'mem_cache_mb')) {
      patchCacheMeterInPlace();
    }
  });
}

function flushSettingInput() {
  if (!draftField) return;
  const field = draftField;
  draftField = undefined;
  window.clearTimeout(draftTimer);
  saveField(field);
}

function flushReadProgress(): Promise<void> {
  if (progressSaveTimer !== null) {
    window.clearTimeout(progressSaveTimer);
    progressSaveTimer = null;
  }
  const job = pendingProgress;
  if (!job) return progressQueue;
  pendingProgress = null;
  if (job.gallery.url.startsWith('local:')) {
    try {
      const key = 'reader.page.' + job.gallery.url;
      if (localStorage.getItem(key) !== String(job.page)) localStorage.setItem(key, String(job.page));
    } catch { /* Reading is available even when storage is full. */ }
    return progressQueue;
  }
  progressQueue = progressQueue.then(async () => {
    try {
      const updated = await api.libraryUpdate({
        gallery: job.gallery,
        favorite: null,
        page: job.page,
        total: job.total,
      });
      entries.put(updated);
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
  if (!gallery.url.startsWith('local:')) {
    const now = performance.now();
    firstTurn ??= now;
    if (!urgentSync) queueHistory(progressDelay(now, firstTurn, lastTurnSync), true);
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
  saveTabState();
  savedScroll = document.querySelector('#content-scroller')?.scrollTop ?? savedScroll;
  const entry = entries.get(item.gallery.url);
  const startPage = entry && entry.page > 0 && entry.page <= item.total ? entry.page : 1;
  detailUrl = item.gallery.url;
  detail = fileDetail(item.gallery, item.total);
  openReader(startPage, returnTo);
}

let localBook: LocalBook | null = null;
let localOrigin: { view: View; detail: Detail | null; scroll: number } | null = null;
let openingLocal = false;

async function openLocal(kind: string): Promise<boolean> {
  if (openingLocal) return false;
  openingLocal = true;
  document.getElementById('local-files')?.hidePopover();
  try {
    const book = await api.localOpen(kind);
    if (!book) return false;
    void flushReadProgress();
    if (!localOrigin) {
      localOrigin = {
        view: view === 'reader' ? (readerReturnView === 'list' ? section : readerReturnView) : view,
        detail, scroll: document.getElementById('content-scroller')?.scrollTop ?? savedScroll,
      };
    }
    let start = 1;
    try { start = Number(localStorage.getItem('reader.page.local:' + book.id)) || 1; } catch { /* optional */ }
    stopReaderTimers();
    localBook = book;
    detail = fileDetail({
      url: 'local:' + book.id, title: book.title, pages: book.total, gid: 0, token: '',
      category: '', cover: null, posted: '', rating: 0, uploader: '', language: '', tags: [],
    }, book.total);
    openReader(Number.isInteger(start) && start <= book.total ? start : 1, 'list');
    return true;
  } catch (error) {
    showStatus(errMsg(error));
    return false;
  } finally {
    openingLocal = false;
  }
}

function bindLocalMenu(panel: HTMLElement) {
  panel.ontoggle = async () => {
    if (!panel.matches(':popover-open')) return;
    const recent = panel.querySelector<HTMLElement>('.recent-books')!;
    const books = await api.localRecent().catch(() => []);
    if (!panel.isConnected) return;
    recent.innerHTML = books.length ? `<header>最近打开<button type="button" data-local-clear>清空列表</button></header>` +
      books.map(book => `<button type="button" data-local-open="${esc(book.id)}" title="${esc(book.title)}">${esc(book.title)}</button>`).join('') : '';
  };
}

function fileDetail(gallery: Gallery, total: number): Detail {
  return {
    gallery, total, original_title: '', file_size: '', rating_count: '', favorited_count: '',
    page_size: 20, tag_groups: [], comments: [], previews: {},
    current_overview_page: 0, total_overview_pages: 1,
    cloud_fav_slot: null, cloud_fav_name: '', archiver_url: null,
  };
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
const savedSearchKey = 'catalog.savedSearches.v1';
const allCategoryBits = EH_CATEGORIES.reduce((mask, category) => mask | category.bit, 0);
let savedSearches: SavedSearch[] = [];

function filterDraft(): SavedSearch {
  const input = document.querySelector<HTMLInputElement>('#search-input')?.value.trim() ?? query;
  return { query: /^https?:\/\/(e-hentai|exhentai)\.org\/g\//i.test(input) ? query : input, mask: excludedCatMask() };
}

function updateSearches(next: SavedSearch[]) {
  try {
    localStorage.setItem(savedSearchKey, JSON.stringify(next));
    savedSearches = next;
  } catch {
    showStatus('无法保存常用搜索，请检查本地存储空间。');
  }
}

function savedSearchHtml(): string {
  const current = filterDraft();
  const exists = savedSearches.some(s => s.query === current.query && s.mask === current.mask);
  const disabled = exists || !validSearch(current, allCategoryBits);
  return `<div class="filter-pop-head">
    <span class="filter-pop-title">常用搜索</span>
    <button type="button" class="filter-pop-reset" data-filter-action="save" ${disabled ? 'disabled' : ''}>
      ${exists ? '已保存' : '保存当前搜索'}
    </button>
  </div>${savedSearches.length ? `<div class="saved-searches">${savedSearches.map((item, index) => {
    const excluded = EH_CATEGORIES.filter(c => item.mask & c.bit);
    const shorter = excluded.length <= EH_CATEGORIES.length / 2;
    const shown = shorter ? excluded : EH_CATEGORIES.filter(c => !(item.mask & c.bit));
    const categories = item.mask ? (shorter ? '排除' : '仅看') + shown.map(c => c.label).join('、') : '';
    const label = esc([item.query, categories].filter(Boolean).join(' · '));
    return `<div class="saved-search">
      <button type="button" data-recall="${index}" title="${label}">${label}</button>
      <button type="button" data-forget="${index}" aria-label="删除 ${label}" title="删除">${icon('close', 14)}</button>
    </div>`;
  }).join('')}</div>` : `<div class="filter-pop-status">${current.query || current.mask ? esc(current.query || "已选分类") : "输入关键词或应用分类筛选后，在这里保存。"}</div>`}`;
}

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

function addBounded(set: Set<string>, key: string, max: number) {
  if (set.size > max) {
    const first = set.values().next().value;
    if (first !== undefined) set.delete(first);
  }
  set.add(key);
}

function syncCountBadge(parent: Element | null, cls: string, count: number) {
  if (!parent) return;
  const existing = parent.querySelector(`.${cls}`);
  if (count > 0) {
    if (existing) existing.textContent = String(count);
    else {
      const badge = document.createElement('span');
      badge.className = cls;
      badge.textContent = String(count);
      parent.appendChild(badge);
    }
  } else {
    existing?.remove();
  }
}

function requireLoginFor(feature: string): boolean {
  if (session.logged_in) return true;
  showStatus(`${feature}需要先登录 E-Hentai 账号`, {
    label: '前往登录',
    onClick: () => openSettingsPage(),
  });
  return false;
}

function renderSegmentedGroup(
  ariaLabel: string,
  attr: string,
  activeVal: string,
  items: ReadonlyArray<readonly [string, string]>,
): string {
  return `<div class="segmented" role="group" aria-label="${ariaLabel}">${items
    .map(([v, label]) => {
      const on = activeVal === v;
      return `<button type="button" class="seg-btn${on ? ' active' : ''}" aria-pressed="${on}" ${attr}="${v}">${label}</button>`;
    })
    .join('')}</div>`;
}

function renderProgressBlock(
  prefix: 'update' | 'archive',
  ariaLabel: string,
  ev: { stage: string; downloaded: number; total: number; percent: number; message: string } | null,
  fallbackMsg: string,
  doneStage: string,
): string {
  const pct = ev?.percent ?? 0;
  const nums =
    ev && ev.total > 0
      ? `${formatBytes(ev.downloaded)} / ${formatBytes(ev.total)} (${pct}%)`
      : prefix === 'archive'
        ? ev && ev.downloaded > 0
          ? formatBytes(ev.downloaded)
          : ''
        : `${pct}%`;
  return `<div class="update-progress-head">
      <strong id="${prefix}-progress-msg">${esc(ev?.message || fallbackMsg)}</strong>
      <span id="${prefix}-progress-nums">${esc(nums)}</span>
    </div>
    <div class="progress-bar" role="progressbar" aria-label="${ariaLabel}" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${pct}">
      <div id="${prefix}-progress-fill" class="progress-bar-fill${ev?.stage === doneStage ? ' done' : ''}" style="width:${pct}%"></div>
    </div>`;
}

function syncFilterTriggerBadge() {
  const btn = document.querySelector<HTMLButtonElement>('#filter-trigger-btn');
  if (!btn) return;
  const count = excludedCats.size;
  btn.classList.toggle('has-badge', count > 0);
  syncCountBadge(btn, 'icon-badge-dot', count);
}

function positionFilterPopoverFallback(pop: HTMLDivElement, selector = '#filter-trigger-btn') {
  if (CSS.supports('position-area', 'block-end')) return;
  const trigger = document.querySelector<HTMLElement>(selector);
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

function ensureSavedSearchPopover() {
  if (document.querySelector('#saved-search-popover')) return;
  const pop = document.createElement('div');
  pop.id = 'saved-search-popover';
  pop.setAttribute('popover', 'auto');
  pop.setAttribute('aria-label', '常用搜索');
  document.body.appendChild(pop);
  pop.addEventListener('beforetoggle', e => {
    if ((e as ToggleEvent).newState !== 'open') return;
    try {
      savedSearches = readSearches(localStorage.getItem(savedSearchKey), allCategoryBits);
    } catch {
      showStatus('无法读取本地常用搜索。');
    }
    pop.innerHTML = savedSearchHtml();
    positionFilterPopoverFallback(pop, '#saved-search-trigger');
  });
  pop.addEventListener('click', e => {
    const btn = (e.target as HTMLElement | null)?.closest<HTMLButtonElement>('button');
    if (!btn) return;
    if (btn.dataset.filterAction === 'save') {
      const draft = filterDraft();
      if (validSearch(draft, allCategoryBits) && !savedSearches.some(s => s.query === draft.query && s.mask === draft.mask)) {
        updateSearches([draft, ...savedSearches]);
        pop.innerHTML = savedSearchHtml();
      }
      return;
    }
    if (btn.dataset.forget !== undefined) {
      updateSearches(savedSearches.filter((_, index) => index !== Number(btn.dataset.forget)));
      pop.innerHTML = savedSearchHtml();
      return;
    }
    if (btn.dataset.recall !== undefined) {
      const item = savedSearches[Number(btn.dataset.recall)];
      if (!item) return;
      query = item.query;
      restoreExcludedCatsFromMask(item.mask);
      pop.hidePopover();
      if (section !== 'watched') section = 'front';
      void loadCatalog(null, false, 1);
      return;
    }
  });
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
        query = filterDraft().query;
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
function coverTags(item: Gallery): string {
  if (!item.highlights?.length) return '';
  const labels = item.list_tags?.filter(t => t.color != null).map(t => t.label + ' · ' + t.key).join('\n');
  const dots = item.highlights.slice(0, 4).map(rgb => {
    const paint = tagPaint(rgb);
    return paint ? `<span class="tag-marker" style="background:${paint.background}"></span>` : '';
  }).join('');
  const title = esc(labels || '账号标签配色');
  return dots ? `<span class="cover-tags" title="${title}" role="img" aria-label="${title}">${dots}</span>` : '';
}

function rowTags(item: Gallery): string {
  const tags = item.list_tags?.length ? item.list_tags
    : item.tags?.map(key => ({ key, label: key.slice(key.indexOf(':') + 1), color: null }));
  if (!tags?.length) return '';
  const chips = tags.slice(0, 6).map(tag => {
    const paint = tagPaint(tag.color);
    const style = paint ? ` style="background:${paint.background};color:${paint.foreground}"` : '';
    return `<span${style} title="${esc(tag.key)}">${esc(tag.label)}</span>`;
  });
  return `<span class="row-tags">${chips.join('')}${tags.length > 6 ? `<span>+${tags.length - 6}</span>` : ''}</span>`;
}

function layoutActionLabel() {
  return listMode ? '切换为封面网格' : '切换为详细列表';
}

function layoutButton() {
  const label = layoutActionLabel();
  return `<button type="button" class="icon-btn" data-action="toggle-layout" aria-label="${label}" title="${label}">${icon(listMode ? 'grid' : 'list', 16)}</button>`;
}

let rowTagObserver: IntersectionObserver | undefined;
function stopRowTagObserver() {
  rowTagObserver?.disconnect();
  rowTagObserver = undefined;
}

function toggleGalleryLayout(button: HTMLElement) {
  const scroller = document.querySelector<HTMLElement>('#content-scroller');
  const grid = scroller?.querySelector<HTMLElement>('.gallery-grid');
  const top = grid && scroller ? Math.max(scroller.getBoundingClientRect().top,
    scroller.querySelector('.fav-folder-bar')?.getBoundingClientRect().bottom ??
    document.querySelector('#toolbar-root')?.getBoundingClientRect().bottom ?? 0) : 0;
  const cards = grid?.children;
  const anchor = cards?.length ? cards[lastVisibleBoundary(cards.length,
    i => i === 0 || cards[i - 1].getBoundingClientRect().bottom <= top)] : null;
  const offset = anchor ? anchor.getBoundingClientRect().top - top : 0;
  listMode = !listMode;
  try { localStorage.setItem(layoutKey, listMode ? 'list' : 'grid'); } catch { /* session only */ }
  // Keep the card DOM stable. Long feeds only need tag chips for the visible rows
  // and a small look-ahead region. Stop watching when the grid is replaced.
  stopRowTagObserver();
  if (grid && listMode) {
    const index = isFeedView(view) && catalog ? galleryByUrl(catalog.galleries) : null;
    const observer = new IntersectionObserver(changes => {
      if (observer !== rowTagObserver || !grid.isConnected) return;
      for (const {target, isIntersecting} of changes) {
        if (!isIntersecting) continue;
        observer.unobserve(target);
        const card = target as HTMLElement;
        const url = card.dataset.open!;
        const item = index ? index.get(url) : entries.get(url)?.gallery;
        if (item && !card.querySelector('.row-tags')) {
          const display = index ? item : localTags(item, activeTagPalette());
          card.querySelector('.card-info')?.insertAdjacentHTML('beforeend', rowTags(display));
        }
        card.dataset.tagsReady = '';
      }
    }, { root: scroller, rootMargin: '440px 0px' });
    rowTagObserver = observer;
    grid.querySelectorAll('.gallery-card[data-open]:not([data-tags-ready])').forEach(card => observer.observe(card));
  }
  grid?.classList.toggle('gallery-list', listMode);
  button.title = layoutActionLabel();
  button.setAttribute('aria-label', button.title);
  button.innerHTML = icon(listMode ? 'grid' : 'list', 16);
  if (anchor && scroller) {
    const next = anchor.getBoundingClientRect();
    const withinCard = Math.max(offset, 1 - next.height);
    scroller.scrollTop += next.top - top - withinCard;
  }
  updateLiveVisiblePageFromScroll();
  renderFloatingPager();
}

function renderCardItemsHtml(
  items: Gallery[],
  eagerCount = 16,
  removableMode: false | 'history' | 'cloud-fav' = false,
): string {
  return items
    .map((item, idx) => {
      const entry = entries.get(item.url);
      const dl = downloads.get(item.gid);
      const imgUrl = item.cover ? thumbSrc(item.cover, item.url) : '';
      const loadAttr = idx < eagerCount ? 'loading="eager"' : 'loading="lazy"';
      const pct =
        entry && entry.page > 0 && item.pages > 0
          ? Math.min(100, Math.round((entry.page / item.pages) * 100))
          : 0;
      const cardBtn = `<button type="button" class="gallery-card" data-open="${esc(item.url)}"${listMode ? ' data-tags-ready' : ''}>
        <span class="cover-plate">
          ${coverTags(item)}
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
          ${listMode ? rowTags(item) : ''}
          ${!item.list_tags?.length && !item.tags?.length ? `<span class="row-caption">${esc([item.language, item.uploader, item.posted].filter(Boolean).join(' · '))}</span>` : ''}
        </span>
        <span class="row-stats">
          <span><span class="card-cat-dot" style="background:${catColor(item.category)}"></span>${esc(catLabel(item.category))}</span>
          <span>${item.pages ? item.pages + ' 页' : '—'}</span>
          <span>${entry?.page ? '第 ' + entry.page + ' 页' : '未读'}</span>
          <span>${item.rating > 0 ? icon('star', 11) + item.rating.toFixed(1) : '—'}</span>
        </span>
      </button>`;
      if (!removableMode) return cardBtn;
      const isCloud = removableMode === 'cloud-fav';
      const dataAttr = isCloud
        ? `data-remove-cloud-fav="${esc(item.url)}"`
        : `data-remove-history="${esc(item.url)}"`;
      const actionLabel = isCloud ? '移出云端收藏' : '移出阅读历史';
      return `<div class="gallery-card-wrap">
        ${cardBtn}
        <button type="button" class="card-remove-btn" ${dataAttr} aria-label="${actionLabel} ${esc(item.title)}" title="${actionLabel}">${icon('close', 13)}</button>
      </div>`;
    })
    .join('');
}

function renderCards(
  items: Gallery[],
  eagerCount = 16,
  removableMode: false | 'history' | 'cloud-fav' = false,
): string {
  return `<div class="gallery-grid${listMode ? ' gallery-list' : ''}">${renderCardItemsHtml(items, eagerCount, removableMode)}</div>`;
}

const READER_MODE_OPTIONS: ReadonlyArray<readonly [AppSettings['reader_mode'], string]> = [
  ['single', '单页'], ['double-rtl', '双页 · 日漫'], ['double-ltr', '双页 · 左至右'], ['webtoon', '条漫长图'],
];
const FIT_MODE_OPTIONS: ReadonlyArray<readonly [AppSettings['fit_mode'], string]> = [
  ['contain', '适应窗口'], ['width', '适应宽度'], ['original', '原始尺寸'],
];
const TURN_OPTIONS: ReadonlyArray<readonly [AppSettings['page_turn'], string]> = [
  ['slide', '平移'], ['cover', '覆盖'], ['curl', '仿真'], ['none', '无动画'],
];
const META_TTL_OPTIONS: ReadonlyArray<readonly [number, string]> = [
  [5, '5 分钟'], [15, '15 分钟（推荐）'], [30, '30 分钟'], [60, '60 分钟'],
];
const DISK_CAP_OPTIONS: ReadonlyArray<readonly [number, string]> = [
  [256, '256 MB'], [512, '512 MB'], [1024, '1 GB（推荐）'], [2048, '2 GB'], [4096, '4 GB'],
];
const MEM_CAP_OPTIONS: ReadonlyArray<readonly [number, string]> = [
  [64, '64 MB（省内存）'], [96, '96 MB（推荐）'], [192, '192 MB（流畅）'],
];

function renderSelectOptions<T extends string | number>(
  opts: ReadonlyArray<readonly [T, string]>,
  current: T,
): string {
  return opts
    .map(([v, label]) => `<option value="${v}"${current === v ? ' selected' : ''}>${label}</option>`)
    .join('');
}

function renderWinControls(btnClass: 'win-btn' | 'reader-hud-btn'): string {
  return `<button type="button" class="${btnClass}" data-action="win-min" aria-label="最小化窗口" title="最小化">${icon('winMin', 13)}</button>
    <button type="button" class="${btnClass}" data-action="win-max" aria-label="${winMaximized ? '向下还原窗口' : '最大化窗口'}" title="${winMaximized ? '向下还原' : '最大化'}">${icon(winMaximized ? 'winRestore' : 'winMax', 13)}</button>
    <button type="button" class="${btnClass} close" data-action="win-close" aria-label="关闭窗口" title="关闭">${icon('winClose', 13)}</button>`;
}

function renderFavTabSwitch(active: 'cloud_favorites' | 'favorites'): string {
  const isCloud = active === 'cloud_favorites';
  return `<div class="segmented" role="tablist" aria-label="收藏来源">
    <button type="button" role="tab" aria-selected="${isCloud}" class="seg-btn${isCloud ? ' active' : ''}" data-fav-tab="cloud_favorites">云端收藏</button>
    <button type="button" role="tab" aria-selected="${!isCloud}" class="seg-btn${!isCloud ? ' active' : ''}" data-fav-tab="favorites">本地收藏</button>
  </div>`;
}

function formatCacheMeter(): { nums: string; diskPct: number } {
  const limitBytes = Math.max(1, settings.cache_limit_mb) * 1024 * 1024;
  const diskPct = Math.min(100, Math.round((cacheStatsData.disk_bytes / limitBytes) * 100));
  const capLabel =
    settings.cache_limit_mb >= 1024
      ? `${(settings.cache_limit_mb / 1024).toFixed(0)} GB`
      : `${settings.cache_limit_mb} MB`;
  return {
    diskPct,
    nums: `磁盘 ${formatBytes(cacheStatsData.disk_bytes)} / ${capLabel}（${cacheStatsData.disk_files} 项） · 内存 ${formatBytes(cacheStatsData.memory_bytes)} / ${settings.mem_cache_mb} MB`,
  };
}

function renderPaginationBar(opts: {
  ariaLabel: string;
  page: number;
  totalPages: number | null;
  hasPrev: boolean;
  hasNext: boolean;
  canLast: boolean;
  firstAttrs: string;
  prevAttrs: string;
  nextAttrs: string;
  lastAttrs: string;
  pageAttrs: (n: number) => string;
  extraHtml?: string;
}): string {
  const numbers = buildPageNumbers(opts.page, opts.totalPages, opts.hasNext);
  const numButtons = numbers
    .map((item) => {
      if (item === '...') return `<span class="page-ellipsis" aria-hidden="true">…</span>`;
      const isCur = item === opts.page;
      return `<button type="button" class="page-btn${isCur ? ' active' : ''}" ${opts.pageAttrs(item)}${isCur ? ' aria-current="page"' : ''}>${item}</button>`;
    })
    .join('');

  return `<nav class="pagination" aria-label="${opts.ariaLabel}">
    <button type="button" class="page-btn" ${opts.firstAttrs}${opts.page <= 1 ? ' disabled' : ''} title="回到首页">${icon('first', 14)}<span>首页</span></button>
    <button type="button" class="page-btn icon-only" ${opts.prevAttrs}${!opts.hasPrev ? ' disabled' : ''} aria-label="上一页" title="上一页">${icon('left', 15)}</button>
    ${numButtons}
    <button type="button" class="page-btn icon-only" ${opts.nextAttrs}${!opts.hasNext ? ' disabled' : ''} aria-label="下一页" title="下一页">${icon('right', 15)}</button>
    <button type="button" class="page-btn" ${opts.lastAttrs}${!opts.canLast ? ' disabled' : ''} title="前往尾页"><span>尾页</span>${icon('last', 14)}</button>
    ${opts.extraHtml ?? ''}
  </nav>`;
}

function renderPagination(): string {
  if (!catalog) return '';
  const hasPrev = Boolean(catalog.previous) || currentPage > 1;
  const hasNext = Boolean(catalog.next);
  const totalPages = estimateTotalPages(catalog);
  const continuousButton = `<button type="button" class="page-btn" data-continuous-scroll="true">${icon('pagePicker', 14)}<span>连续滚动</span></button>`;
  if (!hasPrev && !hasNext && currentPage <= 1) return `<div class="pagination">${continuousButton}</div>`;

  const canLast = Boolean(catalog.last) && hasNext && (totalPages === null || currentPage < totalPages);
  return renderPaginationBar({
    ariaLabel: '画廊分页',
    page: currentPage,
    totalPages,
    hasPrev,
    hasNext,
    canLast,
    firstAttrs: 'data-action="page-first-cat"',
    prevAttrs: 'data-action="page-prev-cat"',
    nextAttrs: 'data-action="page-next-cat"',
    lastAttrs: 'data-action="page-last-cat"',
    pageAttrs: (n) => `data-page-go="${n}"`,
    extraHtml: `${renderPageJumpForm(false, currentPage, totalPages)}${continuousButton}`,
  });
}

function renderCatalogSentinelInner(): string {
  if (!catalog) return '';
  if (appendingCatalog) {
    return `<span class="mini-spinner" aria-hidden="true"></span><span>正在加载第 ${continuousMaxPage + 1} 页…</span>`;
  }
  if (appendErrorText) {
    return `<span class="catalog-sentinel-err">加载第 ${continuousMaxPage + 1} 页失败：${esc(appendErrorText)}</span><button type="button" class="btn compact" data-action="retry-append">重试</button>`;
  }
  if (catalog.next) {
    return `<span class="catalog-sentinel-hint">继续向下滚动加载第 ${continuousMaxPage + 1} 页</span>`;
  }
  return `<span class="catalog-sentinel-done">已显示全部（共 ${catalog.galleries.length.toLocaleString()} 部）</span>`;
}

function renderCatalogSentinel(): string {
  if (!catalog) return '';
  return `<div id="catalog-sentinel" class="catalog-sentinel" role="status" aria-live="polite">${renderCatalogSentinelInner()}</div>`;
}

function patchCatalogFooterInPlace() {
  const el = document.querySelector<HTMLDivElement>('#catalog-sentinel');
  if (el) el.innerHTML = renderCatalogSentinelInner();
}

function formatFloatingPageText(): string {
  const totalPages = estimateTotalPages(catalog);
  return totalPages ? `第 ${liveVisiblePage} / ${totalPages} 页` : `第 ${liveVisiblePage} 页`;
}

function renderPageJumpForm(floating: boolean, page: number, total: number | null): string {
  const id = floating ? 'floating-jump' : 'page-jump';
  return `<form id="${id}-form" class="page-jump-form" novalidate>
    <label class="page-jump-label" for="${id}-input">${floating ? '跳至指定页' : '跳至'}</label>
    <div class="page-stepper">
      <button type="button" data-page-step="-1" aria-label="减一页"${page <= 1 ? ' disabled' : ''}>${icon('minus', 14)}</button>
      <input id="${id}-input" class="page-jump-input" name="page" type="number" min="1" step="1" required${total ? ` max="${total}"` : ''} value="${page}" aria-label="目标页码" aria-describedby="${id}-error" />
      <button type="button" data-page-step="1" aria-label="加一页"${total && page >= total ? ' disabled' : ''}>${icon('plus', 14)}</button>
    </div>
    <button type="submit" class="page-jump-go">跳转</button>
    <span class="page-jump-error" id="${id}-error" role="status"></span>
  </form>`;
}

function checkPageInput(input: HTMLInputElement): boolean {
  const page = input.valueAsNumber;
  const max = Number(input.max) || 2147483647;
  const error = !Number.isInteger(page) || page < 1 ? '请输入大于 0 的整数' :
    page > max ? `最多可跳到第 ${max} 页` : '';
  input.setCustomValidity(error);
  input.setAttribute('aria-invalid', String(Boolean(error)));
  const form = input.form;
  if (form) {
    const hint = form.querySelector<HTMLElement>('.page-jump-error')!;
    if (hint.textContent !== error) hint.textContent = error;
    form.querySelector<HTMLButtonElement>('[data-page-step="-1"]')!.disabled = !Number.isInteger(page) || page <= 1;
    form.querySelector<HTMLButtonElement>('[data-page-step="1"]')!.disabled = !Number.isInteger(page) || page >= max;
    form.querySelector<HTMLButtonElement>('[type="submit"]')!.disabled = Boolean(error);
  }
  return !error;
}

function renderFloatingJumpPopoverHtml(): string {
  if (!floatingJumpOpen) return '';
  return `<section class="floating-jump-pop" aria-label="页码与浏览方式">
    ${renderPageJumpForm(true, liveVisiblePage, estimateTotalPages(catalog))}
    <div class="jump-actions">
      <button type="button" data-action="page-first-cat"${liveVisiblePage === 1 ? ' hidden' : ''}>${icon('first', 16)}返回首页</button>
      <button type="button" data-action="switch-to-paged">${icon('pages', 16)}切换为分页浏览</button>
    </div>
  </section>`;
}

function renderFloatingPager() {
  const root = document.querySelector<HTMLDivElement>('#floating-pager-root');
  if (!root) return;
  if (!shouldShowFloatingPager()) {
    root.innerHTML = '';
    return;
  }
  const scrollerTop = document.querySelector<HTMLElement>('#content-scroller')?.scrollTop ?? 0;
  root.innerHTML = `<div class="floating-pager-wrap">
    <div id="floating-jump-slot">${renderFloatingJumpPopoverHtml()}</div>
    <div class="floating-pager glass-capsule" role="region" aria-label="页码与浏览控制">
      <button type="button" id="floating-page-btn" class="floating-pager-btn floating-page-trigger" data-action="toggle-floating-jump" aria-expanded="${floatingJumpOpen}" aria-controls="floating-jump-slot" title="点击跳转至指定页码">
        <span id="floating-pager-spinner" class="mini-spinner"${appendingCatalog ? '' : ' hidden'} aria-hidden="true"></span>
        <span id="floating-page-text">${formatFloatingPageText()}</span>${icon('pagePicker', 13)}
      </button>

      <button type="button" id="floating-top-btn" class="floating-pager-btn icon-only" data-action="scroll-to-top"${scrollerTop <= 16 ? ' hidden' : ''} aria-label="回到顶部" title="回到顶部">${icon('arrowUp', 14)}</button>
    </div>
  </div>`;
}

function patchFloatingPagerNumberInPlace(scrollTopOverride?: number) {
  const textEl = document.querySelector<HTMLSpanElement>('#floating-page-text');
  if (textEl) {
    const nextText = formatFloatingPageText();
    if (textEl.textContent !== nextText) textEl.textContent = nextText;
  }
  const topBtn = document.querySelector<HTMLButtonElement>('#floating-top-btn');
  if (topBtn) {
    const top =
      scrollTopOverride ?? (document.querySelector<HTMLElement>('#content-scroller')?.scrollTop ?? 0);
    if (topBtn.hidden !== (top <= 16)) topBtn.hidden = top <= 16;
  }
  if (floatingJumpOpen) {
    const first = document.querySelector<HTMLButtonElement>('.jump-actions [data-action="page-first-cat"]');
    if (first && first.hidden !== (liveVisiblePage === 1)) first.hidden = liveVisiblePage === 1;
  }
}

function patchFloatingPagerInPlace() {
  if (!shouldShowFloatingPager()) {
    const root = document.querySelector<HTMLDivElement>('#floating-pager-root');
    if (root) root.innerHTML = '';
    return;
  }
  const spinner = document.querySelector<HTMLSpanElement>('#floating-pager-spinner');
  if (!spinner) {
    renderFloatingPager();
    return;
  }
  spinner.hidden = !appendingCatalog;
  patchFloatingPagerNumberInPlace();
}

function openFloatingJumpInPlace() {
  if (!shouldShowFloatingPager()) return;
  floatingJumpOpen = true;
  const slot = document.querySelector<HTMLDivElement>('#floating-jump-slot');
  const trigger = document.querySelector<HTMLButtonElement>('#floating-page-btn');
  if (!slot || !trigger) {
    renderFloatingPager();
  } else {
    slot.innerHTML = renderFloatingJumpPopoverHtml();
    trigger.setAttribute('aria-expanded', 'true');
  }
  const input = document.querySelector<HTMLInputElement>('#floating-jump-input');
  input?.focus();
  input?.select();
}

function closeFloatingJumpInPlace(returnFocus = false) {
  if (!floatingJumpOpen) return;
  floatingJumpOpen = false;
  const slot = document.querySelector<HTMLDivElement>('#floating-jump-slot');
  if (slot) slot.innerHTML = '';
  const trigger = document.querySelector<HTMLButtonElement>('#floating-page-btn');
  if (trigger) {
    trigger.setAttribute('aria-expanded', 'false');
    if (returnFocus) trigger.focus({ preventScroll: true });
  }
}

function catalogPagingHint(): string {
  return settings.continuous_scroll
    ? '滚动到底部自动加载下一页，点击右下角页码跳转'
    : '每次显示一页，使用底部页码栏翻页';
}

function syncContinuousScrollUiInPlace() {
  syncSegmented('data-continuous-scroll', String(settings.continuous_scroll));
  const desc = document.querySelector<HTMLElement>('#continuous-scroll-desc');
  if (desc) desc.textContent = catalogPagingHint();
}

async function setContinuousScrollMode(enabled: boolean) {
  if (enabled === settings.continuous_scroll) {
    syncContinuousScrollUiInPlace();
    return;
  }
  closeFloatingJumpInPlace();
  const saved = await persistSettingPatch({ continuous_scroll: enabled });
  syncContinuousScrollUiInPlace();
  if (!saved || enabled !== settings.continuous_scroll) return;
  showStatus(
    enabled
      ? '已切换为连续滚动'
      : '已切换为分页浏览',
  );

  if (!enabled) {
    for (const [k, st] of tabStates.entries()) {
      if (st.pageBoundaries.length > 1) {
        tabStates.delete(k);
      }
    }
    if (isFeedView(view) && view === section && catalog) {
      if (pageBoundaries.length > 1) {
        const stayPage = Math.max(1, liveVisiblePage);
        const knownUrl = pageHistory.get(stayPage);
        if (stayPage === 1) {
          void loadCatalog(catalog.first ?? null, false, 1);
        } else if (knownUrl) {
          void loadCatalog(knownUrl, false, stayPage);
        } else {
          void goToCatalogPage(stayPage);
        }
        return;
      }
      renderShell(false, false);
    }
  } else if (isFeedView(view) && view === section && catalog) {
    resetContinuousTracking(currentPage);
    saveTabState(true);
    renderShell(false, false);
  }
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

  const sourceSwitch = section === 'top'
    ? renderSegmentedGroup('排行周期', 'data-ranking-period', rankingPeriod, rankingPeriods)
    : section === 'cloud_favorites' ? renderFavTabSwitch('cloud_favorites') + (session.logged_in
      ? `<select id="cloud-sort" class="ui-select" aria-label="云端收藏排序">
          <option value="added"${cloudSortByPosted ? '' : ' selected'}>最近收藏</option>
          <option value="posted"${cloudSortByPosted ? ' selected' : ''}>最新发布</option>
        </select>` : '') : '';

  const showStrip = Boolean(sourceSwitch || pills.length > 0);
  const stripHtml = showStrip
    ? `<div class="view-strip">
        <div class="view-strip-meta">
          ${sourceSwitch}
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

  const folderBarHtml = section === 'cloud_favorites'
    ? `<div class="fav-folder-bar" role="group" aria-label="云端收藏分类">
        <button type="button" aria-pressed="${cloudFavCat === null}" class="fav-folder-pill${cloudFavCat === null ? ' active' : ''}" data-fav-folder="all">全部</button>
        <div class="fav-folder-strip">
          ${orderedFolders(defaultCloudFavSlots()).map(f => {
            const count = catalog?.fav_folders.find(folder => folder.slot === f.slot)?.count
              ?? cloudFavSlotsCache?.find(folder => folder.slot === f.slot)?.count;
            return `<button type="button" aria-pressed="${cloudFavCat === f.slot}" class="fav-folder-pill${cloudFavCat === f.slot ? ' active' : ''}" data-fav-folder="${f.slot}" title="${esc(folderLabel(f))}">
              <span class="card-cat-dot" style="background:${esc(f.color)}"></span>
              <span class="folder-label">${esc(folderLabel(f))}</span>
              ${!count ? '' : `<span class="fav-folder-count">${count}</span>`}
            </button>`;
          }).join('')}
          <button type="button" class="icon-btn folder-more" aria-label="更多收藏夹" title="更多收藏夹" popovertarget="ctx-menu" aria-haspopup="menu">${icon('folderMore')}</button>
        </div>
        <button type="button" class="btn folder-jump" aria-haspopup="dialog">管理收藏夹</button>
      </div>` : '';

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

  return `${stripHtml}${folderBarHtml}${renderCards(catalog.galleries, 16, section === 'cloud_favorites' ? 'cloud-fav' : false)}${settings.continuous_scroll ? renderCatalogSentinel() : renderPagination()}`;
}

function renderCloudButton(d: Detail): string {
  const saved = session.logged_in && d.cloud_fav_slot !== null;
  const title = saved ? `管理云端收藏 · ${d.cloud_fav_name}` : '添加到云端收藏';
  return `<button type="button" class="btn${saved ? ' fav-active' : ''}" data-action="open-cloud-fav"
    aria-pressed="${saved}" title="${esc(title)}">${icon(saved ? 'cloudDone' : 'cloud', 15)}<span>${saved ? '已存云端' : '云端收藏'}</span></button>`;
}

function updateCloudButton(url: string, slot: number | null, name: string) {
  if (!detail || detail.gallery.url !== url) return;
  detail.cloud_fav_slot = slot;
  detail.cloud_fav_name = name;
  if (view !== 'detail') return;
  const button = document.querySelector<HTMLButtonElement>('[data-action="open-cloud-fav"]');
  if (button) button.outerHTML = renderCloudButton(detail);
}

function renderPreviews(d: Detail): string {
  const g = d.gallery;
  const renderPreview = (item: PreviewItem, idx: number) => {
    let media = icon('book', 22);
    if (item.thumb_url) {
      const tUrl = thumbSrc(item.thumb_url, g.url);
      if (item.sprite_x !== null && item.sprite_y !== null && item.width && item.height) {
        const scale = Math.min(100 / item.width, 144 / item.height, 1);
        media = `<span class="preview-sprite" style="width:${item.width}px;height:${item.height}px;background-image:url('${esc(tUrl)}');background-position:${item.sprite_x}px ${item.sprite_y}px;--preview-scale:${scale}"></span>`;
      } else {
        const loadAttr = idx < 20 ? 'loading="eager"' : 'loading="lazy"';
        media = `<img src="${esc(tUrl)}" alt="第 ${item.page} 页" ${loadAttr} decoding="async" />`;
      }
    }
    return `<button type="button" class="preview-tile" aria-label="阅读第 ${item.page} 页" data-read-page="${item.page}">
      <span class="preview-box">${media}</span>
      <span class="preview-index">${item.page}</span>
    </button>`;
  };

  return Object.values(d.previews).sort((a, b) => a.page - b.page).map(renderPreview).join('');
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
  const catalogColors = g.list_tags;
  const entry = entries.get(g.url);
  const dl = downloads.get(g.gid);
  const resumePage = entry && entry.page > 0 && entry.page <= d.total ? entry.page : 1;
  const coverUrl = g.cover ? thumbSrc(g.cover, g.url) : '';

  const dlButton = !dl
    ? `<button type="button" class="btn" data-action="start-download">${icon('download', 15)}<span>离线下载全本</span></button>`
    : dl.status === 'downloading'
      ? `<button type="button" class="btn" id="detail-dl-btn" data-action="pause-download" data-gid="${g.gid}">下载中 ${dl.completed}/${dl.total} · 暂停</button>`
      : dl.status === 'completed'
        ? `<button type="button" class="btn" disabled>${icon('check', 15)}<span>已离线保存 (${dl.total} 页)</span></button>`
        : `<button type="button" class="btn" data-action="start-download">${icon('download', 15)}<span>继续下载 (${dl.completed}/${dl.total})</span></button>`;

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
        </div>
        <div class="detail-byline"${g.uploader || g.posted ? '' : ' hidden'}>
          ${g.uploader ? `<span>上传者 <button type="button" class="meta-link" data-search-tag="uploader:&quot;${esc(g.uploader)}&quot;">${esc(g.uploader)}</button></span>` : ''}
          ${g.posted ? `<span>${esc(g.posted)}</span>` : ''}
        </div>
        <div class="actions detail-actions-primary">
          ${d.total > 0 ? `<button type="button" class="btn prominent" data-read-page="${resumePage}">${icon('book', 15)}<span>${resumePage > 1 ? `继续阅读 · 第 ${resumePage} 页` : '开始阅读'}</span></button>` : ''}
          ${renderCloudButton(d)}
          <button type="button" class="btn${entry?.favorite ? ' fav-active' : ''}" data-action="toggle-favorite" aria-pressed="${!!entry?.favorite}" title="仅保存在本机，支持离线查看">${icon('bookmark', 15)}<span>${entry?.favorite ? '已本地收藏' : '本地收藏'}</span></button>
          ${d.total > 0 ? dlButton : ''}
        </div>
        <div class="detail-actions-secondary" role="group" aria-label="更多画廊操作">
          ${resumePage > 1 ? `<button type="button" class="btn plain" data-read-page="1">${icon('first', 15)}<span>从头阅读</span></button>` : ''}
          ${d.total > 0 ? `<button type="button" class="btn plain" data-action="open-archive-modal" title="通过 E-Hentai 官方归档直接下载整本原图压缩包">${icon('archive', 15)}<span>官方原包</span></button>` : ''}
          ${dl && dl.completed > 0 ? `<button type="button" class="btn plain" data-action="export-zip" data-gid="${g.gid}">${icon('archive', 15)}<span>导出压缩包</span></button>` : ''}
          <button type="button" class="btn plain" data-action="refresh-detail">${icon('refresh', 15)}<span>刷新详情</span></button>
          <button type="button" class="btn plain" data-action="share-detail">${icon('share', 15)}<span>分享</span></button>
          <button type="button" class="btn plain" data-open-external="${esc(g.url)}">${icon('globe', 15)}<span>在浏览器打开</span></button>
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
                  const paint = tagPaint(tagColor(group, tag, catalogColors));
                  const style = paint ? ` style="background:${paint.background};color:${paint.foreground}"` : '';
                  const name = group.translations && Object.hasOwn(group.translations, tag) ? group.translations[tag] : tag;
                  return `<button type="button" class="tag-chip"${style} title="${esc(tag)}" data-search-tag="${esc(full)}">${esc(name)}</button>`;
                })
                .join('')}
            </div>
          </div>`,
          )
          .join('')}
      </div>
    </section>` : ''}

    ${d.comments.length || (session.logged_in && !localBook) ? `<details class="detail-section gallery-comments">
      <summary>评论 · ${d.comments.length}</summary>
      ${session.logged_in && !localBook ? '<button type="button" class="btn" data-action="write-comment">写评论</button>' : ''}
      ${d.comments.map((comment) => `<article>
        <strong>${esc(comment.author || '匿名')}</strong> <span>${esc(comment.posted)}</span>
        <p>${esc(comment.body)}</p>
      </article>`).join('')}
    </details>` : ''}

    <section class="detail-section">
      <div class="detail-section-head">
        <h2>预览（第 ${d.current_overview_page + 1} / ${Math.max(1, d.total_overview_pages)} 组${loading ? ' · 加载中…' : ''}）</h2>
        <div class="actions">
          ${d.current_overview_page > 0 ? `<button type="button" class="btn" data-overview-page="${d.current_overview_page - 1}">上一组</button>` : ''}
          ${d.current_overview_page + 1 < d.total_overview_pages ? `<button type="button" class="btn" data-overview-page="${d.current_overview_page + 1}">下一组</button>` : ''}
        </div>
      </div>
      <div class="preview-grid">${renderPreviews(d)}</div>
    </section></div>`;
}

const LOCAL_PAGE_SIZE = 60;
let localFavPage = 1;
let localHistoryPage = 1;

function renderLocalPagination(kind: 'favorites' | 'history', page: number, totalPages: number): string {
  if (totalPages <= 1) return '';
  const attrs = (p: number) => `data-local-kind="${kind}" data-local-page="${p}"`;
  return renderPaginationBar({
    ariaLabel: '本地列表分页',
    page,
    totalPages,
    hasPrev: page > 1,
    hasNext: page < totalPages,
    canLast: page < totalPages,
    firstAttrs: attrs(1),
    prevAttrs: attrs(Math.max(1, page - 1)),
    nextAttrs: attrs(Math.min(totalPages, page + 1)),
    lastAttrs: attrs(totalPages),
    pageAttrs: attrs,
  });
}

let paletteMember = '';
let paletteTime = 0;
let paletteColors: Record<string, number> = {};
let paletteRequest = 0;

function activeTagPalette() {
  return session.logged_in && session.member_id === paletteMember ? paletteColors : {};
}

function refreshLibraryPalette() {
  if (!session.logged_in) return;
  const member = session.member_id;
  if (member === paletteMember && Date.now() - paletteTime < 120_000) return;
  if (member !== paletteMember) paletteColors = {};
  paletteMember = member;
  paletteTime = Date.now();
  const request = ++paletteRequest;
  void api.accountTagPalette().then(colors => {
    if (request !== paletteRequest || !session.logged_in || session.member_id !== member) return;
    paletteColors = colors;
    if (view === 'history' || view === 'favorites') {
      document.querySelectorAll<HTMLElement>('.gallery-card[data-open]').forEach(card => {
        const entry = entries.get(card.dataset.open!);
        if (!entry) return;
        const g = localTags(entry.gallery, colors);
        card.querySelector('.cover-tags')?.remove();
        card.querySelector('.cover-plate')?.insertAdjacentHTML('afterbegin', coverTags(g));
        card.querySelector('.row-tags')?.remove();
        if (listMode || card.hasAttribute('data-tags-ready')) card.querySelector('.card-info')?.insertAdjacentHTML('beforeend', rowTags(g));
      });
    } else if (view === 'detail' && detail && detail.gallery.url === detailUrl) {
      const data = detail;
      const seed = isFeedSection(section) && catalog && galleryByUrl(catalog.galleries).get(data.gallery.url);
      data.gallery = taggedGallery(data.gallery, data.tag_groups, seed || undefined, colors);
      const tags = data.tag_groups.flatMap(group => group.tags.map(tag => tagColor(group, tag, data.gallery.list_tags)));
      document.querySelectorAll<HTMLElement>('.tag-chip[data-search-tag]').forEach((chip, i) => {
        const paint = tagPaint(tags[i]);
        chip.style.background = paint?.background ?? '';
        chip.style.color = paint?.foreground ?? '';
      });
    }
  }).catch(() => { if (request === paletteRequest) paletteTime = 0; });
}

const historyRepairs = new Map<string, number>();
let repairingHistory = false;

async function repairVisibleHistory() {
  if (repairingHistory || view !== 'history' || document.hidden) return;
  const card = [...document.querySelectorAll<HTMLElement>('.gallery-card[data-open]')].find(el => {
    const url = el.dataset.open!;
    const item = entries.get(url);
    if (!item?.page || (item.gallery.cover && item.gallery.category)) return false;
    if (url.startsWith('https://exhentai.org/') && !session.has_igneous) return false;
    if ((historyRepairs.get(url) ?? 0) > Date.now()) return false;
    const bounds = el.getBoundingClientRect();
    return bounds.bottom > 0 && bounds.top < window.innerHeight;
  });
  if (!card) return;
  const url = card.dataset.open!;
  repairingHistory = true;
  historyRepairs.set(url, Date.now() + 180000);
  try {
    const result = await api.repairHistory(url);
    const current = entries.get(url);
    if (!result || !current?.page || result.visited !== current.visited || result.page !== current.page) return;
    entries.put({ ...current, gallery: result.gallery, total: result.total });
    if (view !== 'history') return;
    const live = document.querySelector<HTMLElement>('.gallery-card[data-open="' + CSS.escape(url) + '"]');
    if (!live) return;
    const template = document.createElement('template');
    template.innerHTML = renderCardItemsHtml([localTags(result.gallery, activeTagPalette())]);
    const updated = template.content.querySelector('.gallery-card');
    if (updated) live.replaceChildren(...updated.childNodes);
  } catch {
    // Keep progress usable while offline or logged out.
  } finally {
    window.setTimeout(() => { repairingHistory = false; void repairVisibleHistory(); }, 900);
  }
}

let repairTimer = 0;
function scheduleHistoryRepair() {
  if (view !== 'history' || repairingHistory) return;
  window.clearTimeout(repairTimer);
  repairTimer = window.setTimeout(repairVisibleHistory, 350);
}
document.addEventListener('scroll', scheduleHistoryRepair, { capture: true, passive: true });
document.addEventListener('visibilitychange', scheduleHistoryRepair);

function renderLocalCollection(kind: 'favorites' | 'history'): string {
  const list = entries.list(kind);
  if (kind === 'history') scheduleHistoryRepair();
  if (list.length) refreshLibraryPalette();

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
          ${renderFavTabSwitch('favorites')}
          <span class="view-strip-meta">共 ${list.length.toLocaleString()} 部${pageHint}</span>
        </div>`
      : list.length > 0
        ? `<div class="view-strip">
            <span class="view-strip-meta">共 ${list.length.toLocaleString()} 条记录${pageHint}</span>
            <button type="button" class="btn destructive ${armedDestructive === 'clear-history' ? 'armed' : ''}" data-action="clear-history">${icon('trash', 14)}<span>${
              armedDestructive === 'clear-history' ? '确认清空？已连接设备也会清空' : '清空历史'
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
  return `${stripHtml}${renderCards(pageSlice.map((e) => localTags(e.gallery, activeTagPalette())), 16, kind === 'history' ? 'history' : false)}${renderLocalPagination(kind, page, totalPages)}`;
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

  const activeCount = downloads.activeCount;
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

let syncTimer = 0;
let historyFollowUp = 0;
let urgentSync = false;
let firstTurn: number | undefined;
let lastTurnSync: number | undefined;
let syncingHistory = false;
let historyMessage = 'WebDAV · 在其他设备上继续阅读';
function updateSyncMessage(message: string) {
  historyMessage = message;
  const status = document.querySelector('#history-status');
  if (status) status.textContent = message;
}
function queueHistory(delay = 180, turning = false) {
  urgentSync = !turning;
  window.clearTimeout(syncTimer);
  syncTimer = window.setTimeout(async () => {
    if (syncingHistory) return queueHistory(1500);
    if (document.querySelector('#history-modal[open]')) return queueHistory(2500);
    syncingHistory = true;
    urgentSync = false;
    try {
      if (firstTurn !== undefined) {
        lastTurnSync = performance.now();
        firstTurn = undefined;
        await flushReadProgress();
      }
      const { result, orderFailed } = await syncWithFolders(null, true);
      if (orderFailed) updateSyncMessage('阅读记录已同步，收藏夹排序待重试');
      else if (historyMessage === '阅读记录已同步，收藏夹排序待重试') updateSyncMessage('同步成功');
      if (!result) return;
      const rows = await api.libraryList();
      entries.replace(rows);
      if (view === 'history' || view === 'detail') renderShell(true);
    } catch {
      updateSyncMessage('自动同步未完成，请检查同步设置');
    } finally { syncingHistory = false; }
  }, delay);
}
function checkHistory(delay = 180) {
  queueHistory(delay);
  window.clearTimeout(historyFollowUp);
  historyFollowUp = window.setTimeout(() => {
    if (view === 'history' && document.hasFocus()) queueHistory();
  }, 6000);
}
window.addEventListener('focus', () => checkHistory(600));
window.addEventListener('blur', () => {
  if (firstTurn !== undefined) queueHistory(0);
});
window.addEventListener('online', () => queueHistory(600));

async function openHistorySettings() {
  const opener = document.activeElement as HTMLElement;
  const dialog = ensureModalDialog({
    id: 'history-modal', titleId: 'history-title', isBusy: () => syncingHistory,
    onClose: () => { dialog.replaceChildren(); return opener; }, setup: () => {},
  });
  const empty = (): HistoryProfile => ({ address: '', user: '', token: '', auto: true });
  let saved: HistoryProfile | null;
  try { saved = await api.historyProfile(); }
  catch { updateSyncMessage('无法读取 Windows 加密设置'); return; }
  const draw = (p: HistoryProfile, hint = '') => {
    dialog.innerHTML = `<form autocomplete="off" class="modal-form">
      <h1 id="history-title">阅读记录同步</h1>
      <label class="modal-field">WebDAV 地址<input name="address" type="url" required placeholder="https://dav.jianguoyun.com/dav/" /></label>
      <label class="modal-field">账号<input name="user" type="text" required /></label>
      <label class="modal-field">应用密码<input name="token" type="password" required autocomplete="new-password" /></label>
      <label><input name="auto" type="checkbox" /> 自动同步</label>
      <span class="row-desc">自动创建 CatViewer 文件夹，密钥也保存在该目录。同步阅读历史和同一站点账号的收藏夹顺序。删除和清空历史也会同步。</span>
      <span role="status" class="row-desc"></span>
      <div class="actions modal-form-actions">
        ${saved ? '<button type="button" class="btn" data-forget>断开</button>' : ''}
        <button type="button" class="btn" data-close>关闭</button>
        <button class="btn prominent" type="submit">${saved ? '立即同步' : '连接并同步'}</button>
      </div></form>`;
    const form = dialog.querySelector('form')!;
    const field = (name: string) => form.elements.namedItem(name) as HTMLInputElement;
    const status = form.querySelector('[role=status]')!;
    status.textContent = hint;
    field('address').value = p.address;
    field('user').value = p.user;
    field('token').value = p.token;
    field('auto').checked = p.auto;
    field('auto').onchange = async () => {
      if (!saved) return;
      const checkbox = field('auto');
      checkbox.disabled = true;
      try {
        await api.historyAuto(checkbox.checked);
        saved.auto = checkbox.checked;
        status.textContent = checkbox.checked ? '已开启自动同步' : '已改为手动同步';
        updateSyncMessage(status.textContent);
      } catch (e) { checkbox.checked = saved.auto; status.textContent = errMsg(e); }
      finally { checkbox.disabled = false; }
    };
    form.querySelector('[data-close]')!.addEventListener('click', () => dialog.close());
    const submit = async (value: HistoryProfile | null) => {
      if (syncingHistory) { status.textContent = '同步正在进行，请稍后再试'; return; }
      syncingHistory = true;
      const controls = form.querySelectorAll<HTMLButtonElement | HTMLInputElement>('button,input');
      controls.forEach(c => c.disabled = true);
      status.textContent = '正在同步…';
      try {
        const { result, orderFailed } = await syncWithFolders(value);
        saved = result;
        entries.replace(await api.libraryList());
        const message = orderFailed ? '阅读记录已同步，收藏夹排序待重试' : saved ? '同步成功 · ' + new Date().toLocaleTimeString() : '已断开，云端数据保留';
        updateSyncMessage(message);
        draw(saved ?? empty(), message);
      } catch (e) { status.textContent = String(e); }
      finally { syncingHistory = false; controls.forEach(c => c.disabled = false); }
    };
    form.querySelector('[data-forget]')?.addEventListener('click', () => {
      if (confirm('断开本机的 WebDAV 同步？云端记录会保留。')) void submit(null);
    });
    form.onsubmit = e => {
      e.preventDefault();
      void submit({ ...p, address: field('address').value.trim(), user: field('user').value.trim(),
        token: field('token').value, auto: field('auto').checked });
    };
  };
  draw(saved ?? empty());
  dialog.showModal();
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
      ? `<span class="status-badge ok">${icon('check', 13)}<span>已解锁</span></span>`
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
            <span class="row-title">${session.logged_in ? '账号管理' : '登录账号'}</span>
            <span class="row-desc">${session.logged_in ? '管理登录状态与里站权限' : '使用浏览器登录，或导入已有会话'}</span>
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
            <span class="row-title">标签配色</span>
            <span class="row-desc">在网页 My Tags 启用标签组，选好颜色后保存。</span>
          </div>
          <button type="button" class="btn" data-open-external="https://e-hentai.org/mytags">打开网页</button>
        </div>
      </div>
    </section>

    <section class="group-section">
      <div class="group-label">阅读记录</div>
      <div class="inset-card"><div class="inset-row">
        <div class="row-copy"><span class="row-title">跨设备同步</span><span class="row-desc" id="history-status">${esc(historyMessage)}</span></div>
        <button type="button" class="btn" data-action="history-sync">同步设置</button>
      </div></div>
    </section>
    <div id="settings-all-form" class="settings-stack">
      <section class="group-section">
        <div class="group-label">外观与阅读</div>
        <div class="inset-card">
          <div class="inset-row">
            <div class="row-copy">
              <span class="row-title">外观主题</span>
              <span class="row-desc">跟随 Windows 系统或固定浅色 / 深色</span>
            </div>
            ${renderSegmentedGroup('外观主题', 'data-theme-choice', settings.theme, [['system', '跟随系统'], ['light', '浅色'], ['dark', '深色']])}
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <span class="row-title">列表浏览方式</span>
              <span class="row-desc" id="continuous-scroll-desc">${catalogPagingHint()}</span>
            </div>
            ${renderSegmentedGroup('列表浏览方式', 'data-continuous-scroll', String(settings.continuous_scroll), [['true', '连续滚动'], ['false', '传统分页']])}
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <span class="row-title">图片画质</span>
              <span class="row-desc" id="quality-desc">${esc(imageQualityDesc(settings.image_quality))}</span>
            </div>
            ${renderSegmentedGroup('图片画质', 'data-quality-choice', settings.image_quality, [['standard', '标准'], ['prefer_original', '优先原图'], ['strict_original', '严格原图']])}
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <label class="row-title" for="s-reader-mode">默认阅读与缩放</label>
              <span class="row-desc">也可在阅读器顶部调整</span>
            </div>
            <div class="actions">
              <select id="s-reader-mode" name="reader_mode" class="ui-select w-md">${renderSelectOptions(READER_MODE_OPTIONS, settings.reader_mode)}</select>
              <select id="s-fit-mode" aria-label="画面适配" name="fit_mode" class="ui-select w-sm">${renderSelectOptions(FIT_MODE_OPTIONS, settings.fit_mode)}</select>
            </div>
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <label class="row-title" for="s-turn">翻页效果</label>
              <span class="row-desc">单页与双页阅读时生效，遵循系统的减少动态效果设置</span>
            </div>
            <select id="s-turn" name="page_turn" class="ui-select w-md">${renderSelectOptions(TURN_OPTIONS, settings.page_turn)}</select>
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
            <select id="s-meta-ttl" name="meta_cache_minutes" class="ui-select w-md">${renderSelectOptions(META_TTL_OPTIONS, settings.meta_cache_minutes)}</select>
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <label class="row-title" for="s-disk-cap">磁盘缓存上限</label>
              <span class="row-desc">超限时清理最久未使用的图片，保留离线下载</span>
            </div>
            <select id="s-disk-cap" name="cache_limit_mb" class="ui-select w-md">${renderSelectOptions(DISK_CAP_OPTIONS, settings.cache_limit_mb)}</select>
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <label class="row-title" for="s-mem-cap">内存缓存上限</label>
              <span class="row-desc">用于加快再次打开封面和阅读页的速度</span>
            </div>
            <select id="s-mem-cap" name="mem_cache_mb" class="ui-select w-md">${renderSelectOptions(MEM_CAP_OPTIONS, settings.mem_cache_mb)}</select>
          </div>
          <div class="inset-row">
            <div class="row-copy">
              <span class="row-title">预读与下载</span>
              <span class="row-desc">预读设为 0 可关闭。并发越高，占用带宽越多。</span>
            </div>
            <div class="actions">
              <label for="s-preload">预读页数</label>
              <input id="s-preload" name="preload_count" class="field-control narrow" type="number" min="0" max="15" value="${settings.preload_count}" aria-label="预加载页数" title="预加载页数 (0-15)" />
              <label for="s-conc">下载并发</label>
              <input id="s-conc" name="concurrency" class="field-control narrow" type="number" min="1" max="10" value="${settings.concurrency}" aria-label="并发线程数" title="并发线程数 (1-10)" />
            </div>
          </div>
          ${(() => {
            const { nums, diskPct } = formatCacheMeter();
            return `<div class="inset-row column">
              <div class="cache-meter-head">
                <span class="row-title">缓存占用</span>
                <span id="cache-meter-nums" class="cache-meter-nums">${nums}</span>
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

    </div>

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
        updateBand = `<div class="sync-band">${renderProgressBlock('update', '更新下载进度', updateProgress, '正在准备下载…', 'installing')}</div>`;
      } else if (updateError) {
        updateBand = `<div class="sync-band">
          <div class="update-err-row">
            <span>${esc(updateError)}</span>
            <button type="button" class="btn" data-action="check-update">重试</button>
          </div>
        </div>`;
      } else if (hasNew && updateInfo) {
        updateBand = `<div class="sync-band">
          <div class="row-copy">
            <span class="row-title">v${esc(updateInfo.latest_version)} 更新内容</span>
          </div>
          <div class="update-notes" role="status">${esc(releaseNotes(updateInfo.release_notes) || '此版本未附更新说明，可查看发布页。')}</div>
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
            ${renderSegmentedGroup('启动时自动检测更新', 'data-auto-update', String(settings.auto_check_updates), [['true', '开启'], ['false', '关闭']])}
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
    <p class="row-desc">直接粘贴整串 Cookie，无需删减或分行。请勿分享登录信息。</p>
    <form id="cookie-import-form" class="modal-form" autocomplete="off">
      <div class="modal-field" id="cookie-paste">
        <label for="c-raw">浏览器 Cookie</label>
        <textarea id="c-raw" name="raw" rows="3" autofocus spellcheck="false" aria-describedby="cookie-status" placeholder="在这里粘贴，自动识别账号和登录密钥"></textarea>
        <span id="cookie-status" class="row-desc" role="status"></span>
      </div>
      <details id="cookie-manual">
        <summary>手动填写</summary>
        <fieldset class="modal-form" disabled>
      <div class="modal-field"><label for="c-id">ipb_member_id</label><input id="c-id" name="memberId" type="text" autocomplete="off" /></div>
      <div class="modal-field">
        <label for="c-hash">ipb_pass_hash</label>
        <div class="password-wrap">
          <input id="c-hash" name="passHash" type="password" autocomplete="off" />
          <button type="button" class="password-toggle" data-action="toggle-pass-vis" aria-label="显示或隐藏 pass_hash" aria-pressed="false">${icon('eye', 15)}</button>
        </div>
      </div>
      <div class="modal-field"><label for="c-ig">igneous（可留空自动申请）</label><input id="c-ig" name="igneous" type="password" autocomplete="off" /></div>
        </fieldset>
      </details>
      <div id="cookie-modal-error" class="modal-error" role="alert"></div>
      <div class="actions modal-form-actions">
        <button type="button" class="btn" data-action="close-cookie-modal">取消</button>
        <button type="submit" class="btn prominent" id="cookie-submit-btn" disabled>验证并保存</button>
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
  const raw = dialog.querySelector<HTMLTextAreaElement>('#c-raw')!;
  const manual = dialog.querySelector<HTMLDetailsElement>('#cookie-manual')!;
  const status = dialog.querySelector<HTMLElement>('#cookie-status')!;
  const submit = dialog.querySelector<HTMLButtonElement>('#cookie-submit-btn')!;
  const error = dialog.querySelector<HTMLElement>('#cookie-modal-error')!;
  let revision = 0;
  async function preview() {
    const request = ++revision;
    status.textContent = error.textContent = '';
    submit.disabled = !manual.open;
    if (manual.open || !raw.value.trim()) return;
    try {
      const message = await api.previewCookieInput(raw.value);
      if (request !== revision) return;
      status.textContent = message;
      submit.disabled = false;
    } catch (e) {
      if (request === revision) error.textContent = errMsg(e);
    }
  }
  raw.oninput = preview;
  manual.ontoggle = () => {
    dialog.querySelector('fieldset')!.disabled = !manual.open;
    dialog.querySelector<HTMLElement>('#cookie-paste')!.hidden = raw.disabled = manual.open;
    void preview();
  };
  dialog.addEventListener('close', () => {
    revision++;
    dialog.querySelector('form')!.reset();
    manual.open = false;
    submit.disabled = true;
    status.textContent = '';
    dialog.returnValue = '';
    error.textContent = '';
    if (modalReturnFocusSelector) {
      const target = document.querySelector<HTMLElement>(modalReturnFocusSelector);
      modalReturnFocusSelector = null;
      target?.focus();
    }
  });
  attachDialogBackdropFallback(dialog);
}

// Image events don't bubble. Capture them once instead of wiring every card on every render.
function revealImage(event: Event) {
  const img = event.target;
  if (img instanceof HTMLImageElement && img.closest('#content-inner, #reader-previews')) img.classList.add('img-ready');
}
app.addEventListener('load', revealImage, true);
app.addEventListener('error', revealImage, true);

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

function syncSegmented(attr: string, activeVal: string) {
  document.querySelectorAll<HTMLButtonElement>(`[${attr}]`).forEach((el) => {
    const active = el.getAttribute(attr) === activeVal;
    el.classList.toggle('active', active);
    el.setAttribute('aria-pressed', String(active));
  });
}

function syncSiteUiInPlace() {
  syncSegmented('data-site', settings.site);
}

function syncThemeUiInPlace() {
  const tm = themeButtonMeta();
  const btn = document.querySelector<HTMLButtonElement>('[data-action="cycle-theme"]');
  if (btn) {
    btn.setAttribute('aria-label', tm.label);
    btn.title = tm.title;
    btn.innerHTML = icon(tm.iconName, 15);
  }
  syncSegmented('data-theme-choice', settings.theme);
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
  const activeCount = downloads.activeCount;
  syncCountBadge(document.querySelector('.nav-item[data-nav="downloads"]'), 'nav-count', activeCount);
}

function syncSidebarUpdateDot() {
  const gear = document.querySelector<HTMLSpanElement>('.account-gear');
  if (!gear) return;
  const existing = gear.querySelector('.update-dot');
  gear.closest('button')?.setAttribute('aria-label', updateInfo?.has_update ? '设置，有新版本' : '设置');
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
  syncSegmented('data-auto-update', String(settings.auto_check_updates));
}

function patchProgressInPlace(
  prefix: 'update' | 'archive',
  ev: { stage: string; downloaded: number; total: number; percent: number; message: string },
  doneStage: string,
  onMissing: () => void,
) {
  const fill = document.querySelector<HTMLDivElement>(`#${prefix}-progress-fill`);
  const msg = document.querySelector<HTMLElement>(`#${prefix}-progress-msg`);
  const nums = document.querySelector<HTMLElement>(`#${prefix}-progress-nums`);
  if (!fill || !msg || !nums) {
    onMissing();
    return;
  }
  fill.style.width = `${ev.percent}%`;
  fill.classList.toggle('done', ev.stage === doneStage);
  msg.textContent = ev.message;
  nums.textContent =
    ev.total > 0
      ? `${formatBytes(ev.downloaded)} / ${formatBytes(ev.total)} (${ev.percent}%)`
      : prefix === 'archive'
        ? ev.downloaded > 0
          ? formatBytes(ev.downloaded)
          : ''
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
  } catch (e) {
    if (!silent) {
      updateError = errMsg(e);
    }
  } finally {
    updateChecking = false;
    const cookieOpen = document.querySelector<HTMLDialogElement>('#cookie-modal')?.open === true;
    if (view === 'settings' && !cookieOpen && (!silent || updateInfo?.has_update)) {
      renderShell(false, false);
      if (!silent && updateInfo?.has_update) focusUpdateSection();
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

let folderOrder: number[] | null | undefined;
let folderClock: number | null = null;
function saveFolderOrder(order: number[], at = 0) {
  folderOrder = order;
  folderClock = at;
  if (!session.member_id) return;
  try {
    const key = 'cloudFolderOrder.v1.' + session.member_id;
    localStorage.setItem(key, order.join(''));
    localStorage.setItem(key + '.at', String(at));
  } catch { showStatus('无法保存排序，本次使用有效。'); }
}

function orderedFolders(folders: CloudFavSlot[]) {
  if (folderOrder === undefined) {
    try {
      const key = 'cloudFolderOrder.v1.' + session.member_id;
      folderOrder = readFolderOrder(localStorage.getItem(key));
      const clock = localStorage.getItem(key + '.at');
      folderClock = clock !== null && /^\d{1,14}$/.test(clock) ? Number(clock) : null;
    } catch { folderOrder = null; folderClock = null; }
  }
  return sortFolders(folders, folderOrder);
}

async function syncWithFolders(profile: HistoryProfile | null, automatic = false) {
  const member = session.logged_in ? session.member_id : '';
  orderedFolders([]);
  const before = folderClock;
  const order = before && folderOrder ? { at: before, slots: folderOrder.join('') } : null;
  const [result, remote, orderFailed] = await api.historySync(profile, automatic, member, order);
  if (remote && member && member === session.member_id && before === folderClock
    && (remote.at !== before || remote.slots !== order?.slots)) {
    const slots = readFolderOrder(remote.slots);
    if (slots) {
      const apply = () => {
        if (member !== session.member_id || before !== folderClock) return;
        saveFolderOrder(slots, remote.at);
        refreshFolderStrip(document, orderedFolders(defaultCloudFavSlots()));
      };
      // Never replace the row under a captured pointer or a rename editor.
      const manager = document.querySelector('dialog.folder-manager[open]');
      if (manager) manager.addEventListener('close', apply, { once: true });
      else apply();
    }
  }
  return { result, orderFailed };
}

function cacheFolderNames(slots: (CloudFavSlot & { count?: number })[]) {
  cloudFavSlotsCache = slots;
  const initial = orderedFolders(slots);
  if (folderClock !== null || slots.length !== 10 || !session.member_id) return;
  const pinned = initial.map(f => f.slot);
  if (!readFolderOrder(pinned.join(''))) return;
  const legacy = folderOrder && pinned.join('') !== sortFolders(slots, null).map(f => f.slot).join('');
  saveFolderOrder(pinned, legacy ? 1 : 0);
  if (legacy) queueHistory(700);
}

function defaultCloudFavSlots(): CloudFavSlot[] {
  return Array.from({ length: 10 }, (_, i) => cloudFavSlotsCache?.find(f => f.slot === i) ?? {
    slot: i, name: `Favorites ${i}`, color: favSlotColor(i),
  });
}

function folderLabel(f: CloudFavSlot): string {
  return f.name && f.name !== `Favorites ${f.slot}` ? f.name : `收藏夹 ${f.slot + 1}`;
}

function refreshFolderStrip(inner: ParentNode, folders: CloudFavSlot[]) {
  const strip = inner.querySelector('.fav-folder-strip');
  const more = strip?.querySelector('.folder-more');
  if (!strip || !more) return;
  for (const f of folders) {
    const button = strip.querySelector<HTMLButtonElement>(`[data-fav-folder="${f.slot}"]`);
    if (!button) continue;
    const label = button.querySelector<HTMLElement>('.folder-label')!;
    if (label.textContent !== folderLabel(f)) label.textContent = button.title = folderLabel(f);
    strip.insertBefore(button, more);
  }
  folderObserver?.update();
}

function openFolderManager(opener: HTMLButtonElement, inner: HTMLElement) {
  const dialog = document.createElement('dialog');
  dialog.setAttribute('aria-labelledby', 'folder-manager-title');
  dialog.className = 'folder-manager';
  dialog.innerHTML = `<div class="actions"><h1 id="folder-manager-title">管理收藏夹</h1>
    <button type="button" class="btn" data-close>完成</button></div>
    <div class="folder-options"></div>`;
  const list = dialog.querySelector<HTMLElement>('.folder-options')!;
  function render(focus?: string) {
    const top = list.scrollTop;
    const folders = orderedFolders(defaultCloudFavSlots());
    const row = (id: string, name: string, color: string) => {
      const all = id === 'all';
      const active = all ? cloudFavCat === null : Number(id) === cloudFavCat;
      const label = esc(name);
      return `<div class="folder-option">
        <button type="button" data-jump="${id}" aria-pressed="${active}">
          ${all ? '' : `<span class="card-cat-dot" style="background:${esc(color)}"></span>`}
          <span class="folder-name">${label}</span>${active ? icon('check') : ''}
        </button>
        ${all ? '' : `
          <button type="button" data-rename="${id}" aria-label="重命名${label}" title="重命名">${icon('rename')}</button>
          <button type="button" data-handle="${id}" aria-label="拖动排序${label}" aria-keyshortcuts="ArrowUp ArrowDown Home End" title="按住拖动，或用方向键排序">${icon('folderHandle',18)}</button>`}
      </div>`;
    };
    list.innerHTML = row('all', '全部', '') + folders.map(f => row(String(f.slot), folderLabel(f), f.color)).join('');
    list.scrollTop = top;
    if (focus) {
      const button = list.querySelector<HTMLButtonElement>(focus);
      button?.focus({ preventScroll: true });
      button?.scrollIntoView({ block: 'nearest' });
    }
    refreshFolderStrip(inner, folders);
  }
  const cancelDrag = bindFolderDrag(list, (slot, delta) => {
    const order = orderedFolders(defaultCloudFavSlots()).map(f => f.slot);
    const origins = new Map(Array.from(list.querySelectorAll<HTMLElement>('[data-handle]'),
      handle => [handle.dataset.handle, handle.parentElement!.getBoundingClientRect().top]));
    saveFolderOrder(moveFolder(order, slot, delta), Math.max(Date.now(), (folderClock ?? 0) + 1));
    queueHistory(700);
    render(`[data-handle="${slot}"]`);
    if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    for (const handle of list.querySelectorAll<HTMLElement>('[data-handle]')) {
      const row = handle.parentElement!;
      const dy = origins.get(handle.dataset.handle)! - row.getBoundingClientRect().top;
      if (dy) row.animate([{ transform: `translateY(${dy}px)` }, { transform: 'none' }],
        { duration: 160, easing: 'cubic-bezier(.2,0,0,1)' });
    }
  });
  dialog.onclick = e => {
    const btn = (e.target as HTMLElement).closest('button');
    if (!btn || btn.disabled || btn.dataset.handle) return;
    if (btn.dataset.rename) {
      const slot = Number(btn.dataset.rename);
      cloudInput(btn, false, slot, () => render(`[data-rename="${slot}"]`));
    } else {
      dialog.close();
      if (btn.dataset.jump) inner.querySelector<HTMLButtonElement>(`[data-fav-folder="${btn.dataset.jump}"]`)?.click();
    }
  };
  dialog.onclose = () => {
    cancelDrag();
    dialog.remove();
    if (opener.isConnected) opener.focus({ preventScroll: true });
  };
  attachDialogBackdropFallback(dialog, () => true);
  document.body.append(dialog);
  render();
  dialog.showModal();
}

function cloudInput(opener: HTMLElement, comment: boolean, selected = 0, renamed?: () => void) {
  const target = comment ? detail?.gallery.url : undefined;
  const member = session.member_id;
  if (!session.logged_in || (comment && !target)) return;
  const slots = defaultCloudFavSlots();
  const dialog = document.createElement('dialog');
  dialog.className = 'cloud-editor';
  dialog.setAttribute('aria-labelledby', 'cloud-input-title');
  dialog.innerHTML = `<h2 id="cloud-input-title">${comment ? '发表评论' : '重命名收藏夹'}</h2>
    <form class="modal-form">
      ${comment ? '' : `<div class="actions"><span class="card-cat-dot" style="background:${esc(slots[selected].color)}"></span>${esc(folderLabel(slots[selected]))}</div>`}
      <label class="modal-field">${comment
        ? '<textarea rows="6" placeholder="写下你的评论" aria-label="评论内容" aria-describedby="cloud-input-hint" required></textarea>'
        : '新名称<input type="text" maxlength="20" required />'}
      </label>
      <span class="modal-subtitle" id="cloud-input-hint">${comment ? '评论会以当前账号公开发表。' : '同步到站点，最多 20 个字符。'}</span>
      <div class="modal-error" role="alert"></div>
      <div class="actions modal-form-actions">
        <button type="button" class="btn">取消</button>
        <button class="btn prominent" type="submit">${comment ? '发表' : '保存'}</button>
      </div>
    </form>`;
  const form = dialog.querySelector('form')!;
  const field = form.querySelector<HTMLInputElement | HTMLTextAreaElement>('input,textarea')!;
  const save = form.querySelector<HTMLButtonElement>('[type=submit]')!;
  const cancel = form.querySelector<HTMLButtonElement>('[type=button]')!;
  const message = form.querySelector<HTMLElement>('.modal-error')!;
  const current = () => slots[selected];
  const validate = () => {
    save.disabled = !field.value.trim() || (!comment && field.value.trim() === folderLabel(current()));
  };
  const fill = () => {
    field.value = comment ? '' : folderLabel(current());
    message.textContent = '';
    validate();
  };
  field.addEventListener('input', () => {
    message.textContent = '';
    validate();
  });
  cancel.onclick = () => dialog.close();
  dialog.oncancel = e => { if (field.disabled) e.preventDefault(); };
  dialog.onclose = () => {
    dialog.remove();
    if (opener.isConnected) opener.focus({ preventScroll: true });
  };
  form.onsubmit = async e => {
    e.preventDefault();
    if (field.disabled || save.disabled || session.member_id !== member) return;
    field.disabled = save.disabled = cancel.disabled = true;
    const value = field.value.trim();
    const slot = current().slot;
    message.textContent = '';
    save.textContent = '提交中…';
    try {
      if (target) await api.comment(target, value);
      else await api.renameFolder(slot, value);
    } catch (err) {
      message.textContent = errMsg(err);
      field.disabled = save.disabled = cancel.disabled = false;
      save.textContent = comment ? '发表' : '保存';
      return;
    }
    dialog.close();
    if (session.member_id !== member) return;
    if (target) {
      showStatus('评论已发表');
      if (view === 'detail' && detail?.gallery.url === target) {
        await openDetail(target, 0, true);
        const comments = document.querySelector<HTMLDetailsElement>('.gallery-comments');
        if (comments && detail?.gallery.url === target) comments.open = true;
      }
    } else {
      if (!folderOrder) saveFolderOrder(orderedFolders(slots).map(f => f.slot));
      cloudFavSlotsCache = slots.map(f => f.slot === slot ? { ...f, name: value } : f);
      const folder = catalog?.fav_folders.find(f => f.slot === slot);
      if (folder) folder.name = value;
      invalidateCloudTabs();
      renamed?.();
    }
  };
  document.body.append(dialog);
  fill();
  dialog.showModal();
  field.focus();
  field.select();
}

function ensureModalDialog(opts: {
  id: string;
  titleId: string;
  isBusy: () => boolean;
  onClose: () => HTMLElement | null;
  setup: (dialog: HTMLDialogElement) => void;
}): HTMLDialogElement {
  let dialog = document.querySelector<HTMLDialogElement>(`#${opts.id}`);
  if (!dialog) {
    dialog = document.createElement('dialog');
    dialog.id = opts.id;
    dialog.setAttribute('closedby', 'any');
    dialog.setAttribute('aria-labelledby', opts.titleId);
    document.body.appendChild(dialog);
    dialog.addEventListener('cancel', (e) => {
      if (opts.isBusy()) e.preventDefault();
    });
    dialog.addEventListener('close', () => {
      const opener = opts.onClose();
      if (opener && opener.isConnected) opener.focus({ preventScroll: true });
    });
    attachDialogBackdropFallback(dialog, () => !opts.isBusy());
    opts.setup(dialog);
  }
  return dialog;
}

function ensureCloudFavDialog(): HTMLDialogElement {
  return ensureModalDialog({
    id: 'cloud-fav-modal',
    titleId: 'cloud-fav-title',
    isBusy: () => Boolean(cloudFavDialog?.saving),
    onClose: () => {
      const opener = cloudFavDialog?.opener ?? null;
      cloudFavDialog = null;
      return opener;
    },
    setup: (dialog) => {
      dialog.addEventListener('click', (e) => {
        const btn = (e.target as HTMLElement | null)?.closest<HTMLButtonElement>('button');
        if (!btn || !cloudFavDialog || cloudFavDialog.saving) return;
        if (btn.dataset.favSlotPick !== undefined) {
          cloudFavDialog.selectedSlot = Number(btn.dataset.favSlotPick);
          cloudFavDialog.userPickedSlot = true;
          dialog.querySelectorAll<HTMLButtonElement>('[data-fav-slot-pick]').forEach((el) => {
            const on = Number(el.dataset.favSlotPick) === cloudFavDialog!.selectedSlot;
            el.classList.toggle('selected', on);
            el.setAttribute('aria-checked', String(on));
          });
          return;
        }
        if (btn.dataset.favAction === 'close') {
          dialog.close();
          return;
        }
        if (btn.dataset.favAction === 'remove') {
          void submitCloudFavUpdate(true);
        }
      });
      dialog.addEventListener('submit', (e) => {
        e.preventDefault();
        if (!cloudFavDialog || cloudFavDialog.saving) return;
        const input = dialog.querySelector<HTMLInputElement>('#cloud-fav-note');
        if (input) cloudFavDialog.note = input.value;
        void submitCloudFavUpdate(false);
      });
    },
  });
}

function renderCloudFavDialogBody() {
  const dialog = document.querySelector<HTMLDialogElement>('#cloud-fav-modal');
  if (!dialog || !cloudFavDialog) return;
  const st = cloudFavDialog;
  dialog.setAttribute('closedby', st.saving ? 'none' : 'any');
  // A cold picker has no reliable names until the popup response arrives.
  const slots = orderedFolders(st.options?.slots ?? cloudFavSlotsCache ?? []);
  const detailKnownFav =
    detail && detail.gallery.url === st.url && detail.cloud_fav_slot !== null;
  const isFavorited = st.options
    ? st.options.current_slot !== null && st.options.current_slot !== undefined
    : Boolean(detailKnownFav || view === 'cloud_favorites');

  dialog.innerHTML = `<h1 id="cloud-fav-title">云端收藏</h1>
    <p class="row-desc modal-subtitle" title="${esc(st.title)}">${esc(st.title)}</p>
    ${st.error ? `<div class="modal-error" role="alert">${esc(st.error)}</div>` : ''}
    <form id="cloud-fav-form" class="modal-form">
      ${st.loading && !slots.length ? '<p class="row-desc" role="status">正在读取云端收藏夹…</p>' : ''}
      <div class="fav-slot-grid" role="radiogroup" aria-label="选择云端收藏夹"${slots.length ? '' : ' hidden'}>
        ${slots
          .map((s) => {
            const selected = st.selectedSlot === s.slot;
            return `<button type="button" role="radio" aria-checked="${selected}" class="fav-slot-option${selected ? ' selected' : ''}" data-fav-slot-pick="${s.slot}"${st.saving ? ' disabled' : ''}>
              <span class="card-cat-dot" style="background:${esc(s.color)}"></span>
              <span class="fav-slot-name">${esc(folderLabel(s))}</span>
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
          <button type="submit" class="btn prominent"${st.saving || !st.options ? ' disabled' : ''}>${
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
  if (!requireLoginFor('云端收藏')) return;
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
    cacheFolderNames(opts.slots);
    cloudFavDialog.loading = false;
    cloudFavDialog.options = opts;
    updateCloudButton(galleryUrl, opts.current_slot, opts.slots.find((s) => s.slot === opts.current_slot)?.name ?? '');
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
  if (!remove && !st.options) return;
  if (remove && (!await confirmCloudRemoval(st.title) || cloudFavDialog !== st || seq !== cloudFavSeq)) return;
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
    if (seq !== cloudFavSeq) return;
    applyCloudChange(targetUrl, res.cloud_fav_slot, res.cloud_fav_name, st.options?.current_slot);
    document.querySelector<HTMLDialogElement>('#cloud-fav-modal')?.close();
    showStatus(
      res.cloud_fav_slot !== null
        ? `已保存到云端收藏「${res.cloud_fav_name}」。`
        : '已从云端收藏移除。',
    );
    if (view === 'cloud_favorites') {
      void loadCatalog(cursor, true, currentPage);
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
  return '使用站点按账号设置返回的图片，实际尺寸取决于图源';
}

function syncQualityUiInPlace() {
  syncSegmented('data-quality-choice', settings.image_quality);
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
  const numsEl = document.querySelector<HTMLElement>('#cache-meter-nums');
  const fill = document.querySelector<HTMLDivElement>('#cache-meter-fill');
  const bar = document.querySelector<HTMLDivElement>('#cache-meter-bar');
  if (!numsEl || !fill || !bar) return;
  const { nums, diskPct } = formatCacheMeter();
  numsEl.textContent = nums;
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
  return ensureModalDialog({
    id: 'archive-modal',
    titleId: 'archive-modal-title',
    isBusy: () => Boolean(archiveDialog?.downloading),
    onClose: () => {
      const opener = archiveDialog?.opener ?? null;
      archiveDialog = null;
      return opener;
    },
    setup: (dialog) => {
      dialog.addEventListener('click', (e) => {
        const btn = (e.target as HTMLElement | null)?.closest<HTMLButtonElement>('button');
        if (!btn || !archiveDialog) return;
        if (btn.dataset.archiveAction === 'close' && !archiveDialog.downloading) {
          dialog.close();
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
    },
  });
}

function renderArchiveDialogBody() {
  const dialog = document.querySelector<HTMLDialogElement>('#archive-modal');
  if (!dialog || !archiveDialog) return;
  const st = archiveDialog;
  dialog.setAttribute('closedby', st.downloading ? 'none' : 'any');

  let bodyHtml = '';
  if (st.downloading) {
    bodyHtml = `<div class="modal-progress">
      ${renderProgressBlock('archive', '官方归档下载进度', st.progress, '正在向 E-Hentai 申请官方归档…', 'done')}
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
  if (!requireLoginFor('官方原图归档')) return;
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

let folderObserver: ReturnType<typeof bindFolderStrip> | undefined;
function renderShell(restoreScroll = false, animate = false) {
  flushSettingInput();
  stopReaderTimers();
  stopCatalogContinuousTrackers();
  ensureSavedSearchPopover();
  ensureFilterPopover();

  const activeDownloads = downloads.activeCount;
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

  const acctName = session.logged_in ? '已登录' : '登录账号';
  const dotClass = session.has_igneous ? 'unlocked' : session.logged_in ? 'logged' : '';
  const updateHint = updateInfo?.has_update ? ` · 发现新版本 v${updateInfo.latest_version}` : '';
  const acctTooltip = (session.logged_in
    ? session.has_igneous
      ? `已登录 · 表站与里站均已解锁 · 打开账号与设置`
      : `已登表站 · 点击解锁里站与设置`
    : '未登录 · 点击登录账号与设置') + updateHint;

  const renderNavBtn = (item: { id: Section; label: string; icon: string }) => {
    const count =
      item.id === 'downloads' && activeDownloads > 0
        ? `<span class="nav-count">${activeDownloads}</span>`
        : '';
    const isCurrent =
      (section === item.id || (item.id === 'favorites' && section === 'cloud_favorites')) &&
      view !== 'detail' && view !== 'settings';
    return `<button type="button" class="nav-item" data-nav="${item.id}"${isCurrent ? ' aria-current="page"' : ''}>
      ${icon(item.icon, 16)}<span>${item.label}</span>${count}
    </button>`;
  };

  const siteSegmented = `<div class="segmented" role="group" aria-label="站点切换">
          <button type="button" class="seg-btn ${settings.site === 'public' ? 'active' : ''}" aria-pressed="${settings.site === 'public'}" data-site="public">表站</button>
          <button type="button" class="seg-btn ${settings.site === 'private' ? 'active' : ''}" aria-pressed="${settings.site === 'private'}" data-site="private">${icon(session.has_igneous ? 'unlock' : 'lock', 12)}<span>里站</span></button>
        </div>`;

  const sidebarHtml = `<button type="button" class="account-header" aria-label="${updateInfo?.has_update ? '设置，有新版本' : '设置'}" data-action="open-settings"${view === 'settings' ? ' aria-current="page"' : ''} title="${esc(acctTooltip)}">
        <span class="account-avatar${session.logged_in ? '' : ' guest'}" aria-hidden="true">
          ${icon('account', 18)}
          <span class="account-status-dot${dotClass ? ` ${dotClass}` : ''}"></span>
        </span>
        <span class="account-meta">
          <span class="account-name">${esc(acctName)}</span>
        </span>
        <span class="account-gear" aria-hidden="true">${icon('gear', 15)}${updateInfo?.has_update ? '<span class="update-dot"></span>' : ''}</span>
      </button>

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
        <button type="button" class="icon-btn" popovertarget="local-files" aria-label="打开本地画册" title="打开本地画册 (Ctrl+O)">${icon('folderOpen', 17)}</button>
        <div id="local-files" popover="auto">
          <button type="button" data-local-open="file">打开图片或压缩包…<kbd>Ctrl+O</kbd></button>
          <button type="button" data-local-open="folder">打开图片文件夹…<kbd>Ctrl+Shift+O</kbd></button>
          <div class="recent-books"></div>
        </div>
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
        ${isFeed || view === 'favorites' || view === 'history' ? layoutButton() : ''}
        ${isFeed && view !== 'cloud_favorites' ? `<button type="button" id="saved-search-trigger" class="icon-btn" popovertarget="saved-search-popover" aria-label="常用搜索" title="常用搜索">${icon('bookmark', 16)}</button>` : ''}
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
        <div class="win-controls">${renderWinControls('win-btn')}</div>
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
      <div id="floating-pager-root"></div>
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
  bindLocalMenu(document.getElementById('local-files')!);

  if (!canFilterCats) hideFilterPopoverIfOpen();

  const inner = document.querySelector<HTMLDivElement>('#content-inner');
  if (inner) {
    stopRowTagObserver();
    inner.innerHTML = pageHtml;
    const jump = inner.querySelector<HTMLButtonElement>('.folder-jump');
    jump?.addEventListener('click', () => openFolderManager(jump, inner));
    folderObserver?.disconnect();
    const strip = inner.querySelector<HTMLElement>('.fav-folder-strip');
    if (ctxOpener?.classList.contains('folder-more')) document.querySelector<HTMLElement>('#ctx-menu:popover-open')?.hidePopover();
    if (strip) ensureContextMenuDom();
    folderObserver = strip ? bindFolderStrip(strip, (opener, buttons) => {
      const menu = document.querySelector<HTMLElement>('#ctx-menu:popover-open');
      if (menu && ctxOpener === opener) {
        menu.hidePopover();
        return;
      }
      const bounds = opener.getBoundingClientRect();
      showContextMenu(bounds.left, bounds.bottom + 4, '更多收藏夹', buttons.map(button => ({
        kind: 'cmd', label: button.title, iconName: 'folderOpen', run: () => button.click(),
      })), opener);
      document.querySelector<HTMLButtonElement>('#ctx-menu .ctx-item')?.focus({ preventScroll: true });
    }) : undefined;
    for (const img of inner.querySelectorAll<HTMLImageElement>('img')) {
      if (img.complete && img.naturalWidth) img.classList.add('img-ready');
    }
  }

  const scroller = document.querySelector('#content-scroller');
  if (scroller) {
    if (restoreScroll) scroller.scrollTop = savedScroll;
    else if (animate && !loading) scroller.scrollTop = 0;
  }
  renderFloatingPager();
  if (shouldShowFloatingPager()) {
    setupCatalogContinuousTrackers();
  }
  wireDialogFallbacks();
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
  releaseWebtoonAnchor();
  if (webtoonObserver) {
    webtoonObserver.disconnect();
    webtoonObserver = null;
  }
  if (webtoonScrollCleanup) {
    webtoonScrollCleanup();
    webtoonScrollCleanup = null;
  }
}

let motion: ReturnType<typeof bindReaderMotion> | undefined;
let hudTimer: number | undefined;

function stopReaderTimers() {
  window.clearTimeout(hudTimer);
  window.clearTimeout(nextWarmup);
  window.clearTimeout(pendingFull);
  lastPagedTurn = -Infinity;
  clearPageWait();
  preparedPages.clear();
  readerCachedPages.clear();
  previews?.dispose();
  previews = undefined;
  motion?.dispose();
  motion = undefined;
  cancelCachePoll?.();
  cancelCachePoll = null;
  stopWebtoonTrackers();
}

function preparePage(galleryUrl: string, page: number, total: number) {
  const url = pageSrc(galleryUrl, page, total, settings.image_quality);
  preparedPages.warm(url, () => readerImage(galleryUrl, page, total, 'low'));
  return url;
}

function predecodeUpcoming(galleryUrl: string, current: number, total: number) {
  wakeCachePoll?.();
  const count = Math.min(2, Math.max(0, settings.preload_count));
  if (count <= 0) return;
  const rapid = !!previews && settings.reader_mode !== 'webtoon' && performance.now() - lastPagedTurn < 550;
  if (!localBook) void api.prefetchPages(galleryUrl, current, total, rapid).catch(() => {});
  if (settings.reader_mode === 'webtoon') return;
  // Retain the actual decoded elements, including no-store local images, for one upcoming spread.
  const start = current + readerStride(settings.reader_mode);
  previews?.warm(start);
  // Start the next contact sheet before the last visible row in this one.
  if (detail && detail.page_size > 0) {
    const boundary = Math.ceil(current / detail.page_size) * detail.page_size + 1;
    if (boundary - current <= Math.min(settings.preload_count, 6)) previews?.warm(boundary);
  }
  const prepare = () => prepareUpcomingImages(galleryUrl, start, total, count);
  if (rapid) nextWarmup = window.setTimeout(prepare, 300);
  else prepare();
}

function prepareUpcomingImages(galleryUrl: string, start: number, total: number, count: number) {
  const wanted = new Set<string>();
  for (let page = start; page < start + count && page <= total; page++) {
    // WebView2's fetchPriority does not change the native transfer pool. Let
    // only the native scheduler fetch originals. Decode ahead once cached.
    if (!localBook && settings.image_quality !== 'standard' && !readerCachedPages.has(page)) continue;
    wanted.add(preparePage(galleryUrl, page, total));
  }
  preparedPages.retain(wanted);
}

function openReader(startPage: number, returnTo: 'detail' | 'downloads' | 'list' = 'detail') {
  if (!detail || detail.total < 1) return;
  ++requestSeq;
  clearSkeletonTimer();
  stopCatalogContinuousTrackers();
  loading = false;
  hideFilterPopoverIfOpen();
  readerReturnView = returnTo;
  view = 'reader';
  readerPage = Math.max(1, Math.min(detail.total, startPage));
  readerHudHidden = false;
  readerCachedPages.clear();
  if (!localBook && !previews && Object.keys(detail.previews).length) previews = new ReaderPreviews(detail);
  pageReloadNonces.clear();
  mountReaderDom();
  updateReaderStage();
  if (!localBook) startReaderCachePoll();
}

function startReaderCachePoll() {
  cancelCachePoll?.();
  if (!detail) return;
  const { gallery, total } = detail;
  let stopped = false;
  let timer: number | undefined;
  let idle = 0;
  let inFlight = false;
  const wake = () => {
    if (stopped || document.hidden || inFlight || readerCachedPages.size >= total) return;
    window.clearTimeout(timer);
    idle = 0;
    void refresh();
  };
  const visibility = () => {
    if (document.hidden) window.clearTimeout(timer);
    else wake();
  };
  document.addEventListener('visibilitychange', visibility);
  wakeCachePoll = () => { if (idle >= 3) wake(); };
  cancelCachePoll = () => {
    document.removeEventListener('visibilitychange', visibility);
    wakeCachePoll = undefined;
    stopped = true;
    window.clearTimeout(timer);
  };
  const refresh = async () => {
    if (document.hidden || stopped) return;
    inFlight = true;
    try {
      const pages = await api.cachedPages(gallery.url, total);
      if (stopped) return;
      const previousCount = readerCachedPages.size;
      const changed = pages.length !== previousCount || pages.some(page => !readerCachedPages.has(page));
      idle = changed ? 0 : idle + 1;
      if (changed) readerCachedPages = new Set(pages);
      if (settings.image_quality !== 'standard' && settings.reader_mode !== 'webtoon' && settings.preload_count > 0) {
        const start = readerSpreadStart(readerPage, total, settings.reader_mode) + readerStride(settings.reader_mode);
        prepareUpcomingImages(gallery.url, start, total, Math.min(2, settings.preload_count));
      }
      if (pages.length !== previousCount) {
        const text = document.querySelector('#reader-cache-text');
        if (text) text.textContent = `${readerCachedPages.size}/${total}`;
        document.querySelector('#reader-cache-dot')?.classList.toggle('ready', readerCachedPages.size >= total);
      }
    } catch {
      idle++;
    } finally {
      inFlight = false;
    }
    if (!stopped && !document.hidden && readerCachedPages.size < total) {
      timer = window.setTimeout(refresh, cachePollDelay(idle));
    }
  };
  void refresh();
}

function sliderPct(page: number, total: number): string {
  if (total <= 1) return '100%';
  return `${Math.max(0, Math.min(100, ((page - 1) / (total - 1)) * 100)).toFixed(2)}%`;
}

function mountReaderDom() {
  if (!detail) return;
  const d = detail;
  const pct = sliderPct(readerPage, d.total);
  const tm = themeButtonMeta();
  const hasPreviews = !!localBook || Object.keys(d.previews).length > 0;
  const backTip = localBook ? '关闭本地画册 (Esc)' : readerReturnView === 'downloads' ? '返回离线下载 (Esc)' : readerReturnView === 'list' ? '返回列表 (Esc)' : '返回详情 (Esc)';

  stopRowTagObserver();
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
          <button type="button" class="reader-hud-btn" popovertarget="reader-previews" aria-keyshortcuts="Control+2" aria-label="页面导航" title="${hasPreviews ? '页面缩略图' : '页面导航'} (Ctrl+2)">${icon('grid', 15)}</button>
          <span class="capsule-sep" aria-hidden="true"></span>
          <select id="reader-mode-sel" name="reader_mode" class="reader-select" aria-label="阅读模式">${renderSelectOptions(READER_MODE_OPTIONS, settings.reader_mode)}</select>
          <span class="capsule-sep" aria-hidden="true"></span>
          <label class="reader-turn-label" for="reader-turn">翻页</label>
          <select id="reader-turn" class="reader-select" aria-label="翻页效果" title="翻页效果">${renderSelectOptions(TURN_OPTIONS, settings.page_turn)}</select>
          <span class="capsule-sep" aria-hidden="true"></span>
          <select id="reader-fit-sel" name="fit_mode" class="reader-select" aria-label="缩放模式">${renderSelectOptions(FIT_MODE_OPTIONS, settings.fit_mode)}</select>
          <span class="capsule-sep" aria-hidden="true"></span>
          <div class="reader-zoom-tools" role="group" aria-label="缩放">
            <button type="button" class="reader-hud-btn" id="zoom-minus" aria-label="缩小" title="缩小 (Ctrl+−)">${icon('minus', 15)}</button>
            <button type="button" class="reader-hud-btn" id="zoom-percent" popovertarget="zoom-panel" aria-label="调整缩放比例" title="调整缩放比例 (Ctrl+滚轮)">100%</button>
            <button type="button" class="reader-hud-btn" id="zoom-plus" aria-label="放大" title="放大 (Ctrl++)">${icon('plus', 15)}</button>
          </div>
          <span class="capsule-sep" aria-hidden="true"></span>
          <button type="button" class="reader-hud-btn" data-action="cycle-theme" title="${esc(tm.title)}" aria-label="${esc(tm.label)}">${icon(tm.iconName, 15)}</button>
          <button type="button" class="reader-hud-btn" data-action="reload-page" aria-label="重新加载当前页" title="${localBook ? "重新读取" : "换源重载"} (R)">${icon('refresh', 14)}</button>
          <button type="button" class="reader-hud-btn" data-action="toggle-fullscreen" aria-label="切换全屏" title="全屏 (F)">${icon('expand', 14)}</button>
        </div>

        <div class="glass-capsule" id="reader-win-capsule"${readerFullscreen ? ' style="display:none"' : ''}>${renderWinControls('reader-hud-btn')}</div>
      </div>
    </div>

    <div class="reader-stage" id="reader-stage"></div>
    <aside id="reader-previews" popover="auto" aria-label="页面导航"></aside>

    <aside id="zoom-panel" popover="auto" aria-label="缩放比例">
      <div><label for="reader-zoom">缩放比例</label><button type="button" id="zoom-reset" title="还原缩放 (Ctrl+0)">还原至 100%</button></div>
      <input id="reader-zoom" type="range" min="35" max="600" value="100" aria-label="缩放百分比" />
    </aside>
    <span id="reader-counter-slot" class="glass-capsule">
      <button type="button" class="reader-counter-btn" id="reader-counter" data-action="reader-open-jump" aria-keyshortcuts="Control+g" aria-description="点击或按 Ctrl+G 跳页">${readerPage} / ${d.total}</button>
    </span>
    <div class="reader-hud-bottom">
      <div class="glass-capsule reader-bottom-capsule" title="方向键 / 滚轮翻页 · Ctrl+G 跳页 · Ctrl+2 页面导航 · H 隐藏栏 · F 全屏">
        <button type="button" class="reader-hud-btn" id="reader-prev-btn" data-action="reader-prev" aria-label="上一页">${icon('left', 16)}</button>
        <div class="reader-scrubber">
          <input id="reader-slider" class="reader-slider" type="range" min="1" max="${d.total}" value="${readerPage}" style="--pct:${pct}" aria-label="阅读进度" aria-valuetext="第 ${readerPage} 页，共 ${d.total} 页" />
          <span class="reader-cache-pill" ${localBook ? "hidden" : ""} title="已预加载页数">
            <span class="reader-cache-dot${readerCachedPages.size >= d.total ? ' ready' : ''}" id="reader-cache-dot"></span>
            已缓存 <span id="reader-cache-text">${readerCachedPages.size}/${d.total}</span>
          </span>
        </div>
        <button type="button" class="reader-hud-btn" id="reader-next-btn" data-action="reader-next" aria-label="下一页">${icon('right', 16)}</button>
      </div>
    </div>
  </div>`;
  motion = bindReaderMotion(document.getElementById('reader-stage')!, () => settings, stepReader, releaseWebtoonAnchor, previewReaderStep);
  bindReaderPreviews(document.getElementById('reader-previews')!, d, hasPreviews);
}

function bindReaderPreviews(panel: HTMLElement, book: Detail, hasPreviews: boolean) {
  // Offline readers have no preview sheets. Never fetch entire pages just for navigation.
  const perGroup = hasPreviews ? Math.max(1, book.page_size) : 40;
  const local = localBook;
  const groups = Math.max(1, !local && hasPreviews ? book.total_overview_pages : Math.ceil(book.total / perGroup));
  let request = 0;
  let last = book;
  panel.innerHTML = `<header>
    <strong>${hasPreviews ? '缩略图' : '页码'}</strong>
    <button type="button" class="reader-hud-btn" aria-label="上一组">${icon('left', 16)}</button>
    <span aria-live="polite"></span>
    <button type="button" class="reader-hud-btn" aria-label="下一组">${icon('right', 16)}</button>
    <button type="button" class="reader-hud-btn" popovertarget="reader-previews" popovertargetaction="hide" aria-label="关闭页面导航">${icon('winClose', 14)}</button>
  </header><div class="preview-grid${hasPreviews ? '' : ' page-numbers'}"></div>`;
  const [prev, next] = panel.querySelectorAll<HTMLButtonElement>('header button');
  const status = panel.querySelector('header span')!;
  const grid = panel.querySelector<HTMLElement>('.preview-grid')!;

  async function show(group: number) {
    const seq = ++request;
    const active = () => seq === request && panel.isConnected && panel.matches(':popover-open');
    prev.disabled = group <= 0;
    next.disabled = group >= groups - 1;
    prev.onclick = () => void show(group - 1);
    next.onclick = () => void show(group + 1);
    status.textContent = `${group + 1} / ${groups}`;
    grid.scrollTop = 0;
    if (local) {
      const offset = group * perGroup;
      grid.innerHTML = Array.from({ length: Math.min(perGroup, book.total - offset) }, (_, i) => {
        const page = offset + i + 1;
        return `<button type="button" class="preview-tile" aria-label="阅读第 ${page} 页" data-read-page="${page}">
          <span class="preview-box"><img loading="lazy" decoding="async" alt="" src="${esc(localImage(local.id, page, true))}"></span>
          <span class="preview-index">${page}</span></button>`;
      }).join('');
    } else if (hasPreviews) {
      grid.innerHTML = '<div class="spinner" role="status" aria-label="加载缩略图"></div>';
      try {
        const data = group === book.current_overview_page ? book
          : group === last.current_overview_page ? last : await (previews?.group(group) ?? api.detail(book.gallery.url, group, false));
        if (!active()) return;
        if (data.current_overview_page !== group || !Object.keys(data.previews).length) throw new Error();
        last = data;
        grid.innerHTML = renderPreviews(data);
      } catch {
        if (!active()) return;
        grid.innerHTML = '<button type="button" class="btn">加载失败，点击重试</button>';
        grid.querySelector('button')!.onclick = () => void show(group);
        return;
      }
    } else {
      const offset = group * perGroup;
      grid.innerHTML = Array.from({ length: Math.min(perGroup, book.total - offset) }, (_, i) =>
        `<button type="button" class="reader-hud-btn" data-read-page="${offset + i + 1}">${offset + i + 1}</button>`
      ).join('');
    }
    const current = grid.querySelector<HTMLElement>(`[data-read-page="${readerPage}"]`);
    current?.setAttribute('aria-current', 'page');
    current?.scrollIntoView({ block: 'nearest' });
  }
  panel.addEventListener('toggle', () => {
    if (panel.matches(':popover-open')) {
      void show(Math.min(groups - 1, Math.floor((readerPage - 1) / perGroup)));
    } else {
      request++;
      grid.replaceChildren();
    }
  });
}

function openReaderInlineJump() {
  if (!detail) return;
  const slot = document.querySelector<HTMLSpanElement>('#reader-counter-slot');
  if (!slot || slot.querySelector('input')) return;
  const total = detail.total;
  const input = document.createElement('input');
  input.className = 'reader-jump-input';
  input.type = 'number';
  input.required = true;
  input.min = '1';
  input.max = String(total);
  input.value = String(readerPage);
  input.setAttribute('aria-label', `跳转页码，共 ${total} 页`);
  slot.append(input);
  input.focus();
  input.select();

  let finished = false;
  const finish = (commit: boolean) => {
    if (finished || (commit && !input.reportValidity())) return;
    finished = true;
    const target = commit ? input.valueAsNumber : readerPage;
    input.remove();
    if (commit && target !== readerPage) {
      jumpReaderTo(target);
    } else {
      updateReaderHud();
    }
  };

  input.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' || e.key === 'Enter') e.stopPropagation();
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

function readerImage(galleryUrl: string, pageNum: number, total: number, priority: RequestPriority = 'auto') {
  const img = new Image();
  img.fetchPriority = priority;
  img.draggable = false;
  img.alt = `第 ${pageNum} 页`;
  img.decoding = 'async';
  const nonce = priority === 'low' ? undefined : pageReloadNonces.get(pageNum);
  if (nonce !== undefined) {
    img.addEventListener('load', () => {
      if (img.isConnected && pageReloadNonces.get(pageNum) === nonce) pageReloadNonces.delete(pageNum);
    }, { once: true });
  }
  img.src = pageSrc(galleryUrl, pageNum, total, settings.image_quality, nonce);
  return img;
}

function makeReaderImageNode(galleryUrl: string, pageNum: number, total: number): HTMLDivElement {
  const box = document.createElement('div');
  box.className = 'reader-img-box';
  box.dataset.page = String(pageNum);

  const overlay = document.createElement('div');
  overlay.className = 'reader-overlay-msg';
  overlay.innerHTML = `<div class="spinner"></div><span>正在加载第 ${pageNum} 页…</span>`;
  box.appendChild(overlay);

  const url = pageSrc(galleryUrl, pageNum, total, settings.image_quality);
  if (pageReloadNonces.has(pageNum)) preparedPages.drop(url);
  const prepared = preparedPages.take(url);
  // During a rapid sequence, start a new full-size request only if this
  // spread survives the next input. Never delay cache hits or explicit retries.
  const defer = previews && !prepared && !readerCachedPages.has(pageNum)
    && !pageReloadNonces.has(pageNum) && performance.now() - lastPagedTurn < 550;
  const img = prepared?.image ?? (defer ? new Image() : readerImage(galleryUrl, pageNum, total, 'high'));
  img.fetchPriority = 'high';
  if (defer) {
    img.decoding = 'async';
    img.draggable = false;
    img.alt = `第 ${pageNum} 页`;
  }
  img.className = 'reader-img';
  img.style.opacity = '0';
  box.appendChild(img);
  let painted!: () => void;
  firstPaint.set(box, new Promise<void>(resolve => { painted = resolve; }));
  let settled = false;
  const present = (surface: HTMLImageElement | HTMLCanvasElement) => {
    const previous = box.querySelector('.reader-img');
    if (previous !== surface) previous?.replaceWith(surface);
    box.dataset.ready = 'true';
    if (box.isConnected) motion?.refresh();
    painted();
  };
  const finish = (success: boolean) => {
    settled = true;
    const apply = () => {
      if (success) {
        overlay.remove();
        img.style.opacity = '1';
        if (box.isConnected) pageReloadNonces.delete(pageNum);
        present(img);
      } else {
        overlay.classList.remove('preview-loading');
        overlay.innerHTML = `<span class="reader-err-text">第 ${pageNum} 页加载失败${localBook ? "（文件损坏或缺少解码器）" : "（节点可能繁忙）"}</span>
          <button type="button" class="btn prominent" data-reload-specific="${pageNum}">${localBook ? "重新读取" : "换源重试"}</button>`;
        painted();
      }
    };
    // Keep the sheet dimensions and the curl's backside stable throughout a gesture.
    const layer = box.closest('.reader-turn-layer');
    if (layer) box.parentElement!.addEventListener('turnend', apply, { once: true });
    else apply();
  };
  if (prepared?.ready) {
    finish(true);
  } else {
    const load = () => {
      if (defer) img.src = url;
      if (prepared) void prepared.decoded.then(finish);
      else void img.decode().then(() => finish(true), () => finish(false));
    };
    if (defer) deferredImages.set(box, load);
    else load();
    if (previews && !img.naturalWidth) {
      void previews.draw(pageNum).then(canvas => {
        if (!canvas || settled) return;
        overlay.classList.add('preview-loading');
        overlay.textContent = '预览 · 正在加载大图';
        present(canvas);
      }).catch(() => { /* Preview failure must not block the full page. */ });
    }
  }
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
  const img = readerImage(galleryUrl, pageNum, total);
  img.style.display = 'none';
  img.addEventListener('load', () => {
    if (img.parentElement !== slot || !slot.isConnected) return;
    const stage = slot.parentElement!;
    const before = webtoonAnchor ? null : slot.getBoundingClientRect();
    const above = before && before.bottom <= stage.getBoundingClientRect().top + 1;
    slot.style.aspectRatio = `${img.naturalWidth} / ${img.naturalHeight}`;
    slot.style.setProperty('--page-width', `${img.naturalWidth}px`);
    slot.querySelector('.spinner')?.remove();
    slot.style.minHeight = 'auto';
    img.style.display = '';
    if (webtoonAnchor && pageNum <= readerPage) alignWebtoon(webtoonAnchor);
    else if (above) stage.scrollTop += slot.getBoundingClientRect().height - before.height;
  });
  img.addEventListener('error', () => {
    if (img.parentElement !== slot) return;
    slot.querySelector('.spinner')?.remove();
    img.remove();
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'btn prominent';
    btn.textContent = `第 ${pageNum} 页加载失败 · ${localBook ? "重新读取" : "换源重试"}`;
    btn.dataset.reloadSpecific = String(pageNum);
    slot.appendChild(btn);
  });
  slot.appendChild(img);
}

function reloadReaderPages(pages: number[], label: string) {
  if (!detail) return;
  const now = Date.now();
  for (const p of pages) pageReloadNonces.set(p, now);
  if (settings.reader_mode === 'webtoon') {
    const p = pages[0];
    const slot = document.getElementById('reader-stage')?.children[p - 1] as HTMLDivElement | undefined;
    if (slot) loadWebtoonSlotImage(slot, detail.gallery.url, p, detail.total);
  } else {
    updateReaderStage();
  }
  showStatus(localBook ? `正在重新读取${label}…` : `正在为${label}切换 H@H 节点重新加载…`);
}

function reloadReaderPage(pageNum: number) {
  reloadReaderPages([pageNum], `第 ${pageNum} 页`);
}

function reloadActiveReaderSpread() {
  if (!detail) return;
  const pages =
    settings.reader_mode === 'webtoon'
      ? [readerPage]
      : readerSpreadPages(readerPage, detail.total, settings.reader_mode);
  const label =
    pages.length > 1 ? `第 ${Math.min(...pages)}–${Math.max(...pages)} 页` : `第 ${pages[0]} 页`;
  reloadReaderPages(pages, label);
}

function readerSpread(galleryUrl: string, page: number, total: number) {
  const spread = document.createElement('div');
  spread.className = 'reader-spread';
  for (const p of readerSpreadPages(page, total, settings.reader_mode)) {
    spread.appendChild(makeReaderImageNode(galleryUrl, p, total));
  }
  return spread;
}

function previewReaderStep(delta: number) {
  if (!detail) return null;
  const dest = readerStepDestination(readerPage, delta, detail.total, settings.reader_mode);
  return dest === null ? null : readerSpread(detail.gallery.url, dest, detail.total);
}

function updateReaderStage(direction = 0, preview?: HTMLElement) {
  if (!detail) return;
  const d = detail;
  const stage = document.querySelector<HTMLDivElement>('#reader-stage');
  if (!stage) return;

  stopWebtoonTrackers();
  const revision = ++spreadRevision;
  window.clearTimeout(nextWarmup);
  window.clearTimeout(pendingFull);
  clearPageWait();
  motion?.prepare(direction, preview);

  const mode = settings.reader_mode;
  const fit = settings.fit_mode;
  readerPage = Math.max(1, Math.min(d.total, Math.floor(readerPage) || 1));
  if (!direction) stage.className = 'reader-stage';
  if (fit === 'width') stage.classList.add('fit-width');
  if (fit === 'original') stage.classList.add('fit-original');
  if (mode === 'double-rtl' || mode === 'double-ltr') stage.classList.add('double-mode');

  updateReaderHud();
  saveReadProgress(d.gallery, readerPage, d.total);

  stage.classList.toggle('zoomed', !!motion?.zoomed());
  document.querySelector<HTMLSelectElement>('#reader-turn')!.disabled = mode === 'webtoon';
  if (mode === 'webtoon') {
    preparedPages.clear();
    stage.classList.add('webtoon-mode');
    stage.innerHTML = '';
    const frag = document.createDocumentFragment();
    const slots: HTMLDivElement[] = [];
    for (let p = 1; p <= d.total; p++) {
      const slot = document.createElement('div');
      slot.className = 'webtoon-slot';
      slot.dataset.page = String(p);
      slots.push(slot);
      frag.appendChild(slot);
    }
    stage.appendChild(frag);

    // Cold pages have no spinner or image. Preserve measured geometry when a page leaves
    // the buffered viewport so scrolling back, resizing and changing fit don't move the anchor.
    // Keep the measured slot and compressed resource in the buffer, but don't paint
    // animated pages outside the viewport. A single observer tracks only loaded slots.
    const visibleSlots = new IntersectionObserver(records => {
      for (const { target, isIntersecting } of records) {
        target.classList.toggle('outside-viewport', !isIntersecting);
      }
    }, { root: stage });
    webtoonObserver = new IntersectionObserver(
      (records, observer) => {
        if (observer !== webtoonObserver) return;
        for (const record of records) {
          const slot = record.target as HTMLDivElement;
          if (!record.isIntersecting) {
            if (slot.dataset.loaded && !slot.querySelector('button')) {
              visibleSlots.unobserve(slot);
              slot.classList.remove('outside-viewport');
              slot.querySelector('img')?.removeAttribute('src');
              slot.replaceChildren();
              delete slot.dataset.loaded;
            }
          } else if (!slot.dataset.loaded) {
            visibleSlots.observe(slot);
            loadWebtoonSlotImage(slot, d.gallery.url, Number(slot.dataset.page), d.total);
          }
        }
      },
      { root: stage, rootMargin: '900px 0px' },
    );
    for (const slot of slots) webtoonObserver.observe(slot);

    webtoonIgnoreScrollUntil = performance.now() + 260;
    alignWebtoon(slots[readerPage - 1]);

    let scrollRaf: number | null = null;
    const onWebtoonScroll = () => {
      if (performance.now() < webtoonIgnoreScrollUntil) return;
      if (webtoonAnchor) {
        // Scrollbars and assistive technologies may scroll without a preceding wheel event.
        const offset = webtoonAnchor.getBoundingClientRect().top - stage.getBoundingClientRect().top;
        if (Math.abs(offset) < 1 || (offset > 0 && stage.scrollTop + stage.clientHeight >= stage.scrollHeight - 1)) return;
        releaseWebtoonAnchor();
      }
      if (scrollRaf !== null) return;
      scrollRaf = window.requestAnimationFrame(() => {
        scrollRaf = null;
        if (webtoonAnchor || view !== 'reader' || settings.reader_mode !== 'webtoon' || !detail || !slots.length) return;
        const atBottom = stage.scrollTop + stage.clientHeight >= stage.scrollHeight - 8;
        let detected = readerPage;
        if (atBottom) {
          detected = d.total;
        } else {
          const anchorY = stage.scrollTop + Math.min(180, stage.clientHeight * 0.25);
          // O(log N) binary search for the first slot whose bottom extends past anchorY
          let lo = 0;
          let hi = slots.length - 1;
          let idx = hi;
          while (lo <= hi) {
            const mid = (lo + hi) >> 1;
            const slot = slots[mid];
            if (slot.offsetTop + slot.offsetHeight > anchorY) {
              idx = mid;
              hi = mid - 1;
            } else {
              lo = mid + 1;
            }
          }
          detected = Number(slots[idx]?.dataset.page) || detected;
        }
        if (detected !== readerPage) {
          readerPage = detected;
          updateReaderHud();
          saveReadProgress(d.gallery, readerPage, d.total);
          predecodeUpcoming(d.gallery.url, readerPage, d.total);
        }
      });
    };
    let stageWidth = stage.clientWidth;
    const resize = new ResizeObserver(() => {
      if (stageWidth === stage.clientWidth || !stage.isConnected) return;
      stageWidth = stage.clientWidth;
      alignWebtoon(slots[readerPage - 1]);
    });
    resize.observe(stage);
    stage.addEventListener('wheel', releaseWebtoonAnchor, { passive: true });
    stage.addEventListener('pointerdown', releaseWebtoonAnchor);
    document.addEventListener('keydown', releaseWebtoonAnchor, true);
    stage.addEventListener('scroll', onWebtoonScroll, { passive: true });
    webtoonScrollCleanup = () => {
      visibleSlots.disconnect();
      resize.disconnect();
      stage.removeEventListener('wheel', releaseWebtoonAnchor);
      stage.removeEventListener('pointerdown', releaseWebtoonAnchor);
      document.removeEventListener('keydown', releaseWebtoonAnchor, true);
      stage.removeEventListener('scroll', onWebtoonScroll);
      if (scrollRaf !== null) {
        window.cancelAnimationFrame(scrollRaf);
        scrollRaf = null;
      }
    };
    predecodeUpcoming(d.gallery.url, readerPage, d.total);
    return;
  }

  const spread = preview ?? readerSpread(d.gallery.url, readerPage, d.total);
  let committed = false;
  const commit = () => {
    if (committed || revision !== spreadRevision || !stage.isConnected) return;
    committed = true;
    clearPageWait();
    for (const box of spread.querySelectorAll<HTMLElement>('.reader-img-box')) {
      if (box.querySelector('img')?.naturalWidth) pageReloadNonces.delete(Number(box.dataset.page));
    }
    motion?.commit(spread, direction);
    const deferred = Array.from(spread.children, box => deferredImages.get(box as HTMLElement));
    if (deferred.some(Boolean)) {
      pendingFull = window.setTimeout(() => {
        if (revision !== spreadRevision || !stage.isConnected) return;
        for (const load of deferred) load?.();
      }, 160);
    }
  };
  // Advance the prefetch window when navigation starts, even while a slow
  // target is decoding. The last requested spread alone may update the screen.
  predecodeUpcoming(d.gallery.url, readerSpreadStart(readerPage, d.total, mode), d.total);
  lastPagedTurn = performance.now();
  if (spread.isConnected || !stage.querySelector('.reader-spread') ||
      Array.from(spread.children).every(box => box.hasAttribute('data-ready'))) {
    commit();
  } else {
    // The page number must never run seconds ahead of the visible sheet.
    // Allow a brief cache hit, then show the actual target's loading state.
    slowPageTimer = window.setTimeout(() => {
      if (!localBook) commit();
      else document.getElementById('reader-counter-slot')?.setAttribute('aria-busy', 'true');
    }, localBook ? 300 : 120);
    void waitForSpread(spread).then(commit);
  }
}

function jumpReaderTo(page: number, preview?: HTMLElement) {
  if (!detail) return;
  const next = Math.max(1, Math.min(detail.total, Math.floor(page) || 1));
  if (next === readerPage) return;
  const previous = readerPage;
  readerPage = next;
  if (settings.reader_mode === 'webtoon') {
    // Crossing cold slots with smooth scrolling loads intermediate pages and invalidates
    // the destination as their heights change. Only animate known, adjacent positions.
    const stage = document.getElementById('reader-stage');
    const target = stage?.children[readerPage - 1] as HTMLElement | undefined;
    if (target && stage) {
      const near = target.style.aspectRatio && Math.abs(target.offsetTop - stage.scrollTop) <= stage.clientHeight * 2;
      const smooth = near && !window.matchMedia('(prefers-reduced-motion: reduce)').matches;
      webtoonIgnoreScrollUntil = performance.now() + (smooth ? 500 : 100);
      if (smooth) {
        webtoonAnchor = null;
        target.scrollIntoView({ behavior: 'smooth' });
      } else alignWebtoon(target);
    }
    updateReaderHud();
    saveReadProgress(detail.gallery, readerPage, detail.total);
    predecodeUpcoming(detail.gallery.url, readerPage, detail.total);
  } else {
    const start = (p: number) => readerSpreadStart(p, detail!.total, settings.reader_mode);
    updateReaderStage(turnDirection(start(next) - start(previous), settings.reader_mode), preview);
  }
}

function stepReader(delta: number, preview?: HTMLElement) {
  if (!detail) return;
  const dest = readerStepDestination(readerPage, delta, detail.total, settings.reader_mode);
  if (dest !== null) {
    jumpReaderTo(dest, preview);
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
  if (localBook && localOrigin) {
    void flushReadProgress();
    void api.localClose(localBook.id).catch(() => {});
    const origin = localOrigin;
    localOrigin = localBook = null;
    view = origin.view;
    detail = origin.detail;
    savedScroll = origin.scroll;
    if (isFeedSection(section) && view === section && !catalog) {
      loading = true;
      renderShell();
      void loadCatalog(null, false, 1);
    }
    else if (view === 'detail' && !detail) void openDetail(detailUrl);
    else {
      renderShell(false, true);
      const scroller = document.getElementById('content-scroller');
      if (scroller) scroller.scrollTop = origin.scroll;
    }
    return;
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
  queueHistory();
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
  if (nextSec === 'history' || nextSec === 'cloud_favorites') checkHistory();
  if (view === nextSec && section === nextSec) {
    document.querySelector('#content-scroller')?.scrollTo({ top: 0, behavior: 'smooth' });
    return;
  }
  ++requestSeq;
  clearSkeletonTimer();
  saveTabState();
  section = nextSec;
  view = nextSec;
  settingsNotice = null;
  errorText = '';
  loading = false;
  clearArmedDestructive();

  if (isFeedSection(nextSec)) {
    if (restoreTabState(settings.site, nextSec)) {
      renderShell(true, false);
      if (nextSec === 'watched') void loadCatalog(null, true, 1);
      return;
    }
    resetFeedState(nextSec, true);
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

function focusUpdateSection() {
  requestAnimationFrame(() => {
    if (view === 'settings') document.getElementById('update-section')?.scrollIntoView({ block: 'center' });
  });
}

function openSettingsPage() {
  document.querySelector<HTMLInputElement>('#search-input')?.blur();
  ++requestSeq;
  clearSkeletonTimer();
  loading = false;
  errorText = '';
  saveTabState();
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

function resetSessionDerivedState(opts: { clearBrowserSync?: boolean; loggedOut?: boolean } = {}) {
  ++paletteRequest;
  paletteColors = {};
  paletteMember = '';
  paletteTime = 0;
  if (opts.clearBrowserSync) browserSync = null;
  if (opts.loggedOut) {
    cloudFavCat = null;
    preferredFavSection = 'favorites';
  } else if (session.logged_in) {
    preferredFavSection = 'cloud_favorites';
  }
  ++cloudFavSeq;
  cloudFavDialog = null;
  document.querySelector<HTMLDialogElement>('#cloud-fav-modal')?.close();
  folderOrder = undefined;
  folderClock = null;
  document.querySelector<HTMLDialogElement>('dialog.cloud-editor')?.close();
  document.querySelector<HTMLDialogElement>('dialog.folder-manager')?.close();
  cloudFavSlotsCache = null;
  imageQuota = null;
  imageQuotaError = '';
  ++requestSeq;
  clearSkeletonTimer();
  catalog = null;
  if (view !== 'reader') detail = null;
  tabStates.clear();
}

async function openExternalUrl(url: string) {
  try {
    await api.openExternal(url);
  } catch (e) {
    showStatus(errMsg(e));
  }
}

async function removeHistoryEntry(url: string) {
  try {
    const updated = await api.libraryRemoveHistory(url);
    queueHistory();
    if (updated) entries.put(updated);
    else entries.delete(url);
    showStatus('已从阅读历史移除。');
    renderShell(false, false);
  } catch (e) {
    showStatus(errMsg(e));
  }
}

function applyCloudChange(url: string, slot: number | null, name: string, previousSlot?: number | null) {
  invalidateCloudTabs();
  updateCloudButton(url, slot, name);
  if (section !== 'cloud_favorites' || !catalog) return;
  const index = catalog.galleries.findIndex((g) => g.url === url);
  if (index < 0) return;
  const oldSlot = previousSlot ?? cloudFavCat;
  if (oldSlot !== null && oldSlot !== slot) {
    for (const folder of catalog.fav_folders) {
      if (folder.slot === oldSlot) folder.count = Math.max(0, folder.count - 1);
      if (folder.slot === slot) folder.count++;
    }
  }
  if (slot !== null && (cloudFavCat === null || slot === cloudFavCat)) return;
  removeGallery(catalog.galleries, index);
  if (catalog.total_results !== null) catalog.total_results = Math.max(0, catalog.total_results - 1);
  pageBoundaries = pageBoundaries.map((b) => ({
    ...b,
    startIndex: b.startIndex > index ? b.startIndex - 1 : b.startIndex,
  }));
  if (view === 'cloud_favorites') renderShell(false, false);
}

function confirmCloudRemoval(title: string): Promise<boolean> {
  if (document.getElementById('cloud-remove-confirm')) return Promise.resolve(false);
  const dialog = document.createElement('dialog');
  dialog.id = 'cloud-remove-confirm';
  dialog.setAttribute('aria-labelledby', 'cloud-remove-title');
  dialog.setAttribute('aria-describedby', 'cloud-remove-description');
  dialog.innerHTML = `<form class="modal-form" method="dialog">
    <h1 id="cloud-remove-title">移出云端收藏？</h1>
    <p id="cloud-remove-description">《${esc(title)}》的云端收藏和备注将从所有设备移除。本地收藏和下载不受影响。</p>
    <div class="actions modal-form-actions">
      <button class="btn" value="cancel" autofocus>取消</button>
      <button class="btn destructive" value="remove">移出</button>
    </div>
  </form>`;
  document.body.appendChild(dialog);
  return new Promise((resolve) => {
    dialog.addEventListener('close', () => {
      dialog.remove();
      resolve(dialog.returnValue === 'remove');
    }, { once: true });
    dialog.showModal();
  });
}

async function quickRemoveCloudFavorite(url: string) {
  if (!requireLoginFor('移出云端收藏') || pendingCloudRemovals.has(url)) return;
  const item = catalog && galleryByUrl(catalog.galleries).get(url);
  const member = session.member_id;
  if (!item || !await confirmCloudRemoval(item.title) || !session.logged_in || session.member_id !== member) return;
  pendingCloudRemovals.add(url);
  try {
    await api.cloudFavoriteUpdate({ url, favcat: null, note: '', slotName: '' });
    if (session.member_id !== member) return;
    applyCloudChange(url, null, '');
    showStatus('已从云端收藏移除。');
  } catch (e) {
    if (session.member_id === member) showStatus(`移出云端收藏失败：${errMsg(e)}`);
  } finally {
    pendingCloudRemovals.delete(url);
  }
}

async function toggleLocalFavorite(gallery: Gallery, total: number | null) {
  const wanted = !entries.get(gallery.url)?.favorite;
  try {
    const updated = await api.libraryUpdate({
      gallery,
      favorite: wanted,
      page: null,
      total,
    });
    entries.put(updated);
    showStatus(wanted ? '已加入本地收藏。' : '已移出本地收藏。');
    if (view === 'detail' && detail?.gallery.url === gallery.url) {
      const btn = document.querySelector<HTMLButtonElement>('[data-action="toggle-favorite"]');
      if (btn) {
        btn.classList.toggle('fav-active', wanted);
        btn.setAttribute('aria-pressed', String(wanted));
        const span = btn.querySelector('span');
        if (span) span.textContent = wanted ? '已本地收藏' : '本地收藏';
        return;
      }
    }
    if (view === 'favorites' || view === 'detail') renderShell(false, false);
  } catch (e) {
    showStatus(errMsg(e));
  }
}

async function startGalleryDownload(
  gallery: Gallery,
  total: number,
  statusText: string,
  rerender: boolean,
) {
  try {
    let pageTotal = total;
    if (!pageTotal) {
      const d = await api.detail(gallery.url, 0, false);
      pageTotal = d.total;
    }
    const item = await api.downloadStart(gallery, pageTotal);
    downloads.put(item);
    syncSidebarDownloadBadge();
    if (statusText) showStatus(statusText);
    if (rerender) renderShell(false, false);
  } catch (e) {
    showStatus(errMsg(e));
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
    saveTabState();
    catalog = null;
    query = raw;
    if (!isFeedSection(section) || section === 'popular' || section === 'top') section = 'front';
    void loadCatalog(null, false, 1);
  } else if (form.id === 'page-jump-form' || form.id === 'floating-jump-form') {
    const field = form.querySelector<HTMLInputElement>('.page-jump-input')!;
    if (!checkPageInput(field)) {
      field.focus();
      return;
    }
    const target = field.valueAsNumber;
    if (form.id === 'floating-jump-form') closeFloatingJumpInPlace(true);
    void goToCatalogPage(target);
  } else if (form.id === 'cookie-import-form') {
    const dialog = document.querySelector<HTMLDialogElement>('#cookie-modal');
    if (!dialog?.open || form.querySelector('button[type="submit"]:disabled')) return;
    form.inert = true;
    const errBox = dialog.querySelector<HTMLDivElement>('#cookie-modal-error');
    const submitBtn = dialog.querySelector<HTMLButtonElement>('#cookie-submit-btn');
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
      resetSessionDerivedState();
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
        form.inert = false;
        submitBtn.disabled = !dialog.open;
        submitBtn.textContent = '验证并保存';
      }
    }
  }
});

app.addEventListener('change', (event) => {
  const el = event.target as HTMLElement;
  if (el.closest('#settings-all-form') && (el instanceof HTMLSelectElement || el instanceof HTMLInputElement)) {
    if (el === draftField) flushSettingInput();
    else saveField(el);
    return;
  }
  if (el.id === 'cloud-sort' && el instanceof HTMLSelectElement) {
    const byPosted = el.value === 'posted';
    if (byPosted === cloudSortByPosted) return;
    cloudSortByPosted = byPosted;
    invalidateCloudTabs();
    catalog = null;
    void loadCatalog(null, true, 1);
  } else if (el.id === 'reader-turn') {
    el.blur();
    void persistSettingPatch({ page_turn: (el as HTMLSelectElement).value as AppSettings['page_turn'] });
  } else if (el.id === 'reader-mode-sel') {
    motion?.reset();
    el.blur();
    void persistSettingPatch({
      reader_mode: (el as HTMLSelectElement).value as AppSettings['reader_mode'],
    });
    updateReaderStage();
  } else if (el.id === 'reader-fit-sel') {
    motion?.reset();
    el.blur();
    const nextFit = (el as HTMLSelectElement).value as AppSettings['fit_mode'];
    void persistSettingPatch({ fit_mode: nextFit });
    if (settings.reader_mode === 'webtoon') {
      const stage = document.querySelector<HTMLDivElement>('#reader-stage');
      if (stage) {
        stage.classList.toggle('fit-width', nextFit === 'width');
        stage.classList.toggle('fit-original', nextFit === 'original');
        alignWebtoon(stage.children[readerPage - 1]);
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
  if (el instanceof HTMLInputElement && el.closest('#settings-all-form')) {
    if (draftField && draftField !== el) flushSettingInput();
    draftField = el;
    window.clearTimeout(draftTimer);
    draftTimer = window.setTimeout(() => saveField(el, false), el.name === 'proxy_url' ? 750 : 350);
    return;
  }
  if (el instanceof HTMLInputElement && el.classList.contains('page-jump-input')) {
    checkPageInput(el);
    return;
  }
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

  if (floatingJumpOpen && !targetEl.closest('.floating-pager-wrap')) {
    closeFloatingJumpInPlace();
  }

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
        const rect = stage.getBoundingClientRect();
        const relX = (event.clientX - rect.left) / rect.width;
        const isRtl = settings.reader_mode === 'double-rtl';
        window.clearTimeout(hudTimer);
        if (event.detail >= 2 && (motion?.zoomed() || (relX >= .32 && relX <= .68))) return;
        if (settings.reader_mode !== 'webtoon' && !motion?.zoomed() && (relX < .32 || relX > .68)) {
          stepReader((relX < .32 ? -1 : 1) * (isRtl ? -1 : 1));
        } else {
          hudTimer = window.setTimeout(toggleReaderHud, 200);
        }
        return;
      }
    }
  }

  const button = targetEl.closest<HTMLButtonElement>('button');
  if (!button || button.disabled) return;

  if (button.dataset.pageStep) {
    const field = button.form?.querySelector<HTMLInputElement>('.page-jump-input');
    if (field) {
      field.stepUp(Number(button.dataset.pageStep));
      checkPageInput(field);
      field.focus({ preventScroll: true });
      field.select();
    }
    return;
  }
  if (button.dataset.pageGo) {
    void goToCatalogPage(Number(button.dataset.pageGo));
    return;
  }
  if (button.dataset.removeCloudFav) {
    void quickRemoveCloudFavorite(button.dataset.removeCloudFav);
    return;
  }
  if (button.dataset.removeHistory) {
    void removeHistoryEntry(button.dataset.removeHistory);
    return;
  }
  if (button.dataset.open) {
    void openDetail(button.dataset.open);
    return;
  }
  if (button.dataset.openExternal) {
    void openExternalUrl(button.dataset.openExternal);
    return;
  }
  if (button.dataset.localOpen) {
    await openLocal(button.dataset.localOpen);
    return;
  }
  if (button.hasAttribute('data-local-clear')) {
    document.getElementById('local-files')?.hidePopover();
    await api.localRecent(true).catch(error => showStatus(errMsg(error)));
    return;
  }
  if (button.dataset.readPage) {
    if (view === 'reader') {
      button.closest<HTMLElement>('#reader-previews')?.hidePopover();
      jumpReaderTo(Number(button.dataset.readPage));
      return;
    }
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
    saveTabState();
    catalog = null;
    query = button.dataset.searchTag;
    section = 'front';
    void loadCatalog(null, false, 1);
    return;
  }
  if (button.dataset.reloadSpecific) {
    reloadReaderPage(Number(button.dataset.reloadSpecific));
    return;
  }
  if (button.dataset.rankingPeriod && section === 'top') {
    const period = button.dataset.rankingPeriod;
    if (period === rankingPeriod || !rankingPeriods.some(([id]) => id === period)) return;
    saveTabState();
    rankingPeriod = period;
    if (restoreTabState(settings.site, section)) {
      ++requestSeq;
      clearSkeletonTimer();
      loading = false;
      errorText = '';
      renderShell(true, false);
    } else {
      resetFeedState(section, true);
      void loadCatalog();
    }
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
    for (const pill of document.querySelectorAll<HTMLButtonElement>('.fav-folder-bar [data-fav-folder]')) {
      const selected = pill === button;
      pill.classList.toggle('active', selected);
      pill.setAttribute('aria-pressed', String(selected));
    }
    catalog = null;
    cloudFavCat = nextCat;
    void loadCatalog(null, false, 1);
    return;
  }
  if (button.dataset.autoUpdate !== undefined) {
    const enabled = button.dataset.autoUpdate === 'true';
    if (!await persistSettingPatch({ auto_check_updates: enabled })) return;
    syncAutoUpdateUiInPlace();
    showStatus(enabled ? '已开启启动时自动检测更新。' : '已关闭启动时自动检测更新。');
    return;
  }
  if (button.dataset.continuousScroll !== undefined) {
    await setContinuousScrollMode(button.dataset.continuousScroll === 'true');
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
      if (isFeedSection(section) && !restoreTabState(nextSite, section)) {
        resetFeedState(section);
        savedScroll = 0;
      }
      syncSiteUiInPlace();
      showStatus(`已切换为${nextSite === 'private' ? '里站' : '表站'}，返回列表后生效。`);
      return;
    }
    saveTabState();
    const save = persistSettingPatch({ site: nextSite });
    syncSiteUiInPlace();
    await save;
    if (settings.site !== nextSite) return;
    if (view === 'top' && catalog && !loading && !appendingCatalog && !errorText) {
      // A tab snapshot must keep its own URLs. Ranking data itself is shared across sites.
      savedScroll = document.querySelector('#content-scroller')?.scrollTop ?? 0;
      catalog = routeRankings({ ...catalog, galleries: catalog.galleries.map(g => ({ ...g })) }, section, nextSite);
      renderShell(true, false);
      return;
    }
    if (isFeedSection(section)) {
      if (restoreTabState(nextSite, section)) {
        ++requestSeq;
        clearSkeletonTimer();
        loading = false;
        errorText = '';
        renderShell(true, false);
      } else {
        resetFeedState(section);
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
    if (!await persistSettingPatch({ image_quality: nextQ })) return;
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
      await getCurrentWindow().close();
      break;
    case 'toggle-layout':
      toggleGalleryLayout(button);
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
    case 'toggle-floating-jump':
      if (floatingJumpOpen) closeFloatingJumpInPlace(true);
      else openFloatingJumpInPlace();
      break;
    case 'switch-to-paged':
      await setContinuousScrollMode(false);
      break;
    case 'scroll-to-top': {
      closeFloatingJumpInPlace();
      const scroller = document.querySelector<HTMLElement>('#content-scroller');
      if (scroller) {
        const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
        scroller.scrollTo({ top: 0, behavior: reduceMotion ? 'auto' : 'smooth' });
      }
      break;
    }
    case 'retry-append':
      appendErrorText = '';
      consecutiveEmptyAppends = 0;
      void appendNextCatalogPage();
      break;
    case 'page-first-cat':
      if (floatingJumpOpen) closeFloatingJumpInPlace();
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
    case 'write-comment':
      cloudInput(button, true);
      break;
    case 'refresh-detail':
      if (detail && !loading) void openDetail(detail.gallery.url, detail.current_overview_page, true);
      break;
    case 'retry-detail':
      void openDetail(detailUrl, 0, true);
      break;
    case 'open-settings':
      openSettingsPage();
      if (updateInfo?.has_update) focusUpdateSection();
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
        resetSessionDerivedState({ clearBrowserSync: true, loggedOut: true });
        if (settings.site === 'private') await persistSettingPatch({ site: 'public' });
        settingsNotice = { kind: 'ok', text: '已退出登录并清除本地会话。' };
        renderShell(false, false);
      } catch (e) {
        showStatus(errMsg(e));
      }
      break;
    case 'history-sync': void openHistorySettings(); break;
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
        break;
      }
      clearArmedDestructive();
      try {
        const remaining = await api.libraryClearHistory();
        queueHistory();
        entries.replace(remaining);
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
        if (view === 'settings') patchCacheMeterInPlace();
      } catch (e) {
        showStatus(errMsg(e));
      }
      break;
    case 'clear-cache':
      if (armedDestructive !== 'clear-cache') {
        armDestructive('clear-cache');
        break;
      }
      clearArmedDestructive();
      try {
        cacheStatsData = await api.clearCache();
        preparedPages.clear();
        prefetchedDetailUrls.clear();
        tabStates.clear();
        showStatus('缓存已清空（离线下载完整保留）。');
        if (view === 'settings') patchCacheMeterInPlace();
      } catch (e) {
        showStatus(errMsg(e));
      }
      break;
    case 'toggle-favorite':
      if (detail) {
        await toggleLocalFavorite(detail.gallery, detail.total);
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
        await startGalleryDownload(detail.gallery, detail.total, '已开始离线下载全本。', true);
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
        await startGalleryDownload(item.gallery, item.total, '', true);
      }
      break;
    }
    case 'delete-download': {
      const gid = Number(button.dataset.gid);
      const key = `del-${gid}`;
      if (armedDestructive !== key) {
        armDestructive(key);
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

function toggleReaderHud() {
  readerHudHidden = !readerHudHidden;
  document.querySelector('#reader-root')?.classList.toggle('hud-hidden', readerHudHidden);
}

// Mouse wheel page turning in Single / Double reader modes
let lastWheelFlipAt = 0;
let lastHorizontalAt = 0;
let horizontalDistance: number | null = 0;
app.addEventListener(
  'wheel',
  (event) => {
    if (view !== 'reader' || settings.reader_mode === 'webtoon') return;
    if (event.ctrlKey || motion?.zoomed()) return;
    const stage = document.querySelector<HTMLDivElement>('#reader-stage');
    if (!stage || !stage.contains(event.target as Node)) return;

    if (Math.abs(event.deltaX) > Math.abs(event.deltaY)) {
      if (stage.scrollWidth > stage.clientWidth) return;
      event.preventDefault();
      const now = performance.now();
      if (now - lastHorizontalAt > 180) horizontalDistance = 0;
      lastHorizontalAt = now;
      if (horizontalDistance === null) return;
      horizontalDistance += event.deltaX;
      if (Math.abs(horizontalDistance) >= 64) {
        stepReader(Math.sign(horizontalDistance) * (settings.reader_mode === 'double-rtl' ? -1 : 1));
        horizontalDistance = null;
      }
      return;
    }
    if (Math.abs(event.deltaY) < 4) return;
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
  if (document.querySelector('dialog[open]')) return;
  if (event.key === 'Enter' && !event.isComposing && event.target instanceof HTMLInputElement &&
      event.target.closest('#settings-all-form')) {
    event.preventDefault();
    event.target.blur();
    return;
  }
  const activeTag = (event.target as HTMLElement | null)?.tagName;
  const inInput = activeTag === 'INPUT' || activeTag === 'TEXTAREA' || activeTag === 'SELECT';

  if (view === 'reader' && event.ctrlKey && !event.altKey && ['+', '=', '-', '0'].includes(event.key)) {
    event.preventDefault();
    motion?.zoomBy(event.key === '0' ? 0 : event.key === '-' ? .8 : 1.25);
    return;
  }
  if (event.ctrlKey && !event.altKey && event.key.toLowerCase() === 'o') {
    event.preventDefault();
    if (!event.repeat) void openLocal(event.shiftKey ? 'folder' : 'file');
    return;
  }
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
  if (event.key === 'Escape' && floatingJumpOpen) {
    event.preventDefault();
    closeFloatingJumpInPlace(true);
    return;
  }
  if (event.altKey && event.key === 'ArrowLeft' && view === 'detail') {
    event.preventDefault();
    returnFromDetail();
    return;
  }

  if (view === 'reader' && !inInput && event.ctrlKey && !event.altKey && !event.metaKey && event.key === '2') {
    event.preventDefault();
    document.getElementById('reader-previews')?.togglePopover();
    return;
  }
  if (view === 'reader' && event.ctrlKey && !event.altKey && !event.metaKey && event.key.toLowerCase() === 'g') {
    event.preventDefault();
    document.querySelector<HTMLElement>('#reader-previews:popover-open')?.hidePopover();
    openReaderInlineJump();
    return;
  }
  if (view !== 'reader' || inInput || event.ctrlKey || event.altKey || event.metaKey) return;
  if (document.querySelector('#reader-previews:popover-open, #zoom-panel:popover-open')) return;
  if (event.key === ' ' && (event.target as HTMLElement)?.closest('button')) return;
  if (document.querySelector('#ctx-menu:popover-open')) return;

  const isRtl = settings.reader_mode === 'double-rtl';
  switch (event.key) {
    case 'Escape':
      event.preventDefault();
      if (readerHudHidden) {
        readerHudHidden = false;
        document.querySelector('#reader-root')?.classList.remove('hud-hidden');
      } else if (readerFullscreen) void toggleFullscreen();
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
      toggleReaderHud();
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
  // 1. Load fast in-memory config & session first (zero disk walk!) so catalog fetch starts immediately
  const libraryPromise = api
    .libraryList()
    .then((loadedEntries) => {
      entries.replace(loadedEntries);
      queueHistory(900);
    })
    .catch(() => {});
  const downloadsPromise = api
    .downloadList()
    .then((loadedDownloads) => {
      for (const d of loadedDownloads) downloads.put(d);
    })
    .catch(() => {});

  try {
    const [loadedSettings, loadedSession] = await Promise.all([
      api.getSettings(),
      api.getSession(),
    ]);
    settings = loadedSettings;
    session = loadedSession;
    preferredFavSection = session.logged_in ? 'cloud_favorites' : 'favorites';
    if (settings.site === 'private' && !session.has_igneous) {
      settings.site = 'public';
    }
    applyTheme(settings.theme);
  } catch (e) {
    showStatus(`初始化失败：${errMsg(e)}`);
  }

  // Overlap the first request with local storage. Render the result with its badges ready.
  await getCurrentWindow().listen('local-drop', () => { void openLocal('pending'); }).catch(() => {});
  const openedFile = await openLocal('pending');
  const firstCatalog = openedFile ? Promise.resolve() : loadCatalog(null, false, 1, Promise.all([libraryPromise, downloadsPromise]));

  // 3. Register all Tauri window & event listeners concurrently in parallel
  savedSettings = settings;
  const win = getCurrentWindow();
  void Promise.all([
    // The Tauri listener destroys the window after this promise resolves, for both X and Alt+F4.
    win.onCloseRequested(async () => {
      flushSettingInput();
      await Promise.allSettled([settingsQueue, flushReadProgress()]);
    }),
    win
      .theme()
      .then((winTheme) => {
        if (winTheme === 'dark' || winTheme === 'light') {
          osTheme = winTheme;
          if (settings.theme === 'system') applyTheme('system');
        }
      })
      .catch(() => {}),
    win
      .isMaximized()
      .then((isMax) => {
        if (isMax !== winMaximized) {
          winMaximized = isMax;
          syncWindowControlsInPlace();
        }
      })
      .catch(() => {}),
    win
      .onResized(async () => {
        try {
          const nextMax = await win.isMaximized();
          if (nextMax !== winMaximized) {
            winMaximized = nextMax;
            syncWindowControlsInPlace();
          }
        } catch {
          // ignore
        }
      })
      .catch(() => {}),
    listen<SessionSummary>('auth-updated', (event) => {
      session = event.payload;
      resetSessionDerivedState({ clearBrowserSync: true });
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
    }),
    listen<DownloadItem>('download-progress', (event) => {
      const item = event.payload;
      const prev = downloads.get(item.gallery.gid);
      downloads.put(item);
      if (prev?.status !== item.status) syncSidebarDownloadBadge();

      if (view === 'downloads') {
        const row = document.querySelector<HTMLDivElement>(
          `.download-row[data-dl-gid="${item.gallery.gid}"]`,
        );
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
          if (line) line.innerHTML = renderDownloadStatusInner(item, pct);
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
    }),
    listen<number>('download-removed', (event) => {
      downloads.delete(event.payload);
      syncSidebarDownloadBadge();
      if (view === 'downloads') renderShell(false, false);
    }),
    listen<'light' | 'dark'>('os-theme-changed', (event) => {
      osTheme = event.payload === 'dark' ? 'dark' : 'light';
      if (settings.theme === 'system') {
        applyTheme('system');
        syncThemeUiInPlace();
      }
    }),
    listen<UpdateProgressEvent>('update-progress', (event) => {
      updateProgress = event.payload;
      if (view === 'settings') {
        patchProgressInPlace('update', event.payload, 'installing', () => renderShell(false, false));
      }
    }),
    listen<ArchiveProgressEvent>('archive-progress', (event) => {
      if (archiveDialog) {
        archiveDialog.progress = event.payload;
        patchProgressInPlace('archive', event.payload, 'done', renderArchiveDialogBody);
      }
    }),
  ]);

  window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', (ev) => {
    osTheme = ev.matches ? 'dark' : 'light';
    if (settings.theme === 'system') {
      applyTheme('system');
      syncThemeUiInPlace();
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
      addBounded(prefetchedDetailUrls, url, 64);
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

  await Promise.race([
    firstCatalog,
    new Promise<void>((resolve) => window.setTimeout(resolve, 160)),
  ]);
  if (!document.querySelector('.app-shell, .reader-root')) {
    loading = true;
    renderShell(false, false);
  }
  requestAnimationFrame(() => {
    requestAnimationFrame(() => {
      void api.showMainWindow().then(enabled => {
        document.documentElement.classList.toggle('has-mica', enabled);
      }).catch(() => {});
    });
  });

  if (!openedFile && settings.auto_check_updates) {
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
      if (target.closest('#reader-previews')) return;
      const pageEl = target.closest<HTMLElement>('[data-page]');
      const parsedPage = pageEl ? Number(pageEl.dataset.page) : NaN;
      const targetPage = Number.isFinite(parsedPage) && parsedPage > 0 ? parsedPage : readerPage;
      if (localBook) {
        showContextMenu(event.clientX, event.clientY, '本地画册', [
          { kind: 'cmd', label: '跳转到指定页…', iconName: 'grid', run: openReaderInlineJump },
          { kind: 'cmd', label: `重新读取第 ${targetPage} 页`, iconName: 'refresh', run: () => reloadReaderPage(targetPage) },
          { kind: 'cmd', label: '打开本地画册…', iconName: 'folderOpen', run: () => { void openLocal('file'); } },
        ], target);
        return;
      }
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
      showContextMenu(event.clientX, event.clientY, '阅读器操作', specs, target);
      return;
    }

    const card = target.closest<HTMLButtonElement>('.gallery-card[data-open]');
    if (card?.dataset.open) {
      event.preventDefault();
      const url = card.dataset.open;
      const g = isFeedView(view) && catalog ? galleryByUrl(catalog.galleries).get(url) : entries.get(url)?.gallery;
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
        ...(view === 'cloud_favorites'
          ? [
              {
                kind: 'cmd' as const,
                label: '移出云端收藏',
                iconName: 'trash' as const,
                danger: true,
                run: () => quickRemoveCloudFavorite(g.url),
              },
            ]
          : []),
        {
          kind: 'cmd',
          label: view === 'cloud_favorites' ? '更改云端分类…' : '云端收藏 / 管理分类…',
          iconName: 'cloud',
          run: () => openCloudFavModal(g.url, g.title, card),
        },
        {
          kind: 'cmd',
          label: isFav ? '移出本地收藏' : '加入本地收藏',
          iconName: 'bookmark',
          run: () => toggleLocalFavorite(g, g.pages || null),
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
          run: () => startGalleryDownload(g, g.pages, '已开始后台并发离线下载。', false),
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
          run: () => openExternalUrl(g.url),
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
            run: () => removeHistoryEntry(g.url),
          },
        );
      }

      showContextMenu(event.clientX, event.clientY, '画廊快捷操作', specs, card);
      return;
    }

    event.preventDefault();
  });
}

void bootstrap();
