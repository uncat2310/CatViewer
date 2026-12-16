import { invoke } from '@tauri-apps/api/core';
import type {
  AppSettings,
  ArchiveDownloadResult,
  ArchiveInfo,
  BrowserSyncInfo,
  CacheStats,
  Catalog,
  CatalogJumpResult,
  CloudFavOptions,
  CloudFavUpdateResult,
  Detail,
  DownloadItem,
  Entry,
  ExProbeResult,
  Gallery,
  ImageQuotaInfo,
  LocalBook,
  SessionSummary,
  Site,
  UpdateInfo,
} from './types';

// On Windows WebView2, Tauri 2 serves custom protocols via http://<scheme>.localhost/<path>
const EHIMG_BASE = 'http://ehimg.localhost';

export function localImage(id: string, page: number, preview = false): string {
  return `${EHIMG_BASE}/local?id=${encodeURIComponent(id)}&index=${page}${preview ? '&preview=1' : ''}`;
}

export function thumbSrc(url: string, referer?: string): string {
  const params = new URLSearchParams({ url });
  if (referer) params.set('ref', referer);
  return `${EHIMG_BASE}/thumb?${params.toString()}`;
}

export function pageSrc(
  galleryUrl: string,
  index: number,
  total: number,
  quality: AppSettings['image_quality'],
  reloadNonce?: number,
): string {
  if (galleryUrl.startsWith('local:')) {
    return localImage(galleryUrl.slice(6), index) + (reloadNonce ? `&t=${reloadNonce}` : '');
  }
  const params = new URLSearchParams({
    url: galleryUrl,
    index: String(index),
    total: String(total),
    quality,
  });
  if (reloadNonce) {
    params.set('reload', '1');
    params.set('t', String(reloadNonce));
  }
  return `${EHIMG_BASE}/page?${params.toString()}`;
}

type FolderOrder = { at: number; slots: string };
export type HistoryProfile = { user: string; address: string; token: string; auto: boolean; device?: string };
export const api = {
  historyAuto: (enabled: boolean) => invoke<void>('history_auto', { enabled }),
  historyProfile: () => invoke<HistoryProfile | null>('history_profile'),
  historySync: (profile: HistoryProfile | null, automatic: boolean, member: string, order: FolderOrder | null) =>
    invoke<[HistoryProfile | null, FolderOrder | null, boolean]>('history_sync', { profile, automatic, member, order }),
  renameFolder: (slot: number, name: string) => invoke<void>('rename_cloud_folder', { slot, name }),
  comment: (url: string, text: string) => invoke<void>('post_gallery_comment', { url, text }),
  localOpen: (kind: string) => invoke<LocalBook | null>('local_open', { kind }),
  localRecent: (clear = false) => invoke<LocalBook[]>('local_recent', { clear }),
  localClose: (id: string) => invoke<void>('local_close', { id }),
  catalog: (args: {
    site: Site;
    feed?: string;
    query: string;
    cats?: number;
    favcat?: number | null;
    cursor?: string | null;
    forceRefresh?: boolean;
  }) => invoke<Catalog>('catalog', args),

  catalogJump: (args: {
    site: Site;
    feed?: string;
    query: string;
    cats?: number;
    favcat?: number | null;
    startCursor?: string | null;
    startPage: number;
    targetPage: number;
    totalPages?: number | null;
    lastUrl?: string | null;
  }) => invoke<CatalogJumpResult>('catalog_jump', args),

  cloudFavoriteOptions: (url: string) =>
    invoke<CloudFavOptions>('cloud_favorite_options', { url }),

  cloudFavoriteUpdate: (args: {
    url: string;
    favcat: number | null;
    note?: string;
    slotName?: string;
  }) => invoke<CloudFavUpdateResult>('cloud_favorite_update', args),

  detail: (url: string, overviewPage = 0, forceRefresh = false) =>
    invoke<Detail>('detail', { url, overviewPage, forceRefresh }),

  prefetchDetail: (url: string) => invoke<void>('prefetch_detail', { url }),

  prefetchPages: (url: string, page: number, total: number, rapid: boolean) =>
    invoke<void>('prefetch_pages', { url, page, total, rapid }),

  cachedPages: (url: string, total: number) =>
    invoke<number[]>('cached_pages', { url, total }),

  accountTagPalette: () => invoke<Record<string, number>>('account_tag_palette'),
  getSession: () => invoke<SessionSummary>('get_session'),

  openExternal: (url: string) => invoke<void>('open_external', { url }),

  startBrowserSync: (openBrowser = true) =>
    invoke<BrowserSyncInfo>('start_browser_sync', { openBrowser }),

  stopBrowserSync: () => invoke<void>('stop_browser_sync'),

  openLogin: (clearExisting = false) =>
    invoke<void>('open_login', { clearExisting }),

  refreshIgneous: () =>
    invoke<[SessionSummary, ExProbeResult]>('refresh_igneous'),

  previewCookieInput: (raw: string) => invoke<string>('preview_cookie_input', { raw }),

  importCookies: (args: {
    rawCookie?: string;
    memberId?: string;
    passHash?: string;
    igneous?: string;
  }) => invoke<SessionSummary>('import_cookies', args),

  logout: () => invoke<SessionSummary>('logout'),

  getSettings: () => invoke<AppSettings>('get_settings'),

  getImageQuota: () => invoke<ImageQuotaInfo>('get_image_quota'),

  resetImageQuota: () => invoke<ImageQuotaInfo>('reset_image_quota'),

  archiveInfo: (url: string, archiverUrl?: string | null) =>
    invoke<ArchiveInfo>('archive_info', { url, archiverUrl: archiverUrl ?? null }),

  archiveDownload: (args: {
    archiverUrl: string;
    dltype: string;
    dlcheck: string;
    title: string;
    gid: number;
  }) => invoke<ArchiveDownloadResult | null>('archive_download', args),

  checkUpdate: () => invoke<UpdateInfo>('check_update'),

  installUpdate: (args: {
    downloadUrl: string;
    version: string;
    expectedSize: number;
  }) => invoke<void>('install_update', args),

  applyThemeNow: (theme: AppSettings['theme']) =>
    invoke<'light' | 'dark'>('apply_theme_now', { theme }),

  saveSettings: (settings: AppSettings) =>
    invoke<AppSettings>('save_settings', { settings }),

  showMainWindow: () => invoke<boolean>('show_main_window'),

  cacheStats: () => invoke<CacheStats>('cache_stats'),

  pruneCache: () => invoke<CacheStats>('prune_cache'),

  clearCache: () => invoke<CacheStats>('clear_cache'),

  libraryList: () => invoke<Entry[]>('library_list'),
  repairHistory: (url: string) => invoke<Entry | null>('repair_history', { url }),

  libraryUpdate: (args: {
    gallery: Gallery;
    favorite?: boolean | null;
    page?: number | null;
    total?: number | null;
  }) => invoke<Entry>('library_update', args),

  libraryRemoveHistory: (url: string) =>
    invoke<Entry | null>('library_remove_history', { url }),

  libraryClearHistory: () => invoke<Entry[]>('library_clear_history'),

  downloadList: () => invoke<DownloadItem[]>('download_list'),

  downloadStart: (gallery: Gallery, total: number) =>
    invoke<DownloadItem>('download_start', { gallery, total }),

  downloadPause: (gid: number) => invoke<void>('download_pause', { gid }),

  downloadDelete: (gid: number) => invoke<void>('download_delete', { gid }),

  exportDownloadZip: (gid: number) =>
    invoke<{ path: string; pages: number; bytes: number } | null>('export_download_zip', { gid }),

  saveReaderPage: (url: string, page: number, title: string) =>
    invoke<string | null>('save_reader_page', { url, page, title }),
};
