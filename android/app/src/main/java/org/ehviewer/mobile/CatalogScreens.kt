package org.ehviewer.mobile

import android.animation.ValueAnimator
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
import androidx.compose.material.icons.automirrored.outlined.ViewList
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.AutoStories
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.Clear
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.FilterList
import androidx.compose.material.icons.outlined.FirstPage
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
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
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil.imageLoader
import coil.request.CachePolicy
import coil.request.ImageRequest
import coil.size.Precision
import coil.size.Scale
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest

private val browseChannels = listOf(Channel.Latest, Channel.Popular, Channel.Watched, Channel.Top)
private val toplistPeriods = listOf("15" to "昨日", "13" to "月榜", "12" to "年榜", "11" to "总榜")
private val quickLanguages = listOf(null to "全部", "chinese" to "中文", "japanese" to "日语", "english" to "英语")
private val langTokenRegex = Regex("""(?i)\blanguage:(?:"[^"]+"|\S+)""")
private val mangaPresetExcludeMask = categories
    .filter { it.name !in setOf("Doujinshi", "Manga", "Artist CG") }
    .fold(0) { acc, c -> acc or c.mask }

private fun extractLanguageToken(query: String): String? {
    val raw = langTokenRegex.find(query)?.value?.substringAfter(':')?.trim('"')?.lowercase()
    return raw?.takeIf { it in setOf("chinese", "japanese", "english") }
}

private fun applyLanguageToken(query: String, lang: String?): String {
    val stripped = langTokenRegex.replace(query, "").replace(Regex("""\s{2,}"""), " ").trim()
    return when {
        lang == null -> stripped
        stripped.isBlank() -> "language:$lang"
        else -> "$stripped language:$lang"
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BrowseScreen(
    vm: ReaderViewModel,
    bottomPad: Dp = 84.dp,
    onDockVisibilityChange: (Boolean) -> Unit = {}
) {
    val prefs by vm.preferences.collectAsStateWithLifecycle()
    val state by vm.browse.collectAsStateWithLifecycle()
    val entries by vm.library.collectAsStateWithLifecycle()
    val go by vm.latestResume.collectAsStateWithLifecycle()
    val jumpHistory by vm.jumpHistory.collectAsStateWithLifecycle()
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current
    val density = LocalDensity.current

    var filters by rememberSaveable { mutableStateOf(false) }
    val gridState = rememberLazyGridState()
    var headerHeightPx by remember { mutableFloatStateOf(with(density) { 148.dp.toPx() }) }
    var headerOffsetPx by remember { mutableFloatStateOf(0f) }
    var dockAccumPx by remember { mutableFloatStateOf(0f) }

    val activeFilterCount = remember(state.request.exclude, state.request.query) {
        categories.count { (state.request.exclude and it.mask) != 0 } +
            if (extractLanguageToken(state.request.query) != null) 1 else 0
    }

    val latestDockCb by rememberUpdatedState(onDockVisibilityChange)
    val hideThresholdPx = with(density) { 28.dp.toPx() }
    val revealThresholdPx = with(density) { 12.dp.toPx() }

    val nestedScroll = remember(hideThresholdPx, revealThresholdPx) {
        object : NestedScrollConnection {
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                val dy = available.y
                if (dy != 0f) {
                    val maxHide = headerHeightPx.coerceAtLeast(1f)
                    headerOffsetPx = (headerOffsetPx + dy).coerceIn(-maxHide, 0f)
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
                    headerOffsetPx = 0f
                    latestDockCb(false)
                }
            }
    }

    // Smoothly reset scroll to top when switching feed/page without destroying the grid
    val resultUrl = state.result.value?.url?.toString()
    var lastUrl by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(resultUrl) {
        if (resultUrl != null && lastUrl != null && resultUrl != lastUrl) {
            gridState.scrollToItem(0)
            headerOffsetPx = 0f
            latestDockCb(false)
        }
        if (resultUrl != null) lastUrl = resultUrl
    }

    val headerHeightDp = with(density) { headerHeightPx.toDp() }
    val topSafeInset = WindowInsets.statusBars.union(WindowInsets.displayCutout)
        .only(WindowInsetsSides.Top).asPaddingValues().calculateTopPadding()
    val collapseFraction = (-headerOffsetPx / headerHeightPx.coerceAtLeast(1f)).coerceIn(0f, 1f)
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
                        .padding(top = topSafeInset + (headerHeightDp + with(density) { headerOffsetPx.toDp() }).coerceAtLeast(4.dp))
                )
            },
            modifier = Modifier.fillMaxSize().clipToBounds()
        ) {
            GalleryGrid(
                grid = gridState,
                compact = prefs.compactCatalog,
                topPad = 0.dp,
                bottomPad = bottomPad,
                loadingEmpty = state.result.value == null && state.result.busy,
                pageFor = { entries[it.key]?.page ?: 0 },
                top = {
                    item(key = "header-spacer", span = { GridItemSpan(maxLineSpan) }) {
                        Spacer(Modifier.height(topSafeInset + headerHeightDp + 2.dp))
                    }
                    val resumeEntry = go
                    if (resumeEntry != null && state.request.channel == Channel.Latest && state.request.query.isEmpty()) {
                        full("resume") {
                            CompactResumePill(resumeEntry) { vm.openReader(resumeEntry.gallery, resumeEntry.page) }
                        }
                    }
                },
                items = state.result.value?.galleries.orEmpty(),
                onOpen = vm::showDetail,
                footer = {
                    full("browse-footer") {
                        CatalogFooter(state, vm, false)
                        if (state.result.error != null &&
                            (state.request.site == Site.Private || state.request.channel == Channel.Watched)
                        ) {
                            OutlinedButton(
                                onClick = { vm.navigate(Section.Settings) },
                                modifier = Modifier.fillMaxWidth(),
                                shape = RoundedCornerShape(12.dp)
                            ) {
                                Text(if (state.request.channel == Channel.Watched) "前往登录账号" else "检查里站会话与代理")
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
                        headerOffsetPx = headerOffsetPx.coerceIn(-headerHeightPx, 0f)
                    }
                }
                .graphicsLayer {
                    translationY = headerOffsetPx
                    alpha = (1f - collapseFraction * 1.15f).coerceIn(0f, 1f)
                }
                .background(extra.glassSurface)
        ) {
            Column(
                Modifier
                    .fillMaxWidth()
                    .padding(start = 14.dp, end = 14.dp, top = 2.dp, bottom = 7.dp),
                verticalArrangement = Arrangement.spacedBy(7.dp)
            ) {
                // Row 1: Mathematically centered Site Toggle aligned directly beneath the centered punch-hole
                Box(Modifier.fillMaxWidth().height(48.dp)) {
                    if (jumpHistory.isNotEmpty()) {
                        Box(
                            Modifier
                                .align(Alignment.CenterStart)
                                .size(48.dp)
                                .clip(CircleShape)
                                .clickable(onClickLabel = "返回上一画廊") { vm.popTagJump() }
                                .semantics { contentDescription = "返回上一画廊" },
                            contentAlignment = Alignment.Center
                        ) {
                            Box(
                                Modifier
                                    .size(38.dp)
                                    .clip(CircleShape)
                                    .background(colors.surfaceContainerHigh),
                                contentAlignment = Alignment.Center
                            ) {
                                Icon(
                                    Icons.AutoMirrored.Outlined.ArrowBack,
                                    contentDescription = null,
                                    tint = colors.onSurface,
                                    modifier = Modifier.size(20.dp)
                                )
                            }
                        }
                    } else {
                        Image(
                            painter = painterResource(R.drawable.ic_brand_cat),
                            contentDescription = "CatViewer",
                            modifier = Modifier
                                .align(Alignment.CenterStart)
                                .size(30.dp)
                                .clip(RoundedCornerShape(9.dp))
                        )
                    }
                    SegmentedControl(
                        items = Site.entries,
                        selected = prefs.site,
                        label = Site::label,
                        onSelect = { site ->
                            headerOffsetPx = 0f
                            vm.setSite(site)
                        },
                        icon = { if (it == Site.Private) Icons.Outlined.Lock else null },
                        height = 34.dp,
                        cornerRadius = 10.dp,
                        modifier = Modifier
                            .align(Alignment.Center)
                            .width(168.dp)
                    )
                    FilterIconAction(
                        activeCount = activeFilterCount,
                        onClick = { filters = true },
                        modifier = Modifier.align(Alignment.CenterEnd)
                    )
                }

                // Row 2: Slim 38dp Apple Search Pill
                AppleSearchPill(
                    query = state.request.query,
                    placeholder = "搜索标题、标签或粘贴链接",
                    onSubmit = { vm.search(it) },
                    modifier = Modifier.fillMaxWidth()
                )

                // Row 3: Spring-animated Apple Channel Segmented Control
                SegmentedControl(
                    items = browseChannels,
                    selected = state.request.channel,
                    label = Channel::label,
                    onSelect = { ch ->
                        headerOffsetPx = 0f
                        vm.channel(ch)
                    },
                    height = 34.dp,
                    cornerRadius = 10.dp,
                    modifier = Modifier.fillMaxWidth()
                )

                // Optional Row 4: Toplist period segmented bar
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

        // Seamless Punch-Hole Status Bar Cap:
        // Stays 100% opaque and matched to extra.glassSurface while the header is visible, then morphs to
        // solid background + a soft 14dp gradient fade below the cutout so scrolled covers never ghost or clash.
        val scrimProgress = ((collapseFraction - 0.60f) / 0.40f).coerceIn(0f, 1f)
        val topCapColor = lerp(extra.glassSurface.copy(alpha = 1f), colors.background, scrimProgress)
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
                    .background(topCapColor)
            )
            if (scrimProgress > 0.02f) {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .height(14.dp)
                        .background(
                            Brush.verticalGradient(
                                colors = listOf(
                                    colors.background.copy(alpha = 0.92f * scrimProgress),
                                    Color.Transparent
                                )
                            )
                        )
                )
            }
        }
    }

    if (filters) {
        BrowseFilterSheet(
            initialMask = state.request.exclude,
            initialQuery = state.request.query,
            switchesToLatest = state.request.channel !in setOf(Channel.Latest, Channel.Watched),
            onDismiss = { filters = false },
            onApply = { mask, updatedQuery ->
                filters = false
                vm.filter(mask, updatedQuery)
            }
        )
    }
}

@Composable
private fun FilterIconAction(activeCount: Int, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val active = activeCount > 0
    Box(
        modifier
            .size(48.dp)
            .clip(CircleShape)
            .clickable(onClick = onClick)
            .semantics {
                contentDescription = if (active) "分类筛选，已启用 $activeCount 项条件" else "分类筛选"
            },
        contentAlignment = Alignment.Center
    ) {
        Box(
            Modifier
                .size(38.dp)
                .clip(CircleShape)
                .background(if (active) colors.primaryContainer else Color.Transparent),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                Icons.Outlined.FilterList,
                contentDescription = null,
                tint = if (active) colors.primary else colors.onSurface,
                modifier = Modifier.size(21.dp)
            )
            if (active) {
                Box(
                    Modifier
                        .align(Alignment.TopEnd)
                        .padding(top = 7.dp, end = 7.dp)
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(colors.primary)
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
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
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.surfaceContainerLow
    ) {
        SyncSheetSystemBars()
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
                TextButton(onClick = {
                    val allBits = categories.fold(0) { acc, c -> acc or c.mask }
                    mask = mask xor allBits
                }) { Text("反选") }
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
                onClick = { onApply(mask, applyLanguageToken(initialQuery, lang)) },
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
    onDockVisibilityChange: (Boolean) -> Unit = {}
) {
    val shelfValue by vm.shelf.collectAsStateWithLifecycle()
    val shelf = enumOr(shelfValue, Shelf.Cloud)
    val entries by vm.library.collectAsStateWithLifecycle()
    val state by vm.cloud.collectAsStateWithLifecycle()
    val prefs by vm.preferences.collectAsStateWithLifecycle()
    val session by vm.session.collectAsStateWithLifecycle()
    var clearConfirm by rememberSaveable { mutableStateOf(false) }

    val localGrid = rememberLazyGridState()
    val cloudGrid = rememberLazyGridState()
    val historyCount = remember(entries) { entries.values.count { it.page > 0 } }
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
    val cloudUrl = state.result.value?.url?.toString()
    var lastCloudUrl by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(cloudUrl) {
        if (cloudUrl != null && lastCloudUrl != null && cloudUrl != lastCloudUrl) {
            cloudGrid.scrollToItem(0)
            latestDockCb(false)
        }
        if (cloudUrl != null) lastCloudUrl = cloudUrl
    }

    Column(Modifier.fillMaxSize().topSafePadding()) {
        Column(Modifier.fillMaxWidth().zIndex(2f).background(MaterialTheme.colorScheme.background)) {
            ScreenTitle("书库") {
                if (shelf == Shelf.History && historyCount > 0) {
                    GlyphButton(Icons.Outlined.DeleteOutline, "清空阅读历史", { clearConfirm = true })
                }
                GlyphButton(
                    icon = if (prefs.compactCatalog) Icons.Outlined.GridView else Icons.AutoMirrored.Outlined.ViewList,
                    label = if (prefs.compactCatalog) "切换为封面网格" else "切换为详细列表",
                    onClick = { vm.app.preferences.update { it.copy(compactCatalog = !it.compactCatalog) } }
                )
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
            var filteredGalleries by remember { mutableStateOf<List<Gallery>>(emptyList()) }
            LaunchedEffect(entries, shelf) {
                filteredGalleries = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
                    entries.values
                        .filter { entry -> if (shelf == Shelf.Local) entry.favorite else entry.page > 0 }
                        .sortedByDescending(Entry::timestamp)
                        .map(Entry::gallery)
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
            PullToRefreshBox(
                isRefreshing = state.pullRefreshing,
                onRefresh = { vm.updateCatalog(state.request, fresh = true, fromPull = true) },
                modifier = Modifier.weight(1f).fillMaxWidth().clipToBounds().nestedScroll(dockScroll)
            ) {
                GalleryGrid(
                    grid = cloudGrid,
                    items = state.result.value?.galleries.orEmpty(),
                    onOpen = vm::showDetail,
                    compact = prefs.compactCatalog,
                    topPad = 10.dp,
                    bottomPad = bottomPad,
                    loadingEmpty = state.result.value == null && state.result.busy,
                    pageFor = { entries[it.key]?.page ?: 0 },
                    top = {
                        full("cloud-form") {
                            AppleSearchPill(
                                query = state.request.query,
                                placeholder = "搜索云端收藏",
                                onSubmit = { vm.search(it, true) }
                            )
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
                    footer = { full("cloud-footer") { CatalogFooter(state, vm, true) } }
                )
            }
        }
    }

    if (clearConfirm) {
        AlertDialog(
            onDismissRequest = { clearConfirm = false },
            title = { Text("清空阅读历史？") },
            text = { Text("将清除所有阅读进度记录，不会影响本地收藏和已下载画廊。") },
            confirmButton = {
                TextButton(onClick = { clearConfirm = false; vm.clearHistory() }) {
                    Text("清空", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = { TextButton(onClick = { clearConfirm = false }) { Text("取消") } }
        )
    }
}

@Composable
private fun GalleryGrid(
    grid: LazyGridState,
    items: List<Gallery>,
    onOpen: (Gallery) -> Unit,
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
    LaunchedEffect(grid, items.size, compact, context) {
        snapshotFlow {
            val layout = grid.layoutInfo
            layout.visibleItemsInfo.lastOrNull { it.contentType == "gallery" }?.let { it.key to it.size }
        }.collectLatest { anchor ->
            delay(80)
            val (key, size) = anchor ?: return@collectLatest
            val width = if (compact) {
                (80 * context.resources.displayMetrics.density).toInt()
            } else size.width.coerceAtLeast(180)
            val list = currentItems
            val last = list.indexOfFirst { it.key == key }
            if (last < 0) return@collectLatest
            for (index in last + 1..minOf(list.lastIndex, last + 8)) {
                val cover = list[index].cover
                if (cover.isBlank()) continue
                context.imageLoader.enqueue(
                    ImageRequest.Builder(context)
                        .data(cover)
                        .size(width, (width / 0.73f).toInt())
                        .scale(Scale.FILL)
                        .precision(Precision.INEXACT)
                        .allowRgb565(true)
                        .memoryCachePolicy(CachePolicy.ENABLED)
                        .diskCachePolicy(CachePolicy.ENABLED)
                        .build()
                )
            }
        }
    }
    val skeletonAlpha = if (showSkeleton && items.isEmpty()) skeletonPulseAlpha() else 0.65f
    LazyVerticalGrid(
        columns = if (compact) GridCells.Adaptive(340.dp) else GridCells.Adaptive(154.dp),
        state = grid,
        modifier = Modifier.fillMaxSize().clipToBounds(),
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
            items(items, key = Gallery::key, contentType = { "gallery" }) { gallery ->
                if (compact) CompactGalleryCard(gallery, pageFor(gallery)) { onOpen(gallery) }
                else GalleryCell(gallery, pageFor(gallery)) { onOpen(gallery) }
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
private fun CompactGalleryCard(gallery: Gallery, page: Int, open: () -> Unit) {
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
            Cover(gallery.cover, Modifier.size(76.dp, 104.dp), radius = 10.dp) {
                if (gallery.pages > 0) {
                    CoverBadge("${gallery.pages}P", outerPadding = 4.dp, compact = true)
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Text(
                    gallery.title,
                    style = MaterialTheme.typography.titleMedium,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis
                )
                Row(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    if (gallery.categoryLabel.isNotBlank()) {
                        StatusPill(
                            text = gallery.categoryLabel,
                            containerColor = colors.surfaceContainer,
                            contentColor = colors.onSurface,
                            leadingDot = categoryColor(gallery.category)
                        )
                    }
                    if (gallery.languageLabel.isNotBlank()) {
                        StatusPill(
                            text = gallery.languageLabel,
                            containerColor = colors.surfaceContainer,
                            contentColor = colors.onSurfaceVariant
                        )
                    }
                }
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    val ratingVal = gallery.rating.takeIf { it.isNotBlank() && it != "0.0" }
                    if (ratingVal != null) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                            Icon(Icons.Filled.Star, contentDescription = null, tint = extra.star, modifier = Modifier.size(14.dp))
                            Text(
                                ratingVal,
                                style = MaterialTheme.typography.labelMedium.copy(fontFeatureSettings = "tnum"),
                                color = colors.onSurface
                            )
                        }
                    }
                    if (gallery.posted.isNotBlank()) {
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
                        LinearProgressIndicator(
                            progress = { (page.toFloat() / gallery.pages).coerceIn(0f, 1f) },
                            modifier = Modifier.weight(1f).height(3.5.dp).clip(RoundedCornerShape(99.dp)),
                            trackColor = colors.surfaceContainerHigh,
                            drawStopIndicator = {}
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
private fun GalleryCell(gallery: Gallery, page: Int, open: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current
    Column(
        Modifier
            .clip(RoundedCornerShape(12.dp))
            .clickable(onClickLabel = "打开画廊", onClick = open),
        verticalArrangement = Arrangement.spacedBy(5.dp)
    ) {
        Cover(gallery.cover, Modifier.fillMaxWidth().aspectRatio(0.73f), radius = 12.dp) {
            if (page > 0 && gallery.pages > 0) {
                Box(
                    Modifier
                        .align(Alignment.TopStart)
                        .padding(6.dp)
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
            if (gallery.pages > 0) {
                CoverBadge("${gallery.pages} 页")
            }
        }
        Text(
            gallery.title,
            style = MaterialTheme.typography.titleSmall,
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
            val ratingVal = gallery.rating.takeIf { it.isNotBlank() && it != "0.0" }
            if (ratingVal != null) {
                Icon(Icons.Filled.Star, contentDescription = null, tint = extra.star, modifier = Modifier.size(13.dp))
                Text(
                    ratingVal,
                    style = MaterialTheme.typography.labelMedium.copy(fontFeatureSettings = "tnum"),
                    color = colors.onSurfaceVariant
                )
            }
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
                LinearProgressIndicator(
                    progress = { (entry.page.toFloat() / entry.gallery.pages.coerceAtLeast(1)).coerceIn(0f, 1f) },
                    modifier = Modifier.fillMaxWidth().height(3.dp).clip(RoundedCornerShape(99.dp)),
                    trackColor = colors.surfaceContainerHigh,
                    drawStopIndicator = {}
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

/** Slim 38dp Apple iOS-style rounded search pill (no bloated 56dp Material TextField box). */
@Composable
private fun AppleSearchPill(
    query: String,
    placeholder: String,
    onSubmit: (String) -> Unit,
    modifier: Modifier = Modifier
) {
    var input by rememberSaveable(query) { mutableStateOf(query) }
    val focus = LocalFocusManager.current
    val colors = MaterialTheme.colorScheme

    Row(
        modifier
            .height(38.dp)
            .clip(RoundedCornerShape(19.dp))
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
    }
}

@Composable
private fun CatalogFooter(state: BrowseState, vm: ReaderViewModel, cloud: Boolean) {
    val data = state.result.value
    if (state.result.error != null) {
        StatePanel("加载失败", state.result.error, "重试", { vm.updateCatalog(state.request, fresh = true) })
    }
    if (data == null) {
        return
    }
    if (data.galleries.isEmpty() && state.result.error == null) {
        StatePanel("没有匹配的画廊", "试试其他搜索词或筛选条件。")
        return
    }
    var jump by rememberSaveable { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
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
            Row(
                Modifier.padding(horizontal = 4.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(2.dp)
            ) {
                PagerCircleButton(
                    icon = Icons.Outlined.FirstPage,
                    label = "首页",
                    enabled = state.index != 1 && !busy,
                    emphasized = false,
                    onClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        vm.moveCatalog(cloud, "first")
                    }
                )
                PagerCircleButton(
                    icon = Icons.AutoMirrored.Outlined.NavigateBefore,
                    label = "上一页",
                    enabled = data.previous != null && !busy,
                    emphasized = true,
                    onClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        vm.moveCatalog(cloud, "previous")
                    }
                )
                Surface(
                    onClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        jump = true
                    },
                    enabled = !busy,
                    shape = RoundedCornerShape(999.dp),
                    color = colors.primaryContainer.copy(alpha = 0.72f),
                    modifier = Modifier.padding(horizontal = 4.dp)
                ) {
                    Box(
                        Modifier.height(36.dp).padding(horizontal = 16.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            if (busy) {
                                CircularProgressIndicator(
                                    modifier = Modifier.size(13.dp),
                                    strokeWidth = 2.dp,
                                    color = colors.primary
                                )
                            }
                            Text(
                                if (state.index > 0) "第 ${state.index} 页" else "尾页",
                                style = MaterialTheme.typography.labelLarge.copy(
                                    fontWeight = FontWeight.SemiBold,
                                    fontFeatureSettings = "tnum"
                                ),
                                color = colors.primary
                            )
                        }
                    }
                }
                PagerCircleButton(
                    icon = Icons.AutoMirrored.Outlined.NavigateNext,
                    label = "下一页",
                    enabled = data.next != null && !busy,
                    emphasized = true,
                    onClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        vm.moveCatalog(cloud, "next")
                    }
                )
                PagerCircleButton(
                    icon = Icons.AutoMirrored.Outlined.LastPage,
                    label = "尾页",
                    enabled = data.last != null && !busy,
                    emphasized = false,
                    onClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        vm.moveCatalog(cloud, "last")
                    }
                )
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
    if (jump) {
        NumberDialog("跳转列表页", state.index.coerceAtLeast(1), null, { jump = false }) {
            jump = false
            vm.jumpCatalog(cloud, it)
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
    val visualSize = if (emphasized) 38.dp else 34.dp
    val bg = when {
        emphasized && enabled -> colors.surfaceContainer
        else -> Color.Transparent
    }
    val tint = when {
        !enabled -> colors.onSurface.copy(alpha = 0.26f)
        emphasized -> colors.onSurface
        else -> colors.onSurfaceVariant
    }
    Box(
        Modifier
            .size(48.dp)
            .clip(CircleShape)
            .clickable(enabled = enabled, onClickLabel = label, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center
    ) {
        Box(
            Modifier
                .size(visualSize)
                .clip(CircleShape)
                .background(bg),
            contentAlignment = Alignment.Center
        ) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(if (emphasized) 21.dp else 18.dp))
        }
    }
}

@Composable
fun NumberDialog(title: String, initial: Int, maximum: Int?, dismiss: () -> Unit, confirm: (Int) -> Unit) {
    var input by rememberSaveable { mutableStateOf(initial.toString()) }
    val value = input.toIntOrNull()?.takeIf { it in 1..(maximum ?: Int.MAX_VALUE) }
    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text(title, style = MaterialTheme.typography.titleLarge) },
        text = {
            OutlinedTextField(
                value = input,
                onValueChange = { s -> input = s.filter(Char::isDigit).take(9) },
                label = { Text("页码") },
                supportingText = maximum?.let { { Text("范围：1 – $it 页") } },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { value?.let(confirm) }),
                singleLine = true,
                shape = RoundedCornerShape(12.dp)
            )
        },
        confirmButton = { Button(onClick = { value?.let(confirm) }, enabled = value != null) { Text("跳转") } },
        dismissButton = { TextButton(onClick = dismiss) { Text("取消") } }
    )
}
