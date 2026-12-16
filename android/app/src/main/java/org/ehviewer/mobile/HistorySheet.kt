package org.ehviewer.mobile

import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

@Composable
internal fun HistorySheet(sync: HistorySync, dismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    var saved by remember { mutableStateOf<SyncProfile?>(null) }
    var p by remember { mutableStateOf(SyncProfile()) }
    var notice by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(true) }
    var confirm by remember { mutableStateOf(false) }
    val status by sync.message.collectAsState()
    val colors = MaterialTheme.colorScheme
    LaunchedEffect(sync) {
        runCatching { sync.read() }.onSuccess { saved = it; p = it ?: SyncProfile() }
            .onFailure { notice = "无法读取同步设置" }
        busy = false
    }
    if (confirm) ConfirmDialog("断开同步？", "仅移除本机同步设置，云端记录保留。", "断开",
        onDismiss = { confirm = false }, onConfirm = {
            confirm = false
            scope.launch {
                runCatching { sync.disconnect() }.onSuccess { saved = null; p = SyncProfile(); notice = "" }
                    .onFailure { notice = "无法移除同步设置" }
            }
        })
    AppBottomSheet(onDismiss = { if (!busy) dismiss() }) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().imePadding().verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp).padding(bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("阅读记录同步", style = MaterialTheme.typography.titleLarge)
            InsetGroup {
                SyncField("WebDAV 地址", p.address, busy, keyboard = KeyboardType.Uri,
                    hint = "https://dav.jianguoyun.com/dav/") { p = p.copy(address = it) }
                InsetDivider()
                SyncField("账号", p.user, busy) { p = p.copy(user = it) }
                InsetDivider()
                SyncField("应用密码", p.token, busy, true) { p = p.copy(token = it) }
            }
            Text("自动创建 CatViewer 文件夹，密钥也保存在该目录。同步阅读历史和同一站点账号的收藏夹顺序。删除和清空历史也会同步。",
                Modifier.padding(horizontal = 8.dp), style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant)
            InsetGroup {
                SettingsSwitch("自动同步", p.auto, subtitle = "在其他设备上继续阅读") { enabled ->
                    if (!busy) {
                        val current = saved?.copy(auto = enabled)
                        if (current == null) p = p.copy(auto = enabled)
                        else {
                            busy = true
                            scope.launch {
                                runCatching { sync.setAuto(current) }.onSuccess {
                                    saved = current
                                    p = p.copy(auto = enabled)
                                    notice = ""
                                }.onFailure { notice = "无法保存同步设置" }
                                busy = false
                            }
                        }
                    }
                }
            }
            if (notice.isNotEmpty() || saved != null) {
                Text(notice.ifEmpty { status }, Modifier.padding(horizontal = 8.dp),
                    style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            }
            if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
            if (saved != null) {
                TextButton(enabled = !busy, onClick = { confirm = true }) { Text("断开同步") }
            }
            Button(modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                enabled = !busy && p.token.isNotBlank() && p.address.isNotBlank() && p.user.isNotBlank(), onClick = {
                busy = true
                notice = ""
                scope.launch {
                    runCatching { sync.sync(p.copy(user = p.user.trim())) }.onSuccess { result ->
                        if (result != null) { saved = result; p = result } else notice = status
                    }.onFailure {
                        notice = when (it) {
                            is IllegalStateException -> it.message?.takeIf { msg -> msg.startsWith("服务返回") || msg.startsWith("另一台") }
                                ?: "同步失败，请检查设置"
                            is java.io.IOException -> "连接失败，请检查网络与地址"
                            else -> "请检查 WebDAV 地址、账号和应用密码"
                        }
                    }
                    busy = false
                }
            }) { Text(if (saved != null) "立即同步" else "连接并同步") }
        }
    }
}

@Composable
private fun SyncField(
    title: String, text: String, busy: Boolean, secret: Boolean = false, hint: String = "",
    keyboard: KeyboardType = KeyboardType.Text, change: (String) -> Unit
) {
    var visible by remember(title) { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    TextField(
        text, change, Modifier.fillMaxWidth(), enabled = !busy, singleLine = true,
        label = { Text(title) }, placeholder = { Text(hint, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        keyboardOptions = KeyboardOptions(
            keyboardType = if (secret && !visible) KeyboardType.Password else keyboard,
            autoCorrectEnabled = false
        ),
        visualTransformation = if (secret && !visible) PasswordVisualTransformation() else VisualTransformation.None,
        colors = TextFieldDefaults.colors(
            focusedContainerColor = colors.surfaceContainerLowest,
            unfocusedContainerColor = colors.surfaceContainerLowest,
            disabledContainerColor = colors.surfaceContainerLowest,
            errorContainerColor = colors.surfaceContainerLowest,
            unfocusedIndicatorColor = Color.Transparent, disabledIndicatorColor = Color.Transparent
        ),
        trailingIcon = if (!secret) null else ({
            IconButton(modifier = Modifier.padding(end = 4.dp), enabled = !busy, onClick = { visible = !visible }) {
                Icon(if (visible) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility,
                    (if (visible) "隐藏" else "显示") + title, modifier = Modifier.size(21.dp))
            }
        })
    )
}
