package org.ehviewer.mobile

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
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
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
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
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

sealed interface ReaderKeyCommand {
    data class Step(val delta: Int) : ReaderKeyCommand
    data class HorizontalArrow(val left: Boolean) : ReaderKeyCommand
    data object ToggleControls : ReaderKeyCommand
    data object ReloadSpread : ReaderKeyCommand
}

private data class Jump(val page: Int, val sequence: Int = 0)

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
    DisposableEffect(images) {
        onDispose {
            images.dispose()
            vm.app.library.flushNow()
        }
    }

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
        LaunchedEffect(images, current, stride, prefs.prefetch, backwards, decode, scroll) {
            images.update(current, stride, prefs.prefetch, backwards, decode, scrolling = scroll)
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
                            onToggleControls = { controls = !controls },
                            onDisplayed = {
                                if (current == number) {
                                    visibleFile = it
                                    vm.recordPage(gallery, number)
                                }
                            }
                        )
                    }
                }
            } else if (prefs.pageTurn == PageTurnStyle.Slide) {
                val pageCount = readerSpreadCount(total, stride)
                val pager = rememberPagerState(initialPage = readerSpreadIndex(initial, total, stride)) { pageCount }
                LaunchedEffect(target.sequence) {
                    val index = readerSpreadIndex(target.page, total, stride)
                    if (target.sequence != initialJumpSequence) {
                        images.present(target.page)
                        try {
                            if (pager.currentPage != index) {
                                val animateSingle =
                                    kotlin.math.abs(index - pager.currentPage) == 1 &&
                                        android.animation.ValueAnimator.areAnimatorsEnabled()
                                if (animateSingle) {
                                    pager.animateScrollToPage(
                                        index,
                                        animationSpec = tween(200, easing = FastOutSlowInEasing)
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
                    Row(
                        Modifier
                            .fillMaxSize()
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
            } else {
                DeterministicPageTurnCanvas(
                    pageTurn = prefs.pageTurn,
                    total = total,
                    stride = stride,
                    rtl = rtl,
                    initialPage = initial,
                    current = current,
                    target = target,
                    initialJumpSequence = initialJumpSequence,
                    images = images,
                    decode = decode,
                    tapZoneEnabled = prefs.tapZoneFlip,
                    canvasColor = rc.canvas,
                    onVisible = onVisible,
                    onToggleControls = { controls = !controls },
                    onStepDelta = stepDelta,
                    onDisplayed = { number, file ->
                        if (current == number) {
                            visibleFile = file
                            vm.recordPage(gallery, number)
                        }
                    }
                )
            }
        }

        // Interactive ambient page badge when HUD is hidden (tapping opens page jump dialog)
        AnimatedVisibility(
            visible = !controls && prefs.showReaderStatus,
            enter = fadeIn(tween(animMs)),
            exit = fadeOut(tween(animMs)),
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .windowInsetsPadding(WindowInsets.displayCutout)
                .navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 14.dp)
        ) {
            Surface(
                onClick = { jumpDialog = true },
                shape = RoundedCornerShape(999.dp),
                color = rc.statusBg,
                border = BorderStroke(0.5.dp, rc.controlBorder),
                shadowElevation = 2.dp
            ) {
                Text(
                    "$current / $total",
                    style = MaterialTheme.typography.labelMedium.copy(fontFeatureSettings = "tnum"),
                    color = colors.onSurface.copy(alpha = 0.92f),
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp)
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
                readyCountState = images.readyCount,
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
        AppBottomSheet(onDismiss = { settingsSheet = false }) {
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

                SegmentedSetting(
                    title = "阅读方向与布局",
                    items = ReadingMode.entries,
                    selected = prefs.mode,
                    label = ReadingMode::shortLabel,
                    onSelect = { m -> store.update { it.copy(mode = m) } }
                )

                if (prefs.mode != ReadingMode.Scroll) {
                    SegmentedSetting(
                        title = "翻页效果",
                        items = PageTurnStyle.entries,
                        selected = prefs.pageTurn,
                        label = PageTurnStyle::label,
                        onSelect = { style -> store.update { it.copy(pageTurn = style) } }
                    )
                    SegmentedSetting(
                        title = "画面适配",
                        items = Fit.entries,
                        selected = prefs.fit,
                        label = Fit::label,
                        onSelect = { f -> store.update { it.copy(fit = f) } }
                    )
                }

                SegmentedSetting(
                    title = "图片质量",
                    items = PictureQuality.entries,
                    selected = prefs.quality,
                    label = PictureQuality::label,
                    onSelect = { q -> store.update { it.copy(quality = q) } },
                    subtitle = prefs.quality.subtitle
                )

                InsetGroup {
                    ReaderToggleRows(prefs, store)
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
                            scope.launch {
                                val extension = withContext(Dispatchers.IO) { fileExtension(file) } ?: "jpg"
                                pendingSavePath = file.path
                                val mime = if (extension == "jpg") "image/jpeg" else "image/$extension"
                                val intent = android.content.Intent(android.content.Intent.ACTION_CREATE_DOCUMENT)
                                    .setType(mime).addCategory(android.content.Intent.CATEGORY_OPENABLE)
                                    .putExtra(android.content.Intent.EXTRA_TITLE, "${safeName(gallery.title)}-$current.$extension")
                                share.launch(intent)
                            }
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
    readyCountState: State<Int>,
    go: (Int) -> Unit,
    openJump: () -> Unit
) {
    val readyCount by readyCountState
    val colors = MaterialTheme.colorScheme
    val rc = LocalReaderColors.current
    var drag by remember(current, rtl, total) { mutableStateOf<Float?>(null) }
    val groupStart = readerSpreadStart(current, total, stride)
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

private fun clampZoomOffset(raw: Offset, zoom: Float, width: Float, height: Float): Offset {
    if (zoom <= 1.02f || width <= 0f || height <= 0f) return Offset.Zero
    val maxX = (width * (zoom - 1f) / 2f).coerceAtLeast(0f)
    val maxY = (height * (zoom - 1f) / 2f).coerceAtLeast(0f)
    return Offset(raw.x.coerceIn(-maxX, maxX), raw.y.coerceIn(-maxY, maxY))
}

/**
 * Deterministic 2-layer page-turn canvas for Curl, Cover, and None styles.
 * Guarantees strict bottom-to-top z-order (unlike HorizontalPager, where later pages always draw on top)
 * and prevents half-turned stuck states on rapid taps or interrupted drags.
 */
@Composable
private fun DeterministicPageTurnCanvas(
    pageTurn: PageTurnStyle,
    total: Int,
    stride: Int,
    rtl: Boolean,
    initialPage: Int,
    current: Int,
    target: Jump,
    initialJumpSequence: Int,
    images: ReaderPageWindow,
    decode: PageDecodeSize,
    tapZoneEnabled: Boolean,
    canvasColor: Color,
    onVisible: (Int) -> Unit,
    onToggleControls: () -> Unit,
    onStepDelta: (Int) -> Unit,
    onDisplayed: (Int, File) -> Unit
) {
    val pageCount = readerSpreadCount(total, stride)
    var settledIdx by remember(total, stride) {
        mutableIntStateOf(readerSpreadIndex(initialPage, total, stride))
    }
    var dragDirection by remember(total, stride) { mutableIntStateOf(0) }
    val progress = remember(total, stride) { Animatable(0f) }
    val zoomedPages = remember { mutableSetOf<Int>() }
    var viewportWidthPx by remember { mutableFloatStateOf(0f) }
    val scope = rememberCoroutineScope()
    var settleJob by remember { mutableStateOf<Job?>(null) }

    val curlShadowBrush = remember(rtl) {
        Brush.horizontalGradient(
            if (rtl) listOf(Color.Black.copy(alpha = 0.28f), Color.Black)
            else listOf(Color.Black, Color.Black.copy(alpha = 0.28f))
        )
    }
    val curlFoldBrush = remember(rtl) {
        Brush.horizontalGradient(
            if (rtl) listOf(Color.Black, Color.Transparent)
            else listOf(Color.Transparent, Color.Black)
        )
    }
    val coverEdgeShadowBrush = remember(rtl) {
        Brush.horizontalGradient(
            if (rtl) listOf(Color.Black.copy(alpha = 0.32f), Color.Transparent)
            else listOf(Color.Transparent, Color.Black.copy(alpha = 0.32f))
        )
    }

    val latestOnVisible by rememberUpdatedState(onVisible)
    val latestPageTurn by rememberUpdatedState(pageTurn)
    val latestRtl by rememberUpdatedState(rtl)

    fun commitSpread(destIdx: Int, explicitPage: Int? = null) {
        val clamped = destIdx.coerceIn(0, pageCount - 1)
        settledIdx = clamped
        dragDirection = 0
        zoomedPages.clear()
        val destPage = explicitPage ?: readerSpreadPages(clamped, total, stride, rtl = false).first()
        latestOnVisible(destPage)
    }

    LaunchedEffect(target.sequence) {
        if (target.sequence == initialJumpSequence) return@LaunchedEffect
        val destIdx = readerSpreadIndex(target.page, total, stride)
        images.present(target.page)
        settleJob?.cancel()
        settleJob = null
        val diff = destIdx - settledIdx
        val animEnabled = android.animation.ValueAnimator.areAnimatorsEnabled()
        if (diff == 0 || latestPageTurn == PageTurnStyle.None || kotlin.math.abs(diff) != 1 || !animEnabled) {
            progress.snapTo(0f)
            commitSpread(destIdx, target.page)
        } else {
            dragDirection = diff
            try {
                progress.snapTo(0f)
                val durationMs = if (latestPageTurn == PageTurnStyle.Curl) 240 else 200
                progress.animateTo(1f, tween(durationMs, easing = FastOutSlowInEasing))
            } finally {
                withContext(NonCancellable) {
                    progress.snapTo(0f)
                    commitSpread(destIdx, target.page)
                }
            }
        }
    }

    @Composable
    fun SpreadLayer(spreadIdx: Int, modifier: Modifier) {
        val ordered = readerSpreadPages(spreadIdx, total, stride, rtl)
        Row(
            modifier
                .fillMaxSize()
                .background(canvasColor),
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically
        ) {
            ordered.forEachIndexed { slotIndex, number ->
                PageImage(
                    number = number,
                    images = images,
                    decode = decode,
                    active = spreadIdx == settledIdx && current == number,
                    modifier = Modifier.weight(1f).fillMaxHeight(),
                    scrolling = false,
                    tapZoneEnabled = tapZoneEnabled,
                    slotIndex = slotIndex,
                    slotCount = ordered.size,
                    onToggleControls = onToggleControls,
                    onTapLeft = { onStepDelta(if (rtl) 1 else -1) },
                    onTapRight = { onStepDelta(if (rtl) -1 else 1) },
                    onZoomChanged = { zoomed ->
                        if (zoomed) zoomedPages.add(number) else zoomedPages.remove(number)
                    },
                    onDisplayed = { file -> onDisplayed(number, file) }
                )
            }
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .clipToBounds()
            .onSizeChanged { viewportWidthPx = it.width.toFloat().coerceAtLeast(1f) }
            .pointerInput(pageCount, rtl, pageTurn) {
                var accumDx = 0f
                var lastDelta = 0f
                var activeDir = 0
                detectHorizontalDragGestures(
                    onDragStart = {
                        if (zoomedPages.isNotEmpty()) {
                            activeDir = 0
                            return@detectHorizontalDragGestures
                        }
                        settleJob?.cancel()
                        settleJob = null
                        accumDx = 0f
                        lastDelta = 0f
                        activeDir = 0
                    },
                    onHorizontalDrag = { _, dragAmount ->
                        if (zoomedPages.isNotEmpty() || viewportWidthPx <= 1f) return@detectHorizontalDragGestures
                        accumDx += dragAmount
                        lastDelta = dragAmount
                        val dir = if (latestRtl) {
                            if (accumDx > 0f) 1 else if (accumDx < 0f) -1 else 0
                        } else {
                            if (accumDx < 0f) 1 else if (accumDx > 0f) -1 else 0
                        }
                        val validDir = if (dir != 0 && (settledIdx + dir) in 0 until pageCount) dir else 0
                        activeDir = validDir
                        if (latestPageTurn == PageTurnStyle.None) {
                            return@detectHorizontalDragGestures
                        }
                        if (validDir == 0) {
                            dragDirection = 0
                            scope.launch { progress.snapTo(0f) }
                        } else {
                            dragDirection = validDir
                            val frac = (kotlin.math.abs(accumDx) / viewportWidthPx).coerceIn(0f, 1f)
                            scope.launch { progress.snapTo(frac) }
                        }
                    },
                    onDragCancel = {
                        if (activeDir == 0 && dragDirection == 0) return@detectHorizontalDragGestures
                        settleJob?.cancel()
                        settleJob = scope.launch {
                            try {
                                progress.animateTo(0f, tween(160, easing = FastOutSlowInEasing))
                            } finally {
                                withContext(NonCancellable) {
                                    progress.snapTo(0f)
                                    dragDirection = 0
                                }
                            }
                        }
                    },
                    onDragEnd = {
                        val dir = activeDir
                        if (dir == 0 || (settledIdx + dir) !in 0 until pageCount) {
                            dragDirection = 0
                            scope.launch { progress.snapTo(0f) }
                            return@detectHorizontalDragGestures
                        }
                        val destIdx = settledIdx + dir
                        val frac = (kotlin.math.abs(accumDx) / viewportWidthPx).coerceIn(0f, 1f)
                        val flickForward = if (latestRtl) {
                            (dir == 1 && lastDelta > 12f) || (dir == -1 && lastDelta < -12f)
                        } else {
                            (dir == 1 && lastDelta < -12f) || (dir == -1 && lastDelta > 12f)
                        }
                        val shouldCommit = frac > 0.16f || flickForward
                        if (latestPageTurn == PageTurnStyle.None || !android.animation.ValueAnimator.areAnimatorsEnabled()) {
                            scope.launch {
                                progress.snapTo(0f)
                                if (shouldCommit) commitSpread(destIdx) else dragDirection = 0
                            }
                            return@detectHorizontalDragGestures
                        }
                        settleJob?.cancel()
                        settleJob = scope.launch {
                            if (shouldCommit) {
                                try {
                                    val remain = (1f - progress.value).coerceIn(0.05f, 1f)
                                    val baseMs = if (latestPageTurn == PageTurnStyle.Curl) 230 else 190
                                    progress.animateTo(
                                        1f,
                                        tween((baseMs * remain).toInt().coerceIn(70, baseMs), easing = FastOutSlowInEasing)
                                    )
                                } finally {
                                    withContext(NonCancellable) {
                                        progress.snapTo(0f)
                                        commitSpread(destIdx)
                                    }
                                }
                            } else {
                                try {
                                    progress.animateTo(0f, tween(160, easing = FastOutSlowInEasing))
                                } finally {
                                    withContext(NonCancellable) {
                                        progress.snapTo(0f)
                                        dragDirection = 0
                                    }
                                }
                            }
                        }
                    }
                )
            }
    ) {
        val dir = dragDirection
        val targetIdx = (settledIdx + dir).coerceIn(0, pageCount - 1)
        val animating = dir != 0 && targetIdx != settledIdx && pageTurn != PageTurnStyle.None

        if (!animating) {
            key(settledIdx) {
                SpreadLayer(settledIdx, Modifier)
            }
        } else if (dir > 0) {
            // Forward turn: targetIdx is underneath (drawn FIRST), settledIdx leaves ON TOP (drawn SECOND).
            key(targetIdx) {
                SpreadLayer(
                    targetIdx,
                    Modifier
                        .graphicsLayer {
                            if (pageTurn == PageTurnStyle.Cover) {
                                val s = 0.97f + 0.03f * progress.value
                                scaleX = s
                                scaleY = s
                            }
                        }
                        .drawWithContent {
                            drawContent()
                            val remain = (1f - progress.value).coerceIn(0f, 1f)
                            if (remain > 0.001f) {
                                if (pageTurn == PageTurnStyle.Curl) {
                                    drawRect(brush = curlShadowBrush, alpha = remain * 0.36f)
                                } else {
                                    drawRect(color = Color.Black, alpha = remain * 0.24f)
                                }
                            }
                        }
                )
            }
            key(settledIdx) {
                SpreadLayer(
                    settledIdx,
                    Modifier
                        .graphicsLayer {
                            val p = progress.value
                            if (pageTurn == PageTurnStyle.Curl) {
                                cameraDistance = 18f * density
                                transformOrigin = TransformOrigin(if (rtl) 1f else 0f, 0.5f)
                                rotationY = if (rtl) p * 92f else -p * 92f
                                alpha = if (p > 0.88f) ((1f - p) / 0.12f).coerceIn(0f, 1f) else 1f
                            } else {
                                translationX = (if (rtl) p else -p) * size.width
                            }
                        }
                        .drawWithContent {
                            drawContent()
                            val p = progress.value
                            if (p > 0.001f && p < 0.999f) {
                                if (pageTurn == PageTurnStyle.Curl) {
                                    drawRect(brush = curlFoldBrush, alpha = p * 0.24f)
                                } else {
                                    drawRect(brush = coverEdgeShadowBrush, alpha = 0.28f)
                                }
                            }
                        }
                )
            }
        } else {
            // Backward turn: settledIdx rests underneath (drawn FIRST), targetIdx arrives ON TOP (drawn SECOND).
            key(settledIdx) {
                SpreadLayer(
                    settledIdx,
                    Modifier
                        .graphicsLayer {
                            if (pageTurn == PageTurnStyle.Cover) {
                                val s = 1f - 0.03f * progress.value
                                scaleX = s
                                scaleY = s
                            }
                        }
                        .drawWithContent {
                            drawContent()
                            val p = progress.value.coerceIn(0f, 1f)
                            if (p > 0.001f) {
                                if (pageTurn == PageTurnStyle.Curl) {
                                    drawRect(brush = curlShadowBrush, alpha = p * 0.36f)
                                } else {
                                    drawRect(color = Color.Black, alpha = p * 0.24f)
                                }
                            }
                        }
                )
            }
            key(targetIdx) {
                SpreadLayer(
                    targetIdx,
                    Modifier
                        .graphicsLayer {
                            val remain = (1f - progress.value).coerceIn(0f, 1f)
                            if (pageTurn == PageTurnStyle.Curl) {
                                cameraDistance = 18f * density
                                transformOrigin = TransformOrigin(if (rtl) 1f else 0f, 0.5f)
                                rotationY = if (rtl) remain * 92f else -remain * 92f
                                alpha = if (progress.value < 0.12f) (progress.value / 0.12f).coerceIn(0f, 1f) else 1f
                            } else {
                                translationX = (if (rtl) remain else -remain) * size.width
                            }
                        }
                        .drawWithContent {
                            drawContent()
                            val remain = (1f - progress.value).coerceIn(0f, 1f)
                            if (remain > 0.001f && remain < 0.999f) {
                                if (pageTurn == PageTurnStyle.Curl) {
                                    drawRect(brush = curlFoldBrush, alpha = remain * 0.24f)
                                } else {
                                    drawRect(brush = coverEdgeShadowBrush, alpha = 0.28f)
                                }
                            }
                        }
                )
            }
        }
    }
}

@Composable
private fun PageImage(
    number: Int,
    images: ReaderPageWindow,
    decode: PageDecodeSize,
    active: Boolean,
    modifier: Modifier,
    scrolling: Boolean,
    tapZoneEnabled: Boolean = false,
    slotIndex: Int = 0,
    slotCount: Int = 1,
    onToggleControls: () -> Unit,
    onTapLeft: () -> Unit = {},
    onTapRight: () -> Unit = {},
    onZoomChanged: (Boolean) -> Unit = {},
    onDisplayed: (File) -> Unit
) {
    val context = LocalContext.current
    val load by remember(images, number) { images.observe(number) }
    val file = load.value
    var displayed by remember(file, decode) { mutableStateOf(false) }
    val currentToggle by rememberUpdatedState(onToggleControls)
    val report by rememberUpdatedState(onDisplayed)

    DisposableEffect(images, number) {
        images.mount(number)
        onDispose { images.unmount(number) }
    }
    LaunchedEffect(displayed, file, active) {
        if (displayed && active && file != null) report(file.file)
    }

    if (scrolling) {
        val aspectRatio = file?.aspect?.takeIf { it > 0f }?.coerceIn(0.06f, 4f) ?: 0.72f
        Box(
            modifier
                .aspectRatio(aspectRatio)
                .clipToBounds()
                .semantics {
                    contentDescription = "第 $number 页"
                    onClick("显示或隐藏阅读控制") { currentToggle(); true }
                }
                .pointerInput(number) { detectTapGestures(onTap = { currentToggle() }) },
            contentAlignment = Alignment.Center
        ) {
            if (file != null) {
                val model = remember(file, decode, context) { decode.request(context, file) }
                AsyncImage(
                    model = model,
                    contentDescription = null,
                    modifier = Modifier.fillMaxSize(),
                    contentScale = ContentScale.FillWidth,
                    onSuccess = { displayed = true },
                    onError = { images.decodeFailed(number, file) }
                )
            }
            PageStatusOverlay(number, load, onRetry = { images.retry(number, reload = true) })
        }
        return
    }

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

    val currentLeft by rememberUpdatedState(onTapLeft)
    val currentRight by rememberUpdatedState(onTapRight)
    val currentZone by rememberUpdatedState(tapZoneEnabled)
    val currentSlotIndex by rememberUpdatedState(slotIndex)
    val currentSlotCount by rememberUpdatedState(slotCount)
    val tapScope = rememberCoroutineScope()
    val doubleTapMaxDistPx = with(LocalDensity.current) { 56.dp.toPx() }
    var lastCenterTapMs by remember(number) { mutableLongStateOf(0L) }
    var lastCenterTapPos by remember(number) { mutableStateOf(Offset.Zero) }
    var pendingCenterTapJob by remember(number) { mutableStateOf<Job?>(null) }

    val transform = rememberTransformableState { scale, pan, _ ->
        pinchActive = true
        val next = (targetZoom * scale).coerceIn(1f, 5f)
        targetZoom = next
        offset = clampZoomOffset(offset + pan, next, boxSize.width.toFloat(), boxSize.height.toFloat())
    }
    LaunchedEffect(transform.isTransformInProgress) {
        if (!transform.isTransformInProgress) pinchActive = false
    }
    DisposableEffect(number) {
        onDispose {
            pendingCenterTapJob?.cancel()
            pendingCenterTapJob = null
        }
    }
    val currentZoomChanged by rememberUpdatedState(onZoomChanged)
    LaunchedEffect(targetZoom > 1.02f) {
        currentZoomChanged(targetZoom > 1.02f)
    }
    LaunchedEffect(active) {
        if (!active && (targetZoom > 1.01f || offset != Offset.Zero)) {
            pinchActive = false
            targetZoom = 1f
            offset = Offset.Zero
        }
    }

    Box(
        modifier
            .onSizeChanged { measured ->
                boxSize = measured
                offset = clampZoomOffset(offset, targetZoom, measured.width.toFloat(), measured.height.toFloat())
            }
            .clipToBounds()
            .semantics {
                contentDescription = "第 $number 页"
                onClick("显示或隐藏阅读控制") { currentToggle(); true }
            }
            .pointerInput(number) {
                // Use onTap ONLY (without onDoubleTap) so left/right edge flips fire with 0ms delay!
                detectTapGestures(
                    onTap = { pos ->
                        if (currentZone && targetZoom <= 1.02f && size.width > 0) {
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
                                    size.width.toFloat(),
                                    size.height.toFloat()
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
            .transformable(transform, canPan = { targetZoom > 1.02f }),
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
                        val clamped = clampZoomOffset(Offset(effectiveX, effectiveY), z, size.width, size.height)
                        translationX = clamped.x
                        translationY = clamped.y
                    },
                contentScale = when (decode.fit) {
                    Fit.Width -> ContentScale.FillWidth
                    Fit.Actual -> ContentScale.None
                    Fit.Screen -> ContentScale.Fit
                },
                onSuccess = { displayed = true },
                onError = { images.decodeFailed(number, file) }
            )
        }
        PageStatusOverlay(number, load, onRetry = { images.retry(number, reload = true) })
    }
}

@Composable
private fun PageStatusOverlay(number: Int, load: Load<PageFile>, onRetry: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val rc = LocalReaderColors.current
    if (load.busy && load.value == null) {
        var delayed by remember { mutableStateOf(false) }
        LaunchedEffect(Unit) { delay(140); delayed = true }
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
                Text(load.error, style = MaterialTheme.typography.bodyMedium)
                TextButton(onClick = onRetry) { Text("换线重试", color = colors.primary) }
            }
        }
    }
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}
