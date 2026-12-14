package org.ehviewer.mobile

import android.animation.ValueAnimator
import android.os.Build
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.Numbers
import androidx.compose.material.icons.outlined.ViewCarousel
import androidx.compose.material.icons.outlined.SwapVert
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.LastPage
import androidx.compose.material.icons.automirrored.outlined.NavigateBefore
import androidx.compose.material.icons.automirrored.outlined.NavigateNext
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.outlined.AutoStories
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.Clear
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.FilterList
import androidx.compose.material.icons.outlined.FirstPage
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.PrimaryTabRow
import androidx.compose.material3.Tab
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.runtime.produceState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import androidx.core.content.edit
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil.imageLoader
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch

private val browseChannels = listOf(Channel.Latest, Channel.Popular, Channel.Watched, Channel.Top)
private val toplistPeriods = listOf("15" to "昨日", "13" to "月榜", "12" to "年榜", "11" to "总榜")
private val quickLanguages = listOf(null to "全部", "chinese" to "中文", "japanese" to "日语", "english" to "英语")
private val quickLangSet = setOf("chinese", "japanese", "english")
private val langTokenRegex = Regex("""(?i)\blanguage:(?:"[^"]+"|\S+)""")
private val multiSpaceRx = Regex("""\s{2,}""")
private val mangaPresetNames = setOf("Doujinshi", "Manga", "Artist CG")
private val mangaPresetExcludeMask = categories
    .filter { it.name !in mangaPresetNames }
    .fold(0) { acc, c -> acc or c.mask }
internal val allCategoryBits = categories.fold(0) { acc, c -> acc or c.mask }

private fun extractLanguageToken(query: String): String? {
    val raw = langTokenRegex.find(query)?.value?.substringAfter(':')?.trim('"')?.lowercase()
    return raw?.takeIf { it in quickLangSet }
}

private fun applyLanguageToken(query: String, lang: String?): String {
    val stripped = langTokenRegex.replace(query, "").replace(multiSpaceRx, " ").trim()
    return when {
        lang == null -> stripped
        stripped.isBlank() -> "language:$lang"
        else -> "$stripped language:$lang"
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BrowseScreen(
    railVisible: Boolean,
    vm: ReaderViewModel,
    bottomPad: Dp = 84.dp,
    pagerBottom: Dp = bottomPad + 6.dp,
    onDockVisibilityChange: (Boolean) -> Unit = {}
) {
    val prefs by vm.preferences.collectAsStateWithLifecycle()
    val state by vm.browse.collectAsStateWithLifecycle()
    val session by vm.session.collectAsStateWithLifecycle()
    val entries by vm.library.collectAsStateWithLifecycle()
    val go by vm.latestResume.collectAsStateWithLifecycle()
    val jumpHistory by vm.jumpHistory.collectAsStateWithLifecycle()
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current
    val density = LocalDensity.current

    val draft = rememberSaveable(state.request.query) { mutableStateOf(state.request.query) }
    var bookmarks by rememberSaveable { mutableStateOf(false) }
    var filters by rememberSaveable { mutableStateOf(false) }
    val gridState = rememberLazyGridState()
    val backdrop = rememberPagerBackdrop(prefs.continuousScroll, gridState)
    val scope = rememberCoroutineScope()
    var headerHeightPx by remember { mutableFloatStateOf(with(density) { 148.dp.toPx() }) }
    // Keep scroll offset in a state holder read ONLY in graphicsLayer / drawBehind (0 recompositions at 120Hz).
    val headerOffsetState = remember { mutableFloatStateOf(0f) }
    var dockAccumPx by remember { mutableFloatStateOf(0f) }

    val activeFilterCount = remember(state.request.exclude, state.request.query) {
        categories.count { (state.request.exclude and it.mask) != 0 } +
            if (extractLanguageToken(state.request.query) != null) 1 else 0
    }

    val latestDockCb by rememberUpdatedState(onDockVisibilityChange)
    val hideThresholdPx = with(density) { 28.dp.toPx() }
    val revealThresholdPx = with(density) { 12.dp.toPx() }
    val minIndicatorOffsetPx = with(density) { 4.dp.toPx() }

    val nestedScroll = remember(hideThresholdPx, revealThresholdPx) {
        object : NestedScrollConnection {
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                val dy = available.y
                if (dy != 0f) {
                    val maxHide = headerHeightPx.coerceAtLeast(1f)
                    headerOffsetState.floatValue = (headerOffsetState.floatValue + dy).coerceIn(-maxHide, 0f)
                    if (dy < 0f) {
                        dockAccumPx = (dockAccumPx - dy).coerceAtLeast(0f)
                        if (dockAccumPx > hideThresholdPx && gridState.firstVisibleItemIndex >= 0 &&
                            (gridState.firstVisibleItemIndex > 0 || gridState.firstVisibleItemScrollOffset > 60)
                        ) {
                            latestDockCb(true)
                        }
                    } else if (dy > 0f) {
                        dockAccumPx = (dockAccumPx - dy).coerceAtMost(0f)
                        if (-dockAccumPx > revealThresholdPx) {
                            latestDockCb(false)
                        }
                    }
                }
                return Offset.Zero
            }
        }
    }

    // Always reveal chrome when reaching top of the feed
    LaunchedEffect(gridState) {
        snapshotFlow { gridState.firstVisibleItemIndex == 0 && gridState.firstVisibleItemScrollOffset < 24 }
            .collectLatest { atTop ->
                if (atTop) {
                    headerOffsetState.floatValue = 0f
                    latestDockCb(false)
                }
            }
    }

    val activeResume = go?.takeIf { state.request.channel == Channel.Latest && state.request.query.isEmpty() }
    val topItemCount = if (activeResume != null) 2 else 1
    val livePage = rememberContinuousCatalogPage(
        gridState = gridState,
        state = state,
        continuousScroll = prefs.continuousScroll,
        topItemCount = topItemCount,
        onAppendNext = { vm.appendNextCatalog(cloud = false) }
    )
    val canScrollUp by remember(gridState) {
        derivedStateOf { gridState.firstVisibleItemIndex > 0 || gridState.firstVisibleItemScrollOffset > 0 }
    }

    ResetScrollOnToken(state.scrollResetToken) {
        gridState.scrollToItem(0)
        headerOffsetState.floatValue = 0f
        latestDockCb(false)
    }

    val headerHeightDp = with(density) { headerHeightPx.toDp() }
    val topSafeInset = WindowInsets.statusBars.union(WindowInsets.displayCutout)
        .only(WindowInsetsSides.Top).asPaddingValues().calculateTopPadding()
    val pullState = rememberPullToRefreshState()

    Box(
        Modifier
            .fillMaxSize()
            .clipToBounds()
            .nestedScroll(nestedScroll)
    ) {
        // Content Layer: Full-bleed gallery grid scrolling smoothly behind the unified punch-hole header & floating dock
        PullToRefreshBox(
            isRefreshing = state.pullRefreshing,
            onRefresh = { vm.updateCatalog(state.request, fresh = true, fromPull = true) },
            state = pullState,
            indicator = {
                PullToRefreshDefaults.Indicator(
                    state = pullState,
                    isRefreshing = state.pullRefreshing,
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .padding(top = topSafeInset)
                        .graphicsLayer {
                            translationY = (headerHeightPx + headerOffsetState.floatValue).coerceAtLeast(minIndicatorOffsetPx)
                        }
                )
            },
            modifier = Modifier.fillMaxSize().clipToBounds()
        ) {
            GalleryGrid(
                grid = gridState,
                backdrop = backdrop,
                rankingSite = state.request.site.takeIf { state.request.channel == Channel.Top },
                compact = prefs.compactCatalog,
                topPad = 0.dp,
                bottomPad = bottomPad,
                loadingEmpty = state.visibleCatalog == null && state.result.busy,
                pageFor = { entries[it.key]?.page ?: 0 },
                headerCount = if (activeResume == null) 1 else 2,
                top = {
                    item(key = "header-spacer", span = { GridItemSpan(maxLineSpan) }) {
                        Spacer(Modifier.height(topSafeInset + headerHeightDp + 2.dp))
                    }
                    if (activeResume != null) {
                        full("resume") {
                            CompactResumePill(activeResume) { vm.openReader(activeResume.gallery, activeResume.page) }
                        }
                    }
                },
                items = state.visibleCatalog?.galleries.orEmpty(),
                onOpen = { if (state.outgoing == null) vm.showDetail(it) },
                footer = {
                    full("browse-footer") {
                        val needsLogin = state.request.channel == Channel.Watched && !session.connected
                        if (needsLogin && state.result.error != null) {
                            StatePanel(
                                "登录后查看关注列表",
                                "在「我的标签」中勾选关注（Watched），这里就会显示匹配的画廊。",
                                "前往登录账号", { vm.navigate(Section.Settings) }
                            )
                        } else {
                            CatalogFooter(state, vm, false, prefs.continuousScroll)
                        }
                        if (!needsLogin && state.result.error != null && state.request.site == Site.Private) {
                            OutlinedButton(
                                onClick = { vm.navigate(Section.Settings) },
                                modifier = Modifier.fillMaxWidth(),
                                shape = RoundedCornerShape(12.dp)
                            ) {
                                Text("检查里站会话与代理")
                            }
                        }
                    }
                }
            )
        }

        // Collapsible Apple Functional Header Layer: starts seamlessly right below the punch-hole safe area
        Column(
            Modifier
                .fillMaxWidth()
                .padding(top = topSafeInset)
                .zIndex(2f)
                .onSizeChanged {
                    if (it.height > 0) {
                        headerHeightPx = it.height.toFloat()
                        headerOffsetState.floatValue = headerOffsetState.floatValue.coerceIn(-headerHeightPx, 0f)
                    }
                }
                .graphicsLayer {
                    val offset = headerOffsetState.floatValue
                    val collapse = (-offset / headerHeightPx.coerceAtLeast(1f)).coerceIn(0f, 1f)
                    translationY = offset
                    alpha = (1f - collapse * 1.15f).coerceIn(0f, 1f)
                }
                .background(extra.glassSurface)
        ) {
            Column(
                Modifier
                    .fillMaxWidth()
                    .padding(start = 14.dp, end = 14.dp, top = 2.dp, bottom = 7.dp),
                verticalArrangement = Arrangement.spacedBy(7.dp)
            ) {
                val leading: @Composable () -> Unit = {
                    if (jumpHistory.isNotEmpty()) {
                        CircleActionButton(
                            icon = Icons.AutoMirrored.Outlined.ArrowBack,
                            contentDescription = "返回上一画廊",
                            onClick = { vm.popTagJump() },
                            containerColor = colors.surfaceContainerHigh
                        )
                    } else if (!railVisible) {
                        Image(
                            painter = painterResource(R.drawable.ic_brand_cat),
                            contentDescription = "CatViewer",
                            modifier = Modifier.size(30.dp).clip(RoundedCornerShape(9.dp))
                        )
                    }
                }
                val sites: @Composable () -> Unit = {
                    SegmentedControl(
                        items = Site.entries,
                        selected = prefs.site,
                        label = Site::label,
                        onSelect = { site ->
                            headerOffsetState.floatValue = 0f
                            vm.setSite(site)
                        },
                        icon = { if (it == Site.Private) Icons.Outlined.Lock else null },
                        height = if (railVisible) 44.dp else 38.dp,
                        cornerRadius = 12.dp,
                        modifier = Modifier.width(if (railVisible) 192.dp else 168.dp)
                    )
                }
                val filterButton: @Composable () -> Unit = {
                    val filterActive = activeFilterCount > 0
                    CircleActionButton(
                        icon = Icons.Outlined.FilterList,
                        contentDescription = if (filterActive) "分类筛选，已启用 $activeFilterCount 项条件" else "分类筛选",
                        onClick = { filters = true },
                        iconSize = 21.dp,
                        containerColor = if (filterActive) colors.primaryContainer else Color.Transparent,
                        iconTint = if (filterActive) colors.primary else colors.onSurface,
                        badgeDot = filterActive
                    )
                }
                val search: @Composable (Modifier) -> Unit = { layout ->
                    CatalogSearchField(
                        query = state.request.query,
                        placeholder = "搜索标题、标签或粘贴链接",
                        onSubmit = { vm.search(it) },
                        modifier = layout,
                        draft = draft,
                        onSavedSearches = { bookmarks = true }
                    )
                }
                val selectChannel: (Channel) -> Unit = { channel ->
                    headerOffsetState.floatValue = 0f
                    vm.channel(channel)
                }
                if (railVisible) {
                    Row(
                        Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        leading()
                        sites()
                        search(Modifier.weight(1f))
                        CatalogLayoutButton(vm, prefs.compactCatalog)
                        filterButton()
                    }
                    PrimaryTabRow(
                        selectedTabIndex = browseChannels.indexOf(state.request.channel).coerceAtLeast(0),
                        containerColor = Color.Transparent,
                        divider = {}
                    ) {
                        for (channel in browseChannels) {
                            Tab(
                                selected = state.request.channel == channel,
                                onClick = { selectChannel(channel) },
                                text = { Text(channel.label) }
                            )
                        }
                    }
                } else {
                    Row(Modifier.fillMaxWidth().height(48.dp), verticalAlignment = Alignment.CenterVertically) {
                        // Balance the two 48dp actions when space allows. Keep the site switch clear on narrow phones.
                        BoxWithConstraints(Modifier.weight(1f)) {
                            val inset = (maxWidth - 168.dp).coerceIn(48.dp, 96.dp)
                            Box(Modifier.align(Alignment.CenterStart)) { leading() }
                            Box(Modifier.align(Alignment.CenterEnd).fillMaxWidth().padding(start = inset),
                                contentAlignment = Alignment.Center) { sites() }
                        }
                        CatalogLayoutButton(vm, prefs.compactCatalog)
                        filterButton()
                    }
                    search(Modifier.fillMaxWidth())
                    SegmentedControl(
                        items = browseChannels,
                        selected = state.request.channel,
                        label = Channel::label,
                        onSelect = selectChannel,
                        height = 38.dp,
                        cornerRadius = 10.dp,
                        modifier = Modifier.fillMaxWidth()
                    )
                }

                AnimatedVisibility(
                    visible = state.request.channel == Channel.Top,
                    enter = expandVertically(tween(180)) + fadeIn(tween(140)),
                    exit = shrinkVertically(tween(150)) + fadeOut(tween(110))
                ) {
                    SegmentedControl(
                        items = toplistPeriods,
                        selected = toplistPeriods.find { it.first == state.request.toplist } ?: toplistPeriods.first(),
                        label = { it.second },
                        onSelect = { vm.toplist(it.first) },
                        height = 30.dp,
                        cornerRadius = 8.dp,
                        modifier = Modifier.fillMaxWidth()
                    )
                }
            }

            // Hairline or subtle busy progress bar at bottom edge of header
            if (state.result.busy) {
                LinearProgressIndicator(
                    modifier = Modifier.fillMaxWidth().height(2.dp),
                    color = colors.primary,
                    trackColor = colors.primaryContainer.copy(alpha = 0.4f)
                )
            } else {
                HorizontalDivider(thickness = 0.5.dp, color = extra.hairline)
            }
        }

        // Seamless Punch-Hole Status Bar Cap: draw-phase only so scrolling causes 0 recompositions.
        val glassOpaque = extra.glassSurface.copy(alpha = 1f)
        val bgColor = colors.background
        val fadeBrush = remember(bgColor) {
            Brush.verticalGradient(colors = listOf(bgColor.copy(alpha = 0.92f), Color.Transparent))
        }
        Column(
            Modifier
                .align(Alignment.TopCenter)
                .fillMaxWidth()
                .zIndex(4f)
        ) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(topSafeInset)
                    .drawBehind {
                        val collapse = (-headerOffsetState.floatValue / headerHeightPx.coerceAtLeast(1f)).coerceIn(0f, 1f)
                        val scrim = ((collapse - 0.60f) / 0.40f).coerceIn(0f, 1f)
                        drawRect(lerp(glassOpaque, bgColor, scrim))
                    }
            )
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(14.dp)
                    .graphicsLayer {
                        val collapse = (-headerOffsetState.floatValue / headerHeightPx.coerceAtLeast(1f)).coerceIn(0f, 1f)
                        val scrim = ((collapse - 0.60f) / 0.40f).coerceIn(0f, 1f)
                        alpha = if (scrim > 0.02f) scrim else 0f
                    }
                    .background(fadeBrush)
            )
        }

        FloatingPagePill(
            visible = prefs.continuousScroll && state.result.value?.galleries.orEmpty().isNotEmpty(),
            page = livePage,
            state = state,
            vm = vm,
            cloud = false,
            canScrollUp = canScrollUp,
            onJump = { page ->
                val index = loadedPageIndex(state.pageStarts, page, topItemCount)
                if (index == null) vm.jumpCatalog(false, page)
                else scope.launch {
                    headerOffsetState.floatValue = if (page == 1) 0f else -headerHeightPx
                    gridState.scrollToItem(if (page == 1) 0 else index)
                }
            },
            backdrop = backdrop,
            bottom = pagerBottom,
            onScrollTop = {
                scope.launch {
                    if (ValueAnimator.areAnimatorsEnabled()) gridState.animateScrollToItem(0) else gridState.scrollToItem(0)
                    headerOffsetState.floatValue = 0f
                    latestDockCb(false)
                }
            },
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .zIndex(3f)
        )
    }

    if (bookmarks) {
        val query = draft.value.trim().takeUnless { galleryAddress(it) != null } ?: state.request.query
        AppBottomSheet(onDismiss = { bookmarks = false }) {
            Column(
                Modifier.fillMaxWidth().navigationBarsPadding().verticalScroll(rememberScrollState())
                    .padding(horizontal = 18.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                SavedSearchActions(SavedSearch(query, state.request.exclude)) { mask, text ->
                    bookmarks = false
                    draft.value = text
                    vm.filter(mask, text)
                }
            }
        }
    }

    if (filters) {
        BrowseFilterSheet(
            initialMask = state.request.exclude,
            initialQuery = draft.value.takeUnless { galleryAddress(it) != null } ?: state.request.query,
            switchesToLatest = !supportsFilter(state.request.channel),
            onDismiss = { filters = false },
            onApply = { mask, updatedQuery ->
                filters = false
                draft.value = updatedQuery
                vm.filter(mask, updatedQuery)
            }
        )
    }
}

@Composable
private fun SavedSearchActions(current: SavedSearch, onApply: (Int, String) -> Unit) {
    val context = LocalContext.current
    val prefs = remember(context) { context.getSharedPreferences("saved_searches", android.content.Context.MODE_PRIVATE) }
    var saved by remember(prefs) {
        mutableStateOf(prefs.getStringSet("items", null).orEmpty().mapNotNull(SavedSearch::decode).sortedBy { it.title })
    }
    fun update(next: List<SavedSearch>) {
        prefs.edit { putStringSet("items", next.map { it.encoded }.toSet()) }
        saved = next
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(
            "常用搜索", style = MaterialTheme.typography.titleLarge,
            modifier = Modifier.weight(1f).semantics { heading() }
        )
        TextButton(
            enabled = current.valid && current !in saved,
            onClick = { update(listOf(current) + saved) }
        ) { Text(if (current in saved) "已保存" else "保存当前搜索") }
    }
    if (saved.isEmpty()) {
        Text(
            if (current.valid) current.title else "输入关键词或应用分类筛选后，在这里保存。",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(bottom = 16.dp)
        )
    }
    for (item in saved) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = { onApply(item.mask, item.query) }, modifier = Modifier.weight(1f)) {
                Text(item.title, modifier = Modifier.fillMaxWidth())
            }
            GlyphButton(Icons.Outlined.DeleteOutline, "删除 " + item.title, { update(saved - item) })
        }
    }
}

@Composable
private fun BrowseFilterSheet(
    initialMask: Int,
    initialQuery: String,
    switchesToLatest: Boolean,
    onDismiss: () -> Unit,
    onApply: (mask: Int, updatedQuery: String) -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current
    val haptic = LocalHapticFeedback.current
    val animEnabled = ValueAnimator.areAnimatorsEnabled()

    var mask by rememberSaveable(initialMask) { mutableIntStateOf(initialMask) }
    var lang by rememberSaveable(initialQuery) { mutableStateOf(extractLanguageToken(initialQuery)) }

    val current = SavedSearch(
        (if (lang == extractLanguageToken(initialQuery)) initialQuery else applyLanguageToken(initialQuery, lang)).trim(),
        mask
    )

    AppBottomSheet(onDismiss = onDismiss) {
        Column(
            Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 2.dp),
            verticalArrangement = Arrangement.spacedBy(11.dp)
        ) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        "筛选画廊",
                        style = MaterialTheme.typography.titleLarge,
                        modifier = Modifier.semantics { heading() }
                    )
                    val includedCount = categories.count { (mask and it.mask) == 0 }
                    Text(
                        "已包含 $includedCount / ${categories.size} 个分类",
                        style = MaterialTheme.typography.bodySmall.copy(fontFeatureSettings = "tnum"),
                        color = colors.onSurfaceVariant
                    )
                }
                TextButton(onClick = { mask = 0; lang = null }) { Text("重置") }
                TextButton(onClick = { mask = mangaPresetExcludeMask }) { Text("常用漫画") }
                TextButton(onClick = { mask = mask xor allCategoryBits }) { Text("反选") }
            }

            if (switchesToLatest) {
                Text(
                    "应用筛选后将自动切换至「最新」列表。",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.primary
                )
            }

            // Quick language segmented picker
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    "语言快捷筛选",
                    style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 2.dp)
                )
                SegmentedControl(
                    items = quickLanguages,
                    selected = quickLanguages.find { it.first == lang } ?: quickLanguages.first(),
                    label = { it.second },
                    onSelect = { lang = it.first },
                    height = 36.dp,
                    cornerRadius = 10.dp
                )
            }

            // Crisp 2-column Apple-style category grid (5 x 2) with unmistakable ON/OFF states
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    "内容分类",
                    style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 2.dp)
                )
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    categories.chunked(2).forEach { pair ->
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            pair.forEach { category ->
                                val included = (mask and category.mask) == 0
                                val dotColor = categoryColor(category.name)
                                val bgColor by animateColorAsState(
                                    targetValue = if (included) colors.surfaceContainerLowest else colors.surfaceContainer,
                                    animationSpec = if (animEnabled) tween(140) else snap(),
                                    label = "cat-bg"
                                )
                                val borderColor by animateColorAsState(
                                    targetValue = if (included) colors.primary.copy(alpha = 0.45f) else extra.hairline,
                                    animationSpec = if (animEnabled) tween(140) else snap(),
                                    label = "cat-border"
                                )
                                val shape = RoundedCornerShape(11.dp)
                                Row(
                                    Modifier
                                        .weight(1f)
                                        .height(44.dp)
                                        .clip(shape)
                                        .background(bgColor)
                                        .border(if (included) 1.dp else 0.5.dp, borderColor, shape)
                                        .toggleable(
                                            value = included,
                                            role = Role.Checkbox,
                                            onValueChange = {
                                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                                mask = mask xor category.mask
                                            }
                                        )
                                        .padding(horizontal = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                                ) {
                                    CategoryDot(if (included) dotColor else dotColor.copy(alpha = 0.28f), 8.dp)
                                    Text(
                                        category.label,
                                        style = MaterialTheme.typography.labelLarge.copy(
                                            fontWeight = if (included) FontWeight.SemiBold else FontWeight.Normal
                                        ),
                                        color = if (included) colors.onSurface else colors.onSurfaceVariant.copy(alpha = 0.55f),
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f)
                                    )
                                    Icon(
                                        if (included) Icons.Filled.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                                        contentDescription = null,
                                        tint = if (included) colors.primary else colors.onSurfaceVariant.copy(alpha = 0.35f),
                                        modifier = Modifier.size(18.dp)
                                    )
                                }
                            }
                            if (pair.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }

            Button(
                onClick = { onApply(current.mask, current.query) },
                modifier = Modifier.fillMaxWidth().height(48.dp),
                shape = RoundedCornerShape(12.dp)
            ) {
                Text("应用筛选")
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ShelfScreen(
    vm: ReaderViewModel,
    bottomPad: Dp = 84.dp,
    pagerBottom: Dp = bottomPad + 6.dp,
    onDockVisibilityChange: (Boolean) -> Unit = {}
) {
    val shelfValue by vm.shelf.collectAsStateWithLifecycle()
    val shelf = enumOr(shelfValue, Shelf.Cloud)
    val entries by vm.library.collectAsStateWithLifecycle()
    val state by vm.cloud.collectAsStateWithLifecycle()
    val prefs by vm.preferences.collectAsStateWithLifecycle()
    val session by vm.session.collectAsStateWithLifecycle()
    var pendingRemoval by remember(session, state.request, shelf) { mutableStateOf<Gallery?>(null) }
    pendingRemoval?.let { gallery ->
        ConfirmCloudRemoval(gallery, onDismiss = { pendingRemoval = null }) {
            pendingRemoval = null
            vm.removeCloudFavorite(gallery)
        }
    }
    var clearConfirm by rememberSaveable { mutableStateOf(false) }

    val localGrid = rememberLazyGridState()
    val cloudGrid = rememberLazyGridState()
    val backdrop = rememberPagerBackdrop(prefs.continuousScroll && shelf == Shelf.Cloud, cloudGrid)
    val scope = rememberCoroutineScope()
    val latestResume by vm.latestResume.collectAsStateWithLifecycle()
    val cloudLivePage = rememberContinuousCatalogPage(
        gridState = cloudGrid,
        state = state,
        continuousScroll = shelf == Shelf.Cloud && session.connected && prefs.continuousScroll,
        topItemCount = 1,
        onAppendNext = { vm.appendNextCatalog(cloud = true) }
    )
    val cloudCanScrollUp by remember(cloudGrid) {
        derivedStateOf { cloudGrid.firstVisibleItemIndex > 0 || cloudGrid.firstVisibleItemScrollOffset > 0 }
    }
    val latestDockCb by rememberUpdatedState(onDockVisibilityChange)
    val dockScroll = remember {
        object : NestedScrollConnection {
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                if (available.y < -14f) latestDockCb(true)
                else if (available.y > 10f) latestDockCb(false)
                return Offset.Zero
            }
        }
    }

    LaunchedEffect(shelf) { latestDockCb(false) }
    LaunchedEffect(shelf, session.connected) {
        if (shelf == Shelf.Cloud && session.connected) vm.ensureCloudLoaded()
    }
    ResetScrollOnToken(state.scrollResetToken) {
        cloudGrid.scrollToItem(0)
        latestDockCb(false)
    }

    Column(Modifier.fillMaxSize().topSafePadding()) {
        Column(Modifier.fillMaxWidth().zIndex(2f).background(MaterialTheme.colorScheme.background)) {
            ScreenTitle("书库") {
                if (shelf == Shelf.History && latestResume != null) {
                    GlyphButton(Icons.Outlined.DeleteOutline, "清空阅读历史", { clearConfirm = true })
                }
                CatalogLayoutButton(vm, prefs.compactCatalog)
            }
            SegmentedControl(
                items = Shelf.entries,
                selected = shelf,
                label = Shelf::label,
                onSelect = vm::selectShelf,
                height = 36.dp,
                modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 2.dp, bottom = 8.dp)
            )
            HorizontalDivider(thickness = 0.5.dp, color = LocalEhColors.current.hairline)
        }
        if (shelf != Shelf.Cloud) {
            val palette by vm.palette.collectAsStateWithLifecycle()
            LaunchedEffect(session.cacheKey) { vm.refreshTagPalette(session) }
            var filteredGalleries by remember(session.cacheKey) { mutableStateOf<List<Gallery>>(emptyList()) }
            LaunchedEffect(entries, shelf, session.cacheKey, palette) {
                filteredGalleries = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
                    entries.values
                        .filter { entry -> if (shelf == Shelf.Local) entry.favorite else entry.page > 0 }
                        .sortedByDescending(Entry::timestamp)
                        .map { it.gallery.withPalette(palette) }
                }
            }
            if (filteredGalleries.isEmpty()) {
                Box(
                    Modifier.weight(1f).fillMaxWidth().padding(bottom = bottomPad),
                    contentAlignment = Alignment.Center
                ) {
                    StatePanel(
                        title = if (shelf == Shelf.Local) "还没有本地收藏" else "还没有阅读记录",
                        body = if (shelf == Shelf.Local) "在画廊详情点击收藏，离线也能快速找到。" else "阅读过的画廊会自动保存在这里。",
                        icon = Icons.Outlined.AutoStories
                    )
                }
            } else {
                Box(Modifier.weight(1f).fillMaxWidth().clipToBounds().nestedScroll(dockScroll)) {
                    GalleryGrid(
                        grid = localGrid,
                        items = filteredGalleries,
                        onOpen = vm::showDetail,
                        compact = prefs.compactCatalog,
                        topPad = 10.dp,
                        bottomPad = bottomPad,
                        pageFor = { entries[it.key]?.page ?: 0 }
                    )
                }
            }
        } else if (!session.connected) {
            Box(
                Modifier.weight(1f).fillMaxWidth().padding(bottom = bottomPad),
                contentAlignment = Alignment.Center
            ) {
                StatePanel(
                    title = "登录后查看云端收藏",
                    body = "支持 10 个云端收藏夹分组与备注同步。",
                    action = "前往账号设置",
                    onAction = { vm.navigate(Section.Settings) }
                )
            }
        } else {
            Box(Modifier.weight(1f).fillMaxWidth().clipToBounds().nestedScroll(dockScroll)) {
                PullToRefreshBox(
                    isRefreshing = state.pullRefreshing,
                    onRefresh = { vm.updateCatalog(state.request, fresh = true, fromPull = true) },
                    modifier = Modifier.fillMaxSize()
                ) {
                    GalleryGrid(
                        grid = cloudGrid,
                        backdrop = backdrop,
                        items = state.result.value?.galleries.orEmpty(),
                        onOpen = vm::showDetail,
                        onRemoveCloud = { pendingRemoval = it },
                        compact = prefs.compactCatalog,
                        topPad = 10.dp,
                        bottomPad = bottomPad,
                        loadingEmpty = state.result.value == null && state.result.busy,
                        pageFor = { entries[it.key]?.page ?: 0 },
                        headerCount = 1,
                        top = {
                            full("cloud-form") {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    CatalogSearchField(
                                        query = state.request.query,
                                        placeholder = "搜索云端收藏",
                                        onSubmit = { vm.search(it, true) },
                                        modifier = Modifier.weight(1f)
                                    )
                                    CloudSortMenu(state.request.sortByPosted, vm::cloudSort)
                                }
                                val folders = state.result.value?.folders.orEmpty()
                                if (folders.isNotEmpty()) {
                                    Row(
                                        Modifier
                                            .fillMaxWidth()
                                            .horizontalScroll(rememberScrollState()),
                                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                                    ) {
                                        FilterChip(
                                            selected = state.request.folder == null,
                                            onClick = { vm.cloudFolder(null) },
                                            label = { Text("全部") },
                                            shape = RoundedCornerShape(10.dp)
                                        )
                                        folders.forEach { folder ->
                                            FilterChip(
                                                selected = state.request.folder == folder.slot,
                                                onClick = { vm.cloudFolder(folder.slot) },
                                                leadingIcon = { CategoryDot(favoriteSlotColor(folder.slot), 7.dp) },
                                                label = { Text(folder.label, maxLines = 1) },
                                                shape = RoundedCornerShape(10.dp)
                                            )
                                        }
                                    }
                                }
                            }
                        },
                        footer = { full("cloud-footer") { CatalogFooter(state, vm, true, prefs.continuousScroll) } }
                    )
                }

                FloatingPagePill(
                    visible = prefs.continuousScroll && state.result.value?.galleries.orEmpty().isNotEmpty(),
                    page = cloudLivePage,
                    state = state,
                    vm = vm,
                    cloud = true,
                    canScrollUp = cloudCanScrollUp,
                    onJump = { page ->
                        val index = loadedPageIndex(state.pageStarts, page, 1)
                        if (index == null) vm.jumpCatalog(true, page)
                        else scope.launch { cloudGrid.scrollToItem(if (page == 1) 0 else index) }
                    },
                    backdrop = backdrop,
                    bottom = pagerBottom,
                    onScrollTop = {
                        scope.launch {
                            if (ValueAnimator.areAnimatorsEnabled()) cloudGrid.animateScrollToItem(0) else cloudGrid.scrollToItem(0)
                            latestDockCb(false)
                        }
                    },
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .zIndex(3f)
                )
            }
        }
    }

    if (clearConfirm) {
        ConfirmDialog(
            title = "清空阅读历史？",
            body = "将清除所有阅读进度记录，不会影响本地收藏和已下载画廊。",
            confirmLabel = "清空",
            onDismiss = { clearConfirm = false },
            onConfirm = { clearConfirm = false; vm.clearHistory() }
        )
    }
}

@Composable
private fun CloudSortMenu(byPosted: Boolean, onSelect: (Boolean) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        TextButton(onClick = { expanded = true }) {
            Text(if (byPosted) "最新发布" else "最近收藏")
            Icon(Icons.Outlined.ExpandMore, contentDescription = "排序", modifier = Modifier.size(18.dp))
        }
        AppActionMenu(expanded, { expanded = false }) {
            for (posted in listOf(false, true)) {
                MenuAction(
                    icon = if (posted == byPosted) Icons.Filled.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                    label = if (posted) "最新发布" else "最近收藏",
                    primary = posted == byPosted
                ) {
                    expanded = false
                    onSelect(posted)
                }
            }
        }
    }
}

@Composable
private fun GalleryGrid(
    grid: LazyGridState,
    items: List<Gallery>,
    backdrop: PagerBackdrop? = null,
    rankingSite: Site? = null,
    onOpen: (Gallery) -> Unit,
    onRemoveCloud: ((Gallery) -> Unit)? = null,
    headerCount: Int = 0,
    top: LazyGridScope.() -> Unit = {},
    compact: Boolean = false,
    topPad: Dp = 10.dp,
    bottomPad: Dp = 84.dp,
    loadingEmpty: Boolean = false,
    pageFor: (Gallery) -> Int = { 0 },
    footer: LazyGridScope.() -> Unit = {}
) {
    val context = LocalContext.current
    val currentItems by rememberUpdatedState(items)
    // Delay skeleton by 60ms so ~3ms disk snapshot hits never flash placeholder cards.
    var showSkeleton by remember { mutableStateOf(false) }
    LaunchedEffect(loadingEmpty, items.isEmpty()) {
        if (loadingEmpty && items.isEmpty()) {
            delay(60)
            showSkeleton = true
        } else {
            showSkeleton = false
        }
    }
    LaunchedEffect(grid, headerCount, compact, context) {
        var prefetched = emptySet<String>()
        snapshotFlow {
            val last = grid.layoutInfo.visibleItemsInfo.lastOrNull { it.contentType == "gallery" }
            val list = currentItems
            val index = (last?.index ?: -1) - headerCount
            if (index < 0 || list.getOrNull(index)?.key != last?.key) emptySet()
            else buildSet {
                for (next in index + 1..minOf(list.lastIndex, index + 8)) {
                    val cover = list[next].cover
                    if (cover.isNotBlank()) add(cover)
                }
            }
        }.collectLatest { upcoming ->
            delay(80)
            for (cover in upcoming - prefetched) {
                context.imageLoader.enqueue(coverImageRequest(context, cover, compact))
            }
            prefetched = upcoming
        }
    }
    val skeletonAlpha = if (showSkeleton && items.isEmpty()) skeletonPulseAlpha() else 0.65f
    LazyVerticalGrid(
        columns = if (compact) GridCells.Adaptive(340.dp) else GridCells.Adaptive(154.dp),
        state = grid,
        modifier = Modifier.fillMaxSize().clipToBounds().recordForPager(backdrop),
        contentPadding = PaddingValues(start = 14.dp, end = 14.dp, top = topPad, bottom = bottomPad),
        verticalArrangement = Arrangement.spacedBy(if (compact) 10.dp else 14.dp),
        horizontalArrangement = Arrangement.spacedBy(11.dp)
    ) {
        top()
        if (showSkeleton && items.isEmpty()) {
            items(if (compact) 6 else 8, key = { "skeleton-$it" }, contentType = { "skeleton" }) {
                if (compact) CompactSkeletonCard(skeletonAlpha) else GallerySkeletonCell(skeletonAlpha)
            }
        } else {
            items(items, key = Gallery::key, contentType = { "gallery" }) { item ->
                val gallery = remember(item, rankingSite) { item.forRanking(rankingSite) }
                val removeAction = onRemoveCloud?.let { cb -> { cb(gallery) } }
                if (compact) CompactGalleryCard(gallery, pageFor(gallery), removeAction) { onOpen(gallery) }
                else GalleryCell(gallery, pageFor(gallery), removeAction) { onOpen(gallery) }
            }
        }
        footer()
    }
}

@Composable
private fun skeletonPulseAlpha(): Float {
    if (!ValueAnimator.areAnimatorsEnabled()) return 0.65f
    val transition = rememberInfiniteTransition(label = "skeleton")
    val alpha by transition.animateFloat(
        initialValue = 0.45f,
        targetValue = 0.85f,
        animationSpec = infiniteRepeatable(tween(900), RepeatMode.Reverse),
        label = "skeleton-alpha"
    )
    return alpha
}

@Composable
private fun GallerySkeletonCell(alpha: Float) {
    val tint = MaterialTheme.colorScheme.surfaceContainerHigh.copy(alpha = alpha)
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(0.73f)
                .clip(RoundedCornerShape(12.dp))
                .background(tint)
        )
        Box(
            Modifier
                .fillMaxWidth(0.86f)
                .height(13.dp)
                .padding(horizontal = 2.dp)
                .clip(RoundedCornerShape(5.dp))
                .background(tint)
        )
        Box(
            Modifier
                .fillMaxWidth(0.52f)
                .height(11.dp)
                .padding(horizontal = 2.dp)
                .clip(RoundedCornerShape(5.dp))
                .background(tint)
        )
    }
}

@Composable
private fun CompactSkeletonCard(alpha: Float) {
    val tint = MaterialTheme.colorScheme.surfaceContainerHigh.copy(alpha = alpha)
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = RoundedCornerShape(14.dp),
        color = colors.surfaceContainerLowest,
        border = BorderStroke(0.5.dp, LocalEhColors.current.cardBorder)
    ) {
        Row(
            Modifier.fillMaxWidth().padding(10.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.Top
        ) {
            Box(Modifier.size(76.dp, 104.dp).clip(RoundedCornerShape(10.dp)).background(tint))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.fillMaxWidth(0.9f).height(15.dp).clip(RoundedCornerShape(5.dp)).background(tint))
                Box(Modifier.fillMaxWidth(0.65f).height(15.dp).clip(RoundedCornerShape(5.dp)).background(tint))
                Box(Modifier.fillMaxWidth(0.45f).height(12.dp).clip(RoundedCornerShape(5.dp)).background(tint))
            }
        }
    }
}

private fun LazyGridScope.full(key: String, content: @Composable () -> Unit) {
    item(key = key, span = { GridItemSpan(maxLineSpan) }) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) { content() }
    }
}

@Composable
private fun RemoveCloudButton(onRemove: () -> Unit, modifier: Modifier = Modifier, onCover: Boolean = false) {
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current
    Box(
        modifier
            .size(if (onCover) 26.dp else 28.dp)
            .clip(CircleShape)
            .background(if (onCover) extra.badgeBg else colors.surfaceContainerHigh)
            .clickable(onClickLabel = "移出云端收藏", onClick = onRemove),
        contentAlignment = Alignment.Center
    ) {
        Icon(
            Icons.Outlined.Clear,
            contentDescription = "移出云端收藏",
            tint = if (onCover) extra.badgeInk else colors.onSurfaceVariant,
            modifier = Modifier.size(if (onCover) 14.dp else 16.dp)
        )
    }
}

@Composable
private fun CompactGalleryCard(
    gallery: Gallery,
    page: Int,
    onRemove: (() -> Unit)? = null,
    open: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current
    Surface(
        onClick = open,
        shape = RoundedCornerShape(14.dp),
        color = colors.surfaceContainerLowest,
        border = BorderStroke(0.5.dp, extra.cardBorder)
    ) {
        Row(
            Modifier.fillMaxWidth().padding(10.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.Top
        ) {
            Cover(gallery.cover, Modifier.size(76.dp, 104.dp), radius = 10.dp, compact = true) {
                if (gallery.pages > 0) {
                    CoverBadge("${gallery.pages} 页", outerPadding = 4.dp, compact = true)
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.Top
                ) {
                    Text(
                        gallery.title,
                        style = MaterialTheme.typography.titleMedium,
                        minLines = 2,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f)
                    )
                    if (onRemove != null) {
                        RemoveCloudButton(onRemove)
                    }
                }
                GalleryMetaPills(gallery)
                CatalogTagStrip(gallery)
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    RatingInline(gallery.rating, iconSize = 14.dp, textColor = colors.onSurfaceVariant)
                    if (gallery.posted.isNotBlank()) {
                        Spacer(Modifier.weight(1f))
                        Text(
                            gallery.posted.take(16),
                            style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                            color = colors.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
                if (page > 0 && gallery.pages > 0) {
                    Row(
                        Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        SlimProgressBar(
                            progress = page.toFloat() / gallery.pages,
                            modifier = Modifier.weight(1f),
                            height = 3.5.dp
                        )
                        Text(
                            "$page/${gallery.pages}",
                            style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                            color = colors.primary
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun CatalogTagStrip(gallery: Gallery) {
    val keys = remember(gallery.tagKeys, gallery.tagColors) {
        gallery.tagKeys.sortedByDescending { it in gallery.tagColors }.take(3)
    }
    if (keys.isEmpty()) return
    val context = LocalContext.current.applicationContext
    val labels by produceState(emptyMap<String, String>(), keys) {
        value = withContext(Dispatchers.IO) { TagTools.translations(context, keys) }
    }
    val colors = MaterialTheme.colorScheme
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        for (key in keys) {
            val paint = gallery.tagColors[key]?.let { Color(it or (0xFF shl 24)) }
            Text(
                text = labels[key] ?: key.substringAfter(':'),
                modifier = Modifier.weight(1f, fill = false)
                    .background(paint ?: colors.surfaceContainer, RoundedCornerShape(6.dp))
                    .padding(horizontal = 6.dp, vertical = 3.dp),
                color = when {
                    paint == null -> colors.onSurface
                    paint.luminance() > 0.179f -> Color.Black
                    else -> Color.White
                },
                style = MaterialTheme.typography.labelMedium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
        if (gallery.tagKeys.size > keys.size) {
            Text("+" + (gallery.tagKeys.size - keys.size), style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant)
        }
    }
}

@Composable
private fun GalleryCell(
    gallery: Gallery,
    page: Int,
    onRemove: (() -> Unit)? = null,
    open: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier
            .clip(RoundedCornerShape(12.dp))
            .clickable(onClickLabel = "打开画廊", onClick = open),
        verticalArrangement = Arrangement.spacedBy(5.dp)
    ) {
        Cover(gallery.cover, Modifier.fillMaxWidth().aspectRatio(0.73f), radius = 12.dp) {
            Column(
                Modifier.align(Alignment.TopStart).padding(6.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                if (gallery.highlights.isNotEmpty()) {
                    Box(Modifier.background(colors.surface.copy(alpha = 0.88f), RoundedCornerShape(50)).padding(4.dp)) {
                        GalleryHighlights(gallery)
                    }
                }
                if (page > 0 && gallery.pages > 0) {
                    Box(
                        Modifier
                            .clip(RoundedCornerShape(7.dp))
                            .background(colors.primary.copy(alpha = 0.92f))
                            .padding(horizontal = 6.dp, vertical = 2.dp)
                    ) {
                        Text(
                            "$page/${gallery.pages}",
                            style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                            color = colors.onPrimary
                        )
                    }
                }
            }
            if (onRemove != null) {
                RemoveCloudButton(onRemove, Modifier.align(Alignment.TopEnd).padding(6.dp), onCover = true)
            }
            if (gallery.pages > 0) {
                CoverBadge("${gallery.pages} 页")
            }
        }
        Text(
            gallery.title,
            style = MaterialTheme.typography.titleSmall,
            minLines = 2,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = 2.dp)
        )
        val metaLeft = remember(gallery.categoryLabel, gallery.languageLabel) {
            listOf(gallery.categoryLabel, gallery.languageLabel)
                .filter(String::isNotBlank)
                .joinToString(" · ")
        }
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 2.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            if (gallery.categoryLabel.isNotBlank()) {
                CategoryDot(categoryColor(gallery.category), 6.5.dp)
            }
            if (metaLeft.isNotBlank()) {
                Text(
                    metaLeft,
                    style = MaterialTheme.typography.labelMedium,
                    color = colors.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
            } else {
                Spacer(Modifier.weight(1f))
            }
            RatingInline(gallery.rating, iconSize = 13.dp, textColor = colors.onSurfaceVariant)
        }
    }
}

/** Slim single-row Apple-style resume pill (~46dp tall instead of a bulky 90dp card). */
@Composable
private fun CompactResumePill(entry: Entry, open: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current
    Surface(
        onClick = open,
        shape = RoundedCornerShape(13.dp),
        color = colors.surfaceContainerLowest,
        border = BorderStroke(0.5.dp, extra.cardBorder)
    ) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 10.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Cover(entry.gallery.cover, Modifier.size(30.dp, 40.dp), radius = 6.dp)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Text(
                        "继续阅读",
                        style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.primary
                    )
                    Text(
                        entry.gallery.title,
                        style = MaterialTheme.typography.labelLarge,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f)
                    )
                    Text(
                        "${entry.page}/${entry.gallery.pages}",
                        style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                        color = colors.onSurfaceVariant
                    )
                }
                SlimProgressBar(
                    progress = entry.page.toFloat() / entry.gallery.pages.coerceAtLeast(1),
                    modifier = Modifier.fillMaxWidth(),
                    height = 3.dp
                )
            }
            Icon(
                Icons.Outlined.ChevronRight,
                contentDescription = null,
                tint = colors.onSurfaceVariant.copy(alpha = 0.65f),
                modifier = Modifier.size(18.dp)
            )
        }
    }
}

@Composable
private fun CatalogLayoutButton(vm: ReaderViewModel, compact: Boolean) {
    CircleActionButton(
        icon = if (compact) Icons.Outlined.GridView else Icons.AutoMirrored.Outlined.FormatListBulleted,
        iconSize = 22.dp,
        containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
        contentDescription = if (compact) "切换为封面网格" else "切换为详细列表",
        onClick = { vm.app.preferences.update { it.copy(compactCatalog = !it.compactCatalog) } }
    )
}

@Composable
private fun CatalogSearchField(
    query: String,
    placeholder: String,
    onSubmit: (String) -> Unit,
    modifier: Modifier = Modifier,
    draft: androidx.compose.runtime.MutableState<String> = rememberSaveable(query) { mutableStateOf(query) },
    onSavedSearches: (() -> Unit)? = null
) {
    var input by draft
    val focus = LocalFocusManager.current
    val colors = MaterialTheme.colorScheme

    Row(
        modifier
            .height(48.dp)
            .clip(RoundedCornerShape(24.dp))
            .background(colors.surfaceContainerHigh)
            .padding(start = 12.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp)
    ) {
        Icon(
            Icons.Outlined.Search,
            contentDescription = null,
            tint = colors.onSurfaceVariant,
            modifier = Modifier.size(18.dp)
        )
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            if (input.isEmpty()) {
                Text(
                    placeholder,
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onSurfaceVariant.copy(alpha = 0.85f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            BasicTextField(
                value = input,
                onValueChange = { input = it },
                singleLine = true,
                textStyle = MaterialTheme.typography.bodyMedium.copy(color = colors.onSurface),
                cursorBrush = SolidColor(colors.primary),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = {
                    focus.clearFocus()
                    val submitted = input
                    if (galleryAddress(submitted) != null) input = ""
                    onSubmit(submitted)
                }),
                modifier = Modifier.fillMaxWidth()
            )
        }
        if (input.isNotEmpty()) {
            GlyphButton(
                icon = Icons.Outlined.Clear,
                label = "清空搜索",
                onClick = {
                    input = ""
                    focus.clearFocus()
                    onSubmit("")
                },
                tint = colors.onSurfaceVariant,
                size = 34.dp
            )
        }
        if (onSavedSearches != null) {
            GlyphButton(
                Icons.Outlined.BookmarkBorder, "常用搜索",
                { focus.clearFocus(); onSavedSearches() }, tint = colors.onSurfaceVariant
            )
        }
    }
}

@Composable
private fun rememberContinuousCatalogPage(
    gridState: LazyGridState,
    state: BrowseState,
    continuousScroll: Boolean,
    topItemCount: Int,
    onAppendNext: () -> Unit
): Int {
    val latestState by rememberUpdatedState(state)
    val latestTopCount by rememberUpdatedState(topItemCount)
    val latestAppend by rememberUpdatedState(onAppendNext)
    var livePage by remember { mutableIntStateOf(state.index) }

    LaunchedEffect(gridState, continuousScroll) {
        if (!continuousScroll) return@LaunchedEffect
        snapshotFlow {
            val current = latestState
            val visible = gridState.layoutInfo.visibleItemsInfo
            val firstGallery = visible.firstOrNull { it.contentType == "gallery" }
            val galleryIndex = if (firstGallery != null) {
                // A page can start halfway through a grid row. Use its last cell as the boundary.
                val rowEnd = visible.lastOrNull { it.row == firstGallery.row && it.contentType == "gallery" }
                ((rowEnd ?: firstGallery).index - latestTopCount).coerceAtLeast(0)
            } else {
                (gridState.firstVisibleItemIndex - latestTopCount).coerceAtLeast(0)
            }
            pageForItemIndex(current.pageStarts, galleryIndex, current.index)
        }
            .distinctUntilChanged()
            .collect { page -> livePage = page }
    }

    val itemCount = state.result.value?.galleries?.size ?: 0
    val nextUrl = state.result.value?.next
    LaunchedEffect(gridState, continuousScroll, itemCount, nextUrl, state.appending, state.result.busy, state.appendError) {
        if (!continuousScroll || itemCount <= 0 || nextUrl == null || state.appending || state.result.busy || state.appendError != null) {
            return@LaunchedEffect
        }
        snapshotFlow {
            val visible = gridState.layoutInfo.visibleItemsInfo
            val lastGallery = visible.lastOrNull { it.contentType == "gallery" }
            lastGallery != null && (lastGallery.index - latestTopCount) >= itemCount - 7
        }
            .distinctUntilChanged()
            .collect { nearEnd ->
                if (nearEnd) latestAppend()
            }
    }

    return livePage
}

internal fun loadedPageIndex(boundaries: List<PageBoundary>, page: Int, headerCount: Int): Int? =
    boundaries.firstOrNull { it.page == page }?.let { it.startIndex + headerCount }

// Reuse the grid display list. Only the small clipped layer behind the controls is blurred.
private class PagerBackdrop(val layer: GraphicsLayer, val grid: LazyGridState) {
    var origin by mutableStateOf(Offset.Zero)
}

@Composable
private fun rememberPagerBackdrop(enabled: Boolean, grid: LazyGridState): PagerBackdrop? {
    if (!enabled || Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null
    val layer = rememberGraphicsLayer()
    return remember(layer, grid) { PagerBackdrop(layer, grid) }
}

private fun Modifier.recordForPager(backdrop: PagerBackdrop?): Modifier {
    if (backdrop == null) return this
    return onGloballyPositioned { backdrop.origin = it.positionInRoot() }.drawWithContent {
        // Draw directly during flings. The pager uses its opaque material until scrolling stops.
        if (backdrop.grid.isScrollInProgress) {
            drawContent()
        } else {
            backdrop.layer.record { this@drawWithContent.drawContent() }
            drawLayer(backdrop.layer)
        }
    }
}

@Composable
private fun FloatingPagePill(
    visible: Boolean,
    page: Int,
    state: BrowseState,
    vm: ReaderViewModel,
    cloud: Boolean,
    canScrollUp: Boolean,
    onJump: (Int) -> Unit,
    onScrollTop: () -> Unit,
    backdrop: PagerBackdrop?,
    bottom: Dp,
    modifier: Modifier = Modifier
) {
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current
    val haptic = LocalHapticFeedback.current
    val animEnabled = ValueAnimator.areAnimatorsEnabled()
    val inset by animateDpAsState(bottom, if (animEnabled) tween(180) else snap(), label = "pagerInset")
    var origin by remember { mutableStateOf(Offset.Zero) }

    AnimatedVisibility(
        visible = visible,
        enter = if (animEnabled) fadeIn(tween(160)) else fadeIn(snap()),
        exit = if (animEnabled) fadeOut(tween(120)) else fadeOut(snap()),
        modifier = modifier.padding(end = 14.dp, bottom = inset)
    ) {
        Box(
            Modifier.clip(CircleShape)
                .border(BorderStroke(1.dp, extra.cardBorder), CircleShape)
                .onGloballyPositioned { origin = it.positionInRoot() }
        ) {
            val resting = backdrop?.takeUnless { it.grid.isScrollInProgress }
            if (resting != null) {
                Box(Modifier.matchParentSize().blur(16.dp).drawBehind {
                    val delta = resting.origin - origin
                    translate(delta.x, delta.y) { drawLayer(resting.layer) }
                })
            }
            CatalogPageMenu(state, page, vm, cloud, continuous = true, onJump = onJump) { expanded, open ->
                Row(
                    Modifier.background(extra.glassSurface.copy(alpha = if (resting != null) 0.89f else 0.97f)),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Row(
                        Modifier.heightIn(min = 48.dp)
                            .clickable(enabled = !state.result.busy, role = Role.Button, onClickLabel = "打开页码菜单") {
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                open()
                            }
                            .padding(start = 16.dp, end = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp)
                    ) {
                        PageLabel(page, emphasized = expanded)
                        if (state.appending || state.result.busy) {
                            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = colors.primary)
                        } else {
                            Icon(
                                if (expanded) Icons.Outlined.ExpandMore else Icons.Outlined.ExpandLess,
                                null, Modifier.size(18.dp),
                                tint = if (expanded) colors.primary else colors.onSurfaceVariant
                            )
                        }
                    }
                    if (canScrollUp) {
                        Box(Modifier.width(1.dp).height(18.dp).background(extra.hairline))
                        Box(
                            Modifier.size(48.dp).clickable(role = Role.Button, onClick = onScrollTop),
                            contentAlignment = Alignment.Center
                        ) {
                            Icon(Icons.Outlined.ArrowUpward, "回到顶部", Modifier.size(21.dp), tint = colors.onSurface)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CatalogFooter(state: BrowseState, vm: ReaderViewModel, cloud: Boolean, continuous: Boolean) {
    val data = state.result.value
    if (state.result.error != null) {
        StatePanel("加载失败", state.result.error, "重试", { vm.updateCatalog(state.request, fresh = true) })
    }
    if (data == null) {
        return
    }
    if (data.galleries.isEmpty() && state.result.error == null) {
        if (state.result.busy) return
        if (state.request.channel == Channel.Watched && state.request.query.isBlank() && state.request.exclude == 0) {
            StatePanel(
                "暂无关注结果", "在 My Tags 勾选 Watched 并保存，再刷新此页。只设置颜色不会自动关注。",
                "刷新", { vm.updateCatalog(state.request, fresh = true) }
            )
        } else {
            StatePanel("没有匹配的画廊", "试试其他搜索词或筛选条件。")
        }
        return
    }
    val colors = MaterialTheme.colorScheme
    if (continuous) {
        when {
            state.appending -> {
                Row(
                    Modifier.fillMaxWidth().padding(top = 14.dp, bottom = 52.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(16.dp),
                        strokeWidth = 2.dp,
                        color = colors.primary
                    )
                    Text(
                        "正在加载下一页…",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.onSurfaceVariant
                    )
                }
            }
            state.appendError != null -> {
                Row(
                    Modifier.fillMaxWidth().padding(top = 10.dp, bottom = 52.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        state.appendError,
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.error,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false)
                    )
                    TextButton(onClick = { vm.appendNextCatalog(cloud, force = true) }) {
                        Text("重试")
                    }
                }
            }
            data.next == null -> {
                Column(
                    Modifier.fillMaxWidth().padding(top = 14.dp, bottom = 52.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Text(
                        "已显示全部",
                        style = MaterialTheme.typography.labelMedium,
                        color = colors.onSurfaceVariant.copy(alpha = 0.72f)
                    )
                    if (data.resultCount.isNotBlank()) {
                        Text(
                            data.resultCount,
                            style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                            color = colors.onSurfaceVariant.copy(alpha = 0.56f)
                        )
                    }
                }
            }
            else -> {
                Spacer(Modifier.height(52.dp))
            }
        }
        return
    }
    val extra = LocalEhColors.current
    val haptic = LocalHapticFeedback.current
    val busy = state.result.busy
    Column(
        Modifier.fillMaxWidth().padding(top = 10.dp, bottom = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Surface(
            shape = RoundedCornerShape(999.dp),
            color = colors.surfaceContainerLowest,
            border = BorderStroke(0.5.dp, extra.cardBorder)
        ) {
            BoxWithConstraints {
                val compact = maxWidth < 340.dp || LocalDensity.current.fontScale > 1.3f
                Row(
                    Modifier.padding(horizontal = 4.dp, vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    if (!compact) {
                        PagerCircleButton(Icons.Outlined.FirstPage, "首页", state.index != 1 && !busy, false) {
                            vm.moveCatalog(cloud, "first")
                        }
                    }
                    PagerCircleButton(Icons.AutoMirrored.Outlined.NavigateBefore, "上一页", data.previous != null && !busy, true) {
                        vm.moveCatalog(cloud, "previous")
                    }
                    CatalogPageMenu(
                        state, state.index, vm, cloud, continuous = false,
                        onJump = { vm.jumpCatalog(cloud, it) }
                    ) { expanded, open ->
                        Row(
                            Modifier.heightIn(min = 48.dp).clip(CircleShape)
                                .background(colors.primaryContainer)
                                .clickable(enabled = !busy, role = Role.Button, onClickLabel = "打开页码菜单") {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    open()
                                }
                                .padding(horizontal = 12.dp),
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            PageLabel(state.index, emphasized = true)
                            if (busy) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                            else Icon(
                                if (expanded) Icons.Outlined.ExpandMore else Icons.Outlined.ExpandLess,
                                null, Modifier.size(18.dp), tint = colors.primary
                            )
                        }
                    }
                    PagerCircleButton(Icons.AutoMirrored.Outlined.NavigateNext, "下一页", data.next != null && !busy, true) {
                        vm.moveCatalog(cloud, "next")
                    }
                    if (!compact) {
                        PagerCircleButton(Icons.AutoMirrored.Outlined.LastPage, "尾页", data.last != null && !busy, false) {
                            vm.moveCatalog(cloud, "last")
                        }
                    }
                }
            }
        }
        if (data.resultCount.isNotBlank()) {
            Text(
                data.resultCount,
                style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                color = colors.onSurfaceVariant.copy(alpha = 0.78f)
            )
        }
    }
}

@Composable
private fun PagerCircleButton(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    enabled: Boolean,
    emphasized: Boolean,
    onClick: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val haptic = LocalHapticFeedback.current
    CircleActionButton(
        icon = icon,
        contentDescription = label,
        onClick = {
            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            onClick()
        },
        enabled = enabled,
        visualSize = if (emphasized) 38.dp else 34.dp,
        iconSize = if (emphasized) 21.dp else 18.dp,
        containerColor = if (emphasized && enabled) colors.surfaceContainer else Color.Transparent,
        iconTint = when {
            !enabled -> colors.onSurface.copy(alpha = 0.26f)
            emphasized -> colors.onSurface
            else -> colors.onSurfaceVariant
        }
    )
}

@Composable
private fun PageLabel(page: Int, emphasized: Boolean) {
    Text(
        if (page > 0) "第 $page 页" else "尾页",
        style = MaterialTheme.typography.labelLarge.copy(
            fontWeight = FontWeight.SemiBold, fontFeatureSettings = "tnum"
        ),
        color = if (emphasized) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
        maxLines = 1
    )
}

@Composable
private fun CatalogPageMenu(
    state: BrowseState,
    page: Int,
    vm: ReaderViewModel,
    cloud: Boolean,
    continuous: Boolean,
    onJump: (Int) -> Unit,
    anchor: @Composable (Boolean, () -> Unit) -> Unit
) {
    var expanded by remember(state.request, continuous) { mutableStateOf(false) }
    var jump by rememberSaveable(state.request, continuous) { mutableStateOf(false) }
    val data = state.result.value
    val lastLoaded = state.pageStarts.lastOrNull()?.page ?: state.index
    val maximum = lastLoaded.takeIf { it > 0 && data?.next == null && data?.last == null }
    Box {
        anchor(expanded) { expanded = true }
        AppActionMenu(expanded, dismiss = { expanded = false }) {
            MenuAction(Icons.Outlined.Numbers, "跳至指定页", primary = true) {
                expanded = false
                jump = true
            }
            if (page != 1) {
                MenuAction(Icons.Outlined.FirstPage, "返回首页") {
                    expanded = false
                    onJump(1)
                }
            }
            if (!continuous && data?.last != null) {
                MenuAction(Icons.AutoMirrored.Outlined.LastPage, "前往尾页") {
                    expanded = false
                    vm.moveCatalog(cloud, "last")
                }
            }
            MenuDivider()
            MenuAction(
                if (continuous) Icons.Outlined.ViewCarousel else Icons.Outlined.SwapVert,
                if (continuous) "切换为分页浏览" else "切换为连续滚动"
            ) {
                expanded = false
                vm.setContinuousScroll(!continuous, cloud, page)
            }
        }
    }
    if (jump) {
        PageJumpDialog(page, maximum, dismiss = { jump = false }, known = state.pages.keys, confirm = onJump)
    }
}
