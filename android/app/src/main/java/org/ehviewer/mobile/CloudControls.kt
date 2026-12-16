package org.ehviewer.mobile

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.gestures.snapping.SnapPosition
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.ui.window.DialogProperties
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.height
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.zIndex
import kotlin.math.roundToInt
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.outlined.Menu
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

internal val Folder.displayName: String
    get() = label.takeUnless { it.isBlank() || it == "Favorites $slot" } ?: "收藏夹 ${slot + 1}"

internal fun List<Folder>.namedFirst(): List<Folder> =
    sortedWith(compareBy({ it.displayName.trim() == "收藏夹 ${it.slot + 1}" }, { it.slot }))

internal fun List<Folder>.inFolderOrder(order: List<Int>?): List<Folder> {
    if (order == null || order.sorted() != (0..9).toList()) return namedFirst()
    val bySlot = associateBy(Folder::slot)
    return order.mapNotNull(bySlot::get)
}

internal fun List<Folder>.moveFolder(from: Int, to: Int): List<Int> =
    map(Folder::slot).toMutableList().apply { add(to, removeAt(from)) }

internal class FolderOrder(private val app: ReaderApplication, member: String) {
    val storage = FolderPreferences(app, member)
    var slots by mutableStateOf(storage.slots)
        private set

    fun reload() { slots = storage.slots }

    fun save(next: List<Int>) {
        if (storage.move(next)) {
            reload()
            app.historySync.schedule(700)
        }
    }
}

@Composable
internal fun rememberFolderOrder(member: String, folders: List<Folder>): FolderOrder {
    val app = LocalContext.current.applicationContext as ReaderApplication
    val order = remember(member, app) { FolderOrder(app, member) }
    DisposableEffect(order) {
        val listener = android.content.SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == member) order.reload()
        }
        order.storage.prefs.registerOnSharedPreferenceChangeListener(listener)
        order.reload()
        onDispose { order.storage.prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    LaunchedEffect(order, folders) {
        if (folders.size == 10 && order.storage.pin(folders.namedFirst().map(Folder::slot))) {
            app.historySync.schedule(700)
        }
    }
    return order
}

@Composable
private fun FolderFilterChip(name: String, selected: Boolean, slot: Int?, modifier: Modifier, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val fill by animateColorAsState(if (selected) colors.primary else colors.surfaceContainerLow,
        animationSpec = tween(140), label = "收藏夹背景")
    val ink by animateColorAsState(if (selected) colors.onPrimary else colors.onSurface,
        animationSpec = tween(140), label = "收藏夹文字")
    Surface(
        selected = selected,
        onClick = onClick,
        modifier = modifier,
        shape = RoundedCornerShape(10.dp),
        color = fill,
        contentColor = ink,
        border = if (selected) null else BorderStroke(1.dp, colors.outlineVariant)
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 36.dp).padding(horizontal = 8.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally)
        ) {
            if (selected) Icon(Icons.Outlined.Check, contentDescription = null, modifier = Modifier.size(16.dp))
            else if (slot != null) CategoryDot(favoriteSlotColor(slot), 7.dp)
            Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelLarge,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal)
        }
    }
}

@Composable
internal fun FolderFilterRow(
    ordered: List<Folder>, active: Int?, scroll: LazyListState, select: (Int?) -> Unit, manage: () -> Unit
) {
    val scope = rememberCoroutineScope()
    val position = ordered.indexOfFirst { it.slot == active }.takeIf { it >= 0 }
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 14.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        FolderFilterChip("全部", active == null, null, Modifier.width(48.dp + 32.dp * LocalDensity.current.fontScale)) {
            if (active != null) select(null)
            else scope.launch { scroll.animateScrollToItem(0) }
        }
        BoxWithConstraints(Modifier.weight(1f)) {
            val density = LocalDensity.current
            val gap = 8.dp
            val gapPx = with(density) { gap.roundToPx() }
            val minPx = with(density) { (42.dp + 60.dp * fontScale).roundToPx() }
            val columns = ((constraints.maxWidth + gapPx) / (minPx + gapPx)).coerceIn(1, ordered.size)
            val available = constraints.maxWidth - (columns - 1) * gapPx
            // Distribute fractional pixels so any full group fits exactly, even at non-integer DPI.
            var previous by remember(constraints.maxWidth, columns) { mutableStateOf(active) }
            LaunchedEffect(active, position, ordered.map(Folder::slot), constraints.maxWidth, columns) {
                val first = scroll.firstVisibleItemIndex
                val target = when {
                    position == null -> 0
                    position < first -> position
                    position >= first + columns -> position - columns + 1
                    else -> first
                }
                val destination = target.coerceIn(0, ordered.size - columns)
                val animate = previous != active
                previous = active
                if (animate) scroll.animateScrollToItem(destination) else scroll.scrollToItem(destination)
            }
            LazyRow(
                state = scroll,
                flingBehavior = rememberSnapFlingBehavior(scroll, snapPosition = SnapPosition.Start),
                horizontalArrangement = Arrangement.spacedBy(gap)
            ) {
                items(ordered.size, key = { ordered[it].slot }) { index ->
                    val slot = ordered[index].slot
                    val width = available / columns + if (index % columns < available % columns) 1 else 0
                    FolderFilterChip(ordered[index].displayName, active == slot, slot, Modifier.width(with(density) { width.toDp() })) {
                        if (active != slot) select(slot)
                    }
                }
            }
        }
        FilledTonalIconButton(onClick = manage) {
            Icon(Icons.Outlined.FolderOpen, "管理收藏夹")
        }
    }
}

internal fun folderShift(index: Int, from: Int, to: Int): Int = when {
    index > from && index <= to -> -1
    index < from && index >= to -> 1
    else -> 0
}

private class FolderDrag(val from: Int, val initialScroll: Int) {
    var travel by mutableFloatStateOf(0f)
    var settling by mutableStateOf(false)

    fun offset(scroll: Int, height: Float, count: Int): Float =
        (travel + scroll - initialScroll).coerceIn(-from * height, (count - 1 - from) * height)

    fun destination(scroll: Int, height: Float, count: Int) =
        from + (offset(scroll, height, count) / height).roundToInt()
}

@Composable
internal fun CloudFoldersBar(
    folders: List<Folder>,
    active: Int?,
    member: String,
    select: (Int?) -> Unit,
    rename: suspend (String, Int, String) -> Unit
) {
    var remembered by remember { mutableStateOf(emptyMap<Int, String>()) }
    LaunchedEffect(folders) {
        if (folders.isNotEmpty()) remembered = remembered + folders.associate { it.slot to it.label }
    }
    val bySlot = (0..9).map { slot ->
        val raw = folders.firstOrNull { it.slot == slot }?.label ?: remembered[slot]
        Folder(slot, raw.orEmpty())
    }
    val order = rememberFolderOrder(member, folders)
    val ordered = bySlot.inFolderOrder(order.slots)
    var editing by remember { mutableStateOf<Int?>(null) }
    var expanded by remember { mutableStateOf(false) }
    val scroll = rememberLazyListState()
    val scope = rememberCoroutineScope()
    FolderFilterRow(ordered, active, scroll, select) { expanded = true }
    if (expanded) {
        val list = rememberScrollState()
        val rowHeight = 64.dp * LocalDensity.current.fontScale.coerceAtLeast(1f)
        val height = with(LocalDensity.current) { rowHeight.roundToPx().toFloat() }
        var drag by remember(height) { mutableStateOf<FolderDrag?>(null) }
        val destination by remember(drag) {
            derivedStateOf { drag?.destination(list.value, height, ordered.size) }
        }
        val gestureScope = rememberCoroutineScope()
        fun finishDrag(commit: Boolean) {
            val current = drag ?: return
            if (current.settling) return
            current.settling = true
            val end = if (commit) current.destination(list.value, height, ordered.size) else current.from
            gestureScope.launch {
                val target = (end - current.from) * height + current.initialScroll - list.value
                animate(current.travel, target, animationSpec = tween(145)) { value, _ -> current.travel = value }
                if (end != current.from) order.save(ordered.moveFolder(current.from, end))
                drag = null
            }
        }
        LaunchedEffect(drag) {
            val current = drag ?: return@LaunchedEffect
            var previous = withFrameNanos { it }
            while (!current.settling) {
                val now = withFrameNanos { it }
                val seconds = ((now - previous) / 1_000_000_000f).coerceAtMost(0.05f)
                previous = now
                val center = (current.from + 1.5f) * height + current.travel - current.initialScroll
                val edge = height * 0.9f
                val speed = when {
                    center < edge -> center - edge
                    center > list.viewportSize - edge -> center - list.viewportSize + edge
                    else -> 0f
                }
                if (speed != 0f && !current.settling) list.scrollBy(speed.coerceIn(-height, height) * 8 * seconds)
            }
        }
        AppBottomSheet(onDismiss = { expanded = false }) {
            Row(
                Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("管理收藏夹", style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f))
                TextButton(onClick = { expanded = false }) { Text("完成") }
            }
            // Keep ten rows mounted so an edge scroll cannot recycle the active handle.
            Column(Modifier.fillMaxWidth().navigationBarsPadding().verticalScroll(list).padding(bottom = 12.dp)) {
                for (index in -1..ordered.lastIndex) key(ordered.getOrNull(index)?.slot ?: -1) {
                    val folder = ordered.getOrNull(index)
                    val slot = folder?.slot
                    val name = folder?.displayName ?: "全部"
                    val selected = active == slot
                    val lifted = drag?.from == index
                    val shift = drag?.let { folderShift(index, it.from, destination ?: it.from) } ?: 0
                    val displacement by animateFloatAsState(shift * height, tween(155), label = "收藏夹让位")
                    ListItem(
                        modifier = Modifier.height(rowHeight).zIndex(if (lifted) 1f else 0f).graphicsLayer {
                            val current = drag
                            translationY = when {
                                current == null -> 0f
                                lifted -> current.offset(list.value, height, ordered.size)
                                else -> displacement
                            }
                        },
                        colors = ListItemDefaults.colors(
                            containerColor = if (lifted) MaterialTheme.colorScheme.surfaceContainerHighest
                            else MaterialTheme.colorScheme.surfaceContainerLow
                        ),
                        headlineContent = {
                            Row(
                                Modifier.heightIn(min = 48.dp).clickable(enabled = drag == null) {
                                    expanded = false
                                    if (!selected) select(slot)
                                    else if (slot == null) scope.launch { scroll.animateScrollToItem(0) }
                                },
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp)
                            ) {
                                if (slot != null) CategoryDot(favoriteSlotColor(slot), 10.dp) else Gap(10.dp)
                                Text(name, color = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                                    modifier = Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis)
                                if (selected) Icon(Icons.Outlined.Check, "当前收藏夹", tint = MaterialTheme.colorScheme.primary)
                            }
                        },
                        trailingContent = {
                            if (slot != null) {
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    IconButton(onClick = { editing = slot }) { Icon(Icons.Outlined.Edit, "重命名$name") }
                                    Box(
                                        Modifier.size(48.dp)
                                            .semantics {
                                                customActions = buildList {
                                                    if (index > 0) add(CustomAccessibilityAction("上移") {
                                                        order.save(ordered.moveFolder(index, index - 1))
                                                        true
                                                    })
                                                    if (index < ordered.lastIndex) add(CustomAccessibilityAction("下移") {
                                                        order.save(ordered.moveFolder(index, index + 1))
                                                        true
                                                    })
                                                }
                                            }
                                            .pointerInput(index, height, ordered) {
                                                detectDragGestures(
                                                    onDragStart = { if (drag == null) drag = FolderDrag(index, list.value) },
                                                    onDragCancel = { finishDrag(false) },
                                                    onDragEnd = { finishDrag(true) }
                                                ) { change, delta ->
                                                    change.consume()
                                                    drag?.takeIf { !it.settling }?.let { it.travel += delta.y }
                                                }
                                            },
                                        contentAlignment = Alignment.Center
                                    ) {
                                        Icon(Icons.Outlined.Menu, "拖动排序$name", tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                            }
                        }
                    )
                }
            }
        }
    }
    editing?.let { initial ->
        CloudInputDialog(initial, bySlot.map { it.displayName }, { editing = null }) { slot, value ->
            val before = ordered.map(Folder::slot)
            rename(member, slot, value)
            if (order.storage.slots == null) order.storage.pin(before)
            remembered = remembered + (slot to value)
        }
    }
}

@Composable
internal fun CloudInputDialog(
    initial: Int? = null,
    names: List<String> = emptyList(),
    dismiss: () -> Unit,
    submit: suspend (Int, String) -> Unit
) {
    val comment = initial == null
    val slot = initial ?: 0
    val focus = remember { FocusRequester() }
    var value by rememberSaveable(initial) { mutableStateOf(names.getOrNull(slot).orEmpty()) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val cleaned = value.trim()
    val tooLong = !comment && cleaned.length > 20
    val window = LocalWindowInfo.current.containerSize
    val compact = window.width > window.height || window.height < with(LocalDensity.current) { 600.dp.roundToPx() }
    AlertDialog(
        properties = DialogProperties(decorFitsSystemWindows = false),
        modifier = Modifier.systemBarsPadding().imePadding(),
        containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
        onDismissRequest = { if (!busy) dismiss() },
        title = { Text(if (comment) "发表评论" else "重命名收藏夹") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (!comment) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        CategoryDot(favoriteSlotColor(slot), 10.dp)
                        Text(names[slot], style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                }
                OutlinedTextField(
                    value = value, onValueChange = { value = it; error = null }, enabled = !busy,
                    modifier = Modifier.fillMaxWidth().focusRequester(focus), singleLine = !comment,
                    minLines = if (!comment) 1 else if (compact) 2 else 5,
                    maxLines = if (!comment) 1 else if (compact) 3 else 8,
                    shape = MaterialTheme.shapes.medium,
                    isError = tooLong,
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedContainerColor = MaterialTheme.colorScheme.surface,
                        unfocusedContainerColor = MaterialTheme.colorScheme.surface,
                        unfocusedBorderColor = MaterialTheme.colorScheme.outlineVariant
                    ),
                    placeholder = { Text(if (comment) "写下你的评论" else "新名称") }
                )
                LaunchedEffect(focus) { focus.requestFocus() }
                Text(
                    if (comment) "评论会以当前账号公开发表。" else "保存后同步到站点 · ${cleaned.length}/20",
                    style = MaterialTheme.typography.bodySmall,
                    color = if (tooLong) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant
                )
                if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        dismissButton = { TextButton(onClick = dismiss, enabled = !busy) { Text("取消") } },
        confirmButton = {
            Button(
                enabled = !busy && cleaned.isNotEmpty() && !tooLong && (comment || cleaned != names[slot]),
                onClick = {
                    if (!busy) {
                        busy = true
                        error = null
                        scope.launch {
                            readerResult { submit(slot, cleaned) }.fold(
                                onSuccess = { dismiss() },
                                onFailure = { busy = false; error = it.userMessage() }
                            )
                        }
                    }
                }
            ) { Text(if (comment) "发表" else "保存") }
        }
    )
}
