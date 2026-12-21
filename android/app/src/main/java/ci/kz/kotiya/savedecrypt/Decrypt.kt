package ci.kz.kotiya.savedecrypt

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.widget.Toast
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.Block
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.HourglassEmpty
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Public
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Shield
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.FactCheck
import androidx.compose.material.icons.filled.Storage
import androidx.compose.material.icons.filled.VpnKey
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ci.kz.kotiya.savedecrypt.engine.SaveDecryptEngine
import java.io.File

class DecryptCallbacks(
    val onPick: () -> Unit,
    val onStart: () -> Unit,
    val onCancel: () -> Unit,
    val onRemove: (QueueItem) -> Unit,
    val onRemoveAll: () -> Unit,
    val onSelect: (String) -> Unit,
    val onSaveResult: (File) -> Unit,
    val onShareResults: (List<File>) -> Unit,
    val onShareKey: (String) -> Unit,
    val onModeChange: (Boolean) -> Unit,
    val onKeyChange: (String) -> Unit,
    val onExportChange: (Boolean) -> Unit,
    val onNotifyChange: (Boolean) -> Unit,
    val onCheckIntegrity: (QueueItem) -> Unit,
)

@Composable
fun DecryptPane(
    queue: List<QueueItem>,
    selected: QueueItem?,
    encryptMode: Boolean,
    keyInput: String,
    exportMcWorld: Boolean,
    notifyWhenDone: Boolean,
    processing: Boolean,
    picking: Boolean,
    progress: Float,
    progressStage: String,
    showQueue: Boolean,
    autoIntegrityCheck: Boolean,
    cb: DecryptCallbacks,
) {
    val accent = if (encryptMode) Amber else Emerald
    val finished = queue.filter { it.state == ItemState.DONE && it.resultFile != null }
    val runnable = queue.any {
        (it.state == ItemState.WAITING || it.state == ItemState.FAILED ||
            it.state == ItemState.CANCELLED) &&
            blockedReason(it, encryptMode) == null
    }
    val keyInvalid = encryptMode && !isValidKeyText(keyInput)
    // 扫描未完闸门：任一项还在扫描就不能开始/移除，
    // 不能让已扫完的先跑、未扫完的结论还没出来就被移除
    val scanning = queue.any { !it.scanned }
    val canStart = !processing && !picking && !scanning && runnable && !keyInvalid

    Column(
        Modifier.fillMaxSize().imePadding()
            .padding(horizontal = 20.dp, vertical = 14.dp)
    ) {
        LazyColumn(
            Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            item { Entrance(0) { Header(accent, processing || picking, cb.onPick) } }
            item {
                Entrance(60) {
                    ModeSegmented(encryptMode, accent, enabled = !processing && !picking) {
                        cb.onModeChange(it)
                    }
                }
            }
            item {
                Entrance(120) {
                    StatusCard(queue, selected, encryptMode, accent, processing,
                        picking, progress, progressStage)
                }
            }
            item {
                Entrance(180) {
                    ContentCard(queue, selected, encryptMode, exportMcWorld, accent,
                        processing || picking || scanning, cb)
                }
            }
            if (selected != null) {
                item {
                    Entrance(210) {
                        IntegrityCard(selected, autoIntegrityCheck, accent, cb)
                    }
                }
            }
            if (showQueue && queue.isNotEmpty()) {
                item {
                    Entrance(240) {
                        QueueCard(queue, selected, encryptMode, accent, processing, cb,
                            removeEnabled = !scanning)
                    }
                }
            }
            item {
                Entrance(300) {
                    OptionsCard(encryptMode, keyInput, keyInvalid, exportMcWorld,
                        notifyWhenDone, accent, processing, cb)
                }
            }
            item { Spacer(Modifier.height(2.dp)) }
        }

        Spacer(Modifier.height(10.dp))
        // 底部粘性大按钮 + 页脚
        val allDone = queue.isNotEmpty() && finished.isNotEmpty() &&
            queue.none { it.state == ItemState.WAITING || it.state == ItemState.RUNNING }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            if (processing) {
                Button(
                    onClick = cb.onCancel,
                    modifier = Modifier.weight(1f).height(58.dp),
                    shape = RoundedCornerShape(18.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = CardBg2, contentColor = TextMain,
                    ),
                ) { Text("取消处理", fontSize = 17.sp, fontWeight = FontWeight.Bold) }
            } else if (allDone && !runnable) {
                Button(
                    onClick = {
                        cb.onShareResults(finished.mapNotNull { it.resultFile })
                    },
                    modifier = Modifier.weight(1f).height(58.dp),
                    shape = RoundedCornerShape(18.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = Emerald, contentColor = OnAccent,
                    ),
                ) {
                    Text(exportButtonText(finished), fontSize = 17.sp,
                        fontWeight = FontWeight.Bold, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                }
            } else {
                Button(
                    onClick = cb.onStart,
                    enabled = canStart,
                    modifier = Modifier.weight(1f).height(58.dp),
                    shape = RoundedCornerShape(18.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = Emerald, contentColor = OnAccent,
                        disabledContainerColor = CardBg2,
                        disabledContentColor = TextSub,
                    ),
                ) {
                    Text(startButtonText(queue, encryptMode), fontSize = 17.sp,
                        fontWeight = FontWeight.Bold, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                }
            }
        }
        Spacer(Modifier.height(10.dp))
        Row(
            Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Filled.Shield, null, tint = TextSub,
                modifier = Modifier.size(15.dp))
            Spacer(Modifier.width(5.dp))
            Text("本地离线处理", color = TextSub, fontSize = 13.sp)
            Spacer(Modifier.width(16.dp))
            Icon(Icons.Filled.Lock, null, tint = TextSub,
                modifier = Modifier.size(15.dp))
            Spacer(Modifier.width(5.dp))
            Text("不上传服务器", color = TextSub, fontSize = 13.sp)
        }
    }
}

private fun startButtonText(queue: List<QueueItem>, encryptMode: Boolean): String {
    val waiting = queue.count { it.state == ItemState.WAITING }
    val verb = if (encryptMode) "加密" else "解密"
    return if (waiting > 1) "全部$verb（$waiting 个）" else "开始$verb"
}

private fun exportButtonText(finished: List<QueueItem>): String {
    if (finished.size > 1) return "导出全部 ${finished.size} 个结果"
    val ext = finished.firstOrNull()?.resultFile?.extension?.lowercase()
    return if (ext.isNullOrEmpty()) "导出结果" else "导出 .$ext"
}

@Composable
private fun Header(accent: Color, disabled: Boolean, onPick: () -> Unit) {
    val transition = rememberInfiniteTransition(label = "pulse")
    val pulse by transition.animateFloat(
        initialValue = 0.45f, targetValue = 0.95f,
        animationSpec = infiniteRepeatable(tween(1400), RepeatMode.Reverse),
        label = "pulseAlpha",
    )
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier.size(62.dp)
                .shadow(14.dp, RoundedCornerShape(18.dp),
                    ambientColor = accent.copy(alpha = pulse),
                    spotColor = accent.copy(alpha = pulse))
                .clip(RoundedCornerShape(18.dp))
                .background(CardBg2)
                .border(1.dp, accent.copy(alpha = 0.45f), RoundedCornerShape(18.dp))
                .padding(7.dp)
        ) {
            AppIconImage(48.dp, Modifier.size(48.dp))
        }
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text("存档解密", color = TextMain, fontSize = 22.sp,
                fontWeight = FontWeight.Bold)
            Text("网易 Minecraft 存档解密工具", color = TextSub, fontSize = 14.sp,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text("支持 .zip / .mcworld 存档", color = TextSub, fontSize = 12.sp)
        }
        IconButton(
            onClick = onPick,
            enabled = !disabled,
            modifier = Modifier.size(48.dp)
                .clip(CircleShape)
                .background(CardBg2)
                .border(1.dp, accent.copy(alpha = 0.4f), CircleShape),
        ) {
            Icon(Icons.Filled.FolderOpen, "选择存档文件", tint = accent)
        }
    }
}

@Composable
private fun ModeSegmented(
    encryptMode: Boolean,
    accent: Color,
    enabled: Boolean,
    onChange: (Boolean) -> Unit,
) {
    Row(
        Modifier.fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(CardBg2)
            .padding(4.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        listOf(false to "解密", true to "加密").forEach { (isEncrypt, label) ->
            val active = encryptMode == isEncrypt
            Box(
                Modifier.weight(1f).height(48.dp)
                    .clip(RoundedCornerShape(11.dp))
                    .background(if (active) CardBg else Color.Transparent)
                    .border(
                        1.dp,
                        if (active) accent.copy(alpha = 0.5f) else Color.Transparent,
                        RoundedCornerShape(11.dp),
                    )
                    .clickable(enabled = enabled) { onChange(isEncrypt) },
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    label,
                    color = if (active) accent else TextSub,
                    fontSize = 16.sp, fontWeight = FontWeight.Bold,
                )
            }
        }
    }
}

@Composable
private fun StatusCard(
    queue: List<QueueItem>,
    selected: QueueItem?,
    encryptMode: Boolean,
    accent: Color,
    processing: Boolean,
    picking: Boolean,
    progress: Float,
    progressStage: String,
) {
    val done = queue.count { it.state == ItemState.DONE }
    val failed = queue.count { it.state == ItemState.FAILED }
    val waiting = queue.count { it.state == ItemState.WAITING }
    val blockedWaiting = queue.count {
        it.state == ItemState.WAITING && blockedReason(it, encryptMode) != null
    }
    val displayProgress = when {
        processing -> progress
        queue.isEmpty() -> 0f
        else -> {
            val processed = queue.count {
                it.state == ItemState.DONE || it.state == ItemState.FAILED ||
                    it.state == ItemState.BLOCKED
            }
            if (processed == 0) 0.12f else processed.toFloat() / queue.size
        }
    }
    val animated by animateFloatAsState(displayProgress, tween(500), label = "ring")
    val allBlocked = queue.isNotEmpty() && waiting > 0 && blockedWaiting == waiting &&
        done == 0
    val firstBlocked = queue.firstOrNull {
        it.state == ItemState.WAITING && blockedReason(it, encryptMode) != null
    }?.let { blockedReason(it, encryptMode) }

    val title = when {
        picking -> "正在读取存档…"
        processing -> if (encryptMode) "正在加密中…" else "正在解密中…"
        done > 0 && waiting > 0 -> "已完成 $done 个，还有 $waiting 个待处理"
        done > 0 && (failed > 0 || blockedWaiting > 0) -> "部分完成"
        done > 0 -> "处理完成"
        failed > 0 && waiting == 0 -> "处理未完成"
        allBlocked && firstBlocked != null -> firstBlocked
        selected == null -> "等待选择存档"
        else -> if (encryptMode) "已就绪，可以加密" else "已就绪，可以解密"
    }
    val detail = when {
        picking -> "正在复制并扫描所选存档，请稍候"
        processing -> progressStage.ifEmpty { "正在处理…" }
        done > 0 && waiting > 0 ->
            if (blockedWaiting < waiting) "已生成结果，可先导出；待处理项可继续处理"
            else "已生成结果，可先导出；待处理项已被拦住，原因见队列"
        done > 0 && (failed > 0 || blockedWaiting > 0) ->
            "已生成结果，失败/被拦项原因见队列"
        done > 0 -> "已生成结果，可保存或分享"
        failed > 0 && waiting == 0 -> "失败原因见队列"
        allBlocked -> "请移除被拦文件后重新选择，或切换模式后重试"
        selected == null ->
            if (encryptMode) "选择国际版存档 .mcworld / .zip，加密回网易格式"
            else "选择网易版存档 .zip / .mcworld，全程在本机处理"
        else -> "已检测到存档结构，可以开始"
    }
    val caption = when {
        processing -> if (encryptMode) "加密进度" else "解密进度"
        done > 0 && waiting == 0 && failed == 0 -> "全部完成"
        done > 0 -> "部分完成"
        allBlocked -> "无法处理"
        selected == null -> "未开始"
        else -> "已就绪"
    }

    GlassCard(accent = accent.copy(alpha = 0.28f)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(118.dp), contentAlignment = Alignment.Center) {
                Canvas(Modifier.fillMaxSize()) {
                    val stroke = 12.dp.toPx()
                    drawArc(
                        color = accent.copy(alpha = 0.18f),
                        startAngle = -90f, sweepAngle = 360f, useCenter = false,
                        style = Stroke(stroke, cap = StrokeCap.Round),
                    )
                    drawArc(
                        color = accent,
                        startAngle = -90f,
                        sweepAngle = 360f * animated.coerceIn(0.001f, 1f),
                        useCenter = false,
                        style = Stroke(stroke, cap = StrokeCap.Round),
                    )
                }
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("${(animated * 100).toInt()}%", color = TextMain,
                        fontSize = 28.sp, fontWeight = FontWeight.Bold)
                    Text(caption, color = TextSub, fontSize = 11.sp)
                }
            }
            Spacer(Modifier.width(18.dp))
            Column(Modifier.weight(1f)) {
                Text(title, color = TextMain, fontSize = 17.sp,
                    fontWeight = FontWeight.Bold, maxLines = 2,
                    overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.height(6.dp))
                Text(detail, color = TextSub, fontSize = 14.sp, maxLines = 3,
                    overflow = TextOverflow.Ellipsis)
                if (processing) {
                    Spacer(Modifier.height(10.dp))
                    LinearProgressIndicator(
                        progress = { progress.coerceIn(0f, 1f) },
                        color = accent, trackColor = CardBg2,
                        modifier = Modifier.fillMaxWidth().height(6.dp)
                            .clip(RoundedCornerShape(3.dp)),
                    )
                }
            }
        }
        Spacer(Modifier.height(14.dp))
        Box(Modifier.fillMaxWidth().height(1.dp)
            .background(accent.copy(alpha = 0.18f)))
        Spacer(Modifier.height(12.dp))
        Row {
            StatItem("文件大小", selected?.let { formatSize(it.size) } ?: "—",
                Modifier.weight(1f))
            StatItem("识别结果", selected?.kind ?: "—", Modifier.weight(1f))
            StatItem("处理方式", "本地离线", Modifier.weight(1f))
        }
    }
}

@Composable
private fun StatItem(title: String, value: String, modifier: Modifier = Modifier) {
    Column(modifier) {
        Text(title, color = TextSub, fontSize = 12.sp)
        Text(value, color = TextMain, fontSize = 15.sp, fontWeight = FontWeight.Bold,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
fun ContentCard(
    queue: List<QueueItem>,
    selected: QueueItem?,
    encryptMode: Boolean,
    exportMcWorld: Boolean,
    accent: Color,
    disabled: Boolean,
    cb: DecryptCallbacks,
) {
    val context = LocalContext.current
    GlassCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("存档内容", color = TextMain, fontSize = 17.sp,
                fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            if (selected != null) {
                Text(selected.displayName, color = accent, fontSize = 12.sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false))
            }
        }
        Spacer(Modifier.height(12.dp))
        if (selected == null) {
            Row(
                Modifier.fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(accent.copy(alpha = 0.08f))
                    .drawBehind {
                        drawRoundRect(
                            color = accent.copy(alpha = 0.3f),
                            style = Stroke(
                                width = 1.dp.toPx(),
                                pathEffect = PathEffect.dashPathEffect(
                                    floatArrayOf(10f, 8f), 0f,
                                ),
                            ),
                            cornerRadius = CornerRadius(16.dp.toPx()),
                        )
                    }
                    .clickable(enabled = !disabled) { cb.onPick() }
                    .padding(14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Filled.Folder, null, tint = accent)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text("从文件管理器选择存档（可多选）", color = TextMain,
                        fontSize = 15.sp)
                    Text(
                        if (encryptMode) "国际版世界存档 .mcworld / .zip"
                        else "网易版世界存档 .zip / .mcworld",
                        color = TextSub, fontSize = 12.sp,
                    )
                }
                Icon(Icons.Filled.ChevronRight, null, tint = TextSub)
            }
        } else {
            val item = selected
            if (item.worldName != null) {
                ContentRow(Icons.Filled.Public, "世界名", item.worldName!!,
                    formatSize(item.size), accent, accent)
                Spacer(Modifier.height(8.dp))
            }
            ContentRow(
                Icons.Filled.Description, "level.dat", "世界数据 · LevelDB 入口",
                if (item.scanError != null || !item.scanned) "未识别" else "已识别",
                if (item.scanError != null || !item.scanned) Orange else accent,
                accent,
            )
            Spacer(Modifier.height(8.dp))
            val dbChip = when (item.state) {
                ItemState.DONE ->
                    if (item.resultFile?.extension?.lowercase() == "mcworld")
                        "已解密" else "已处理"
                ItemState.RUNNING -> "处理中"
                ItemState.FAILED -> "处理失败"
                ItemState.BLOCKED -> "已拦截"
                ItemState.CANCELLED -> "已取消"
                ItemState.WAITING ->
                    if (blockedReason(item, encryptMode) != null) "无法处理"
                    else if (encryptMode) "待加密" else "待解密"
            }
            val dbDetail = when (item.state) {
                ItemState.DONE -> "LevelDB 数据 · 结果已生成"
                ItemState.RUNNING -> "LevelDB 数据 · 处理中"
                ItemState.FAILED -> "LevelDB 数据 · 处理失败"
                ItemState.BLOCKED -> "LevelDB 数据 · 已拦截"
                else -> if (item.encrypted > 0) "LevelDB 数据 · 含网易加密"
                else "LevelDB 数据 · 明文"
            }
            ContentRow(
                Icons.Filled.Storage, "db 文件夹", dbDetail, dbChip,
                if (dbChip in listOf("处理失败", "已拦截", "无法处理")) Orange
                else accent,
                accent,
            )
            Spacer(Modifier.height(8.dp))
            val finishedExt = item.resultFile?.extension?.lowercase()
            ContentRow(
                Icons.Filled.Archive,
                when {
                    item.state == ItemState.DONE && finishedExt != null ->
                        "导出 .$finishedExt"
                    encryptMode -> "导出 .zip"
                    exportMcWorld -> "导出 .mcworld"
                    else -> "导出 .zip"
                },
                when {
                    item.state == ItemState.DONE -> "已生成结果，可保存或分享"
                    encryptMode -> "网易结构 · db 将加密"
                    else -> "标准结构 · 去掉网易 config"
                },
                if (item.state == ItemState.DONE) "可导出" else "待生成",
                accent, accent,
            )
            if (item.scanned && item.scanError == null) {
                Spacer(Modifier.height(8.dp))
                ContentRow(
                    Icons.Filled.Search, "加密扫描",
                    "加密 ${item.encrypted} · 旧版加密 ${item.oldEncrypted}" +
                        " · 明文 ${item.plain}",
                    if (item.oldEncrypted > 0) "含旧版加密" else "扫描完成",
                    if (item.oldEncrypted > 0) Orange else accent,
                    accent,
                )
            }
            val key = item.keyText
            if (key != null) {
                Spacer(Modifier.height(8.dp))
                Row(
                    Modifier.fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(TextMain.copy(alpha = 0.04f))
                        .clickable {
                            val clipboard = context.getSystemService(
                                Context.CLIPBOARD_SERVICE
                            ) as ClipboardManager
                            clipboard.setPrimaryClip(
                                ClipData.newPlainText("密钥", key)
                            )
                            Toast.makeText(context, "密钥已复制",
                                Toast.LENGTH_SHORT).show()
                        }
                        .padding(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Filled.VpnKey, null, tint = accent)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text("存档密钥", color = TextMain, fontSize = 15.sp,
                            fontWeight = FontWeight.Bold)
                        Text("$key · 点按复制", color = TextSub, fontSize = 12.sp,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    IconButton(
                        onClick = { cb.onShareKey(key) },
                        enabled = !disabled,
                        modifier = Modifier.size(48.dp),
                    ) {
                        Icon(Icons.Filled.Share, "分享密钥", tint = accent)
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
            TextButton(
                onClick = cb.onRemoveAll,
                enabled = !disabled,
                modifier = Modifier.heightIn(min = 48.dp),
            ) {
                Icon(Icons.Filled.Delete, null, tint = Danger,
                    modifier = Modifier.size(19.dp))
                Spacer(Modifier.width(6.dp))
                Text(
                    if (queue.size > 1) "移除全部文件" else "移除文件",
                    color = Danger, fontSize = 15.sp,
                )
            }
        }
    }
}

@Composable
private fun ContentRow(
    icon: ImageVector,
    title: String,
    detail: String,
    chip: String,
    chipColor: Color,
    accent: Color,
) {
    Row(
        Modifier.fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(TextMain.copy(alpha = 0.04f))
            .padding(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier.size(44.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(accent.copy(alpha = 0.1f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, null, tint = accent)
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = TextMain, fontSize = 15.sp,
                fontWeight = FontWeight.Bold, maxLines = 1,
                overflow = TextOverflow.Ellipsis)
            Text(detail, color = TextSub, fontSize = 12.sp, maxLines = 2,
                overflow = TextOverflow.Ellipsis)
        }
        StatusChip(chip, chipColor)
    }
}

@Composable
fun QueueCard(
    queue: List<QueueItem>,
    selected: QueueItem?,
    encryptMode: Boolean,
    accent: Color,
    processing: Boolean,
    cb: DecryptCallbacks,
    removeEnabled: Boolean = true,
) {
    val finished = queue.filter { it.state == ItemState.DONE && it.resultFile != null }
    GlassCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("批量队列（${queue.size} 个）", color = TextMain, fontSize = 17.sp,
                fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            if (finished.isNotEmpty() && !processing) {
                TextButton(
                    onClick = {
                        cb.onShareResults(finished.mapNotNull { it.resultFile })
                    },
                    modifier = Modifier.heightIn(min = 48.dp),
                ) {
                    Icon(Icons.Filled.Share, null, tint = accent,
                        modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(5.dp))
                    Text("导出结果", color = accent, fontSize = 14.sp)
                }
            }
        }
        Spacer(Modifier.height(10.dp))
        queue.forEachIndexed { index, item ->
            QueueRow(item, item.id == selected?.id, encryptMode, accent,
                processing, cb, removeEnabled)
            if (index < queue.lastIndex) Spacer(Modifier.height(8.dp))
        }
    }
}

@Composable
private fun QueueRow(
    item: QueueItem,
    isSelected: Boolean,
    encryptMode: Boolean,
    accent: Color,
    processing: Boolean,
    cb: DecryptCallbacks,
    removeEnabled: Boolean = true,
) {
    val blocked = if (item.state == ItemState.WAITING)
        blockedReason(item, encryptMode) else null
    val (icon, iconColor) = when {
        item.state == ItemState.DONE -> Icons.Filled.CheckCircle to Emerald
        item.state == ItemState.FAILED -> Icons.Filled.Error to Danger
        item.state == ItemState.RUNNING -> Icons.Filled.HourglassEmpty to accent
        blocked != null || item.state == ItemState.BLOCKED ->
            Icons.Filled.Block to Orange
        else -> Icons.Filled.HourglassEmpty to TextSub
    }
    val statusText = when {
        item.state == ItemState.DONE ->
            "完成 · ${item.resultFile?.name ?: ""}"
        item.state == ItemState.FAILED -> item.error ?: "处理失败"
        item.state == ItemState.RUNNING -> "处理中…"
        item.state == ItemState.CANCELLED -> "已取消"
        blocked != null -> blocked
        !item.scanned -> "正在扫描…"
        item.oldEncrypted > 0 -> "含旧版加密，无法处理"
        item.encrypted > 0 -> "已识别 · 网易加密"
        else -> "已识别 · 未加密"
    }
    Column(
        Modifier.fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(TextMain.copy(alpha = 0.04f))
            .border(
                1.dp,
                if (isSelected) accent.copy(alpha = 0.55f) else Color.Transparent,
                RoundedCornerShape(16.dp),
            )
            .clickable { cb.onSelect(item.id) }
            .padding(12.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (item.state == ItemState.RUNNING) {
                CircularProgressIndicator(
                    color = accent, strokeWidth = 2.5.dp,
                    modifier = Modifier.size(24.dp),
                )
            } else {
                Icon(icon, null, tint = iconColor, modifier = Modifier.size(24.dp))
            }
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(item.worldName ?: item.displayName, color = TextMain,
                    fontSize = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1,
                    overflow = TextOverflow.Ellipsis)
                Text(
                    statusText,
                    color = if (item.state == ItemState.FAILED) Danger else TextSub,
                    fontSize = 13.sp, maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(formatSize(item.size), color = TextSub, fontSize = 13.sp)
            if (!processing) {
                IconButton(
                    onClick = { cb.onRemove(item) },
                    enabled = removeEnabled,
                    modifier = Modifier.size(48.dp),
                ) {
                    Icon(Icons.Filled.Close, "移除 ${item.displayName}",
                        tint = TextSub, modifier = Modifier.size(19.dp))
                }
            }
        }
        val integrity = item.integrity
        if (integrity != null &&
            integrity.verdict != SaveDecryptEngine.Verdict.OK_DECRYPTABLE &&
            integrity.verdict != SaveDecryptEngine.Verdict.PLAIN
        ) {
            Spacer(Modifier.height(6.dp))
            Text(
                "完整性检查：${integrity.verdictTitle}",
                color = Orange, fontSize = 13.sp, fontWeight = FontWeight.Bold,
            )
        }
        val result = item.resultFile
        if (item.state == ItemState.DONE && result != null) {
            Spacer(Modifier.height(10.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton(onClick = { cb.onSaveResult(result) }) {
                    Text("保存到…", color = accent)
                }
                OutlinedButton(onClick = { cb.onShareResults(listOf(result)) }) {
                    Text("分享", color = accent)
                }
            }
        }
    }
}

@Composable
private fun OptionsCard(
    encryptMode: Boolean,
    keyInput: String,
    keyInvalid: Boolean,
    exportMcWorld: Boolean,
    notifyWhenDone: Boolean,
    accent: Color,
    processing: Boolean,
    cb: DecryptCallbacks,
) {
    GlassCard {
        if (encryptMode) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.VpnKey, null, tint = accent)
                Spacer(Modifier.width(10.dp))
                Text("加密密钥", color = TextMain, fontSize = 16.sp,
                    fontWeight = FontWeight.Bold)
            }
            Spacer(Modifier.height(10.dp))
            OutlinedTextField(
                value = keyInput,
                onValueChange = cb.onKeyChange,
                placeholder = { Text("留空用默认密钥") },
                singleLine = true,
                enabled = !processing,
                isError = keyInvalid,
                modifier = Modifier.fillMaxWidth(),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = accent,
                    unfocusedBorderColor = TextSub,
                    focusedTextColor = TextMain,
                    unfocusedTextColor = TextMain,
                    errorBorderColor = Orange,
                    errorTextColor = TextMain,
                ),
            )
            Spacer(Modifier.height(8.dp))
            Text(
                "密钥留空用默认密钥；填写需为 8 字节字符（如 8 个英文字符），" +
                    "或扫描出的 16 位十六进制。加密只处理 db 数据库文件，" +
                    "不生成网易 config，导入网易版前请先备份原存档。",
                color = TextSub, fontSize = 13.sp,
            )
            if (keyInvalid) {
                Spacer(Modifier.height(8.dp))
                Text(
                    "当前密钥不合法：需为 8 字节字符（如 8 个英文字符）或 " +
                        "16 位十六进制，改对或清空后才能开始加密。",
                    color = Orange, fontSize = 13.sp,
                )
            }
            Spacer(Modifier.height(12.dp))
        } else {
            OptionSwitchRow(
                icon = Icons.Filled.Archive,
                title = "导出为 .mcworld",
                checked = exportMcWorld,
                accent = accent,
                enabled = !processing,
                onCheckedChange = cb.onExportChange,
            )
            Spacer(Modifier.height(6.dp))
        }
        OptionSwitchRow(
            icon = Icons.Filled.Notifications,
            title = "完成后通知我",
            checked = notifyWhenDone,
            accent = accent,
            enabled = !processing,
            onCheckedChange = cb.onNotifyChange,
        )
    }
}

@Composable
private fun OptionSwitchRow(
    icon: ImageVector,
    title: String,
    checked: Boolean,
    accent: Color,
    enabled: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    Row(
        Modifier.fillMaxWidth()
            .toggleable(
                value = checked, enabled = enabled, role = Role.Switch,
                onValueChange = onCheckedChange,
            )
            .padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = accent)
        Spacer(Modifier.width(10.dp))
        Text(title, color = TextMain, fontSize = 16.sp,
            modifier = Modifier.weight(1f), maxLines = 1,
            overflow = TextOverflow.Ellipsis)
        Switch(
            checked = checked,
            // 整行 toggleable 已处理点按，开关本身不再重复触发
            onCheckedChange = null,
            enabled = enabled,
            colors = SwitchDefaults.colors(
                checkedThumbColor = OnAccent,
                checkedTrackColor = accent,
                uncheckedThumbColor = TextSub,
                uncheckedTrackColor = CardBg2,
            ),
        )
    }
}

/** 平板右栏：队列 + 加密扫描/密钥（预览右列）。 */
@Composable
fun RightPanel(
    queue: List<QueueItem>,
    selected: QueueItem?,
    encryptMode: Boolean,
    processing: Boolean,
    cb: DecryptCallbacks,
) {
    val accent = if (encryptMode) Amber else Emerald
    val context = LocalContext.current
    val scanning = queue.any { !it.scanned }
    LazyColumn(
        Modifier.fillMaxSize().padding(top = 14.dp, end = 20.dp, bottom = 14.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        if (queue.isNotEmpty()) {
            item {
                QueueCard(queue, selected, encryptMode, accent, processing, cb,
                    removeEnabled = !scanning)
            }
        }
        item {
            GlassCard {
                Text("加密扫描", color = TextMain, fontSize = 17.sp,
                    fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(12.dp))
                if (selected == null) {
                    Text("还没有选择存档。选好后这里会显示扫描结果和密钥。",
                        color = TextSub, fontSize = 14.sp)
                } else {
                    ContentRow(
                        Icons.Filled.Search, "加密扫描",
                        "加密 ${selected.encrypted} · 旧版加密 " +
                            "${selected.oldEncrypted} · 明文 ${selected.plain}",
                        if (selected.oldEncrypted > 0) "含旧版加密" else "完成",
                        if (selected.oldEncrypted > 0) Orange else accent,
                        accent,
                    )
                    val key = selected.keyText
                    if (key != null) {
                        Spacer(Modifier.height(14.dp))
                        Text("存档密钥", color = TextSub, fontSize = 13.sp)
                        Text(key, color = TextMain, fontSize = 20.sp,
                            fontWeight = FontWeight.Bold, maxLines = 1,
                            overflow = TextOverflow.Ellipsis)
                        Text("点按复制 · 可分享", color = TextSub, fontSize = 12.sp)
                        Spacer(Modifier.height(10.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            OutlinedButton(onClick = {
                                val clipboard = context.getSystemService(
                                    Context.CLIPBOARD_SERVICE
                                ) as ClipboardManager
                                clipboard.setPrimaryClip(
                                    ClipData.newPlainText("密钥", key)
                                )
                                Toast.makeText(context, "密钥已复制",
                                    Toast.LENGTH_SHORT).show()
                            }) { Text("复制密钥", color = accent) }
                            OutlinedButton(onClick = { cb.onShareKey(key) }) {
                                Text("分享", color = accent)
                            }
                        }
                    }
                }
                Spacer(Modifier.height(14.dp))
                OutlinedButton(
                    onClick = cb.onPick,
                    enabled = !processing,
                    modifier = Modifier.fillMaxWidth().height(50.dp),
                    shape = RoundedCornerShape(14.dp),
                ) {
                    Text("选择存档（可多选）", color = accent, fontSize = 16.sp,
                        fontWeight = FontWeight.Bold)
                }
            }
        }
    }
}

/** 完整性检测结果卡：逐项 ✓/✗/警告 + 结论与建议下一步。只读检测，不改原文件。 */
@Composable
private fun IntegrityCard(
    item: QueueItem,
    autoIntegrityCheck: Boolean,
    accent: Color,
    cb: DecryptCallbacks,
) {
    val report = item.integrity
    val verdictColor = when (report?.verdict) {
        SaveDecryptEngine.Verdict.OK_DECRYPTABLE,
        SaveDecryptEngine.Verdict.PLAIN -> Emerald
        SaveDecryptEngine.Verdict.OLD_ENCRYPTED -> Orange
        null -> TextSub
        else -> Danger
    }
    GlassCard(accent = verdictColor.copy(alpha = 0.28f)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.FactCheck, null, tint = accent)
            Spacer(Modifier.width(10.dp))
            Text(
                "存档完整性检查", color = TextMain, fontSize = 17.sp,
                fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f),
            )
            StatusChip(
                when {
                    item.integrityChecking -> "检测中"
                    report != null -> report.verdictTitle
                    else -> "未检测"
                },
                verdictColor,
            )
        }
        Spacer(Modifier.height(12.dp))
        if (report == null) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (item.integrityChecking) {
                    CircularProgressIndicator(
                        color = accent, strokeWidth = 2.5.dp,
                        modifier = Modifier.size(20.dp),
                    )
                    Spacer(Modifier.width(10.dp))
                }
                Text(
                    when {
                        item.integrityChecking ->
                            "正在逐项检查文件头、中央目录、CRC 与 db 结构…只读检测，不修改原文件。"
                        autoIntegrityCheck -> "等待检测…"
                        else -> "自动检测已关闭（可在「设置」里打开），也可以手动检测一次。"
                    },
                    color = TextSub, fontSize = 14.sp,
                    modifier = Modifier.weight(1f),
                )
            }
            if (!item.integrityChecking) {
                Spacer(Modifier.height(10.dp))
                OutlinedButton(
                    onClick = { cb.onCheckIntegrity(item) },
                    modifier = Modifier.fillMaxWidth().height(48.dp),
                    shape = RoundedCornerShape(14.dp),
                ) {
                    Text("手动检测是否损坏", color = accent,
                        fontWeight = FontWeight.Bold)
                }
            }
        } else {
            report.items.forEachIndexed { index, check ->
                val (icon, color, label) = when (check.status) {
                    SaveDecryptEngine.CheckStatus.PASS ->
                        Triple(Icons.Filled.CheckCircle, Emerald, "通过")
                    SaveDecryptEngine.CheckStatus.WARN ->
                        Triple(Icons.Filled.Warning, Orange, "警告")
                    SaveDecryptEngine.CheckStatus.FAIL ->
                        Triple(Icons.Filled.Cancel, Danger, "失败")
                }
                Row(
                    Modifier.fillMaxWidth().padding(vertical = 5.dp),
                    verticalAlignment = Alignment.Top,
                ) {
                    Icon(icon, label, tint = color,
                        modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text(check.title, color = TextMain, fontSize = 14.sp,
                            fontWeight = FontWeight.Bold)
                        Text(check.detail, color = TextSub, fontSize = 12.sp)
                    }
                }
                if (index < report.items.lastIndex) {
                    Box(
                        Modifier.fillMaxWidth().height(1.dp)
                            .background(TextMain.copy(alpha = 0.06f))
                    )
                }
            }
            Spacer(Modifier.height(12.dp))
            Box(
                Modifier.fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(verdictColor.copy(alpha = 0.1f))
                    .padding(12.dp)
            ) {
                Column {
                    Text(
                        "结论：${report.verdictTitle}", color = verdictColor,
                        fontSize = 16.sp, fontWeight = FontWeight.Bold,
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(report.suggestion, color = TextMain, fontSize = 13.sp)
                }
            }
            Spacer(Modifier.height(6.dp))
            TextButton(
                onClick = { cb.onCheckIntegrity(item) },
                enabled = !item.integrityChecking,
                modifier = Modifier.heightIn(min = 48.dp),
            ) {
                Text(
                    if (item.integrityChecking) "正在重新检测…" else "重新检测",
                    color = accent, fontSize = 14.sp,
                )
            }
        }
    }
}
