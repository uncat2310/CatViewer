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
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.ui.window.DialogProperties
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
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
            LaunchedEffect(active, position, constraints.maxWidth, columns) {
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

@Composable
internal fun CloudFoldersBar(state: BrowseState, vm: ReaderViewModel) {
    val active = state.request.folder
    val folders = state.result.value?.folders.orEmpty()
    var remembered by remember { mutableStateOf(emptyMap<Int, String>()) }
    LaunchedEffect(folders) {
        if (folders.isNotEmpty()) remembered = remembered + folders.associate { it.slot to it.label }
    }
    val bySlot = (0..9).map { slot ->
        val raw = folders.firstOrNull { it.slot == slot }?.label ?: remembered[slot]
        Folder(slot, raw.orEmpty())
    }
    val ordered = bySlot.namedFirst()
    var editing by remember { mutableStateOf<Int?>(null) }
    var expanded by remember { mutableStateOf(false) }
    val scroll = rememberLazyListState()
    val scope = rememberCoroutineScope()
    FolderFilterRow(ordered, active, scroll, vm::cloudFolder) { expanded = true }
    if (expanded) {
        AppBottomSheet(onDismiss = { expanded = false }) {
            Text("云端收藏夹", style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
            LazyColumn(Modifier.fillMaxWidth().navigationBarsPadding().padding(bottom = 12.dp)) {
                items(ordered.size + 1) { index ->
                    val folder = ordered.getOrNull(index - 1)
                    val slot = folder?.slot
                    val name = folder?.displayName ?: "全部"
                    val selected = active == slot
                    ListItem(
                        modifier = Modifier.clickable {
                            expanded = false
                            if (!selected) vm.cloudFolder(slot)
                            else if (slot == null) scope.launch { scroll.animateScrollToItem(0) }
                        },
                        colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow),
                        headlineContent = {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                if (slot != null) CategoryDot(favoriteSlotColor(slot), 10.dp) else Gap(10.dp)
                                Text(name, color = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                                    modifier = Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis)
                                if (selected) Icon(Icons.Outlined.Check, "当前收藏夹", tint = MaterialTheme.colorScheme.primary)
                            }
                        },
                        trailingContent = {
                            if (slot != null) IconButton(onClick = { expanded = false; editing = slot }) {
                                Icon(Icons.Outlined.Edit, "重命名$name")
                            }
                        }
                    )
                }
            }
        }
    }
    editing?.let { initial ->
        CloudInputDialog(initial, bySlot.map { it.displayName }, { editing = null }) { slot, value ->
            vm.app.repository.renameFolder(slot, value)
            remembered = remembered + (slot to value)
            vm.invalidateCloudCatalog()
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
