package org.ehviewer.mobile

import android.app.Application
import android.net.Uri
import androidx.compose.runtime.Immutable
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.viewModelScope
import androidx.work.WorkInfo
import coil.imageLoader
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import java.io.File

internal fun isActiveDownload(state: WorkInfo.State?): Boolean =
    state == WorkInfo.State.ENQUEUED || state == WorkInfo.State.RUNNING || state == WorkInfo.State.BLOCKED

enum class Section(val label: String) {
    Browse("浏览"), Library("书库"), Downloads("下载"), Settings("设置")
}

enum class Shelf(val label: String) {
    Cloud("云端收藏"), Local("本地收藏"), History("阅读历史")
}

@Immutable
data class Load<T>(val value: T? = null, val busy: Boolean = false, val error: String? = null)

@Immutable
data class PageBoundary(val startIndex: Int, val page: Int)

@Immutable
data class BrowseState(
    val request: CatalogRequest,
    val result: Load<Catalog> = Load(),
    val index: Int = 1,
    val pages: Map<Int, HttpUrl> = emptyMap(),
    val pageStarts: List<PageBoundary> = emptyList(),
    val appending: Boolean = false,
    val appendError: String? = null,
    val scrollResetToken: Int = 0,
    val pullRefreshing: Boolean = false
)

@Immutable
data class DetailState(
    val seed: Gallery,
    val detail: Load<Detail>,
    val overview: Int = 0,
    val openArchiveOnLoad: Boolean = false,
    val confirmedFavorite: Boolean? = null
)

@Immutable
data class TagJumpOrigin(
    val detail: DetailState,
    val previousSection: Section,
    val previousBrowse: BrowseState
)

internal fun <T> pushCapped(stack: List<T>, item: T, maxSize: Int = 16): List<T> {
    val next = stack + item
    return if (next.size > maxSize) next.drop(next.size - maxSize) else next
}

internal const val MAX_PAGE_WALK = 25

internal fun nearestKnownPage(known: Set<Int>, target: Int): Int =
    known.fold(1) { best, page -> if (page in best..target) page else best }

internal fun pageForItemIndex(pageStarts: List<PageBoundary>, itemIndex: Int, fallbackPage: Int): Int {
    if (pageStarts.isEmpty()) return fallbackPage
    val clamped = itemIndex.coerceAtLeast(0)
    // Upper bound: fully duplicated or removed pages may share their start index.
    var low = 0
    var high = pageStarts.size
    while (low < high) {
        val mid = (low + high) ushr 1
        if (pageStarts[mid].startIndex <= clamped) low = mid + 1 else high = mid
    }
    return pageStarts[(low - 1).coerceAtLeast(0)].page
}

internal fun shiftPageBoundariesAfterRemoval(
    pageStarts: List<PageBoundary>,
    removedIndex: Int
): List<PageBoundary> {
    if (removedIndex < 0 || pageStarts.isEmpty()) return pageStarts
    return pageStarts.map { boundary ->
        if (boundary.startIndex > removedIndex) {
            boundary.copy(startIndex = (boundary.startIndex - 1).coerceAtLeast(0))
        } else {
            boundary
        }
    }
}

internal fun mergeAppendedCatalog(current: BrowseState, nextCat: Catalog): Pair<BrowseState, List<Gallery>> {
    val baseCat = requireNotNull(current.result.value)
    val existingKeys = HashSet<String>(baseCat.galleries.size * 2)
    baseCat.galleries.forEach { existingKeys.add(it.key) }
    val newItems = nextCat.galleries.filter { existingKeys.add(it.key) }
    val baseStarts = current.pageStarts.ifEmpty {
        if (current.index > 0) listOf(PageBoundary(0, current.index)) else emptyList()
    }
    val lastPage = baseStarts.lastOrNull()?.page ?: current.index
    val nextPage = if (lastPage > 0) lastPage + 1 else 0
    val updatedStarts = if (nextPage > 0) {
        baseStarts + PageBoundary(baseCat.galleries.size, nextPage)
    } else {
        baseStarts
    }
    val updatedPages = if (nextPage > 0) current.pages + (nextPage to nextCat.url) else current.pages
    val mergedCatalog = baseCat.copy(
        galleries = baseCat.galleries + newItems,
        next = nextCat.next,
        last = nextCat.last ?: baseCat.last
    )
    val nextState = current.copy(
        result = Load(mergedCatalog),
        pages = updatedPages,
        pageStarts = updatedStarts,
        appending = false,
        appendError = null
    )
    return nextState to newItems
}

class ReaderViewModel(application: Application, private val saved: SavedStateHandle) : AndroidViewModel(application) {
    val app = application as ReaderApplication
    val preferences = app.preferences.state
    internal val library = app.library.entries
    val latestResume = app.library.latestResume
    val downloads = app.downloads.records
    val work = MutableStateFlow<Map<String, WorkInfo>>(emptyMap())
    val activeDownloadCount: StateFlow<Int> = work
        .map { map -> map.values.count { isActiveDownload(it.state) } }
        .distinctUntilChanged()
        .stateIn(viewModelScope, SharingStarted.Eagerly, 0)
    val counts = MutableStateFlow<Map<String, Int>>(emptyMap())
    val session = MutableStateFlow(app.sessions.value)
    private var paletteOwner = ""
    private var paletteChecked = 0L
    internal val palette = MutableStateFlow<Map<String, Int>>(emptyMap())

    internal suspend fun refreshTagPalette(current: Session) {
        if (session.value.cacheKey != current.cacheKey) return
        if (current.cacheKey != paletteOwner) {
            paletteOwner = current.cacheKey
            paletteChecked = 0L
            palette.value = emptyMap()
        }
        val now = android.os.SystemClock.elapsedRealtime()
        if (!current.connected || (paletteChecked > 0L && now - paletteChecked < 120_000L)) return
        val colors = try {
            withContext(Dispatchers.IO) {
                HtmlParser.accountPalette(app.network.html("https://e-hentai.org/mytags".toHttpUrl(), session = current))
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            return
        }
        if (session.value.cacheKey == current.cacheKey) {
            palette.value = colors
            paletteChecked = now
        }
    }

    val accountBusy = MutableStateFlow(false)
    val accountError = MutableStateFlow<String?>(null)
    val quota = MutableStateFlow(Load<ImageQuota>())
    val updateInfo = MutableStateFlow(Load<AppUpdateInfo>())
    val revealUpdate = MutableStateFlow(false)
    val updateProgress = MutableStateFlow<UpdateDownloadProgress?>(null)
    val cacheBytes = MutableStateFlow<Long?>(null)
    val message = MutableStateFlow<String?>(null)
    val section: StateFlow<String> = saved.getStateFlow("section", Section.Browse.name)
    val shelf: StateFlow<String> = saved.getStateFlow("shelf", enumOr(preferences.value.lastShelf, Shelf.Cloud).name)
    val quality: PictureQuality get() = preferences.value.quality

    private fun activeShelf(): Shelf = enumOr(shelf.value, Shelf.Cloud)

    private val catalogMap = linkedMapOf<CatalogRequest, Pair<Long, BrowseState>>()
    private val _browse = MutableStateFlow(
        BrowseState(
            CatalogRequest(
                preferences.value.site,
                enumOr(saved["channel"], Channel.Latest),
                saved["query"] ?: "",
                saved["exclude"] ?: 0
            )
        )
    )
    val browse = _browse.asStateFlow()
    private val _cloud = MutableStateFlow(BrowseState(CatalogRequest(preferences.value.site, Channel.Cloud)))
    val cloud = _cloud.asStateFlow()
    private val _detail = MutableStateFlow<DetailState?>(null)
    val detail = _detail.asStateFlow()
    private val _jumpHistory = MutableStateFlow<List<TagJumpOrigin>>(emptyList())
    val jumpHistory = _jumpHistory.asStateFlow()
    private val _reader = MutableStateFlow<ReaderRequest?>(null)
    val reader = _reader.asStateFlow()
    private val _login = MutableStateFlow(false)
    val login = _login.asStateFlow()

    private var browseJob: Job? = null
    private var browseMetadata: Job? = null
    private var cloudMetadata: Job? = null
    private val metadataGate = Mutex()
    private var nextMetadataAt = 0L
    private var cloudJob: Job? = null
    private var browseAppendJob: Job? = null
    private var cloudAppendJob: Job? = null
    private var browsePrefetchJob: Job? = null
    private var cloudPrefetchJob: Job? = null
    private var detailJob: Job? = null
    private var firstPageWarmup: Job? = null
    private var updateJob: Job? = null
    private var downloadedApk: Pair<String, File>? = null

    init {
        viewModelScope.launch {
            app.sessions.state.collectLatest { session.value = it }
        }
        viewModelScope.launch(Dispatchers.IO) {
            app.transfer.work.collect { work.value = it }
        }
        viewModelScope.launch(Dispatchers.IO) {
            val index = DownloadCounts()
            // Ignore byte-progress ticks. A terminal state or a replacement worker invalidates
            // only its own directory, and one collector serializes scans and publication.
            val states = work.map { jobs -> jobs.mapValues { it.value.id to it.value.state } }
                .distinctUntilChanged()
            combine(downloads, states) { records, runs ->
                index.refresh(records, runs, app.downloads::downloaded)
            }.collect { counts.value = it }
        }
        val restored = saved.get<String>("detail")?.let { raw ->
            readerResult { Gallery.fromJson(org.json.JSONObject(raw)) }.getOrNull()
        }
        if (restored != null) {
            showDetail(restored)
            if (saved.get<Boolean>("reading") == true) {
                openReader(restored, saved["readingPage"] ?: 1, saved["readingOffline"] ?: false)
            }
        }
        updateCatalog(_browse.value.request)
        if (activeShelf() == Shelf.Cloud && saved.get<String>("section") == Section.Library.name) {
            updateCatalog(_cloud.value.request)
        }
        viewModelScope.launch(Dispatchers.IO) { app.updater.cleanupStaleUpdates() }
        if (preferences.value.autoCheckUpdates) {
            viewModelScope.launch {
                kotlinx.coroutines.delay(2500)
                checkUpdates(manual = false)
            }
        }
    }

    fun navigate(target: Section) {
        saved["section"] = target.name
        if (target == Section.Library && activeShelf() == Shelf.Cloud) {
            updateCatalog(_cloud.value.request)
        }
        revealUpdate.value = target == Section.Settings && updateInfo.value.value?.hasUpdate == true
        if (target == Section.Settings) {
            refreshCacheSize()
            if (session.value.connected && quota.value.value == null && !quota.value.busy) imageQuota()
        }
    }

    fun selectShelf(target: Shelf) {
        saved["shelf"] = target.name
        if (preferences.value.lastShelf != target.name) {
            app.preferences.update { it.copy(lastShelf = target.name) }
        }
        if (target == Shelf.Cloud) updateCatalog(_cloud.value.request)
    }

    fun ensureCloudLoaded() {
        val current = _cloud.value
        if (session.value.connected && current.result.value == null && !current.result.busy && current.result.error == null) {
            updateCatalog(current.request)
        }
    }

    fun setSite(site: Site) {
        if (preferences.value.site == site) return
        _jumpHistory.value = emptyList()
        app.preferences.update { it.copy(site = site) }
        val current = _browse.value
        val request = current.request.copy(site = site)
        if (request.channel == Channel.Top && current.result.value != null &&
            !current.result.busy && !current.appending && current.result.error == null
        ) {
            // Ranking rows are routed lazily in GalleryGrid. Preserve the loaded pages and scroll position.
            _browse.value = current.copy(request = request)
        } else {
            updateCatalog(request)
        }
        if (activeShelf() == Shelf.Cloud) updateCatalog(_cloud.value.request.copy(site = site))
        else _cloud.value = BrowseState(CatalogRequest(site, Channel.Cloud), scrollResetToken = _cloud.value.scrollResetToken + 1)
    }

    fun search(input: String, ofCloud: Boolean = false, preserveJumpHistory: Boolean = false) {
        galleryAddress(input)?.let { url ->
            showDetail(Gallery(url.toString(), "画廊"))
            return
        }
        val trimmed = input.trim()
        if (!ofCloud && !preserveJumpHistory) _jumpHistory.value = emptyList()
        val source = if (ofCloud) _cloud else _browse
        val request = source.value.request
        updateCatalog(
            request.copy(
                query = trimmed,
                channel = if (!ofCloud && !supportsFilter(request.channel)) Channel.Latest else request.channel
            )
        )
    }

    fun searchFromDetail(query: String) {
        val currentDetail = _detail.value
        if (currentDetail != null) {
            val origin = TagJumpOrigin(
                detail = currentDetail.copy(openArchiveOnLoad = false),
                previousSection = enumOr(section.value, Section.Browse),
                previousBrowse = _browse.value
            )
            _jumpHistory.value = pushCapped(_jumpHistory.value, origin)
        }
        closeDetail()
        navigate(Section.Browse)
        search(query, preserveJumpHistory = true)
    }

    fun popTagJump(): Boolean {
        val stack = _jumpHistory.value
        if (stack.isEmpty()) return false
        val origin = stack.last()
        _jumpHistory.value = stack.dropLast(1)
        cancelCatalogJobs(cloud = false)
        val restoredBrowse = origin.previousBrowse.copy(
            result = origin.previousBrowse.result.copy(busy = false),
            appending = false,
            appendError = null,
            scrollResetToken = _browse.value.scrollResetToken + 1,
            pullRefreshing = false
        )
        _browse.value = restoredBrowse
        saved["channel"] = restoredBrowse.request.channel.name
        saved["query"] = restoredBrowse.request.query
        saved["exclude"] = restoredBrowse.request.exclude
        if (restoredBrowse.result.value == null) {
            updateCatalog(restoredBrowse.request)
        }
        saved["section"] = origin.previousSection.name
        saved["detail"] = origin.detail.seed.toJson().toString()
        _detail.value = origin.detail.copy(detail = origin.detail.detail.copy(busy = false))
        if (origin.detail.detail.value == null) loadDetail(origin.detail.overview)
        return true
    }

    fun channel(channel: Channel) {
        val current = _browse.value.request
        if (current.channel == channel && _browse.value.result.error == null) return
        _jumpHistory.value = emptyList()
        val nextQuery = if (supportsFilter(channel)) current.query else ""
        updateCatalog(current.copy(channel = channel, query = nextQuery))
    }

    fun filter(mask: Int, updatedQuery: String? = null) {
        val current = _browse.value.request
        val targetChannel = if (supportsFilter(current.channel)) current.channel else Channel.Latest
        updateCatalog(
            current.copy(
                channel = targetChannel,
                exclude = mask,
                query = updatedQuery ?: current.query
            )
        )
    }

    fun toplist(period: String) = updateCatalog(_browse.value.request.copy(toplist = period))
    fun cloudSort(byPosted: Boolean) {
        val request = _cloud.value.request
        if (request.sortByPosted != byPosted) updateCatalog(request.copy(sortByPosted = byPosted), fresh = true)
    }

    fun cloudFolder(slot: Int?) = updateCatalog(_cloud.value.request.copy(folder = slot))

    private fun cancelCatalogJobs(cloud: Boolean, includeMain: Boolean = true) {
        if (cloud) {
            if (includeMain) {
                cloudJob?.cancel()
                cloudMetadata?.cancel()
                cloudAppendJob?.cancel()
                cloudAppendJob = null
            }
            cloudPrefetchJob?.cancel()
            cloudPrefetchJob = null
        } else {
            if (includeMain) {
                browseJob?.cancel()
                browseMetadata?.cancel()
                browseAppendJob?.cancel()
                browseAppendJob = null
            }
            browsePrefetchJob?.cancel()
            browsePrefetchJob = null
        }
    }

    fun updateCatalog(request: CatalogRequest, fresh: Boolean = false, fromPull: Boolean = false) {
        val isCloud = request.channel == Channel.Cloud
        val state = if (isCloud) _cloud else _browse
        if (!isCloud) {
            saved["channel"] = request.channel.name
            saved["query"] = request.query
            saved["exclude"] = request.exclude
        }
        val sameRequest = state.value.request == request
        val cachedEntry = catalogMap[request]?.takeUnless { request.channel == Channel.Watched }
        if (!fresh && cachedEntry != null) {
            val (savedAt, cached) = cachedEntry
            if (cached.result.value != null &&
                isSnapshotFresh(savedAt, System.currentTimeMillis(), preferences.value.metaMinutes)
            ) {
                cancelCatalogJobs(isCloud)
                state.value = cached.copy(
                    appending = false,
                    appendError = null,
                    scrollResetToken = if (sameRequest) state.value.scrollResetToken else state.value.scrollResetToken + 1,
                    pullRefreshing = false
                )
                return
            } else {
                catalogMap.remove(request)
            }
        }
        val base = if (sameRequest) state.value else BrowseState(
            request, scrollResetToken = state.value.scrollResetToken
        )
        val retainedValue = if (sameRequest) state.value.result.value else null
        val fetchUrl = if (sameRequest) base.result.value?.url ?: request.url() else request.url()
        fetchCatalog(state, base, fetchUrl, base.index, fresh, retainedValue, fromPull, resetScroll = !sameRequest || fresh)
    }

    fun moveCatalog(cloud: Boolean, direction: String) {
        val state = if (cloud) _cloud else _browse
        val current = state.value
        val value = current.result.value ?: return
        val remaining = direction == "last"
        val nextPageIndex = (current.pageStarts.lastOrNull()?.page ?: current.index) + 1
        val (destination, index) = when (direction) {
            "first" -> (value.first ?: current.request.url()) to 1
            "previous" -> value.previous to (current.index - 1).coerceAtLeast(1)
            "next" -> value.next to nextPageIndex
            "last" -> value.last to 0
            else -> return
        }
        if (destination != null) {
            fetchCatalog(state, current, destination, if (remaining) 0 else index, resetScroll = true)
        }
    }

    fun setContinuousScroll(enabled: Boolean, cloud: Boolean = false, page: Int? = null) {
        if (preferences.value.continuousScroll == enabled) return
        app.preferences.update { it.copy(continuousScroll = enabled) }
        if (enabled) return
        // Merged feeds must not leak back into single-page navigation via the tab cache.
        catalogMap.entries.removeAll { it.value.second.pageStarts.size > 1 }
        for (isCloud in listOf(false, true)) {
            val current = if (isCloud) _cloud.value else _browse.value
            if (current.pageStarts.size > 1 || current.appending) {
                val target = if (isCloud == cloud) page ?: current.index else current.index
                jumpCatalog(isCloud, target.coerceAtLeast(1))
            }
        }
    }

    fun jumpCatalog(cloud: Boolean, page: Int) {
        val state = if (cloud) _cloud else _browse
        val current = state.value
        val known = current.pages[page]
        if (page == 1 || known != null) {
            fetchCatalog(state, current, known ?: current.request.url(), page, resetScroll = true)
            return
        }
        val knownStart = nearestKnownPage(current.pages.keys, page)
        if (page - knownStart > MAX_PAGE_WALK) {
            message.value = "离已访问页太远，请先通过下一页接近目标。"
            return
        }
        cancelCatalogJobs(cloud)
        val job = viewModelScope.launch {
            state.value = current.copy(
                result = Load(current.result.value, busy = true),
                appending = false,
                appendError = null
            )
            readerResult {
                var cursor = app.repository.catalog(current.pages[knownStart] ?: current.request.url())
                val found = current.pages.toMutableMap()
                for (index in (knownStart + 1)..page) {
                    val next = cursor.next ?: throw ReaderFailure("第 $page 页超出列表范围。")
                    cursor = app.repository.catalog(next)
                    found[index] = cursor.url
                }
                prewarmCovers(cursor.galleries)
                current.copy(
                    result = Load(cursor),
                    index = page,
                    pages = found,
                    pageStarts = listOf(PageBoundary(0, page)),
                    appending = false,
                    appendError = null,
                    scrollResetToken = current.scrollResetToken + 1,
                    pullRefreshing = false
                )
            }.fold({
                commitCatalog(state, it)
                scheduleNextCatalogPrefetch(cloud, it.result.value?.next)
            }, {
                // A failed jump must keep the current page usable and surface the error above the fold.
                message.value = it.userMessage()
                state.value = current.copy(
                    result = Load(current.result.value),
                    appending = false,
                    appendError = null,
                    pullRefreshing = false
                )
            })
        }
        if (cloud) cloudJob = job else browseJob = job
    }

    fun appendNextCatalog(cloud: Boolean, force: Boolean = false) {
        if (!preferences.value.continuousScroll) return
        val state = if (cloud) _cloud else _browse
        val current = state.value
        if (current.appending || current.result.busy) return
        if (!force && current.appendError != null) return
        val cat = current.result.value ?: return
        val nextUrl = cat.next ?: return
        val baseRequest = current.request
        val expectedBaseUrl = cat.url
        val expectedResetToken = current.scrollResetToken
        state.value = current.copy(appending = true, appendError = null)
        val job = viewModelScope.launch {
            readerResult { app.repository.catalog(nextUrl) }.fold(
                onSuccess = { nextCat ->
                    val latest = state.value
                    val latestCat = latest.result.value
                    if (latest.request != baseRequest ||
                        latest.scrollResetToken != expectedResetToken ||
                        latestCat == null ||
                        latestCat.url != expectedBaseUrl ||
                        latestCat.next != nextUrl
                    ) {
                        return@fold
                    }
                    val (merged, newItems) = mergeAppendedCatalog(latest, nextCat)
                    commitCatalog(state, merged, newItems)
                    prewarmCovers(newItems)
                    scheduleNextCatalogPrefetch(cloud, nextCat.next)
                },
                onFailure = { error ->
                    val latest = state.value
                    if (latest.request == baseRequest && latest.scrollResetToken == expectedResetToken) {
                        state.value = latest.copy(appending = false, appendError = error.userMessage())
                    }
                }
            )
        }
        if (cloud) cloudAppendJob = job else browseAppendJob = job
    }

    private fun fetchCatalog(
        state: MutableStateFlow<BrowseState>,
        current: BrowseState,
        url: HttpUrl,
        index: Int,
        fresh: Boolean = false,
        retainedValue: Catalog? = current.result.value,
        fromPull: Boolean = false,
        resetScroll: Boolean = false
    ) {
        val cloud = current.request.channel == Channel.Cloud
        cancelCatalogJobs(cloud)
        val baseToken = current.scrollResetToken
        val targetResetToken = if (resetScroll) baseToken + 1 else baseToken
        fun pageState(catalog: Catalog, busy: Boolean = false) = current.copy(
            result = Load(catalog, busy = busy),
            index = index,
            pages = when {
                index <= 0 -> current.pages
                fresh -> mapOf(index to catalog.url)
                else -> current.pages + (index to catalog.url)
            },
            pageStarts = if (index > 0) listOf(PageBoundary(0, index)) else emptyList(),
            appending = false,
            appendError = null,
            scrollResetToken = targetResetToken,
            pullRefreshing = false
        )
        state.value = current.copy(
            result = Load(retainedValue, busy = true),
            appending = false,
            appendError = null,
            scrollResetToken = if (retainedValue == null) targetResetToken else baseToken,
            pullRefreshing = fromPull && retainedValue != null
        )
        val job = viewModelScope.launch {
            var shownSnapshot: Catalog? = null
            suspend fun tryHydrateSnapshot(useStartup: Boolean): Boolean {
                if (fresh || index != 1 || url != current.request.url()) return false
                val snap = (if (useStartup) app.consumeStartupSnapshot(current.request) else null)
                    ?: readerResult { app.repository.catalogSnapshot(url) }.getOrNull()
                    ?: return false
                coroutineContext.ensureActive()
                // An empty watched snapshot must never mask a failed refresh or a new watch.
                if (current.request.channel == Channel.Watched && snap.catalog.galleries.isEmpty()) return false
                shownSnapshot = snap.catalog
                prewarmCovers(snap.catalog.galleries)
                val revalidate = !snap.fresh || current.request.channel == Channel.Watched
                val hydrated = pageState(snap.catalog, busy = revalidate)
                if (!revalidate) {
                    commitCatalog(state, hydrated)
                    scheduleNextCatalogPrefetch(cloud, snap.catalog.next)
                    return true
                }
                state.value = hydrated
                return false
            }

            // Tier 2: Instant disk JSON snapshot (Stale-While-Revalidate) before awaiting KeyStore decryption.
            if (current.request.channel != Channel.Watched && tryHydrateSnapshot(useStartup = true)) return@launch

            val activeSession = app.sessions.awaitReady()
            session.value = activeSession
            if (current.request.channel == Channel.Watched) {
                if (!activeSession.connected) {
                    state.value = BrowseState(
                        current.request,
                        Load(error = "登录账号后即可查看关注列表。"),
                        scrollResetToken = targetResetToken
                    )
                    return@launch
                }
                if (tryHydrateSnapshot(useStartup = false)) return@launch
            }

            readerResult {
                // Auto-fetch ExHentai igneous pass once if user is logged in and switches to ExHentai.
                val needsPrivatePass = current.request.site == Site.Private &&
                    activeSession.connected &&
                    !activeSession.privateReady
                if (needsPrivatePass) {
                    readerResult { app.network.refreshPass(activeSession) }.onSuccess { upgraded ->
                        withContext(Dispatchers.IO) { app.sessions.save(upgraded) }
                        session.value = upgraded
                    }
                }
                val checkWatches = current.request.channel == Channel.Watched && index == 1
                app.repository.catalog(url, fresh || checkWatches || shownSnapshot != null)
            }.fold(
                { result ->
                    coroutineContext.ensureActive()
                    // Identical keys alone do not imply unchanged page counts, folders or titles.
                    if (shownSnapshot?.galleries != result.galleries) prewarmCovers(result.galleries)
                    commitCatalog(state, pageState(result))
                    scheduleNextCatalogPrefetch(cloud, result.next)
                },
                { error ->
                    coroutineContext.ensureActive()
                    val snapCatalog = shownSnapshot
                    if (snapCatalog != null) {
                        // Keep cached content usable when offline or temporarily unreachable without marking it fresh.
                        state.value = pageState(snapCatalog)
                        message.value = "当前显示缓存内容，${error.userMessage()}"
                    } else {
                        val usable = retainedValue?.takeIf { it.galleries.isNotEmpty() }
                        if (usable != null) message.value = error.userMessage()
                        state.value = current.copy(
                            result = Load(usable, error = if (usable == null) error.userMessage() else null),
                            appending = false,
                            appendError = null,
                            scrollResetToken = if (retainedValue == null) targetResetToken else baseToken,
                            pullRefreshing = false
                        )
                    }
                }
            )
        }
        if (cloud) cloudJob = job else browseJob = job
    }

    private fun scheduleNextCatalogPrefetch(cloud: Boolean, nextUrl: HttpUrl?) {
        cancelCatalogJobs(cloud, includeMain = false)
        if (nextUrl == null) return
        val job = viewModelScope.launch {
            // Let current page's covers finish first so prefetch never competes for bandwidth.
            delay(320L)
            val nextCatalog = app.repository.prefetchCatalog(nextUrl) ?: return@launch
            prewarmCovers(nextCatalog.galleries, limit = 12)
        }
        if (cloud) cloudPrefetchJob = job else browsePrefetchJob = job
    }

    private fun prewarmCovers(galleries: List<Gallery>, limit: Int = 10) {
        if (galleries.isEmpty()) return
        val loader = app.imageLoader
        val compact = preferences.value.compactCatalog
        galleries.take(limit).forEach { gallery ->
            val cover = gallery.cover
            if (cover.isBlank()) return@forEach
            loader.enqueue(coverImageRequest(app, cover, compact))
        }
    }

    private fun commitCatalog(
        state: MutableStateFlow<BrowseState>, value: BrowseState,
        added: List<Gallery> = value.result.value?.galleries.orEmpty()
    ) {
        catalogMap.remove(value.request)
        catalogMap[value.request] = System.currentTimeMillis() to value
        if (catalogMap.size > 18) catalogMap.remove(catalogMap.keys.first())
        state.value = value
        val catalog = value.result.value ?: return
        if (state === _cloud) cloudMetadata?.cancel() else browseMetadata?.cancel()
        val missing = added.filter(Gallery::needsMetadata)
        if (missing.isEmpty() || value.result.busy) return
        val account = app.sessions.value
        val job = viewModelScope.launch {
            delay(350)
            var expected = catalog
            for (batch in missing.chunked(25)) {
                val changes = metadataGate.withLock {
                    val wait = nextMetadataAt - android.os.SystemClock.elapsedRealtime()
                    if (wait > 1500) return@launch
                    if (wait > 0) delay(wait)
                    if (state.value.result.value !== expected || app.sessions.value != account) return@launch
                    val result = readerResult {
                        withContext(Dispatchers.IO) { app.network.galleryMetadata(catalog.url, batch, account) }
                    }
                    nextMetadataAt = android.os.SystemClock.elapsedRealtime() + if (result.isSuccess) 1000L else 60_000L
                    result.getOrNull() ?: return@launch
                }
                val current = state.value
                if (current.result.value !== expected || app.sessions.value != account) return@launch
                if (changes.isEmpty()) continue
                val updated = expected.copy(galleries = expected.galleries.map { changes[it.url] ?: it })
                state.value = current.copy(result = current.result.copy(value = updated))
                catalogMap[value.request]?.let { (time, cached) ->
                    if (cached.result.value === expected) {
                        catalogMap[value.request] = time to cached.copy(result = cached.result.copy(value = updated))
                    }
                }
                expected = updated
            }
        }
        if (state === _cloud) cloudMetadata = job else browseMetadata = job
    }

    fun showDetail(gallery: Gallery, openArchive: Boolean = false) {
        firstPageWarmup?.cancel()
        saved["detail"] = gallery.toJson().toString()
        _detail.value = DetailState(gallery, Load(busy = true), openArchiveOnLoad = openArchive)
        loadDetail(0)
    }

    fun consumeOpenArchiveFlag() {
        _detail.value?.let { if (it.openArchiveOnLoad) _detail.value = it.copy(openArchiveOnLoad = false) }
    }

    fun loadDetail(overview: Int, refresh: Boolean = false) {
        val state = _detail.value ?: return
        detailJob?.cancel()
        val forceFresh = refresh || state.detail.error != null
        _detail.value = state.copy(detail = Load(state.detail.value, busy = true))
        detailJob = viewModelScope.launch {
            fun show(value: Detail, busy: Boolean = false) {
                val active = _detail.value ?: return
                if (active.seed.key != state.seed.key) return
                val shown = value.displayGallery(active.seed)
                saved["detail"] = shown.toJson().toString()
                _detail.value = active.copy(
                    seed = shown,
                    detail = Load(value, busy = busy),
                    overview = overview,
                    confirmedFavorite = if (refresh) null else active.confirmedFavorite
                )
            }
            val cached = if (forceFresh) null
                else readerResult { app.repository.cachedDetail(state.seed, overview) }.getOrNull()
            if (cached != null) {
                show(cached.first, busy = !cached.second)
                if (overview == 0) warmReadingStart(cached.first.gallery)
                if (cached.second) return@launch
            }
            readerResult { app.repository.detail(state.seed, overview, fresh = forceFresh || cached != null) }.fold(
                { value ->
                    show(value)
                    if (overview == 0 && cached == null) warmReadingStart(value.gallery)
                },
                { error ->
                    val active = _detail.value ?: return@fold
                    _detail.value = active.copy(
                        detail = if (cached != null) Load(cached.first)
                        else Load(state.detail.value, error = error.userMessage())
                    )
                }
            )
        }
    }

    private fun warmReadingStart(gallery: Gallery) {
        val prefs = preferences.value
        if (gallery.pages < 1 || prefs.prefetch == 0 || prefs.quality == PictureQuality.Original) return
        firstPageWarmup?.cancel()
        firstPageWarmup = viewModelScope.launch {
            app.library.awaitReady()
            val start = (library.value[gallery.key]?.page ?: 1).coerceIn(1, gallery.pages)
            val extraCount = if (prefs.quality == PictureQuality.Standard) minOf(prefs.prefetch, 3) else 1
            withTimeoutOrNull(18_000) {
                // Step 1: Fetch start page first to prime showKey for fast JSON showpage API
                readerResult { app.repository.page(gallery, start, prefs.quality) }
                // Step 2: Parallel prefetch of next 1..3 pages while user views Details
                coroutineScope {
                    for (page in (start + 1)..minOf(gallery.pages, start + extraCount)) {
                        launch { readerResult { app.repository.page(gallery, page, prefs.quality) } }
                    }
                }
            }
        }
    }

    fun openReader(gallery: Gallery, page: Int = library.value[gallery.key]?.page ?: 1, offline: Boolean = false) {
        if (gallery.pages <= 0) return
        firstPageWarmup?.cancel()
        firstPageWarmup = null
        val start = page.coerceIn(1, gallery.pages)
        saved["detail"] = gallery.toJson().toString()
        saved["reading"] = true
        saved["readingPage"] = start
        saved["readingOffline"] = offline
        _reader.value = ReaderRequest(gallery, start, offline)
    }

    fun recordPage(gallery: Gallery, page: Int) {
        if (_reader.value?.gallery?.key != gallery.key) return
        saved["readingPage"] = page
        app.library.progress(gallery, page)
        app.historySync.progress()
    }

    fun closeReader() {
        app.historySync.schedule()
        saved["reading"] = false
        _reader.value = null
        if (_detail.value == null) saved.remove<String>("detail")
    }

    fun closeDetail() {
        firstPageWarmup?.cancel()
        detailJob?.cancel()
        _detail.value = null
        saved.remove<String>("detail")
    }

    fun setLogin(show: Boolean) { _login.value = show }

    private fun resetAccountFeeds() {
        paletteOwner = ""
        paletteChecked = 0L
        palette.value = emptyMap()
        cancelCatalogJobs(cloud = false)
        cancelCatalogJobs(cloud = true)
        catalogMap.clear()
        _browse.value = BrowseState(_browse.value.request, scrollResetToken = _browse.value.scrollResetToken + 1)
        _cloud.value = BrowseState(CatalogRequest(preferences.value.site, Channel.Cloud), scrollResetToken = _cloud.value.scrollResetToken + 1)
        _jumpHistory.value = emptyList()
    }

    fun importSession(raw: String, pasted: Boolean = false) = accountAction(reload = true) {
        val incoming = Session.fromCookies(raw, pasted = pasted)
        val accepted = readerResult { app.network.probe(Site.Public, incoming) }
        withContext(Dispatchers.IO) { app.sessions.save(incoming) }
        resetAccountFeeds()
        session.value = incoming
        setLogin(false)
        if (accepted.isSuccess) {
            message.value = "表站会话已验证"
            imageQuota()
        } else {
            accountError.value = "Cookie 已保存，站点暂时无法验证会话，请重试。"
        }
    }

    fun probeSession() = accountAction {
        val active = app.sessions.awaitReady()
        if (!active.connected) throw ReaderFailure("请先登录或导入 Cookie。")
        app.network.probe(preferences.value.site, active)
        message.value = "${preferences.value.site.label}会话已验证"
    }

    fun refreshPass() = accountAction(reload = true) {
        val active = app.sessions.awaitReady()
        val candidate = app.network.refreshPass(active)
        app.network.probe(Site.Private, candidate)
        withContext(Dispatchers.IO) { app.sessions.save(candidate) }
        session.value = candidate
        message.value = "里站通行证已刷新"
    }

    fun signOut() = accountAction(reload = true) {
        withContext(Dispatchers.IO) {
            app.sessions.save(Session())
            app.repository.clearCache()
        }
        resetAccountFeeds()
        session.value = Session()
        quota.value = Load()
        message.value = "已退出登录"
    }

    private fun accountAction(reload: Boolean = false, action: suspend () -> Unit) {
        if (accountBusy.value) return
        accountBusy.value = true
        accountError.value = null
        viewModelScope.launch {
            try {
                val result = readerResult { action() }
                result.onFailure { accountError.value = it.userMessage() }
                if (reload && result.isSuccess) invalidateCatalog()
            } finally {
                accountBusy.value = false
            }
        }
    }

    fun imageQuota() {
        if (quota.value.busy) return
        quota.value = Load(quota.value.value, busy = true)
        viewModelScope.launch {
            quota.value = readerResult { app.repository.quota() }
                .fold({ Load(it) }, { Load(quota.value.value, error = it.userMessage()) })
        }
    }

    fun resetQuota() {
        if (quota.value.busy) return
        quota.value = Load(quota.value.value, busy = true)
        viewModelScope.launch {
            quota.value = readerResult { app.repository.resetQuota() }
                .fold({
                    message.value = "图片配额已重置"
                    Load(it)
                }, { Load(quota.value.value, error = it.userMessage()) })
        }
    }

    fun saveProxy(value: String): Boolean {
        val result = readerResult { Network.proxy(value) }
        if (result.isFailure) {
            message.value = result.exceptionOrNull()?.userMessage()
            return false
        }
        app.preferences.update { it.copy(proxy = value) }
        invalidateCatalog()
        message.value = "代理设置已保存"
        return true
    }

    fun invalidateCatalog() {
        catalogMap.clear()
        _jumpHistory.value = emptyList()
        updateCatalog(_browse.value.request, fresh = true)
        if (activeShelf() == Shelf.Cloud && session.value.connected) {
            updateCatalog(_cloud.value.request, fresh = true)
        }
    }

    suspend fun renameCloudFolder(member: String, slot: Int, name: String) {
        if (session.value.member != member) throw ReaderFailure("账号已变化，请重新打开。")
        app.repository.renameFolder(slot, name)
        if (session.value.member != member) return
        catalogMap.keys.removeAll { it.channel == Channel.Cloud }
        val state = _cloud.value
        val catalog = state.result.value ?: return
        val updated = catalog.folders.filterNot { it.slot == slot } + Folder(slot, name)
        _cloud.value = state.copy(result = state.result.copy(value = catalog.copy(folders = updated)))
    }

    fun invalidateCloudCatalog() {
        cancelCatalogJobs(cloud = true, includeMain = false)
        catalogMap.keys.removeAll { it.channel == Channel.Cloud }
        if (activeShelf() == Shelf.Cloud || _cloud.value.result.value != null) {
            updateCatalog(_cloud.value.request, fresh = true)
        }
    }

    fun removeCloudFavorite(gallery: Gallery) {
        val account = session.value
        if (!account.connected) {
            message.value = "请先登录账号"
            return
        }
        val previous = _cloud.value
        cancelCatalogJobs(cloud = true, includeMain = false)
        catalogMap.keys.removeAll { it.channel == Channel.Cloud }
        val currentCatalog = previous.result.value
        if (currentCatalog != null) {
            val removedIdx = currentCatalog.galleries.indexOfFirst { it.key == gallery.key }
            if (removedIdx >= 0) {
                val remaining = currentCatalog.galleries.filterNot { it.key == gallery.key }
                _cloud.value = previous.copy(
                    result = previous.result.copy(value = currentCatalog.copy(galleries = remaining)),
                    pageStarts = shiftPageBoundariesAfterRemoval(previous.pageStarts, removedIdx)
                )
            }
        }
        val optimistic = _cloud.value
        viewModelScope.launch {
            val result = readerResult { app.repository.updateFavorite(gallery, null, "", account.member) }
            if (session.value.member != account.member) return@launch
            result.fold(
                onSuccess = {
                    if (_cloud.value !== optimistic) invalidateCloudCatalog()
                    message.value = "已移出云端收藏"
                },
                onFailure = { err ->
                    if (_cloud.value === optimistic) _cloud.value = previous else invalidateCloudCatalog()
                    message.value = err.userMessage()
                }
            )
        }
    }

    fun enqueue(gallery: Gallery) {
        if (gallery.pages <= 0) return
        val existing = downloads.value[gallery.key]
        app.transfer.enqueue(existing ?: DownloadRecord(gallery, quality))
        message.value = "已加入下载队列"
    }

    fun deleteDownload(record: DownloadRecord) = runTask("已移除下载") { app.transfer.remove(record) }

    fun clearHistory() {
        app.library.clearHistory()
        app.historySync.deleted("*")
        message.value = "已清空阅读历史"
    }

    fun export(record: DownloadRecord, destination: Uri) =
        runTask("已导出") { app.repository.export(record, destination) }

    fun archive(url: HttpUrl, option: ArchiveOption, destination: Uri) =
        runTask("官方归档已保存") { app.repository.archive(url, option, destination) }

    fun savePage(file: File, destination: Uri) =
        runTask("图片已保存") { app.repository.saveImage(file, destination) }

    fun checkUpdates(manual: Boolean = true) {
        if (updateInfo.value.busy || updateProgress.value != null) return
        updateInfo.value = Load(updateInfo.value.value, busy = true)
        viewModelScope.launch {
            val res = readerResult { app.updater.checkLatestRelease() }
            res.fold(
                onSuccess = { info ->
                    if (downloadedApk?.first != info.latestVersion) downloadedApk = null
                    updateInfo.value = Load(info)
                    if (manual && info.hasUpdate && section.value == Section.Settings.name) revealUpdate.value = true
                    if (manual && !info.hasUpdate) {
                        message.value = "当前已是最新版本 v${info.currentVersion}"
                    }
                },
                onFailure = { error ->
                    updateInfo.value = if (manual) {
                        Load(updateInfo.value.value, error = error.userMessage())
                    } else {
                        Load(updateInfo.value.value)
                    }
                }
            )
        }
    }

    fun installUpdate() {
        val info = updateInfo.value.value ?: return
        if (!info.hasUpdate || info.downloadUrl.isBlank() || updateJob?.isActive == true) return
        val cached = downloadedApk?.takeIf { (ver, file) -> ver == info.latestVersion && file.isFile }?.second
        if (cached != null) {
            launchApkInstaller(cached, alreadyDownloaded = true)
            return
        }
        downloadedApk = null
        updateJob = viewModelScope.launch {
            updateProgress.value = UpdateDownloadProgress(0L, info.assetSize, 0, "正在准备下载…")
            readerResult {
                app.updater.downloadApk(info) { progress ->
                    updateProgress.value = progress
                }
            }.fold(
                onSuccess = { apk ->
                    downloadedApk = info.latestVersion to apk
                    updateProgress.value = null
                    launchApkInstaller(apk, alreadyDownloaded = false)
                },
                onFailure = { error ->
                    updateProgress.value = null
                    updateInfo.value = Load(info, error = error.userMessage())
                }
            )
        }
    }

    private fun launchApkInstaller(apk: File, alreadyDownloaded: Boolean) {
        readerResult { app.updater.launchInstaller(apk) }.fold(
            onSuccess = { launched ->
                if (!launched) {
                    message.value = if (alreadyDownloaded) {
                        "请先允许「安装未知应用」权限，返回后再点击安装。"
                    } else {
                        "安装包已就绪，请先允许「安装未知应用」后再次点击「立即更新」。"
                    }
                }
            },
            onFailure = { error ->
                message.value = "无法启动系统安装器：${error.userMessage()}"
            }
        )
    }

    @OptIn(coil.annotation.ExperimentalCoilApi::class)
    fun clearCache() = runTask("已清理缓存") {
        catalogMap.clear()
        withContext(Dispatchers.IO) {
            app.repository.clearCache()
            app.imageLoader.memoryCache?.clear()
            app.imageLoader.diskCache?.clear()
        }
        refreshCacheSize()
    }

    private fun runTask(success: String, block: suspend () -> Unit) {
        viewModelScope.launch {
            message.value = readerResult { block() }.fold({ success }, { it.userMessage() })
        }
    }

    private val _savingFavorite = MutableStateFlow(false)
    val savingFavorite = _savingFavorite.asStateFlow()

    fun confirmFavorite(gallery: Gallery, saved: Boolean) {
        val current = _detail.value ?: return
        if (current.seed.key == gallery.key) _detail.value = current.copy(confirmedFavorite = saved)
    }

    fun saveCloudFavorite(gallery: Gallery, slot: Int?, note: String) {
        if (_savingFavorite.value) return
        val account = session.value
        _savingFavorite.value = true
        viewModelScope.launch {
            try {
                val result = readerResult { app.repository.updateFavorite(gallery, slot, note, account.member) }
                if (session.value != account) return@launch
                result.fold(
                    onSuccess = {
                        confirmFavorite(gallery, slot != null)
                        invalidateCloudCatalog()
                        message.value = if (slot == null) "已移出云端收藏" else "云端收藏已保存"
                    },
                    onFailure = { message.value = it.userMessage() }
                )
            } finally {
                _savingFavorite.value = false
            }
        }
    }

    private fun refreshCacheSize() {
        viewModelScope.launch { cacheBytes.value = withContext(Dispatchers.IO) { app.repository.cacheSize() } }
    }
}
