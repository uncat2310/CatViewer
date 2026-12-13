package org.ehviewer.mobile

import android.animation.ValueAnimator
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.KeyEvent
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoStories
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Explore
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.outlined.AutoStories
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Explore
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.NavigationRailItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.work.WorkInfo
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow

internal const val EXTRA_OPEN_SECTION = "open_section"

class MainActivity : ComponentActivity() {
    private val readerModel: ReaderViewModel by viewModels()
    private val _readerKeyEvents = MutableSharedFlow<ReaderKeyCommand>(extraBufferCapacity = 16)
    internal val readerKeyEvents = _readerKeyEvents.asSharedFlow()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
        }
        if (savedInstanceState == null) route(intent)
        setContent { ReaderRoot(this, readerModel) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        route(intent)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (shouldInterceptVolumeKey(keyCode)) {
            _readerKeyEvents.tryEmit(ReaderKeyCommand.Step(if (keyCode == KeyEvent.KEYCODE_VOLUME_DOWN) 1 else -1))
            return true
        }
        if (readerModel.reader.value != null && !event.isCtrlPressed && !event.isAltPressed && !event.isMetaPressed) {
            when (keyCode) {
                KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_A -> {
                    _readerKeyEvents.tryEmit(ReaderKeyCommand.HorizontalArrow(left = true))
                    return true
                }
                KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_D -> {
                    _readerKeyEvents.tryEmit(ReaderKeyCommand.HorizontalArrow(left = false))
                    return true
                }
                KeyEvent.KEYCODE_SPACE, KeyEvent.KEYCODE_PAGE_DOWN -> {
                    _readerKeyEvents.tryEmit(ReaderKeyCommand.Step(1))
                    return true
                }
                KeyEvent.KEYCODE_PAGE_UP -> {
                    _readerKeyEvents.tryEmit(ReaderKeyCommand.Step(-1))
                    return true
                }
                KeyEvent.KEYCODE_H -> {
                    _readerKeyEvents.tryEmit(ReaderKeyCommand.ToggleControls)
                    return true
                }
                KeyEvent.KEYCODE_R -> {
                    _readerKeyEvents.tryEmit(ReaderKeyCommand.ReloadSpread)
                    return true
                }
                KeyEvent.KEYCODE_ESCAPE -> {
                    readerModel.closeReader()
                    return true
                }
            }
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent): Boolean {
        if (shouldInterceptVolumeKey(keyCode)) return true
        return super.onKeyUp(keyCode, event)
    }

    private fun shouldInterceptVolumeKey(keyCode: Int): Boolean =
        readerModel.reader.value != null &&
            readerModel.preferences.value.volumeKeyFlip &&
            (keyCode == KeyEvent.KEYCODE_VOLUME_UP || keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)

    private fun route(intent: Intent?) {
        if (intent?.getStringExtra(EXTRA_OPEN_SECTION) == Section.Downloads.name) {
            readerModel.closeReader()
            readerModel.closeDetail()
            readerModel.setLogin(false)
            readerModel.navigate(Section.Downloads)
            return
        }
        val link = intent?.dataString?.let(::galleryAddress) ?: return
        readerModel.closeReader()
        readerModel.setLogin(false)
        readerModel.showDetail(Gallery(link.toString(), "画廊"))
    }
}

@Composable
private fun ReaderRoot(activity: MainActivity, vm: ReaderViewModel) {
    val prefs by vm.preferences.collectAsStateWithLifecycle()
    val rootSection by vm.section.collectAsStateWithLifecycle()
    val section = enumOr(rootSection, Section.Browse)
    val detail by vm.detail.collectAsStateWithLifecycle()
    val jumpHistory by vm.jumpHistory.collectAsStateWithLifecycle()
    val reader by vm.reader.collectAsStateWithLifecycle()
    val login by vm.login.collectAsStateWithLifecycle()
    val message by vm.message.collectAsStateWithLifecycle()
    val work by vm.work.collectAsStateWithLifecycle()
    val updateState by vm.updateInfo.collectAsStateWithLifecycle()
    val hasUpdate = updateState.value?.hasUpdate == true
    val snackbars = remember { SnackbarHostState() }
    val holder = rememberSaveableStateHolder()
    var dockHidden by remember { mutableStateOf(false) }

    val activeDownloads = remember(work) {
        work.values.count { it.state in setOf(WorkInfo.State.ENQUEUED, WorkInfo.State.RUNNING, WorkInfo.State.BLOCKED) }
    }

    LaunchedEffect(section) {
        dockHidden = false
    }

    ReaderTheme(prefs.appearance) { dark ->
        LaunchedEffect(dark) {
            activity.enableEdgeToEdge(
                statusBarStyle = if (dark) SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
                else SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT),
                navigationBarStyle = if (dark) SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
                else SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT)
            )
        }
        LaunchedEffect(message) {
            val text = message ?: return@LaunchedEffect
            snackbars.showSnackbar(text)
            if (vm.message.value == text) vm.message.value = null
        }
        BackHandler(
            enabled = reader != null || detail != null || login ||
                (section == Section.Browse && jumpHistory.isNotEmpty()) ||
                section != Section.Browse
        ) {
            when {
                reader != null -> vm.closeReader()
                detail != null -> vm.closeDetail()
                login -> vm.setLogin(false)
                section == Section.Browse && jumpHistory.isNotEmpty() -> vm.popTagJump()
                else -> vm.navigate(Section.Browse)
            }
        }
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            when {
                reader != null -> ReaderScreen(requireNotNull(reader), vm, snackbars, activity.readerKeyEvents)
                detail != null -> Scaffold(
                    containerColor = MaterialTheme.colorScheme.background,
                    snackbarHost = { SnackbarHost(snackbars) }
                ) { padding ->
                    DetailsScreen(
                        requireNotNull(detail),
                        vm,
                        Modifier
                            .padding(padding)
                            .windowInsetsPadding(WindowInsets.displayCutout.only(WindowInsetsSides.Horizontal))
                            .clipToBounds()
                    )
                }
                login -> LoginScreen(vm, Modifier.windowInsetsPadding(WindowInsets.safeDrawing))
                else -> BoxWithConstraints(Modifier.fillMaxSize()) {
                    val expanded = maxWidth >= 600.dp
                    val colors = MaterialTheme.colorScheme
                    val navBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
                    val contentBottomPad: Dp = if (expanded) navBottom + 16.dp else navBottom + 78.dp

                    val railItemColors = NavigationRailItemDefaults.colors(
                        selectedIconColor = colors.primary,
                        selectedTextColor = colors.primary,
                        indicatorColor = colors.primaryContainer,
                        unselectedIconColor = colors.onSurfaceVariant,
                        unselectedTextColor = colors.onSurfaceVariant
                    )

                    Row(
                        Modifier
                            .fillMaxSize()
                            .windowInsetsPadding(WindowInsets.displayCutout.only(WindowInsetsSides.Horizontal))
                    ) {
                        if (expanded) {
                            NavigationRail(
                                containerColor = colors.surfaceContainerLowest,
                                header = {
                                    Image(
                                        painter = painterResource(R.drawable.ic_brand_cat),
                                        contentDescription = "CatViewer",
                                        modifier = Modifier
                                            .padding(top = 8.dp, bottom = 12.dp)
                                            .size(34.dp)
                                            .clip(RoundedCornerShape(10.dp))
                                    )
                                },
                                modifier = Modifier.windowInsetsPadding(
                                    WindowInsets.statusBars.union(WindowInsets.displayCutout).only(WindowInsetsSides.Top)
                                )
                            ) {
                                for (destination in Section.entries) {
                                    val selected = destination == section
                                    NavigationRailItem(
                                        selected = selected,
                                        onClick = { vm.navigate(destination) },
                                        icon = { SectionIcon(destination, selected, activeDownloads, hasUpdate) },
                                        label = { Text(destination.label, style = MaterialTheme.typography.labelMedium) },
                                        colors = railItemColors
                                    )
                                }
                            }
                            VerticalDivider(thickness = 0.5.dp, color = LocalEhColors.current.hairline)
                        }

                        Box(Modifier.weight(1f).fillMaxSize()) {
                            holder.SaveableStateProvider(section.name) {
                                when (section) {
                                    Section.Browse -> BrowseScreen(
                                        vm = vm,
                                        bottomPad = contentBottomPad,
                                        onDockVisibilityChange = { hidden -> dockHidden = hidden }
                                    )
                                    Section.Library -> ShelfScreen(
                                        vm = vm,
                                        bottomPad = contentBottomPad,
                                        onDockVisibilityChange = { hidden -> dockHidden = hidden }
                                    )
                                    Section.Downloads -> DownloadsScreen(
                                        vm = vm,
                                        bottomPad = contentBottomPad
                                    )
                                    Section.Settings -> SettingsScreen(
                                        vm = vm,
                                        bottomPad = contentBottomPad
                                    )
                                }
                            }

                            SnackbarHost(
                                hostState = snackbars,
                                modifier = Modifier
                                    .align(Alignment.BottomCenter)
                                    .padding(bottom = if (expanded) navBottom + 16.dp else navBottom + 74.dp)
                            )

                            if (!expanded) {
                                // Soft bottom fade scrim so scrolled text never bleeds harshly behind the floating dock
                                if (!dockHidden) {
                                    Box(
                                        Modifier
                                            .align(Alignment.BottomCenter)
                                            .fillMaxWidth()
                                            .height(navBottom + 86.dp)
                                            .background(
                                                Brush.verticalGradient(
                                                    colors = listOf(Color.Transparent, colors.background.copy(alpha = 0.88f))
                                                )
                                            )
                                    )
                                }
                                FloatingGlassTabDock(
                                    selected = section,
                                    activeDownloads = activeDownloads,
                                    hasUpdate = hasUpdate,
                                    hidden = dockHidden,
                                    navBottom = navBottom,
                                    onSelect = {
                                        dockHidden = false
                                        vm.navigate(it)
                                    },
                                    modifier = Modifier
                                        .align(Alignment.BottomCenter)
                                        .padding(start = 18.dp, end = 18.dp, bottom = navBottom + 10.dp)
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/**
 * Apple iOS 26-inspired Floating Glass Tab Capsule:
 * compact 56dp height, GPU spring-animated active pill, auto-hides on downward scroll for full-bleed browsing.
 */
@Composable
private fun FloatingGlassTabDock(
    selected: Section,
    activeDownloads: Int,
    hasUpdate: Boolean,
    hidden: Boolean,
    navBottom: Dp,
    onSelect: (Section) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current
    val density = LocalDensity.current
    val haptic = LocalHapticFeedback.current
    val animEnabled = ValueAnimator.areAnimatorsEnabled()

    val hideProgress by animateFloatAsState(
        targetValue = if (hidden) 1f else 0f,
        animationSpec = if (animEnabled) spring(dampingRatio = 0.88f, stiffness = 420f) else snap(),
        label = "dock-hide"
    )
    val hideOffsetPx = with(density) { (56.dp + navBottom + 24.dp).toPx() }
    val selectedIndex = Section.entries.indexOf(selected).coerceAtLeast(0)
    val animatedIndex by animateFloatAsState(
        targetValue = selectedIndex.toFloat(),
        animationSpec = if (animEnabled) spring(dampingRatio = 0.84f, stiffness = Spring.StiffnessMedium) else snap(),
        label = "dock-pill"
    )

    val dockShape = RoundedCornerShape(28.dp)
    val pillShape = RoundedCornerShape(22.dp)

    BoxWithConstraints(
        modifier
            .widthIn(max = 396.dp)
            .fillMaxWidth()
            .height(56.dp)
            .graphicsLayer {
                translationY = hideProgress * hideOffsetPx
                alpha = (1f - hideProgress).coerceIn(0f, 1f)
            }
            .shadow(
                elevation = 10.dp,
                shape = dockShape,
                ambientColor = extra.thumbShadow,
                spotColor = extra.thumbShadow
            )
            .clip(dockShape)
            .background(extra.glassSurface)
            .border(0.5.dp, extra.glassBorder, dockShape)
            .padding(4.dp)
    ) {
        val count = Section.entries.size
        val itemWidth = maxWidth / count
        val itemWidthPx = with(density) { itemWidth.toPx() }

        // Sliding GPU-accelerated active pill
        Box(
            Modifier
                .width(itemWidth)
                .fillMaxHeight()
                .graphicsLayer { translationX = animatedIndex * itemWidthPx }
                .clip(pillShape)
                .background(colors.primaryContainer.copy(alpha = 0.72f))
        )

        Row(Modifier.fillMaxSize().selectableGroup()) {
            Section.entries.forEach { destination ->
                val active = destination == selected
                val ink by animateColorAsState(
                    targetValue = if (active) colors.primary else colors.onSurfaceVariant,
                    animationSpec = if (animEnabled) tween(140) else snap(),
                    label = "dock-ink"
                )
                val interactionSource = remember { MutableInteractionSource() }
                Column(
                    Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .clip(pillShape)
                        .selectable(
                            selected = active,
                            interactionSource = interactionSource,
                            indication = null,
                            role = Role.Tab,
                            onClick = {
                                if (!active) {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    onSelect(destination)
                                }
                            }
                        ),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(1.dp, Alignment.CenterVertically)
                ) {
                    SectionIcon(destination, active, activeDownloads, hasUpdate, tint = ink)
                    Text(
                        destination.label,
                        style = MaterialTheme.typography.labelSmall.copy(
                            fontSize = 10.5.sp,
                            lineHeight = 12.sp,
                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium
                        ),
                        color = ink,
                        maxLines = 1
                    )
                }
            }
        }
    }
}

@Composable
private fun SectionIcon(
    section: Section,
    selected: Boolean,
    activeDownloads: Int,
    hasUpdate: Boolean = false,
    tint: Color = Color.Unspecified
) {
    val vector = when (section) {
        Section.Browse -> if (selected) Icons.Filled.Explore else Icons.Outlined.Explore
        Section.Library -> if (selected) Icons.Filled.AutoStories else Icons.Outlined.AutoStories
        Section.Downloads -> if (selected) Icons.Filled.Download else Icons.Outlined.Download
        Section.Settings -> if (selected) Icons.Filled.Settings else Icons.Outlined.Settings
    }
    val resolvedTint = if (tint != Color.Unspecified) tint
    else if (selected) MaterialTheme.colorScheme.primary
    else MaterialTheme.colorScheme.onSurfaceVariant

    if (section == Section.Downloads && activeDownloads > 0) {
        BadgedBox(badge = {
            Badge(
                containerColor = MaterialTheme.colorScheme.error,
                contentColor = MaterialTheme.colorScheme.onError,
                modifier = Modifier.clip(CircleShape)
            ) {
                Text(activeDownloads.coerceAtMost(99).toString(), fontSize = 9.sp)
            }
        }) {
            Icon(vector, contentDescription = null, tint = resolvedTint, modifier = Modifier.size(21.dp))
        }
    } else if (section == Section.Settings && hasUpdate) {
        BadgedBox(badge = {
            Badge(containerColor = MaterialTheme.colorScheme.error, modifier = Modifier.size(7.dp))
        }) {
            Icon(vector, contentDescription = null, tint = resolvedTint, modifier = Modifier.size(21.dp))
        }
    } else {
        Icon(vector, contentDescription = null, tint = resolvedTint, modifier = Modifier.size(21.dp))
    }
}
