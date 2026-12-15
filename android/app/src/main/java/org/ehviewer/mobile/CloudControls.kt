package org.ehviewer.mobile

import androidx.compose.foundation.gestures.snapping.SnapPosition
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

internal val Folder.displayName: String
    get() = label.takeUnless { it.isBlank() || it == "Favorites $slot" } ?: "收藏夹 ${slot + 1}"

@Composable
internal fun CloudFoldersBar(state: BrowseState, vm: ReaderViewModel) {
    val active = state.request.folder
    val folders = state.result.value?.folders.orEmpty()
    var remembered by remember { mutableStateOf(emptyMap<Int, String>()) }
    LaunchedEffect(folders) {
        if (folders.isNotEmpty()) remembered = remembered + folders.associate { it.slot to it.label }
    }
    val names = (0..9).map { slot ->
        val raw = folders.firstOrNull { it.slot == slot }?.label ?: remembered[slot]
        Folder(slot, raw.orEmpty()).displayName
    }
    var editing by remember { mutableStateOf<Int?>(null) }
    var expanded by remember { mutableStateOf(false) }
    val scroll = rememberLazyListState()
    val scope = rememberCoroutineScope()
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 14.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        FilterChip(active == null, {
            if (active != null) vm.cloudFolder(null)
            else scope.launch { scroll.animateScrollToItem(0) }
        }, label = { Text("全部") })
        BoxWithConstraints(Modifier.weight(1f)) {
            val density = LocalDensity.current
            val gap = 8.dp
            val gapPx = with(density) { gap.roundToPx() }
            val minPx = with(density) { (42.dp + 60.dp * fontScale).roundToPx() }
            val columns = ((constraints.maxWidth + gapPx) / (minPx + gapPx)).coerceIn(1, names.size)
            val available = constraints.maxWidth - (columns - 1) * gapPx
            // Distribute fractional pixels so any full group fits exactly, even at non-integer DPI.
            LaunchedEffect(active, constraints.maxWidth, columns) {
                val first = scroll.firstVisibleItemIndex
                val target = when {
                    active == null -> 0
                    active < first -> active
                    active >= first + columns -> active - columns + 1
                    else -> first
                }
                scroll.scrollToItem(target.coerceIn(0, names.size - columns))
            }
            LazyRow(
                state = scroll,
                flingBehavior = rememberSnapFlingBehavior(scroll, snapPosition = SnapPosition.Start),
                horizontalArrangement = Arrangement.spacedBy(gap)
            ) {
                items(names.size) { slot ->
                    val width = available / columns + if (slot % columns < available % columns) 1 else 0
                    FilterChip(
                        modifier = Modifier.width(with(density) { width.toDp() }),
                        selected = active == slot,
                        onClick = { if (active != slot) vm.cloudFolder(slot) },
                        label = {
                            Row(
                                Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally)
                            ) {
                                CategoryDot(favoriteSlotColor(slot), 7.dp)
                                Text(names[slot], maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    )
                }
            }
        }
        Box {
            IconButton(onClick = { expanded = true }) {
                Icon(Icons.Outlined.FolderOpen, "管理收藏夹")
            }
            DropdownMenu(expanded, { expanded = false }) {
                DropdownMenuItem(text = { Text("重命名收藏夹…") }, onClick = {
                    expanded = false
                    editing = active ?: 0
                })
                HorizontalDivider()
                names.forEachIndexed { slot, name ->
                    DropdownMenuItem(
                        text = { Text(if (slot == active) "✓ $name" else name) },
                        leadingIcon = { CategoryDot(favoriteSlotColor(slot), 8.dp) },
                        onClick = { expanded = false; if (slot != active) vm.cloudFolder(slot) }
                    )
                }
            }
        }
    }
    editing?.let { initial ->
        CloudInputDialog(initial, names, { editing = null }) { slot, value ->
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
    var slot by remember { mutableIntStateOf(initial ?: 0) }
    var menu by remember { mutableStateOf(false) }
    var value by remember { mutableStateOf(names.getOrNull(slot).orEmpty()) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val cleaned = value.trim()
    AlertDialog(
        onDismissRequest = { if (!busy) dismiss() },
        title = { Text(if (comment) "发表评论" else "重命名收藏夹") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (!comment) {
                    Box {
                        TextButton(onClick = { menu = true }, enabled = !busy) {
                            CategoryDot(favoriteSlotColor(slot), 8.dp)
                            Text("  ${names[slot]} ▾", maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        DropdownMenu(menu, { menu = false }) {
                            names.forEachIndexed { i, name ->
                                DropdownMenuItem(text = { Text(name) }, onClick = {
                                    slot = i; value = name; menu = false; error = null
                                })
                            }
                        }
                    }
                }
                OutlinedTextField(
                    value = value, onValueChange = { value = it }, enabled = !busy,
                    modifier = Modifier.fillMaxWidth(), singleLine = !comment,
                    minLines = if (comment) 4 else 1, maxLines = if (comment) 8 else 1,
                    label = { Text(if (comment) "评论内容" else "新名称") },
                    supportingText = { Text(if (comment) "评论会以当前账号公开发表。" else "同步到站点 · ${value.length}/20") }
                )
                if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        dismissButton = { TextButton(onClick = dismiss, enabled = !busy) { Text("取消") } },
        confirmButton = {
            TextButton(
                enabled = !busy && cleaned.isNotEmpty() && (comment || (cleaned.length <= 20 && cleaned != names[slot])),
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
