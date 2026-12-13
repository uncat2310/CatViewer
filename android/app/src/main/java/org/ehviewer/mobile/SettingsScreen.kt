package org.ehviewer.mobile

import android.annotation.SuppressLint
import android.content.Intent
import android.graphics.Bitmap
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.net.toUri
import androidx.lifecycle.compose.collectAsStateWithLifecycle

private data class SheetOption(val value: String, val label: String, val subtitle: String? = null)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(vm: ReaderViewModel, bottomPad: Dp = 84.dp) {
    val prefs by vm.preferences.collectAsStateWithLifecycle()
    val session by vm.session.collectAsStateWithLifecycle()
    val busy by vm.accountBusy.collectAsStateWithLifecycle()
    val error by vm.accountError.collectAsStateWithLifecycle()
    val quota by vm.quota.collectAsStateWithLifecycle()
    val updateState by vm.updateInfo.collectAsStateWithLifecycle()
    val updateProgress by vm.updateProgress.collectAsStateWithLifecycle()
    val bytes by vm.cacheBytes.collectAsStateWithLifecycle()
    val context = LocalContext.current

    var dialog by rememberSaveable { mutableStateOf("") }
    var sheet by rememberSaveable { mutableStateOf("") }
    var cookies by remember { mutableStateOf("") }
    var proxy by rememberSaveable(prefs.proxy) { mutableStateOf(prefs.proxy) }
    var resetArmed by remember { mutableStateOf(false) }

    val store = vm.app.preferences
    val colors = MaterialTheme.colorScheme
    val extra = LocalEhColors.current

    Column(Modifier.fillMaxSize().topSafePadding()) {
        ScreenTitle("设置", showDivider = true)
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.TopCenter) {
            LazyColumn(
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 12.dp, bottom = bottomPad),
                verticalArrangement = Arrangement.spacedBy(16.dp),
                modifier = Modifier.widthIn(max = 760.dp).fillMaxSize().clipToBounds()
            ) {
            // 1. Account & Image Quota Group (Apple ID-style progressive disclosure)
            item(key = "account") {
                InsetGroup(title = "账号与站点") {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .then(
                                if (session.connected) Modifier.clickable(enabled = !busy) { sheet = "account" }
                                else Modifier
                            )
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Box(Modifier.size(46.dp)) {
                            Image(
                                painter = painterResource(R.drawable.ic_brand_cat),
                                contentDescription = null,
                                modifier = Modifier
                                    .fillMaxSize()
                                    .clip(RoundedCornerShape(13.dp))
                                    .border(0.5.dp, extra.coverBorder, RoundedCornerShape(13.dp))
                            )
                            if (session.connected) {
                                Box(
                                    Modifier
                                        .align(Alignment.BottomEnd)
                                        .size(13.dp)
                                        .clip(CircleShape)
                                        .background(if (session.privateReady) extra.success else extra.warning)
                                        .border(2.dp, colors.surfaceContainerLowest, CircleShape)
                                )
                            }
                        }
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(
                                if (session.connected) "ID ${session.member}" else "未登录账号",
                                style = MaterialTheme.typography.titleMedium.copy(fontFeatureSettings = "tnum")
                            )
                            Text(
                                when {
                                    busy -> "正在验证站点会话…"
                                    !session.connected -> "登录后可访问里站与云端收藏"
                                    session.privateReady -> "表站 · 里站已解锁"
                                    else -> "表站已登录 · 里站未就绪"
                                },
                                style = MaterialTheme.typography.bodySmall,
                                color = when {
                                    session.connected && !session.privateReady && !busy -> extra.warning
                                    else -> colors.onSurfaceVariant
                                }
                            )
                        }
                        if (busy) {
                            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                        } else if (session.connected) {
                            Icon(
                                Icons.Outlined.ChevronRight,
                                contentDescription = "管理账号",
                                tint = colors.onSurfaceVariant.copy(alpha = 0.55f),
                                modifier = Modifier.size(19.dp)
                            )
                        }
                    }

                    if (!error.isNullOrBlank()) {
                        Text(
                            error.orEmpty(),
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.error,
                            modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 10.dp)
                        )
                    }

                    if (!session.connected) {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 14.dp),
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            Button(
                                onClick = { vm.setLogin(true) },
                                enabled = !busy,
                                shape = RoundedCornerShape(11.dp),
                                modifier = Modifier.weight(1f).height(42.dp)
                            ) { Text("网页登录") }
                            FilledTonalButton(
                                onClick = { dialog = "cookies" },
                                enabled = !busy,
                                shape = RoundedCornerShape(11.dp),
                                modifier = Modifier.weight(1f).height(42.dp)
                            ) { Text("导入 Cookie") }
                        }
                    }

                    InsetDivider()

                    // Structured Image Quota Row (pill aligned with title, full-width summary below)
                    Column(
                        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        val q = quota.value
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Row(
                                Modifier.weight(1f),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                Text("图片配额", style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium))
                                if (q != null && q.mode != "account") {
                                    StatusPill(
                                        text = if (q.mode == "ip_unrestricted") "IP 无限制" else "IP 受限",
                                        containerColor = if (q.mode == "ip_unrestricted") extra.successContainer else extra.warningContainer,
                                        contentColor = if (q.mode == "ip_unrestricted") extra.success else extra.warning
                                    )
                                }
                            }
                            IconButton(
                                onClick = { resetArmed = false; vm.imageQuota() },
                                enabled = !quota.busy,
                                modifier = Modifier.size(48.dp)
                            ) {
                                if (quota.busy) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                                else Icon(Icons.Outlined.Refresh, contentDescription = "刷新图片配额", modifier = Modifier.size(20.dp))
                            }
                        }
                        val sub = when {
                            quota.busy && q == null -> "正在查询配额…"
                            q != null -> q.summary
                            quota.error != null -> quota.error.orEmpty()
                            else -> "点击右侧刷新按钮查询原图与图片配额"
                        }
                        Text(
                            sub,
                            style = MaterialTheme.typography.bodySmall.copy(fontFeatureSettings = "tnum"),
                            color = if (quota.error != null && q == null) colors.error else colors.onSurfaceVariant
                        )

                        if (q != null && q.mode == "account" && q.limit > 0) {
                            val ratio = (q.used.toFloat() / q.limit).coerceIn(0f, 1f)
                            LinearProgressIndicator(
                                progress = { ratio },
                                modifier = Modifier.fillMaxWidth().height(5.dp).clip(RoundedCornerShape(99.dp)),
                                color = if (ratio > 0.85f) colors.error else colors.primary,
                                trackColor = colors.surfaceContainerHigh,
                                drawStopIndicator = {}
                            )
                            if (q.used > 0 && q.resetCost > 0) {
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                                    TextButton(
                                        onClick = {
                                            if (resetArmed) {
                                                resetArmed = false
                                                vm.resetQuota()
                                            } else {
                                                resetArmed = true
                                            }
                                        },
                                        enabled = !quota.busy
                                    ) {
                                        Text(
                                            if (resetArmed) "再次点击确认消耗 ${q.resetCost} GP 重置" else "重置配额 (${q.resetCost} GP)",
                                            color = if (resetArmed) colors.error else colors.primary
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 2. Appearance Group (Inline Segmented Controls!)
            item(key = "appearance") {
                InsetGroup(title = "外观") {
                    Column(
                        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Text("界面主题", style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium))
                        SegmentedControl(
                            items = Appearance.entries,
                            selected = prefs.appearance,
                            label = Appearance::label,
                            onSelect = { theme -> store.update { it.copy(appearance = theme) } }
                        )
                    }
                    InsetDivider()
                    Column(
                        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Text("画廊列表布局", style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium))
                        SegmentedControl(
                            items = listOf(false, true),
                            selected = prefs.compactCatalog,
                            label = { if (it) "详细列表" else "封面网格" },
                            onSelect = { compact -> store.update { it.copy(compactCatalog = compact) } }
                        )
                    }
                }
            }

            // 3. Reading & Image Quality Group
            item(key = "reading") {
                InsetGroup(title = "阅读与画质") {
                    InsetRow(
                        title = "默认阅读模式",
                        value = prefs.mode.label,
                        onClick = { sheet = "mode" }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "图片画质策略",
                        subtitle = prefs.quality.subtitle,
                        value = prefs.quality.label,
                        onClick = { sheet = "quality" }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "画面适配方式",
                        value = prefs.fit.label,
                        onClick = { sheet = "fit" }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "智能预读页数",
                        subtitle = "阅读时提前下载并解码后续页面，提升翻页流畅度",
                        value = if (prefs.prefetch == 0) "关闭" else "${prefs.prefetch} 页",
                        onClick = { sheet = "prefetch" }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "点击屏幕左右边缘翻页",
                        subtitle = "轻点屏幕中央显示或隐藏控制栏",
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
                        title = "沉浸模式显示角标页码",
                        trailing = {
                            Switch(
                                checked = prefs.showReaderStatus,
                                onCheckedChange = { on -> store.update { it.copy(showReaderStatus = on) } }
                            )
                        }
                    )
                }
            }

            // 4. Network & Cache Storage Group
            item(key = "network") {
                InsetGroup(title = "网络与缓存") {
                    InsetRow(
                        title = "自定义代理",
                        subtitle = if (prefs.proxy.isBlank()) "当前跟随系统网络 / VPN" else prefs.proxy,
                        value = if (prefs.proxy.isBlank()) "系统默认" else "已开启",
                        onClick = { dialog = "proxy" }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "离线下载并发数",
                        subtitle = "标准画质并发提速；优先原图限 2 线程，严格原图限 1 线程",
                        value = "${prefs.downloadParallelism} 线程",
                        onClick = { sheet = "parallel" }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "仅在 Wi-Fi 下离线下载",
                        subtitle = "后台下载遵循系统省电调度，无下载任务时零驻留",
                        trailing = {
                            Switch(
                                checked = prefs.wifiOnlyDownload,
                                onCheckedChange = { on -> store.update { it.copy(wifiOnlyDownload = on) } }
                            )
                        }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "列表与详情缓存时长",
                        value = if (prefs.metaMinutes == 0) "关闭" else "${prefs.metaMinutes} 分钟",
                        onClick = { sheet = "meta" }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "图片缓存上限",
                        value = "${prefs.cacheMb} MB",
                        onClick = { sheet = "cacheMb" }
                    )
                    InsetDivider()
                    // Visual Cache Meter Row
                    Column(
                        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Row(
                            Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text("已占用缓存", style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium))
                                Text(
                                    "${bytes?.let(::storageSize) ?: "计算中…"} / ${prefs.cacheMb} MB",
                                    style = MaterialTheme.typography.bodySmall.copy(fontFeatureSettings = "tnum"),
                                    color = colors.onSurfaceVariant
                                )
                            }
                            OutlinedButton(
                                onClick = { dialog = "cache" },
                                shape = RoundedCornerShape(10.dp)
                            ) { Text("清理缓存") }
                        }
                        val ratio = ((bytes ?: 0L).toFloat() / (prefs.cacheMb * 1024L * 1024L).coerceAtLeast(1L)).coerceIn(0f, 1f)
                        LinearProgressIndicator(
                            progress = { ratio },
                            modifier = Modifier.fillMaxWidth().height(4.dp).clip(RoundedCornerShape(99.dp)),
                            trackColor = colors.surfaceContainerHigh,
                            drawStopIndicator = {}
                        )
                    }
                }
            }

            // 5. Software Update Group (GitHub Releases Auto-Update)
            item(key = "updates") {
                val uInfo = updateState.value
                val hasNew = uInfo?.hasUpdate == true
                val progress = updateProgress
                val downloading = progress != null
                InsetGroup(title = "软件更新") {
                    InsetRow(
                        title = "启动时自动检测更新",
                        subtitle = "后台静默检查 GitHub 新版本，不影响启动速度",
                        trailing = {
                            Switch(
                                checked = prefs.autoCheckUpdates,
                                onCheckedChange = { on -> store.update { it.copy(autoCheckUpdates = on) } }
                            )
                        }
                    )
                    InsetDivider()
                    Column(
                        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                                ) {
                                    Text(
                                        "当前版本 v$CURRENT_APP_VERSION",
                                        style = MaterialTheme.typography.bodyLarge.copy(
                                            fontWeight = FontWeight.Medium,
                                            fontFeatureSettings = "tnum"
                                        )
                                    )
                                    if (uInfo != null && uInfo.hasUpdate) {
                                        StatusPill(
                                            text = "新版 v${uInfo.latestVersion}",
                                            containerColor = colors.primaryContainer,
                                            contentColor = colors.primary
                                        )
                                    } else if (uInfo != null && updateState.error == null) {
                                        StatusPill(
                                            text = "已是最新",
                                            containerColor = extra.successContainer,
                                            contentColor = extra.success
                                        )
                                    }
                                }
                                val desc = when {
                                    progress != null -> progress.message
                                    updateState.busy -> "正在连接 GitHub 检查更新…"
                                    updateState.error != null -> updateState.error.orEmpty()
                                    uInfo != null && uInfo.hasUpdate -> buildString {
                                        append("发现新版本 v${uInfo.latestVersion}")
                                        if (uInfo.assetSize > 0L) append(" · ${storageSize(uInfo.assetSize)}")
                                    }
                                    uInfo != null -> "当前已是 GitHub 最新发布版本"
                                    else -> "支持自动检测 GitHub 新版并一键下载安装"
                                }
                                Text(
                                    desc,
                                    style = MaterialTheme.typography.bodySmall.copy(fontFeatureSettings = "tnum"),
                                    color = if (updateState.error != null && !downloading) colors.error else colors.onSurfaceVariant
                                )
                            }
                            if (downloading) {
                                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                            } else if (hasNew && uInfo?.downloadUrl?.isNotBlank() == true) {
                                Button(
                                    onClick = vm::installUpdate,
                                    shape = RoundedCornerShape(10.dp),
                                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 0.dp),
                                    modifier = Modifier.height(36.dp)
                                ) { Text("立即更新") }
                            } else {
                                OutlinedButton(
                                    onClick = { vm.checkUpdates(manual = true) },
                                    enabled = !updateState.busy,
                                    shape = RoundedCornerShape(10.dp),
                                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 0.dp),
                                    modifier = Modifier.height(36.dp)
                                ) { Text(if (updateState.busy) "检查中" else "检查更新") }
                            }
                        }

                        if (progress != null) {
                            LinearProgressIndicator(
                                progress = { (progress.percent / 100f).coerceIn(0f, 1f) },
                                modifier = Modifier.fillMaxWidth().height(4.dp).clip(RoundedCornerShape(99.dp)),
                                trackColor = colors.surfaceContainerHigh,
                                drawStopIndicator = {}
                            )
                            Text(
                                if (progress.total > 0L) "${storageSize(progress.downloaded)} / ${storageSize(progress.total)} (${progress.percent}%)" else "${progress.percent}%",
                                style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                                color = colors.onSurfaceVariant
                            )
                        }

                        if (!downloading && uInfo != null && uInfo.hasUpdate) {
                            if (uInfo.releaseNotes.isNotBlank()) {
                                Text(
                                    uInfo.releaseNotes.take(400),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.onSurfaceVariant
                                )
                            }
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                                TextButton(onClick = {
                                    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, uInfo.releaseUrl.toUri())) }
                                }) { Text("查看 GitHub 发布页") }
                            }
                        }
                    }
                }
            }

            // 6. About Group
            item(key = "about") {
                InsetGroup(title = "关于") {
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Image(
                            painter = painterResource(R.drawable.ic_brand_cat),
                            contentDescription = null,
                            modifier = Modifier.size(38.dp).clip(RoundedCornerShape(10.dp))
                        )
                        Column(Modifier.weight(1f)) {
                            Text("CatViewer", style = MaterialTheme.typography.titleSmall)
                            Text(
                                "v$CURRENT_APP_VERSION · 已预设推荐阅读与缓存参数",
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.onSurfaceVariant
                            )
                        }
                    }
                    InsetDivider()
                    InsetRow(
                        title = "恢复推荐默认设置",
                        subtitle = "重置阅读、预读与缓存参数为最佳开箱配置（不影响账号与代理）",
                        onClick = {
                            store.resetRecommended()
                            vm.message.value = "已恢复推荐默认设置"
                        }
                    )
                }
            }
        }
    }

    // Account Management Bottom Sheet (Progressive disclosure when logged in)
    if (sheet == "account" && session.connected) {
        val accountSheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(
            onDismissRequest = { sheet = "" },
            sheetState = accountSheetState,
            containerColor = colors.surfaceContainerLow
        ) {
            SyncSheetSystemBars()
            Column(
                Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 20.dp, vertical = 6.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Image(
                        painter = painterResource(R.drawable.ic_brand_cat),
                        contentDescription = null,
                        modifier = Modifier
                            .size(44.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .border(0.5.dp, extra.coverBorder, RoundedCornerShape(12.dp))
                    )
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(
                            "ID ${session.member}",
                            style = MaterialTheme.typography.titleLarge.copy(fontFeatureSettings = "tnum")
                        )
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp)
                        ) {
                            StatusPill("表站已登录", extra.successContainer, extra.success)
                            StatusPill(
                                text = if (session.privateReady) "里站已解锁" else "里站未就绪",
                                containerColor = if (session.privateReady) extra.successContainer else extra.warningContainer,
                                contentColor = if (session.privateReady) extra.success else extra.warning
                            )
                        }
                    }
                }

                InsetGroup {
                    InsetRow(
                        title = "刷新里站通行证",
                        value = if (session.privateReady) "已就绪" else "点击获取",
                        onClick = { sheet = ""; vm.refreshPass() }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "验证当前会话",
                        onClick = { sheet = ""; vm.probeSession() }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "切换 / 重新登录",
                        onClick = {
                            sheet = ""
                            CookieManager.getInstance().apply {
                                removeAllCookies(null)
                                flush()
                            }
                            vm.setLogin(true)
                        }
                    )
                    InsetDivider()
                    InsetRow(
                        title = "导入 Cookie",
                        onClick = { sheet = ""; dialog = "cookies" }
                    )
                }

                InsetGroup {
                    InsetRow(
                        title = "退出当前账号",
                        titleColor = colors.error,
                        onClick = { sheet = ""; dialog = "logout" }
                    )
                }
                Spacer(Modifier.height(6.dp))
            }
        }
    }

    // Option Picker Bottom Sheet
    if (sheet.isNotEmpty() && sheet != "account") {
        val spec = when (sheet) {
            "mode" -> PickerSpec(
                "默认阅读模式",
                prefs.mode.name,
                ReadingMode.entries.map {
                    SheetOption(it.name, if (it == ReadingMode.Single) "${it.label}（推荐）" else it.label)
                }
            ) { v -> store.update { it.copy(mode = enumOr(v, ReadingMode.Single)) } }
            "quality" -> PickerSpec(
                "图片画质策略",
                prefs.quality.name,
                PictureQuality.entries.map {
                    SheetOption(it.name, if (it == PictureQuality.Standard) "${it.label}（推荐）" else it.label, it.subtitle)
                }
            ) { v -> store.update { it.copy(quality = enumOr(v, PictureQuality.Standard)) } }
            "fit" -> PickerSpec(
                "画面适配方式",
                prefs.fit.name,
                Fit.entries.map {
                    SheetOption(it.name, if (it == Fit.Screen) "${it.label}（推荐）" else it.label)
                }
            ) { v -> store.update { it.copy(fit = enumOr(v, Fit.Screen)) } }
            "prefetch" -> PickerSpec(
                "智能预读页数",
                prefs.prefetch.toString(),
                listOf(0, 4, 8, 12, 15).map {
                    val text = when (it) {
                        0 -> "关闭预读"
                        12 -> "预读 12 页（推荐）"
                        else -> "预读 $it 页"
                    }
                    SheetOption(it.toString(), text)
                }
            ) { v -> store.update { it.copy(prefetch = v.toIntOrNull() ?: 12) } }
            "parallel" -> PickerSpec(
                "离线下载并发数",
                prefs.downloadParallelism.toString(),
                listOf(2, 4, 6, 8).map { SheetOption(it.toString(), if (it == 6) "6 线程（推荐）" else "$it 线程") }
            ) { v -> store.update { it.copy(downloadParallelism = v.toIntOrNull() ?: 6) } }
            "meta" -> PickerSpec(
                "列表与详情缓存时长",
                prefs.metaMinutes.toString(),
                listOf(0, 5, 15, 30, 60, 120).map {
                    val text = when (it) {
                        0 -> "不缓存"
                        15 -> "15 分钟（推荐）"
                        else -> "$it 分钟"
                    }
                    SheetOption(it.toString(), text)
                }
            ) { v -> store.update { it.copy(metaMinutes = v.toIntOrNull() ?: 15) } }
            "cacheMb" -> PickerSpec(
                "图片缓存上限",
                prefs.cacheMb.toString(),
                listOf(128, 256, 512, 1024, 2048).map {
                    SheetOption(it.toString(), if (it == 1024) "1024 MB（推荐）" else "$it MB")
                }
            ) { v -> store.update { it.copy(cacheMb = v.toIntOrNull() ?: 1024) } }
            else -> null
        }
        if (spec != null) {
            val pickerSheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
            ModalBottomSheet(
                onDismissRequest = { sheet = "" },
                sheetState = pickerSheetState,
                containerColor = colors.surfaceContainerLow
            ) {
                SyncSheetSystemBars()
                Column(
                    Modifier
                        .fillMaxWidth()
                        .navigationBarsPadding()
                        .padding(horizontal = 20.dp, vertical = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Text(spec.title, style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(bottom = 8.dp))
                    InsetGroup {
                        Column(Modifier.fillMaxWidth().selectableGroup()) {
                            spec.options.forEachIndexed { idx, opt ->
                                val selected = opt.value == spec.current
                                Row(
                                    Modifier
                                        .fillMaxWidth()
                                        .heightIn(min = 52.dp)
                                        .selectable(
                                            selected = selected,
                                            role = Role.RadioButton,
                                            onClick = { spec.onPick(opt.value); sheet = "" }
                                        )
                                        .padding(horizontal = 16.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                                ) {
                                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        Text(
                                            opt.label,
                                            style = MaterialTheme.typography.bodyLarge.copy(
                                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal
                                            ),
                                            color = if (selected) colors.primary else colors.onSurface
                                        )
                                        if (!opt.subtitle.isNullOrBlank()) {
                                            Text(
                                                opt.subtitle,
                                                style = MaterialTheme.typography.bodySmall,
                                                color = colors.onSurfaceVariant
                                            )
                                        }
                                    }
                                    if (selected) {
                                        Icon(Icons.Outlined.Check, contentDescription = null, tint = colors.primary, modifier = Modifier.size(20.dp))
                                    }
                                }
                                if (idx < spec.options.lastIndex) InsetDivider()
                            }
                        }
                    }
                    Spacer(Modifier.height(14.dp))
                }
            }
        }
        }
    }

    when (dialog) {
        "cookies" -> AlertDialog(
            onDismissRequest = { cookies = ""; dialog = "" },
            title = { Text("导入 Cookie") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        "粘贴 ipb_member_id 与 ipb_pass_hash；如需访问里站可一并附上 igneous 与 sk。",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.onSurfaceVariant
                    )
                    OutlinedTextField(
                        value = cookies,
                        onValueChange = { cookies = it.take(4096) },
                        label = { Text("Cookie") },
                        visualTransformation = PasswordVisualTransformation(),
                        minLines = 2,
                        maxLines = 4,
                        shape = RoundedCornerShape(12.dp)
                    )
                }
            },
            confirmButton = {
                Button(
                    onClick = { vm.importSession(cookies); cookies = ""; dialog = "" },
                    enabled = cookies.isNotBlank() && !busy
                ) { Text("保存并验证") }
            },
            dismissButton = { TextButton(onClick = { cookies = ""; dialog = "" }) { Text("取消") } }
        )

        "proxy" -> AlertDialog(
            onDismissRequest = { dialog = "" },
            title = { Text("自定义网络代理") },
            text = {
                OutlinedTextField(
                    value = proxy,
                    onValueChange = { proxy = it },
                    label = { Text("代理地址") },
                    placeholder = { Text("http://127.0.0.1:7890") },
                    singleLine = true,
                    supportingText = { Text("支持 HTTP / SOCKS5，留空则跟随系统代理或 VPN。") },
                    shape = RoundedCornerShape(12.dp)
                )
            },
            confirmButton = {
                Button(onClick = { if (vm.saveProxy(proxy.trim())) dialog = "" }) { Text("保存") }
            },
            dismissButton = { TextButton(onClick = { dialog = "" }) { Text("取消") } }
        )

        "logout" -> AlertDialog(
            onDismissRequest = { dialog = "" },
            title = { Text("退出当前账号？") },
            text = { Text("将清除本机会话与列表缓存，已下载画廊与本地收藏不受影响。") },
            confirmButton = {
                TextButton(onClick = {
                    dialog = ""
                    vm.signOut()
                    CookieManager.getInstance().apply {
                        removeAllCookies(null)
                        flush()
                    }
                }) {
                    Text("退出登录", color = colors.error)
                }
            },
            dismissButton = { TextButton(onClick = { dialog = "" }) { Text("取消") } }
        )

        "cache" -> AlertDialog(
            onDismissRequest = { dialog = "" },
            title = { Text("清理临时缓存？") },
            text = { Text("将清理图片与列表缓存，不影响离线下载与本地收藏。") },
            confirmButton = {
                Button(onClick = { dialog = ""; vm.clearCache() }) { Text("清理") }
            },
            dismissButton = { TextButton(onClick = { dialog = "" }) { Text("取消") } }
        )
    }
}

private data class PickerSpec(
    val title: String,
    val current: String,
    val options: List<SheetOption>,
    val onPick: (String) -> Unit
)

private const val FORUM = "https://forums.e-hentai.org/"
private const val LOGIN = "${FORUM}index.php?act=Login&CODE=00"

@SuppressLint("SetJavaScriptEnabled")
@Composable
fun LoginScreen(vm: ReaderViewModel, modifier: Modifier = Modifier) {
    val busy by vm.accountBusy.collectAsStateWithLifecycle()
    var extractError by rememberSaveable { mutableStateOf(false) }
    var web by remember { mutableStateOf<WebView?>(null) }
    DisposableEffect(Unit) {
        onDispose {
            web?.stopLoading()
            web?.destroy()
        }
    }
    Column(modifier.fillMaxSize()) {
        BackBar("站点登录", { vm.setLogin(false) })
        Text(
            "在下方页面完成登录后，点击底部「确认使用此会话」即可自动同步。",
            Modifier.padding(horizontal = 18.dp, vertical = 8.dp),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        AndroidView(factory = { context ->
            WebView(context).apply {
                web = this
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.allowFileAccess = false
                settings.allowContentAccess = false
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                        request.isForMainFrame && !allowedLogin(request.url)

                    override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                        if (!allowedLogin(url.toUri())) view.stopLoading()
                    }
                }
                CookieManager.getInstance().setAcceptThirdPartyCookies(this, false)
                loadUrl(LOGIN)
            }
        }, modifier = Modifier.weight(1f).fillMaxWidth().clipToBounds())
        if (extractError) {
            Text(
                "尚未检测到有效登录会话，请先在网页中完成登录。",
                Modifier.padding(horizontal = 18.dp, vertical = 4.dp),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.error
            )
        }
        Row(Modifier.fillMaxWidth().padding(14.dp), horizontalArrangement = Arrangement.Center) {
            Button(
                onClick = {
                    val manager = CookieManager.getInstance()
                    val all = listOf("https://exhentai.org/", "https://e-hentai.org/", FORUM)
                        .mapNotNull(manager::getCookie).joinToString("; ")
                    extractError = readerResult { Session.fromCookies(all) }.isFailure
                    if (!extractError) vm.importSession(all)
                },
                enabled = !busy,
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth().height(48.dp)
            ) {
                Text(if (busy) "正在验证会话…" else "确认使用此会话")
            }
        }
    }
}

private fun allowedLogin(uri: android.net.Uri): Boolean = uri.scheme == "https" &&
    uri.port in listOf(-1, 443) && uri.userInfo.isNullOrEmpty() &&
    uri.host in listOf("e-hentai.org", "forums.e-hentai.org", "exhentai.org")
