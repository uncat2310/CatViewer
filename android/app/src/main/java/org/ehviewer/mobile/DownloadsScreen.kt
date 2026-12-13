package org.ehviewer.mobile

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.MenuBook
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.Pause
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.work.WorkInfo

@Composable
fun DownloadsScreen(vm: ReaderViewModel, bottomPad: Dp = 84.dp) {
    val records by vm.downloads.collectAsStateWithLifecycle()
    val work by vm.work.collectAsStateWithLifecycle()
    val counts by vm.counts.collectAsStateWithLifecycle()
    var remove by rememberSaveable { mutableStateOf<String?>(null) }
    var export by rememberSaveable { mutableStateOf<String?>(null) }

    val startDownload = rememberDownloadStarter(vm)
    val exported: (android.net.Uri?) -> Unit = { uri ->
        val record = records[export]
        export = null
        if (uri != null && record != null) vm.export(record, uri)
    }
    val zip = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/zip"), exported)
    val cbz = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/vnd.comicbook+zip"), exported)

    val list = remember(records) { records.values.toList().asReversed() }
    val activeCount = list.count { r ->
        val st = work[r.gallery.key]?.state
        st in setOf(WorkInfo.State.ENQUEUED, WorkInfo.State.RUNNING, WorkInfo.State.BLOCKED)
    }
    val doneCount = list.count { r ->
        val c = maxOf(counts[r.gallery.key] ?: 0, work[r.gallery.key]?.progress?.getInt("completed", 0) ?: 0)
        r.gallery.pages > 0 && c >= r.gallery.pages
    }
    val subtitle = if (list.isEmpty()) null else "下载中 $activeCount · 已完成 $doneCount · 共 ${list.size} 项"

    Column(Modifier.fillMaxSize().topSafePadding()) {
        ScreenTitle("下载", subtitle = subtitle, showDivider = true)
        if (list.isEmpty()) {
            Box(
                Modifier.weight(1f).fillMaxWidth().padding(bottom = bottomPad),
                contentAlignment = Alignment.Center
            ) {
                StatePanel(
                    title = "还没有离线画廊",
                    body = "在画廊详情点击离线下载，完成后断网也能秒开阅读，并支持导出 CBZ / ZIP。",
                    icon = Icons.Outlined.Download
                )
            }
        } else {
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.TopCenter) {
                LazyColumn(
                    contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 10.dp, bottom = bottomPad),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.widthIn(max = 840.dp).fillMaxSize().clipToBounds()
                ) {
                items(list, key = { it.gallery.key }, contentType = { "download" }) { data ->
                    val gallery = data.gallery
                    val status = work[gallery.key]
                    val count = maxOf(counts[gallery.key] ?: 0, status?.progress?.getInt("completed", 0) ?: 0)
                        .coerceAtMost(gallery.pages)
                    val bytesPerSec = if (status?.state == WorkInfo.State.RUNNING) {
                        status.progress.getLong("bytesPerSec", 0L)
                    } else 0L
                    DownloadCard(
                        data = data,
                        work = status,
                        count = count,
                        bytesPerSec = bytesPerSec,
                        open = { vm.openReader(gallery, offline = true) },
                        openDetail = { vm.showDetail(gallery) },
                        openArchive = { vm.showDetail(gallery, openArchive = true) },
                        pause = { vm.app.transfer.pause(gallery.key) },
                        resume = { startDownload(gallery) },
                        delete = { remove = gallery.key },
                        export = { ext ->
                            export = gallery.key
                            val name = "${safeName(gallery.title)}.$ext"
                            if (ext == "cbz") cbz.launch(name) else zip.launch(name)
                        }
                    )
                }
            }
            }
        }
    }

    val item = records[remove]
    if (item != null) {
        AlertDialog(
            onDismissRequest = { remove = null },
            title = { Text("移除离线下载？") },
            text = { Text("将删除「${item.gallery.title}」的本地离线图片文件。") },
            confirmButton = {
                TextButton(onClick = { vm.deleteDownload(item); remove = null }) {
                    Text("移除", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = { TextButton(onClick = { remove = null }) { Text("取消") } }
        )
    }
}

@Composable
private fun DownloadCard(
    data: DownloadRecord,
    work: WorkInfo?,
    count: Int,
    bytesPerSec: Long,
    open: () -> Unit,
    openDetail: () -> Unit,
    openArchive: () -> Unit,
    pause: () -> Unit,
    resume: () -> Unit,
    delete: () -> Unit,
    export: (String) -> Unit
) {
    var show by remember { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current
    val gallery = data.gallery
    val total = gallery.pages
    val finished = total > 0 && count >= total
    val active = work?.state in setOf(WorkInfo.State.ENQUEUED, WorkInfo.State.RUNNING, WorkInfo.State.BLOCKED)
    val failed = work?.state == WorkInfo.State.FAILED && !finished
    val errorMsg = if (failed) work?.outputData?.getString("error") else null

    val (statusLabel, pillBg, pillInk) = when {
        finished -> Triple("已完成", extra.successContainer, extra.success)
        work?.state == WorkInfo.State.RUNNING -> Triple("下载中", colors.primaryContainer, colors.primary)
        active -> Triple("排队中", colors.surfaceContainerHigh, colors.onSurfaceVariant)
        failed -> Triple("下载失败", colors.errorContainer, colors.error)
        else -> Triple("已暂停", colors.surfaceContainerHigh, colors.onSurfaceVariant)
    }
    val barColor = when {
        finished -> extra.success
        failed -> colors.error
        else -> colors.primary
    }
    val pct = if (total > 0) (count * 100 / total).coerceIn(0, 100) else 0

    Surface(
        shape = RoundedCornerShape(14.dp),
        color = colors.surfaceContainerLowest,
        border = BorderStroke(0.75.dp, extra.cardBorder)
    ) {
        Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.Top
            ) {
                Cover(gallery.cover, Modifier.size(56.dp, 76.dp), radius = 9.dp)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        gallery.title,
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        StatusPill(statusLabel, pillBg, pillInk)
                        val rateText = if (work?.state == WorkInfo.State.RUNNING) formatTransferRate(bytesPerSec) else ""
                        Text(
                            if (rateText.isNotEmpty()) "$count / $total 页 ($pct%) · $rateText" else "$count / $total 页 ($pct%)",
                            style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                            color = colors.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    LinearProgressIndicator(
                        progress = { (count.toFloat() / total.coerceAtLeast(1)).coerceIn(0f, 1f) },
                        modifier = Modifier.fillMaxWidth().height(4.dp).clip(RoundedCornerShape(99.dp)),
                        color = barColor,
                        trackColor = colors.surfaceContainerHigh,
                        drawStopIndicator = {}
                    )
                }
                Box {
                    GlyphButton(Icons.Outlined.MoreVert, "更多下载操作", { show = true })
                    DropdownMenu(show, { show = false }) {
                        DropdownMenuItem(text = { Text("查看画廊详情") }, onClick = { show = false; openDetail() })
                        DropdownMenuItem(text = { Text("导出 CBZ") }, enabled = finished, onClick = { show = false; export("cbz") })
                        DropdownMenuItem(text = { Text("导出 ZIP") }, enabled = finished, onClick = { show = false; export("zip") })
                        DropdownMenuItem(
                            text = { Text("移除下载", color = colors.error) },
                            onClick = { show = false; delete() }
                        )
                    }
                }
            }

            if (!errorMsg.isNullOrBlank()) {
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Text(
                        errorMsg,
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.error,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f)
                    )
                    Surface(
                        onClick = openArchive,
                        shape = RoundedCornerShape(999.dp),
                        color = colors.primaryContainer
                    ) {
                        Text(
                            "改下官方原包 →",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.primary,
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp)
                        )
                    }
                }
            }

            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Button(
                    onClick = open,
                    enabled = count > 0,
                    shape = RoundedCornerShape(10.dp),
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 0.dp),
                    modifier = Modifier.height(44.dp)
                ) {
                    Icon(Icons.AutoMirrored.Outlined.MenuBook, contentDescription = null, modifier = Modifier.size(16.dp))
                    Gap(5.dp)
                    Text("阅读", style = MaterialTheme.typography.labelLarge)
                }
                if (!finished) {
                    FilledTonalIconButton(
                        onClick = if (active) pause else resume,
                        modifier = Modifier.size(48.dp)
                    ) {
                        Icon(
                            if (active) Icons.Outlined.Pause else Icons.Outlined.PlayArrow,
                            contentDescription = if (active) "暂停下载" else "继续下载",
                            modifier = Modifier.size(18.dp)
                        )
                    }
                }
                Spacer(Modifier.weight(1f))
                Text(
                    data.quality.label,
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.onSurfaceVariant
                )
            }
        }
    }
}
