package org.ehviewer.mobile

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.rememberTransformableState
import androidx.compose.foundation.gestures.transformable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.NavigateBefore
import androidx.compose.material.icons.automirrored.outlined.NavigateNext
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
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
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.zIndex
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil.compose.AsyncImage
import coil.imageLoader
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import java.io.File

sealed interface ReaderKeyCommand {
    data class Step(val delta: Int) : ReaderKeyCommand
    data class HorizontalArrow(val left: Boolean) : ReaderKeyCommand
    data object ToggleControls : ReaderKeyCommand
    data object ReloadSpread : ReaderKeyCommand
}

private data class Jump(val page: Int, val sequence: Int = 0)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReaderScreen(
    request: ReaderRequest,
    vm: ReaderViewModel,
    snackbars: SnackbarHostState,
    keyEvents: Flow<ReaderKeyCommand>
) {
    val gallery = request.gallery
    val prefs by vm.preferences.collectAsStateWithLifecycle()
    val mode = prefs.mode
    val two = mode == ReadingMode.RightToLeft || mode == ReadingMode.LeftToRight
    val rtl = mode == ReadingMode.RightToLeft
    val total = gallery.pages.coerceAtLeast(1)
    val initialStart = request.start.coerceIn(1, total)
    var current by rememberSaveable(gallery.key) { mutableIntStateOf(initialStart) }
    var controls by rememberSaveable(gallery.key) { mutableStateOf(true) }
    var settingsSheet by rememberSaveable(gallery.key) { mutableStateOf(false) }
    var jumpDialog by rememberSaveable(gallery.key) { mutableStateOf(false) }
    var target by remember { mutableStateOf(Jump(initialStart)) }
    var visibleFile by remember { mutableStateOf<File?>(null) }
    var pendingSavePath by rememberSaveable(gallery.key) { mutableStateOf<String?>(null) }
    var backwards by remember { mutableStateOf(false) }

    val share = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val uri = result.data?.data
        val file = pendingSavePath?.let(::File)?.takeIf(File::isFile)
        pendingSavePath = null
        if (uri != null && file != null) vm.savePage(file, uri)
    }

    val stride = if (two) 2 else 1
    var pendingTarget by rememberSaveable(gallery.key) { mutableIntStateOf(initialStart) }
    val go: (Int) -> Unit = { page ->
        val clamped = page.coerceIn(1, total)
        pendingTarget = clamped
        target = Jump(clamped, target.sequence + 1)
    }
    val stepDelta: (Int) -> Unit = { dir ->
        readerStepDestination(pendingTarget, dir, total, stride)?.let(go)
    }
    val onVisible: (Int) -> Unit = { rawNext ->
        val next = rawNext.coerceIn(1, total)
        pendingTarget = next
        if (current != next) {
            backwards = next < current
            current = next
            visibleFile = null
        }
    }
    val reloadVisibleSpread: (ReaderPageWindow) -> Unit = { win ->
        val spreadIdx = readerSpreadIndex(current, total, stride)
        readerSpreadPages(spreadIdx, total, stride, rtl = false).forEach { p ->
            win.retry(p, reload = true)
        }
    }

    val view = LocalView.current
    val context = LocalContext.current
    DisposableEffect(view, controls) {
        val window = context.findActivity()?.window
        val controller = window?.let { WindowCompat.getInsetsController(it, view) }
        if (controller != null) {
            controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            if (controls) controller.show(WindowInsetsCompat.Type.systemBars())
            else controller.hide(WindowInsetsCompat.Type.systemBars())
        }
        onDispose {}
    }
    DisposableEffect(view) {
        onDispose {
            val window = context.findActivity()?.window
            window?.let { WindowCompat.getInsetsController(it, view).show(WindowInsetsCompat.Type.systemBars()) }
        }
    }

    val scope = rememberCoroutineScope()
    val images = remember(request, prefs.quality, context) {
        ReaderPageWindow(context, vm.app.repository, context.imageLoader, scope, request, prefs.quality)
    }
    val readyCount by images.readyCount
    DisposableEffect(images) { onDispose { images.dispose() } }

    val latestStep by rememberUpdatedState(stepDelta)
    val latestRtl by rememberUpdatedState(rtl)
    val latestReload by rememberUpdatedState { if (!request.offline) reloadVisibleSpread(images) }
    LaunchedEffect(keyEvents) {
        keyEvents.collect { cmd ->
            when (cmd) {
                is ReaderKeyCommand.Step -> latestStep(cmd.delta)
                is ReaderKeyCommand.HorizontalArrow -> {
                    val dir = if (cmd.left) (if (latestRtl) 1 else -1) else (if (latestRtl) -1 else 1)
                    latestStep(dir)
                }
                ReaderKeyCommand.ToggleControls -> controls = !controls
                ReaderKeyCommand.ReloadSpread -> latestReload()
            }
        }
    }

    val layerInsets = WindowInsets.safeDrawing
    val density = LocalDensity.current
    val animMs = if (android.animation.ValueAnimator.areAnimatorsEnabled()) 180 else 0
    val colors = MaterialTheme.colorScheme
    val rc = LocalReaderColors.current

    BoxWithConstraints(Modifier.fillMaxSize().background(rc.canvas)) {
        val scroll = mode == ReadingMode.Scroll
        val decode = with(density) {
            val width = (maxWidth.roundToPx() / stride).coerceIn(1, 1920)
            val height = if (scroll) 7168 else maxHeight.roundToPx().coerceIn(1, 2800)
            PageDecodeSize(width, height, if (scroll) Fit.Screen else prefs.fit)
        }
        LaunchedEffect(images, current, stride, prefs.prefetch, backwards, decode) {
            images.update(current, stride, prefs.prefetch, backwards, decode)
        }
        key(mode) {
            val initial = current.coerceIn(1, total)
            val initialJumpSequence = remember { target.sequence }
            if (mode == ReadingMode.Scroll) {
                val list = rememberLazyListState(initialFirstVisibleItemIndex = (initial - 1).coerceIn(0, total - 1))
                LaunchedEffect(target.sequence) {
                    if (target.sequence != initialJumpSequence) {
                        val destIndex = (target.page - 1).coerceIn(0, total - 1)
                        onVisible(target.page)
                        if (list.firstVisibleItemIndex != destIndex) {
                            list.scrollToItem(destIndex)
                        }
                    }
                }
                LaunchedEffect(list, total) {
                    snapshotFlow {
                        val info = list.layoutInfo
                        val lastVisible = info.visibleItemsInfo.lastOrNull()?.index
                        if (!list.canScrollForward && lastVisible == total - 1) total
                        else (list.firstVisibleItemIndex + 1).coerceIn(1, total)
                    }.collect { onVisible(it) }
                }
                LazyColumn(
                    state = list,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = WindowInsets.displayCutout.only(WindowInsetsSides.Horizontal).asPaddingValues(),
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    items(total, key = { it + 1 }) { position ->
                        val number = position + 1
                        PageImage(
                            number = number,
                            images = images,
                            decode = decode,
                            active = current == number,
                            modifier = Modifier.fillMaxWidth(),
                            scrolling = true,
                            tapZoneEnabled = false,
                            onToggleControls = { controls = !controls },
                            onTapLeft = {},
                            onTapRight = {},
                            onDisplayed = {
                                if (current == number) {
                                    visibleFile = it
                                    vm.recordPage(gallery, number)
                                }
                            }
                        )
                    }
                }
            } else {
                val pageCount = readerSpreadCount(total, stride)
                val pager = rememberPagerState(initialPage = readerSpreadIndex(initial, total, stride)) { pageCount }
                val pageTurn = prefs.pageTurn
                LaunchedEffect(target.sequence) {
                    val index = readerSpreadIndex(target.page, total, stride)
                    if (target.sequence != initialJumpSequence) {
                        images.present(target.page)
                        try {
                            if (pager.currentPage != index) {
                                val animateSingle = pageTurn != PageTurnStyle.None &&
                                    kotlin.math.abs(index - pager.currentPage) == 1 &&
                                    android.animation.ValueAnimator.areAnimatorsEnabled()
                                if (animateSingle) {
                                    val durationMs = if (pageTurn == PageTurnStyle.Curl) 245 else 200
                                    pager.animateScrollToPage(
                                        index,
                                        animationSpec = tween(durationMs, easing = FastOutSlowInEasing)
                                    )
                                } else {
                                    pager.scrollToPage(index)
                                }
                            }
                        } finally {
                            onVisible(target.page)
                        }
                    }
                }
                LaunchedEffect(pager, total, stride) {
                    snapshotFlow { pager.currentPage }.collect { index ->
                        val spreadPages = readerSpreadPages(index, total, stride, rtl = false)
                        val first = spreadPages.first()
                        val last = spreadPages.last()
                        if (current !in first..last) onVisible(first)
                    }
                }
                HorizontalPager(
                    state = pager,
                    reverseLayout = rtl,
                    modifier = Modifier.fillMaxSize(),
                    beyondViewportPageCount = 2
                ) { index ->
                    val ordered = readerSpreadPages(index, total, stride, rtl)
                    val transitionModifier = when (pageTurn) {
                        PageTurnStyle.Curl -> Modifier
                            .zIndex(-index.toFloat())
                            .graphicsLayer {
                                val rawOffset = pager.getOffsetDistanceInPages(index)
                                cameraDistance = 16f * this.density
                                when {
                                    // Hide offscreen beyondViewport pages completely so page N+2 never bleeds onto screen!
                                    rawOffset <= -1f || rawOffset >= 1f -> {
                                        alpha = 0f
                                        translationX = 0f
                                        rotationY = 0f
                                    }
                                    rawOffset < 0f -> {
                                        val progress = -rawOffset
                                        translationX = if (rtl) -progress * size.width else progress * size.width
                                        transformOrigin = TransformOrigin(if (rtl) 1f else 0f, 0.5f)
                                        rotationY = if (rtl) progress * 88f else -progress * 88f
                                        alpha = if (progress > 0.86f) ((1f - progress) / 0.14f).coerceIn(0f, 1f) else 1f
                                    }
                                    rawOffset > 0f -> {
                                        translationX = if (rtl) rawOffset * size.width else -rawOffset * size.width
                                        rotationY = 0f
                                        alpha = 1f
                                    }
                                    else -> {
                                        translationX = 0f
                                        rotationY = 0f
                                        alpha = 1f
                                    }
                                }
                            }
                            .drawWithContent {
                                drawContent()
                                val rawOffset = pager.getOffsetDistanceInPages(index)
                                if (rawOffset > 0.001f && rawOffset < 1f) {
                                    // Soft shadow cast by the curling upper page onto the revealed page underneath
                                    val shadowAlpha = (rawOffset * 0.40f).coerceIn(0f, 0.40f)
                                    val edgeColors = if (rtl) {
                                        listOf(Color.Black.copy(alpha = shadowAlpha * 0.30f), Color.Black.copy(alpha = shadowAlpha))
                                    } else {
                                        listOf(Color.Black.copy(alpha = shadowAlpha), Color.Black.copy(alpha = shadowAlpha * 0.30f))
                                    }
                                    drawRect(Brush.horizontalGradient(edgeColors))
                                } else if (rawOffset < -0.001f && rawOffset > -1f) {
                                    // Subtle paper-fold shading near the lifted turning edge
                                    val foldAlpha = (-rawOffset * 0.22f).coerceIn(0f, 0.22f)
                                    val foldColors = if (rtl) {
                                        listOf(Color.Black.copy(alpha = foldAlpha), Color.Transparent)
                                    } else {
                                        listOf(Color.Transparent, Color.Black.copy(alpha = foldAlpha))
                                    }
                                    drawRect(Brush.horizontalGradient(foldColors))
                                }
                            }
                        PageTurnStyle.Cover -> Modifier
                            .zIndex(-index.toFloat())
                            .graphicsLayer {
                                val rawOffset = pager.getOffsetDistanceInPages(index)
                                when {
                                    // Hide offscreen beyondViewport pages so page N+2 never bleeds over page N+1!
                                    rawOffset <= -1f || rawOffset >= 1f -> {
                                        alpha = 0f
                                        translationX = 0f
                                        scaleX = 1f
                                        scaleY = 1f
                                    }
                                    rawOffset > 0f -> {
                                        translationX = if (rtl) rawOffset * size.width else -rawOffset * size.width
                                        val scale = 1f - 0.03f * rawOffset
                                        scaleX = scale
                                        scaleY = scale
                                        alpha = 1f
                                    }
                                    else -> {
                                        translationX = 0f
                                        scaleX = 1f
                                        scaleY = 1f
                                        alpha = 1f
                                    }
                                }
                            }
                            .drawWithContent {
                                drawContent()
                                val rawOffset = pager.getOffsetDistanceInPages(index)
                                if (rawOffset > 0.001f && rawOffset < 1f) {
                                    drawRect(Color.Black.copy(alpha = (rawOffset * 0.22f).coerceIn(0f, 0.22f)))
                                }
                            }
                        PageTurnStyle.Slide, PageTurnStyle.None -> Modifier
                    }
                    // transitionModifier MUST precede .background(rc.canvas) so the canvas rotates/slides with the page!
                    Row(
                        Modifier
                            .fillMaxSize()
                            .then(transitionModifier)
                            .background(rc.canvas),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        ordered.forEachIndexed { slotIndex, number ->
                            PageImage(
                                number = number,
                                images = images,
                                decode = decode,
                                active = current == number,
                                modifier = Modifier.weight(1f).fillMaxHeight(),
                                scrolling = false,
                                tapZoneEnabled = prefs.tapZoneFlip,
                                slotIndex = slotIndex,
                                slotCount = ordered.size,
                                onToggleControls = { controls = !controls },
                                onTapLeft = { stepDelta(if (rtl) 1 else -1) },
                                onTapRight = { stepDelta(if (rtl) -1 else 1) },
                                onDisplayed = {
                                    if (current == number) {
                                        visibleFile = it
                                        vm.recordPage(gallery, number)
                                    }
                                }
                            )
                        }
                    }
                }
            }
        }

        // Minimal ambient page indicator when HUD is hidden
        AnimatedVisibility(
            visible = !controls && prefs.showReaderStatus,
            enter = fadeIn(tween(animMs)),
            exit = fadeOut(tween(animMs)),
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .windowInsetsPadding(layerInsets)
                .padding(horizontal = 14.dp, vertical = 10.dp)
        ) {
            Surface(
                shape = RoundedCornerShape(999.dp),
                color = rc.statusBg,
                border = BorderStroke(0.5.dp, rc.controlBorder)
            ) {
                Text(
                    "$current / $total",
                    style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                    color = colors.onSurface.copy(alpha = 0.88f),
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp)
                )
            }
        }

        // Top Floating Control Capsule
        AnimatedVisibility(
            visible = controls,
            enter = fadeIn(tween(animMs)) + slideInVertically(tween(animMs)) { -it / 2 },
            exit = fadeOut(tween(animMs)) + slideOutVertically(tween(animMs)) { -it / 2 },
            modifier = Modifier
                .align(Alignment.TopCenter)
                .widthIn(max = 680.dp)
                .fillMaxWidth()
                .windowInsetsPadding(layerInsets)
                .padding(horizontal = 12.dp, vertical = 8.dp)
        ) {
            Surface(
                shape = RoundedCornerShape(16.dp),
                color = rc.controls,
                contentColor = colors.onSurface,
                border = BorderStroke(0.5.dp, rc.controlBorder),
                shadowElevation = 4.dp
            ) {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    ReaderIcon(Icons.AutoMirrored.Outlined.ArrowBack, "退出阅读", vm::closeReader)
                    Column(Modifier.weight(1f).padding(horizontal = 4.dp)) {
                        Text(
                            gallery.title,
                            style = MaterialTheme.typography.titleSmall,
                            color = colors.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        val turnSuffix = if (mode == ReadingMode.Scroll) "" else " · ${prefs.pageTurn.label}"
                        Text(
                            "${mode.shortLabel}$turnSuffix · ${prefs.quality.label}",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.onSurfaceVariant,
                            maxLines = 1
                        )
                    }
                    if (!request.offline) {
                        ReaderIcon(Icons.Outlined.Refresh, "换线重载本页", { reloadVisibleSpread(images) })
                    }
                    ReaderIcon(Icons.Outlined.Tune, "阅读设置", { settingsSheet = true })
                }
            }
        }

        // Bottom Floating Scrubber Capsule
        AnimatedVisibility(
            visible = controls,
            enter = fadeIn(tween(animMs)) + slideInVertically(tween(animMs)) { it / 2 },
            exit = fadeOut(tween(animMs)) + slideOutVertically(tween(animMs)) { it / 2 },
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .widthIn(max = 640.dp)
                .fillMaxWidth()
                .windowInsetsPadding(layerInsets)
                .padding(horizontal = 12.dp, vertical = 8.dp)
        ) {
            ReaderFooter(
                current = current,
                total = total,
                stride = stride,
                rtl = rtl,
                readyCount = readyCount,
                go = go,
                openJump = { jumpDialog = true }
            )
        }

        SnackbarHost(snackbars, Modifier.align(Alignment.Center))
    }

    if (jumpDialog) {
        NumberDialog("跳转阅读页", current, total, { jumpDialog = false }) {
            jumpDialog = false
            go(it)
        }
    }

    if (settingsSheet) {
        val readerSheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(
            onDismissRequest = { settingsSheet = false },
            sheetState = readerSheetState,
            containerColor = MaterialTheme.colorScheme.surfaceContainerLow
        ) {
            SyncSheetSystemBars()
            val store = vm.app.preferences
            Column(
                Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 6.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                Text("阅读设置", style = MaterialTheme.typography.titleLarge)

                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("阅读方向与布局", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    SegmentedControl(
                        items = ReadingMode.entries,
                        selected = prefs.mode,
                        label = ReadingMode::shortLabel,
                        onSelect = { m -> store.update { it.copy(mode = m) } }
                    )
                }

                if (prefs.mode != ReadingMode.Scroll) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("翻页效果", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        SegmentedControl(
                            items = PageTurnStyle.entries,
                            selected = prefs.pageTurn,
                            label = PageTurnStyle::label,
                            onSelect = { style -> store.update { it.copy(pageTurn = style) } }
                        )
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("画面适配", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        SegmentedControl(
                            items = Fit.entries,
                            selected = prefs.fit,
                            label = Fit::label,
                            onSelect = { f -> store.update { it.copy(fit = f) } }
                        )
                    }
                }

                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("图片质量", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    SegmentedControl(
                        items = PictureQuality.entries,
                        selected = prefs.quality,
                        label = PictureQuality::label,
                        onSelect = { q -> store.update { it.copy(quality = q) } }
                    )
                    Text(
                        prefs.quality.subtitle,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }

                InsetGroup {
                    InsetRow(
                        title = "点击屏幕左右边缘翻页",
                        subtitle = "轻点中央区域呼出或隐藏控制栏",
                        trailing = {
                            Switch(
                                checked = prefs.tapZoneFlip,
                                onCheckedChange = { on -> store.update { it.copy(tapZoneFlip = on) } }
                            )
                        }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "音量键翻页",
                        trailing = {
                            Switch(
                                checked = prefs.volumeKeyFlip,
                                onCheckedChange = { on -> store.update { it.copy(volumeKeyFlip = on) } }
                            )
                        }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "隐藏控制栏时显示角标页码",
                        trailing = {
                            Switch(
                                checked = prefs.showReaderStatus,
                                onCheckedChange = { on -> store.update { it.copy(showReaderStatus = on) } }
                            )
                        }
                    )
                }

                HorizontalDivider(thickness = 0.75.dp, color = LocalEhColors.current.hairline)

                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(
                        onClick = {
                            settingsSheet = false
                            reloadVisibleSpread(images)
                        },
                        enabled = !request.offline,
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.weight(1f)
                    ) {
                        Icon(Icons.Outlined.Refresh, contentDescription = null, modifier = Modifier.size(17.dp))
                        Gap(6.dp)
                        Text("换线重载")
                    }
                    OutlinedButton(
                        onClick = {
                            settingsSheet = false
                            val file = visibleFile ?: return@OutlinedButton
                            val extension = fileExtension(file) ?: "jpg"
                            pendingSavePath = file.path
                            val mime = if (extension == "jpg") "image/jpeg" else "image/$extension"
                            val intent = android.content.Intent(android.content.Intent.ACTION_CREATE_DOCUMENT)
                                .setType(mime).addCategory(android.content.Intent.CATEGORY_OPENABLE)
                                .putExtra(android.content.Intent.EXTRA_TITLE, "${safeName(gallery.title)}-$current.$extension")
                            share.launch(intent)
                        },
                        enabled = visibleFile != null,
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.weight(1f)
                    ) {
                        Icon(Icons.Outlined.Download, contentDescription = null, modifier = Modifier.size(17.dp))
                        Gap(6.dp)
                        Text("保存本页")
                    }
                }
                Spacer(Modifier.height(10.dp))
            }
        }
    }
}

@Composable
private fun ReaderIcon(icon: ImageVector, description: String, action: () -> Unit, enabled: Boolean = true) {
    val onSurface = MaterialTheme.colorScheme.onSurface
    IconButton(onClick = action, enabled = enabled, modifier = Modifier.size(48.dp)) {
        Icon(
            icon,
            contentDescription = description,
            tint = if (enabled) onSurface else onSurface.copy(alpha = 0.34f)
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ReaderFooter(
    current: Int,
    total: Int,
    stride: Int,
    rtl: Boolean,
    readyCount: Int,
    go: (Int) -> Unit,
    openJump: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val rc = LocalReaderColors.current
    var drag by remember(current, rtl, total) { mutableStateOf<Float?>(null) }
    val groupStart = ((current.coerceIn(1, total) - 1) / stride) * stride + 1
    val back = groupStart - stride
    val forward = groupStart + stride
    val sliderColors = SliderDefaults.colors(
        thumbColor = colors.primary,
        activeTrackColor = colors.primary,
        inactiveTrackColor = rc.track
    )
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = rc.controls,
        contentColor = colors.onSurface,
        border = BorderStroke(0.5.dp, rc.controlBorder),
        shadowElevation = 4.dp
    ) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp)) {
            if (total > 1) {
                CompositionLocalProvider(
                    LocalLayoutDirection provides if (rtl) LayoutDirection.Rtl else LayoutDirection.Ltr
                ) {
                    Slider(
                        value = (drag ?: current.toFloat()).coerceIn(1f, total.toFloat()),
                        onValueChange = { drag = it },
                        onValueChangeFinished = { drag?.let { go(kotlin.math.round(it).toInt()) }; drag = null },
                        valueRange = 1f..total.toFloat(),
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 10.dp)
                            .semantics { contentDescription = "阅读进度" },
                        colors = sliderColors,
                        track = { value ->
                            SliderDefaults.Track(
                                sliderState = value,
                                modifier = Modifier.height(4.dp),
                                colors = sliderColors,
                                drawStopIndicator = null
                            )
                        }
                    )
                }
            }
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                ReaderIcon(
                    Icons.AutoMirrored.Outlined.NavigateBefore,
                    if (rtl) "下一页" else "上一页",
                    { go(if (rtl) forward else back) },
                    if (rtl) forward <= total else back > 0
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    TextButton(onClick = openJump) {
                        Text(
                            "${drag?.let { kotlin.math.round(it).toInt() } ?: current} / $total",
                            color = colors.onSurface,
                            style = MaterialTheme.typography.labelLarge.copy(
                                fontWeight = FontWeight.SemiBold,
                                fontFeatureSettings = "tnum"
                            )
                        )
                    }
                    if (readyCount > 0) {
                        Row(
                            Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(rc.pillBg)
                                .padding(horizontal = 8.dp, vertical = 3.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp)
                        ) {
                            Box(
                                Modifier
                                    .size(6.dp)
                                    .clip(CircleShape)
                                    .background(if (readyCount >= 3) rc.readyDot else colors.primary)
                            )
                            Text(
                                "已预载 $readyCount",
                                style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                                color = colors.onSurfaceVariant
                            )
                        }
                    }
                }
                ReaderIcon(
                    Icons.AutoMirrored.Outlined.NavigateNext,
                    if (rtl) "上一页" else "下一页",
                    { go(if (rtl) back else forward) },
                    if (rtl) back > 0 else forward <= total
                )
            }
        }
    }
}

private fun clampZoomOffset(raw: Offset, zoom: Float, size: IntSize): Offset {
    if (zoom <= 1.02f || size.width <= 0 || size.height <= 0) return Offset.Zero
    val maxX = (size.width * (zoom - 1f) / 2f).coerceAtLeast(0f)
    val maxY = (size.height * (zoom - 1f) / 2f).coerceAtLeast(0f)
    return Offset(raw.x.coerceIn(-maxX, maxX), raw.y.coerceIn(-maxY, maxY))
}

@Composable
private fun PageImage(
    number: Int,
    images: ReaderPageWindow,
    decode: PageDecodeSize,
    active: Boolean,
    modifier: Modifier,
    scrolling: Boolean,
    tapZoneEnabled: Boolean,
    slotIndex: Int = 0,
    slotCount: Int = 1,
    onToggleControls: () -> Unit,
    onTapLeft: () -> Unit,
    onTapRight: () -> Unit,
    onDisplayed: (File) -> Unit
) {
    val context = LocalContext.current
    val load by remember(images, number) { images.observe(number) }
    val file = load.value
    var displayed by remember(file, decode) { mutableStateOf(false) }
    var targetZoom by remember(number) { mutableFloatStateOf(1f) }
    var pinchActive by remember(number) { mutableStateOf(false) }
    var offset by remember(number) { mutableStateOf(Offset.Zero) }
    var boxSize by remember(number) { mutableStateOf(IntSize.Zero) }

    val zoomAnimMs = if (pinchActive || !android.animation.ValueAnimator.areAnimatorsEnabled()) 0 else 180
    val animatedZoom by animateFloatAsState(targetValue = targetZoom, animationSpec = tween(zoomAnimMs), label = "page-zoom")
    val animatedX by animateFloatAsState(targetValue = offset.x, animationSpec = tween(zoomAnimMs), label = "page-x")
    val animatedY by animateFloatAsState(targetValue = offset.y, animationSpec = tween(zoomAnimMs), label = "page-y")
    val effectiveZoom = if (pinchActive) targetZoom else animatedZoom
    val effectiveX = if (pinchActive) offset.x else animatedX
    val effectiveY = if (pinchActive) offset.y else animatedY

    val currentToggle by rememberUpdatedState(onToggleControls)
    val currentLeft by rememberUpdatedState(onTapLeft)
    val currentRight by rememberUpdatedState(onTapRight)
    val currentZone by rememberUpdatedState(tapZoneEnabled)
    val currentSlotIndex by rememberUpdatedState(slotIndex)
    val currentSlotCount by rememberUpdatedState(slotCount)
    val report by rememberUpdatedState(onDisplayed)
    val tapScope = rememberCoroutineScope()
    val doubleTapMaxDistPx = with(LocalDensity.current) { 56.dp.toPx() }
    var lastCenterTapMs by remember(number) { mutableLongStateOf(0L) }
    var lastCenterTapPos by remember(number) { mutableStateOf(Offset.Zero) }
    var pendingCenterTapJob by remember(number) { mutableStateOf<Job?>(null) }

    val transform = rememberTransformableState { scale, pan, _ ->
        pinchActive = true
        val next = (targetZoom * scale).coerceIn(1f, 5f)
        targetZoom = next
        offset = clampZoomOffset(offset + pan, next, boxSize)
    }
    LaunchedEffect(transform.isTransformInProgress) {
        if (!transform.isTransformInProgress) pinchActive = false
    }

    DisposableEffect(images, number) {
        images.mount(number)
        onDispose {
            pendingCenterTapJob?.cancel()
            pendingCenterTapJob = null
            images.unmount(number)
        }
    }
    LaunchedEffect(active) {
        if (!active && (targetZoom > 1.01f || offset != Offset.Zero)) {
            pinchActive = false
            targetZoom = 1f
            offset = Offset.Zero
        }
    }
    LaunchedEffect(displayed, file, active) {
        if (displayed && active && file != null) report(file.file)
    }

    val aspect = if (scrolling) Modifier.aspectRatio(file?.aspect?.coerceIn(0.06f, 4f) ?: 0.72f) else Modifier
    Box(
        modifier
            .then(aspect)
            .onSizeChanged { measured ->
                boxSize = measured
                offset = clampZoomOffset(offset, targetZoom, measured)
            }
            .clipToBounds()
            .semantics {
                contentDescription = "第 $number 页"
                onClick("显示或隐藏阅读控制") { currentToggle(); true }
            }
            .pointerInput(number, scrolling) {
                // Use onTap ONLY (without onDoubleTap) so left/right edge flips fire with 0ms delay!
                detectTapGestures(
                    onTap = { pos ->
                        if (!scrolling && currentZone && targetZoom <= 1.02f && size.width > 0) {
                            val totalWidth = size.width.toFloat() * currentSlotCount.coerceAtLeast(1)
                            val ratio = (currentSlotIndex * size.width.toFloat() + pos.x) / totalWidth
                            if (ratio < 0.28f) {
                                pendingCenterTapJob?.cancel()
                                pendingCenterTapJob = null
                                lastCenterTapMs = 0L
                                currentLeft()
                                return@detectTapGestures
                            } else if (ratio > 0.72f) {
                                pendingCenterTapJob?.cancel()
                                pendingCenterTapJob = null
                                lastCenterTapMs = 0L
                                currentRight()
                                return@detectTapGestures
                            }
                        }
                        if (scrolling) {
                            currentToggle()
                            return@detectTapGestures
                        }
                        val nowMs = android.os.SystemClock.uptimeMillis()
                        val dist = (pos - lastCenterTapPos).getDistance()
                        if (nowMs - lastCenterTapMs <= 230L && dist <= doubleTapMaxDistPx) {
                            pendingCenterTapJob?.cancel()
                            pendingCenterTapJob = null
                            lastCenterTapMs = 0L
                            pinchActive = false
                            if (targetZoom > 1.05f) {
                                targetZoom = 1f
                                offset = Offset.Zero
                            } else {
                                val zoomTo = 2.4f
                                val cx = size.width / 2f
                                val cy = size.height / 2f
                                targetZoom = zoomTo
                                offset = clampZoomOffset(
                                    Offset((cx - pos.x) * (zoomTo - 1f), (cy - pos.y) * (zoomTo - 1f)),
                                    zoomTo,
                                    size
                                )
                            }
                        } else {
                            lastCenterTapMs = nowMs
                            lastCenterTapPos = pos
                            pendingCenterTapJob?.cancel()
                            pendingCenterTapJob = tapScope.launch {
                                delay(215L)
                                currentToggle()
                            }
                        }
                    }
                )
            }
            .then(if (scrolling) Modifier else Modifier.transformable(transform, canPan = { targetZoom > 1.02f })),
        contentAlignment = Alignment.Center
    ) {
        if (file != null) {
            val model = remember(file, decode, context) { decode.request(context, file) }
            AsyncImage(
                model = model,
                contentDescription = null,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        val z = effectiveZoom
                        scaleX = z
                        scaleY = z
                        val maxX = (size.width * (z - 1f) / 2f).coerceAtLeast(0f)
                        val maxY = (size.height * (z - 1f) / 2f).coerceAtLeast(0f)
                        translationX = if (z <= 1.01f) 0f else effectiveX.coerceIn(-maxX, maxX)
                        translationY = if (z <= 1.01f) 0f else effectiveY.coerceIn(-maxY, maxY)
                    },
                contentScale = when {
                    scrolling -> ContentScale.FillWidth
                    decode.fit == Fit.Width -> ContentScale.FillWidth
                    decode.fit == Fit.Actual -> ContentScale.None
                    else -> ContentScale.Fit
                },
                onSuccess = { displayed = true },
                onError = { images.decodeFailed(number, file) }
            )
        }
        val colors = MaterialTheme.colorScheme
        val rc = LocalReaderColors.current
        if (load.busy && file == null) {
            var delayed by remember { mutableStateOf(false) }
            LaunchedEffect(Unit) { kotlinx.coroutines.delay(140); delayed = true }
            if (delayed) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    CircularProgressIndicator(Modifier.size(26.dp), color = colors.primary, strokeWidth = 2.5.dp)
                    Text(
                        "第 $number 页",
                        style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                        color = colors.onSurfaceVariant
                    )
                }
            }
        }
        if (load.error != null) {
            Surface(
                color = rc.controls,
                contentColor = colors.onSurface,
                shape = RoundedCornerShape(14.dp),
                border = BorderStroke(0.5.dp, rc.controlBorder),
                modifier = Modifier.padding(20.dp)
            ) {
                Column(
                    Modifier.padding(horizontal = 18.dp, vertical = 14.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Text(load.error.orEmpty(), style = MaterialTheme.typography.bodyMedium)
                    TextButton(onClick = {
                        images.retry(number, reload = true)
                    }) {
                        Text("换线重试", color = colors.primary)
                    }
                }
            }
        }
    }
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}
