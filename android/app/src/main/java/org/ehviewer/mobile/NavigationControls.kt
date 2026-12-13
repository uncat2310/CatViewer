package org.ehviewer.mobile

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Remove
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp

@Composable
internal fun AppActionMenu(
    expanded: Boolean,
    dismiss: () -> Unit,
    content: @Composable ColumnScope.() -> Unit
) {
    val extra = LocalEhColors.current
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = dismiss,
        offset = DpOffset(0.dp, 12.dp),
        modifier = Modifier.widthIn(min = 216.dp, max = 300.dp),
        shape = RoundedCornerShape(22.dp),
        containerColor = extra.glassSurface,
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
        border = BorderStroke(1.dp, extra.glassBorder),
        content = content
    )
}

@Composable
internal fun MenuDivider() {
    HorizontalDivider(
        Modifier.padding(horizontal = 18.dp, vertical = 4.dp),
        thickness = 0.5.dp,
        color = LocalEhColors.current.hairline
    )
}

@Composable
internal fun MenuAction(
    icon: ImageVector,
    label: String,
    enabled: Boolean = true,
    destructive: Boolean = false,
    primary: Boolean = false,
    onClick: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val ink = when {
        !enabled -> colors.onSurface.copy(alpha = 0.38f)
        destructive -> colors.error
        primary -> colors.primary
        else -> colors.onSurface
    }
    DropdownMenuItem(
        modifier = Modifier.padding(horizontal = 8.dp)
            .heightIn(min = 50.dp)
            .clip(RoundedCornerShape(14.dp))
            .then(if (primary) Modifier.background(colors.primaryContainer) else Modifier),
        text = { Text(label, color = ink, style = MaterialTheme.typography.titleSmall) },
        leadingIcon = { Icon(icon, null, Modifier.size(21.dp), tint = ink) },
        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
        enabled = enabled,
        onClick = onClick
    )
}


internal fun pageInputError(text: String, maximum: Int?, known: Set<Int>? = null): String? {
    if (text.isBlank()) return null
    val page = text.toIntOrNull() ?: return "请输入有效页码"
    if (page < 1) return "页码从 1 开始"
    if (maximum != null && page > maximum) return "最多可跳到第 $maximum 页"
    if (known != null) {
        val start = nearestKnownPage(known, page)
        if (page - start > MAX_PAGE_WALK) return "请先跳到第 ${start + MAX_PAGE_WALK} 页，再继续向后跳转"
    }
    return null
}

@Composable
internal fun PageJumpDialog(
    current: Int,
    maximum: Int?,
    dismiss: () -> Unit,
    known: Set<Int>? = null,
    confirm: (Int) -> Unit
) {
    var input by rememberSaveable { mutableStateOf("") }
    val error = pageInputError(input, maximum, known)
    val number = input.toIntOrNull()
    val stepFrom = if (input.isEmpty()) current else number
    val target = number?.takeIf { error == null }
    val colors = MaterialTheme.colorScheme
    val hint = when {
        current <= 0 -> "当前在尾页"
        maximum != null -> "当前第 $current 页，共 $maximum 页"
        else -> "当前第 $current 页"
    }
    fun submit() {
        if (target == null) return
        dismiss()
        confirm(target)
    }
    AlertDialog(
        onDismissRequest = dismiss,
        containerColor = colors.surfaceContainerLowest,
        title = { Text("跳至指定页", style = MaterialTheme.typography.titleLarge) },
        text = {
            Column(
                Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(hint, color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    CircleActionButton(
                        Icons.Outlined.Remove, "减一页",
                        enabled = stepFrom != null && stepFrom > 1,
                        containerColor = colors.surfaceContainer,
                        onClick = { stepFrom?.let { input = (it - 1).toString() } }
                    )
                    OutlinedTextField(
                        value = input,
                        onValueChange = { value ->
                            if (value.all(Char::isDigit)) input = value
                        },
                        modifier = Modifier.weight(1f).semantics { contentDescription = "目标页码" },
                        textStyle = MaterialTheme.typography.titleLarge.copy(
                            textAlign = TextAlign.Center, fontFeatureSettings = "tnum"
                        ),
                        placeholder = {
                            Text(
                                if (current > 0) current.toString() else "页码",
                                Modifier.fillMaxWidth(),
                                style = MaterialTheme.typography.titleLarge,
                                textAlign = TextAlign.Center,
                                color = colors.onSurfaceVariant
                            )
                        },
                        isError = error != null,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Go),
                        keyboardActions = KeyboardActions(onGo = { submit() }),
                        singleLine = true,
                        shape = RoundedCornerShape(16.dp)
                    )
                    CircleActionButton(
                        Icons.Outlined.Add, "加一页",
                        enabled = stepFrom != null && stepFrom < (maximum ?: Int.MAX_VALUE),
                        containerColor = colors.surfaceContainer,
                        onClick = { stepFrom?.let { input = (it + 1).toString() } }
                    )
                }
                if (error != null) Text(error, style = MaterialTheme.typography.bodySmall, color = colors.error)
            }
        },
        confirmButton = { Button(onClick = ::submit, enabled = target != null) { Text("跳转") } },
        dismissButton = { TextButton(onClick = dismiss) { Text("取消") } }
    )
}
