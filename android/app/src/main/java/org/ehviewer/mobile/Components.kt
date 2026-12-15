package org.ehviewer.mobile

import android.Manifest
import android.animation.ValueAnimator
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalView
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogWindowProvider
import androidx.compose.ui.zIndex
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import coil.compose.AsyncImage
import coil.request.CachePolicy
import coil.request.ImageRequest
import coil.size.Precision
import coil.size.Scale
import java.util.Locale

@Composable
fun ScreenTitle(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    showDivider: Boolean = false,
    action: @Composable () -> Unit = {}
) {
    Column(
        modifier
            .fillMaxWidth()
            .zIndex(2f)
            .background(MaterialTheme.colorScheme.background)
    ) {
        Row(
            Modifier
                .fillMaxWidth()
                .heightIn(min = 48.dp)
                .padding(start = 16.dp, end = 10.dp, top = 4.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Column(Modifier.weight(1f)) {
                Text(
                    title,
                    modifier = Modifier.semantics { heading() },
                    style = MaterialTheme.typography.headlineMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                if (!subtitle.isNullOrBlank()) {
                    Text(
                        subtitle,
                        style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
            action()
        }
        if (showDivider) {
            HorizontalDivider(thickness = 0.5.dp, color = LocalEhColors.current.hairline)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BackBar(title: String, back: () -> Unit, actions: @Composable () -> Unit = {}) {
    Column(Modifier.fillMaxWidth().zIndex(2f).background(MaterialTheme.colorScheme.background)) {
        TopAppBar(
            title = {
                Text(
                    title,
                    style = MaterialTheme.typography.titleLarge,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.semantics { heading() }
                )
            },
            navigationIcon = { GlyphButton(Icons.AutoMirrored.Outlined.ArrowBack, "返回", back) },
            actions = { actions() },
            colors = TopAppBarDefaults.topAppBarColors(
                containerColor = MaterialTheme.colorScheme.background,
                titleContentColor = MaterialTheme.colorScheme.onSurface
            ),
            windowInsets = WindowInsets(0, 0, 0, 0)
        )
        HorizontalDivider(thickness = 0.5.dp, color = LocalEhColors.current.hairline)
    }
}

@Composable
fun GlyphButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    enabled: Boolean = true,
    tint: Color = Color.Unspecified,
    size: Dp = 48.dp
) {
    IconButton(
        onClick = onClick,
        enabled = enabled,
        modifier = Modifier.minimumInteractiveComponentSize().size(size)
    ) {
        Icon(
            icon,
            contentDescription = label,
            modifier = Modifier.size(21.dp),
            tint = if (tint != Color.Unspecified) tint
            else if (enabled) MaterialTheme.colorScheme.onSurface
            else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.32f)
        )
    }
}

fun coverTargetSizePx(context: Context, compact: Boolean = false): Pair<Int, Int> {
    val dm = context.resources.displayMetrics
    val width = if (compact) {
        (80 * dm.density).toInt().coerceAtLeast(120)
    } else {
        ((dm.widthPixels - (39 * dm.density).toInt()) / 2).coerceIn(220, 560)
    }
    return width to (width / 0.73f).toInt()
}

fun coverImageRequest(context: Context, model: Any, compact: Boolean = false): ImageRequest {
    val (width, height) = coverTargetSizePx(context, compact)
    return ImageRequest.Builder(context)
        .data(model)
        .size(width, height)
        .precision(Precision.INEXACT)
        .scale(Scale.FILL)
        .allowRgb565(true)
        .memoryCachePolicy(CachePolicy.ENABLED)
        .diskCachePolicy(CachePolicy.ENABLED)
        .crossfade(false)
        .build()
}

@Composable
fun Cover(
    model: Any?,
    modifier: Modifier = Modifier,
    radius: Dp = 12.dp,
    description: String? = null,
    showPlaceholderIcon: Boolean = true,
    compact: Boolean = false,
    fitPage: Boolean = false,
    overlay: @Composable BoxScope.() -> Unit = {}
) {
    val shape = RoundedCornerShape(radius)
    Box(
        modifier
            .clip(shape)
            .background(MaterialTheme.colorScheme.surfaceContainerHigh)
            .border(0.5.dp, LocalEhColors.current.coverBorder, shape)
    ) {
        if (model == null || model == "") {
            if (showPlaceholderIcon) {
                Icon(
                    Icons.Outlined.Image,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.45f),
                    modifier = Modifier.align(Alignment.Center).size(22.dp)
                )
            }
        } else {
            val context = LocalContext.current
            var attempt by remember(model) { mutableIntStateOf(0) }
            var failed by remember(model, attempt) { mutableStateOf(false) }
            val request = remember(model, attempt, compact, context, fitPage) {
                when (model) {
                    is ImageRequest -> model
                    is String -> if (!fitPage) coverImageRequest(context, model, compact) else model
                    else -> ImageRequest.Builder(context)
                        .data(model)
                        .precision(Precision.INEXACT)
                        .scale(if (fitPage) Scale.FIT else Scale.FILL)
                        .allowRgb565(true)
                        .memoryCachePolicy(CachePolicy.ENABLED)
                        .diskCachePolicy(CachePolicy.ENABLED)
                        .crossfade(false)
                        .build()
                }
            }
            key(model, attempt) {
                AsyncImage(
                    model = request,
                    contentDescription = description,
                    modifier = Modifier.matchParentSize(),
                    contentScale = if (fitPage) ContentScale.Fit else ContentScale.Crop,
                    onError = { failed = true }
                )
            }
            if (failed) {
                IconButton(onClick = { attempt++ }, modifier = Modifier.align(Alignment.Center)) {
                    Icon(
                        Icons.Outlined.Refresh,
                        contentDescription = "重新加载封面",
                        tint = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
        }
        overlay()
    }
}

@Composable
fun BoxScope.CoverBadge(
    text: String,
    modifier: Modifier = Modifier,
    outerPadding: Dp = 6.dp,
    compact: Boolean = false
) {
    val extra = LocalEhColors.current
    Box(
        modifier
            .align(Alignment.BottomEnd)
            .padding(outerPadding)
            .clip(RoundedCornerShape(if (compact) 6.dp else 7.dp))
            .background(extra.badgeBg)
            .padding(
                horizontal = if (compact) 5.dp else 6.dp,
                vertical = if (compact) 1.dp else 2.dp
            )
    ) {
        Text(
            text,
            style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
            color = extra.badgeInk
        )
    }
}

@Composable
fun SyncSheetSystemBars() {
    val dark = LocalDarkTheme.current
    val view = LocalView.current
    SideEffect {
        val window = (view.parent as? DialogWindowProvider)?.window ?: return@SideEffect
        WindowCompat.getInsetsController(window, view).apply {
            isAppearanceLightStatusBars = !dark
            isAppearanceLightNavigationBars = !dark
        }
    }
}

fun storageSize(bytes: Long): String =
    String.format(Locale.ROOT, "%.1f MB", bytes / (1024.0 * 1024.0))

@Composable
fun CategoryDot(color: Color, size: Dp = 7.dp) {
    Box(Modifier.size(size).clip(CircleShape).background(color))
}

@Composable
fun StatusPill(
    text: String,
    containerColor: Color,
    contentColor: Color,
    modifier: Modifier = Modifier,
    leadingDot: Color? = null
) {
    Row(
        modifier
            .clip(RoundedCornerShape(999.dp))
            .background(containerColor)
            .padding(horizontal = 8.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp)
    ) {
        if (leadingDot != null) CategoryDot(leadingDot, 6.dp)
        Text(
            text,
            style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
            color = contentColor,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
fun InsetGroup(
    modifier: Modifier = Modifier,
    title: String? = null,
    titleInset: Dp = 8.dp,
    content: @Composable ColumnScope.() -> Unit
) {
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (!title.isNullOrBlank()) {
            Text(
                title,
                style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = titleInset).semantics { heading() }
            )
        }
        Surface(
            shape = RoundedCornerShape(14.dp),
            color = MaterialTheme.colorScheme.surfaceContainerLowest,
            border = BorderStroke(0.5.dp, LocalEhColors.current.cardBorder)
        ) {
            Column(Modifier.fillMaxWidth(), content = content)
        }
    }
}

@Composable
fun InsetDivider(endInset: Dp = 0.dp) {
    HorizontalDivider(
        modifier = Modifier.padding(start = 16.dp, end = endInset),
        thickness = 0.5.dp,
        color = LocalEhColors.current.hairline
    )
}

@Composable
fun InsetRow(
    title: String,
    subtitle: String? = null,
    value: String? = null,
    onClick: (() -> Unit)? = null,
    titleColor: Color = Color.Unspecified,
    rowModifier: Modifier = Modifier,
    horizontalInset: Dp = 16.dp,
    trailing: (@Composable () -> Unit)? = null
) {
    val rowMod = rowModifier
        .fillMaxWidth()
        .heightIn(min = 50.dp)
        .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
        .padding(horizontal = horizontalInset, vertical = 10.dp)
    Row(rowMod, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                title,
                style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium),
                color = if (titleColor != Color.Unspecified) titleColor else MaterialTheme.colorScheme.onSurface
            )
            if (!subtitle.isNullOrBlank()) {
                Text(
                    subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
        if (trailing != null) {
            trailing()
        } else {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (!value.isNullOrBlank()) {
                    Text(
                        value,
                        style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = "tnum"),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                if (onClick != null) {
                    Icon(
                        Icons.Outlined.ChevronRight,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.55f),
                        modifier = Modifier.size(18.dp)
                    )
                }
            }
        }
    }
}

/**
 * Apple HIG-style segmented control with a GPU-translated spring sliding thumb.
 * Uses pure Box/Row + selectable (never non-clickable Surface) so taps always fire cleanly at 120fps.
 */
@Composable
fun <T> SegmentedControl(
    items: List<T>,
    selected: T,
    label: (T) -> String,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
    height: Dp = 36.dp,
    cornerRadius: Dp = 10.dp,
    icon: ((T) -> ImageVector?)? = null
) {
    if (items.isEmpty()) return
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current
    val selectedIndex = items.indexOf(selected).coerceAtLeast(0)
    val animEnabled = ValueAnimator.areAnimatorsEnabled()
    val animatedIndex by animateFloatAsState(
        targetValue = selectedIndex.toFloat(),
        animationSpec = if (animEnabled) {
            spring(dampingRatio = 0.86f, stiffness = Spring.StiffnessMedium)
        } else snap(),
        label = "segmented-thumb"
    )
    val trackPadding = 3.dp
    val thumbShape = RoundedCornerShape((cornerRadius - 2.dp).coerceAtLeast(6.dp))

    BoxWithConstraints(
        modifier
            .fillMaxWidth()
            .height(height)
            .clip(RoundedCornerShape(cornerRadius))
            .background(extra.segmentTrack)
            .padding(trackPadding)
    ) {
        val segmentWidth = maxWidth / items.size
        val segmentWidthPx = with(density) { segmentWidth.toPx() }
        // Sliding GPU-accelerated thumb
        Box(
            Modifier
                .width(segmentWidth)
                .fillMaxHeight()
                .graphicsLayer { translationX = animatedIndex * segmentWidthPx }
                .shadow(
                    elevation = 1.5.dp,
                    shape = thumbShape,
                    ambientColor = extra.thumbShadow,
                    spotColor = extra.thumbShadow
                )
                .clip(thumbShape)
                .background(extra.segmentThumb)
        )
        // Interactive segment labels
        Row(
            Modifier
                .fillMaxSize()
                .selectableGroup()
        ) {
            items.forEach { item ->
                val active = item == selected
                val contentColor by animateColorAsState(
                    targetValue = if (active) colors.onSurface else colors.onSurfaceVariant,
                    animationSpec = if (animEnabled) tween(140) else snap(),
                    label = "segment-ink"
                )
                val iconColor by animateColorAsState(
                    targetValue = if (active) colors.primary else colors.onSurfaceVariant,
                    animationSpec = if (animEnabled) tween(140) else snap(),
                    label = "segment-icon"
                )
                val interactionSource = remember { MutableInteractionSource() }
                Row(
                    Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .clip(thumbShape)
                        .selectable(
                            selected = active,
                            interactionSource = interactionSource,
                            indication = null,
                            role = Role.Tab,
                            onClick = {
                                if (!active) {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    onSelect(item)
                                }
                            }
                        )
                        .padding(horizontal = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(3.dp, Alignment.CenterHorizontally)
                ) {
                    val vec = icon?.invoke(item)
                    if (vec != null) {
                        Icon(
                            vec,
                            contentDescription = null,
                            tint = iconColor,
                            modifier = Modifier.size(13.dp)
                        )
                    }
                    Text(
                        label(item),
                        style = MaterialTheme.typography.labelLarge.copy(
                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium
                        ),
                        color = contentColor,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
    }
}

@Composable
fun StatePanel(
    title: String,
    body: String = "",
    action: String? = null,
    onAction: () -> Unit = {},
    icon: ImageVector? = null,
    busy: Boolean = false
) {
    Column(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 28.dp, vertical = 34.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        if (busy) CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 2.5.dp)
        if (icon != null) {
            Box(
                Modifier
                    .size(52.dp)
                    .clip(CircleShape)
                    .background(MaterialTheme.colorScheme.primaryContainer),
                contentAlignment = Alignment.Center
            ) {
                Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(26.dp))
            }
        }
        Text(title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        if (body.isNotBlank()) {
            Text(
                body,
                style = MaterialTheme.typography.bodyMedium,
                textAlign = TextAlign.Center,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        if (action != null) {
            Spacer(Modifier.size(2.dp))
            Button(onClick = onAction, shape = RoundedCornerShape(12.dp)) { Text(action) }
        }
    }
}

@Composable
fun Gap(size: Dp = 8.dp) = Spacer(Modifier.width(size))

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AppBottomSheet(
    onDismiss: () -> Unit,
    content: @Composable ColumnScope.() -> Unit
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = MaterialTheme.colorScheme.surfaceContainerLow
    ) {
        SyncSheetSystemBars()
        content()
    }
}

@Composable
fun ConfirmCloudRemoval(gallery: Gallery, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    val title = gallery.title.take(80) + if (gallery.title.length > 80) "…" else ""
    ConfirmDialog(
        title = "移出云端收藏？",
        body = "《$title》的云端收藏和备注将从所有设备移除。本地收藏和下载不受影响。",
        confirmLabel = "移出",
        onDismiss = onDismiss,
        onConfirm = onConfirm
    )
}

@Composable
fun ConfirmDialog(
    title: String,
    body: String,
    confirmLabel: String,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
    destructive: Boolean = true
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = { Text(body) },
        confirmButton = {
            if (destructive) {
                TextButton(onClick = onConfirm) {
                    Text(confirmLabel, color = MaterialTheme.colorScheme.error)
                }
            } else {
                Button(onClick = onConfirm) { Text(confirmLabel) }
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("取消") } }
    )
}

@Composable
fun SettingsSwitch(title: String, checked: Boolean, subtitle: String? = null, horizontalInset: Dp = 16.dp, onChange: (Boolean) -> Unit) {
    InsetRow(
        title = title,
        subtitle = subtitle,
        horizontalInset = horizontalInset,
        rowModifier = Modifier.toggleable(checked, role = Role.Switch, onValueChange = onChange),
        trailing = { Switch(checked = checked, onCheckedChange = null) }
    )
}

@Composable
fun ReaderToggleRows(prefs: Preferences, store: PreferencesStore) {
    if (prefs.mode != ReadingMode.Scroll) {
        SettingsSwitch("轻点左右边缘翻页", prefs.tapZoneFlip) { on -> store.update { it.copy(tapZoneFlip = on) } }
        InsetDivider(endInset = 16.dp)
    }
    SettingsSwitch("音量键翻页", prefs.volumeKeyFlip) { on -> store.update { it.copy(volumeKeyFlip = on) } }
}

@Composable
fun <T> SegmentedSetting(
    title: String,
    items: List<T>,
    selected: T,
    label: (T) -> String,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    titleStyle: TextStyle = MaterialTheme.typography.labelLarge,
    titleColor: Color = MaterialTheme.colorScheme.onSurfaceVariant,
    spacing: Dp = 6.dp
) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(spacing)) {
        Text(title, style = titleStyle, color = titleColor)
        SegmentedControl(items = items, selected = selected, label = label, onSelect = onSelect)
        if (!subtitle.isNullOrBlank()) {
            Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
fun CircleActionButton(
    icon: ImageVector,
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    visualSize: Dp = 38.dp,
    iconSize: Dp = 20.dp,
    containerColor: Color = Color.Transparent,
    iconTint: Color = Color.Unspecified,
    badgeDot: Boolean = false
) {
    val colors = MaterialTheme.colorScheme
    val resolvedTint = if (iconTint != Color.Unspecified) iconTint
    else if (enabled) colors.onSurface else colors.onSurface.copy(alpha = 0.26f)
    Box(
        modifier
            .size(48.dp)
            .clip(CircleShape)
            .clickable(enabled = enabled, onClickLabel = contentDescription, onClick = onClick)
            .semantics { this.contentDescription = contentDescription },
        contentAlignment = Alignment.Center
    ) {
        Box(
            Modifier
                .size(visualSize)
                .clip(CircleShape)
                .background(containerColor),
            contentAlignment = Alignment.Center
        ) {
            Icon(icon, contentDescription = null, tint = resolvedTint, modifier = Modifier.size(iconSize))
            if (badgeDot) {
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

@Composable
fun SlimProgressBar(
    progress: Float,
    modifier: Modifier = Modifier,
    height: Dp = 4.dp,
    color: Color = Color.Unspecified
) {
    val colors = MaterialTheme.colorScheme
    LinearProgressIndicator(
        progress = { progress.coerceIn(0f, 1f) },
        modifier = modifier.height(height).clip(RoundedCornerShape(99.dp)),
        color = if (color != Color.Unspecified) color else colors.primary,
        trackColor = colors.surfaceContainerHigh,
        drawStopIndicator = {}
    )
}

@Composable
fun RatingInline(
    rating: String,
    suffix: String? = null,
    iconSize: Dp = 14.dp,
    textColor: Color = Color.Unspecified
) {
    val ratingVal = rating.takeIf { it.isNotBlank() && it != "0.0" } ?: return
    val resolvedColor = if (textColor != Color.Unspecified) textColor else MaterialTheme.colorScheme.onSurface
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        Icon(Icons.Filled.Star, contentDescription = null, tint = LocalEhColors.current.star, modifier = Modifier.size(iconSize))
        Text(
            if (!suffix.isNullOrBlank()) "$ratingVal ($suffix)" else ratingVal,
            style = MaterialTheme.typography.labelMedium.copy(fontFeatureSettings = "tnum"),
            color = resolvedColor
        )
    }
}

@Composable
fun GalleryHighlights(gallery: Gallery) {
    if (gallery.highlights.isNotEmpty()) {
        Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            gallery.highlights.forEach { CategoryDot(Color(it or (0xFF shl 24)), 11.dp) }
        }
    }
}

@Composable
fun GalleryMetaPills(gallery: Gallery, extraPill: String? = null) {
    val colors = MaterialTheme.colorScheme
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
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
        if (!extraPill.isNullOrBlank()) {
            StatusPill(
                text = extraPill,
                containerColor = colors.surfaceContainer,
                contentColor = colors.onSurfaceVariant
            )
        }
    }
}

@Composable
fun ResetScrollOnToken(token: Int, onReset: suspend () -> Unit) {
    var lastToken by rememberSaveable { mutableIntStateOf(token) }
    LaunchedEffect(token) {
        if (token != lastToken) {
            lastToken = token
            onReset()
        }
    }
}

@Composable
fun SheetLoadingRow(text: String, verticalPadding: Dp = 18.dp) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = verticalPadding),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically
    ) {
        CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
        Gap(10.dp)
        Text(text, style = MaterialTheme.typography.bodyMedium)
    }
}

/** Unified top safe-area padding covering both the system status bar and display punch-hole cutout. */
@Composable
fun Modifier.topSafePadding(): Modifier = this.windowInsetsPadding(
    WindowInsets.statusBars.union(WindowInsets.displayCutout).only(WindowInsetsSides.Top)
)

private var askedNotificationPermission = false

/**
 * Starts an offline download and politely asks for POST_NOTIFICATIONS once on Android 13+
 * so background download progress can appear in the system notification shade.
 */
@Composable
fun rememberDownloadStarter(vm: ReaderViewModel): (Gallery) -> Unit {
    val context = LocalContext.current
    var pendingJson by rememberSaveable { mutableStateOf<String?>(null) }
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        pendingJson?.let { raw ->
            readerResult { Gallery.fromJson(org.json.JSONObject(raw)) }.getOrNull()?.let(vm::enqueue)
        }
        pendingJson = null
    }
    return { gallery ->
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            !askedNotificationPermission &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            askedNotificationPermission = true
            pendingJson = gallery.toJson().toString()
            permissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            vm.enqueue(gallery)
        }
    }
}
