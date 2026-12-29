package ci.kz.kotiya.savedecrypt

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.widget.Toast
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ci.kz.kotiya.savedecrypt.engine.SaveDecryptEngine
import ui.feice.mochi.shape.MochiCapsule
import ui.feice.mochi.shape.MochiRoundedRectangle
import java.io.File

// 解密模块：模式/状态/内容/检测/队列/选项/主操作。
// 手机单栏模块流，平板宽屏队列与扫描进右栏。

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
internal fun DecryptPane(
    pal: SdPalette,
    queue: List<QueueItem>,
    selected: QueueItem?,
    encryptMode: Boolean,
    keyInput: String,
    exportMcWorld: Boolean,
    notifyWhenDone: Boolean,
    processing: Boolean,
    picking: Boolean,
    cleaning: Boolean,
    shareBusy: Boolean,
    progress: Float,
    progressStage: String,
    showQueue: Boolean,
    autoIntegrityCheck: Boolean,
    cb: DecryptCallbacks,
) {
    val finished = queue.filter { it.state == ItemState.DONE && it.resultFile != null }
    val runnableCount = queue.count {
        (it.state == ItemState.WAITING || it.state == ItemState.FAILED ||
            it.state == ItemState.CANCELLED) &&
            blockedReason(it, encryptMode) == null
    }
    val keyInvalid = encryptMode && !isValidKeyText(keyInput)
    val scanning = queue.any { !it.scanned }
    val busy = processing || picking || cleaning || shareBusy
    val canStart = !busy && !scanning && runnableCount > 0 && !keyInvalid

    // 横屏矮屏：悬浮层全套压缩（主按钮 48、信任行隐藏、
    // 底栏 inset 由 AppRoot 减小），内容不被吃掉大半屏。
    val shortHeight = LocalConfiguration.current.screenHeightDp < 500
    // 列表全幅滚到悬浮底栏胶囊底下（玻璃采样模糊真实内容），
    // 主按钮悬浮在胶囊上方，列表末尾按占高留白能滚出。
    Box(Modifier.fillMaxSize().imePadding()) {
        LazyColumn(
            Modifier.fillMaxSize()
                .padding(horizontal = 24.dp)
                .padding(top = if (shortHeight) 8.dp else 16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            contentPadding = androidx.compose.foundation.layout.PaddingValues(
                bottom = LocalSdBottomInset.current +
                    if (shortHeight) 72.dp else 128.dp,
            ),
        ) {
            item {
                Box(Modifier.sdRise(0, "decrypt-header")) {
                    DecryptHeader(pal, encryptMode, pickEnabled = !busy, cb.onPick)
                }
            }
            item {
                Box(Modifier.sdRise(1, "decrypt-segment")) {
                    SdSegmented(
                        options = listOf("解密", "加密"),
                        selected = if (encryptMode) 1 else 0,
                        enabled = !busy,
                    ) { cb.onModeChange(it == 1) }
                }
            }
            item {
                Box(Modifier.sdRise(2, "decrypt-status")) {
                    StatusModule(
                        pal, queue, selected, encryptMode, processing,
                        picking, progress, progressStage,
                    )
                }
            }
            item {
                Box(Modifier.sdRise(3, "decrypt-content")) {
                    ContentModule(
                        pal, queue, selected, encryptMode, exportMcWorld,
                        disabled = busy || scanning, cb,
                    )
                }
            }
            item {
                SdExpand(visible = selected != null) {
                    if (selected != null) {
                        IntegrityModule(pal, selected, autoIntegrityCheck, cb)
                    }
                }
            }
            item {
                SdExpand(visible = showQueue && queue.isNotEmpty()) {
                    QueueModule(
                        pal, queue, selected, encryptMode, processing,
                        removeEnabled = !scanning && !cleaning, cb,
                    )
                }
            }
            item {
                Box(Modifier.sdRise(6, "decrypt-options")) {
                    OptionsModule(
                        pal, encryptMode, keyInput, keyInvalid, exportMcWorld,
                        notifyWhenDone, enabled = !busy, cb,
                    )
                }
            }
        }

        Column(
            Modifier.align(Alignment.BottomCenter)
                .fillMaxWidth()
                .padding(horizontal = 24.dp)
                .padding(
                    bottom = LocalSdBottomInset.current +
                        if (shortHeight) 8.dp else 16.dp
                )
        ) {
        val allDone = queue.isNotEmpty() && finished.isNotEmpty() &&
            queue.none {
                it.state == ItemState.WAITING || it.state == ItemState.RUNNING
            }
        val primaryMinH = if (shortHeight) 48.dp else 56.dp
        when {
            processing -> SdGhostButton(
                "取消处理", pal, danger = true,
                modifier = Modifier.fillMaxWidth(),
            ) { cb.onCancel() }
            allDone && runnableCount == 0 -> SdPrimaryButton(
                shareButtonText(finished), pal,
                modifier = Modifier.fillMaxWidth(), minHeight = primaryMinH,
            ) { cb.onShareResults(finished.mapNotNull { it.resultFile }) }
            else -> SdPrimaryButton(
                startButtonText(runnableCount, encryptMode), pal,
                enabled = canStart, modifier = Modifier.fillMaxWidth(),
                minHeight = primaryMinH,
            ) { cb.onStart() }
        }
        if (!shortHeight) {
            Spacer(Modifier.height(12.dp))
            // 信任行实底胶囊：此前无底悬浮压滚动内容文字打架
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                Row(
                    Modifier.clip(MochiCapsule)
                        .background(pal.panelBg)
                        .border(1.dp, pal.border, MochiCapsule)
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    SdGlyph(SdIcon.SHIELD, pal.muted, Modifier.size(16.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("本地离线处理", color = pal.muted, fontSize = 13.sp)
                    Spacer(Modifier.width(16.dp))
                    SdGlyph(SdIcon.LOCK, pal.muted, Modifier.size(16.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("不上传服务器", color = pal.muted, fontSize = 13.sp)
                }
            }
        }
        }
    }
}

private fun startButtonText(runnableCount: Int, encryptMode: Boolean): String {
    val verb = if (encryptMode) "加密" else "解密"
    return if (runnableCount > 1) "全部$verb（$runnableCount 个）" else "开始$verb"
}

private fun shareButtonText(finished: List<QueueItem>): String {
    if (finished.size > 1) return "分享全部 ${finished.size} 个结果"
    val ext = finished.firstOrNull()?.resultFile?.extension?.lowercase()
    return if (ext.isNullOrEmpty()) "分享结果" else "分享 .$ext 结果"
}

@Composable
private fun DecryptHeader(
    pal: SdPalette,
    encryptMode: Boolean,
    pickEnabled: Boolean,
    onPick: () -> Unit,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(
                if (encryptMode) "加密" else "解密",
                color = pal.text,
                fontSize = if (LocalConfiguration.current.screenHeightDp < 500) {
                    28.sp
                } else {
                    36.sp
                },
                fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
            )
            Text(
                // 副题随模式走且够短：大字体小屏不断「支/持」
                if (encryptMode) "支持 .mcworld / .zip"
                else "支持 .zip / .mcworld",
                color = pal.muted, fontSize = 13.sp, maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        AppIconImage(44.dp, Modifier.size(44.dp))
        Spacer(Modifier.width(8.dp))
        Box(
            Modifier.size(52.dp).clip(MochiCapsule)
                .background(pal.selBg)
                .semantics { contentDescription = "选择存档文件" }
                .clickable(enabled = pickEnabled, role = Role.Button) { onPick() },
            contentAlignment = Alignment.Center,
        ) {
            SdGlyph(
                SdIcon.FOLDER,
                if (pickEnabled) pal.accentText else pal.muted,
                Modifier.size(24.dp),
            )
        }
    }
}

@Composable
private fun StatusModule(
    pal: SdPalette,
    queue: List<QueueItem>,
    selected: QueueItem?,
    encryptMode: Boolean,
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
                it.state == ItemState.DONE || it.state == ItemState.FAILED
            }
            // 真值：还没处理就是 0%，不造假 12%
            processed.toFloat() / queue.size
        }
    }
    val reduced = rememberReducedMotion()
    val animated by animateFloatAsState(
        displayProgress,
        sdSpringFloat(reduced),
        label = "progress",
    )
    val allBlocked = queue.isNotEmpty() && waiting > 0 &&
        blockedWaiting == waiting && done == 0
    val firstBlocked = queue.firstOrNull {
        it.state == ItemState.WAITING && blockedReason(it, encryptMode) != null
    }?.let { blockedReason(it, encryptMode) }

    val title = when {
        picking -> "正在读取存档…"
        processing -> if (encryptMode) "正在加密中…" else "正在解密中…"
        done > 0 && waiting > 0 -> "已完成 $done 个 · 待处理 $waiting 个"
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
            if (blockedWaiting < waiting) "已生成结果，可先保存或分享；待处理项可继续处理"
            else "已生成结果，可先保存或分享；待处理项已被拦住，原因见队列"
        done > 0 && (failed > 0 || blockedWaiting > 0) ->
            "已生成结果，失败或被拦项原因见队列"
        done > 0 -> "已生成结果，可保存到指定位置或分享"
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

    SdCard(pal) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column {
                Text(
                    "${(animated.coerceIn(0f, 1f) * 100).toInt()}%",
                    color = pal.text, fontSize = 28.sp,
                    fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
                    modifier = Modifier.semantics {
                        contentDescription = "$caption ${(animated * 100).toInt()}%"
                    },
                )
                Text(caption, color = pal.muted, fontSize = 12.sp)
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    title, color = pal.text, fontSize = 17.sp,
                    fontWeight = FontWeight.Bold, maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(4.dp))
                Text(
                    detail, color = pal.muted, fontSize = 14.sp, maxLines = 4,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Spacer(Modifier.height(16.dp))
        // 钥匙齿进度线：填充段带齿，线即钥匙轨迹
        Canvas(
            Modifier.fillMaxWidth().height(16.dp)
                .semantics { stateDescription = caption }
        ) {
            val y = size.height / 2f
            val w = size.width
            drawLine(
                pal.border, androidx.compose.ui.geometry.Offset(0f, y),
                androidx.compose.ui.geometry.Offset(w, y), 3.dp.toPx(),
                StrokeCap.Butt,
            )
            val fillW = w * animated.coerceIn(0f, 1f)
            if (fillW > 0f) {
                val path = Path().apply {
                    moveTo(0f, y)
                    lineTo(fillW, y)
                    // 齿形刻度
                    var x = 24.dp.toPx()
                    while (x < fillW) {
                        moveTo(x, y)
                        lineTo(x, y + 7.dp.toPx())
                        x += 32.dp.toPx()
                    }
                }
                drawPath(
                    path, pal.line,
                    style = Stroke(3.dp.toPx(), cap = StrokeCap.Butt),
                )
            }
        }
        Spacer(Modifier.height(12.dp))
        SdDivider(pal)
        Spacer(Modifier.height(12.dp))
        Row {
            StatItem(pal, "文件大小", selected?.let { formatSize(it.size) } ?: "—",
                Modifier.weight(1f))
            StatItem(pal, "识别结果", selected?.kind ?: "—", Modifier.weight(1f))
            StatItem(pal, "处理方式", "本地离线", Modifier.weight(1f))
        }
    }
}

@Composable
private fun StatItem(
    pal: SdPalette,
    title: String,
    value: String,
    modifier: Modifier = Modifier,
) {
    Column(modifier) {
        Text(title, color = pal.muted, fontSize = 12.sp)
        Text(
            value, color = pal.text, fontSize = 15.sp,
            fontWeight = FontWeight.Bold, maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun ContentModule(
    pal: SdPalette,
    queue: List<QueueItem>,
    selected: QueueItem?,
    encryptMode: Boolean,
    exportMcWorld: Boolean,
    disabled: Boolean,
    cb: DecryptCallbacks,
) {
    val context = LocalContext.current
    SdCard(pal) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                "存档内容", color = pal.text, fontSize = 17.sp,
                fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
                modifier = Modifier.weight(1f),
            )
            if (selected != null) {
                Text(
                    selected.displayName, color = pal.accentText, fontSize = 12.sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
            }
        }
        Spacer(Modifier.height(12.dp))
        if (selected == null) {
            Row(
                Modifier.fillMaxWidth()
                    .clip(MochiRoundedRectangle(16.dp))
                    .background(pal.selBg.copy(alpha = 0.55f))
                    .border(
                        1.dp, pal.accentText.copy(alpha = 0.4f),
                        MochiRoundedRectangle(16.dp),
                    )
                    .semantics { contentDescription = "选择存档文件" }
                    .clickable(enabled = !disabled, role = Role.Button) { cb.onPick() }
                    .padding(16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SdGlyph(
                    SdIcon.FOLDER,
                    if (disabled) pal.muted else pal.accentText,
                    Modifier.size(24.dp),
                )
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        "从文件管理器选择存档（可多选）",
                        color = if (disabled) pal.muted else pal.text,
                        fontSize = 15.sp,
                    )
                    Text(
                        if (encryptMode) "国际版世界存档 .mcworld / .zip"
                        else "网易版世界存档 .zip / .mcworld",
                        color = pal.muted, fontSize = 12.sp,
                    )
                }
                SdGlyph(SdIcon.CHEVRON, pal.muted, Modifier.size(20.dp))
            }
        } else {
            val item = selected
            if (item.worldName != null) {
                ContentRow(pal, SdIcon.GLOBE, "世界名", item.worldName!!,
                    formatSize(item.size), pal.accentText)
                Spacer(Modifier.height(8.dp))
            }
            ContentRow(
                pal, SdIcon.DOC, "level.dat", "世界数据 · LevelDB 入口",
                if (item.scanError != null || !item.scanned) "未识别" else "已识别",
                if (item.scanError != null || !item.scanned) pal.warnText
                else pal.success,
            )
            Spacer(Modifier.height(8.dp))
            val dbChip = when (item.state) {
                ItemState.DONE ->
                    if (item.resultFile?.extension?.lowercase() == "mcworld")
                        "已解密" else "已处理"
                ItemState.RUNNING -> "处理中"
                ItemState.FAILED -> "处理失败"
                ItemState.CANCELLED -> "已取消"
                ItemState.WAITING ->
                    if (blockedReason(item, encryptMode) != null) "无法处理"
                    else if (encryptMode) "待加密" else "待解密"
            }
            val dbDetail = when (item.state) {
                ItemState.DONE -> "LevelDB 数据 · 结果已生成"
                ItemState.RUNNING -> "LevelDB 数据 · 处理中"
                ItemState.FAILED -> "LevelDB 数据 · 处理失败"
                ItemState.CANCELLED -> "LevelDB 数据 · 已取消"
                ItemState.WAITING ->
                    if (item.encrypted > 0) "LevelDB 数据 · 含网易加密"
                    else "LevelDB 数据 · 明文"
            }
            ContentRow(
                pal, SdIcon.DB, "db 文件夹", dbDetail, dbChip,
                if (dbChip in listOf("处理失败", "无法处理")) pal.danger
                else pal.accentText,
            )
            Spacer(Modifier.height(8.dp))
            val finishedExt = item.resultFile?.extension?.lowercase()
            ContentRow(
                pal, SdIcon.ARCHIVE,
                when {
                    item.state == ItemState.DONE && finishedExt != null ->
                        "结果 .$finishedExt"
                    encryptMode -> "将生成 .zip"
                    exportMcWorld -> "将生成 .mcworld"
                    else -> "将生成 .zip"
                },
                when {
                    item.state == ItemState.DONE -> "已生成结果，可保存或分享"
                    encryptMode -> "网易结构 · db 将加密"
                    else -> "标准结构 · 去掉网易 config"
                },
                if (item.state == ItemState.DONE) "可保存" else "待生成",
                pal.accentText,
            )
            if (item.scanned && item.scanError == null) {
                Spacer(Modifier.height(8.dp))
                ContentRow(
                    pal, SdIcon.SEARCH, "加密扫描",
                    "加密 ${item.encrypted} · 旧版加密 ${item.oldEncrypted}" +
                        " · 明文 ${item.plain}",
                    if (item.oldEncrypted > 0) "含旧版加密" else "扫描完成",
                    if (item.oldEncrypted > 0) pal.warnText else pal.success,
                )
            }
            val key = item.keyText
            if (key != null) {
                Spacer(Modifier.height(8.dp))
                Row(
                    Modifier.fillMaxWidth()
                        .clip(MochiRoundedRectangle(16.dp))
                        .background(pal.raisedBg.copy(alpha = 0.6f))
                        .semantics { contentDescription = "存档密钥 $key，点按复制" }
                        .clickable(role = Role.Button) {
                            copyKey(context, key)
                        }
                        .padding(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    SdGlyph(SdIcon.KEY, pal.accentText, Modifier.size(24.dp))
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            "存档密钥", color = pal.text, fontSize = 15.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        Text(
                            "$key · 点按复制", color = pal.muted, fontSize = 12.sp,
                            fontFamily = FontFamily.Monospace, maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Box(
                        Modifier.size(48.dp).clip(MochiCapsule)
                            .semantics { contentDescription = "分享密钥" }
                            .clickable(enabled = !disabled, role = Role.Button) {
                                cb.onShareKey(key)
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        SdGlyph(
                        SdIcon.SHARE,
                        if (disabled) pal.muted else pal.accentText,
                        Modifier.size(22.dp),
                    )
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            Row(
                Modifier.heightIn(min = 48.dp).clip(MochiCapsule)
                    .clickable(enabled = !disabled, role = Role.Button) {
                        cb.onRemoveAll()
                    }
                    .padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SdGlyph(
                    SdIcon.DELETE,
                    if (disabled) pal.muted else pal.danger,
                    Modifier.size(20.dp),
                )
                Spacer(Modifier.width(4.dp))
                Text(
                    if (queue.size > 1) "移除全部文件" else "移除文件",
                    color = if (disabled) pal.muted else pal.danger,
                    fontSize = 15.sp,
                )
            }
        }
    }
}

internal fun copyKey(context: Context, key: String) {
    val clipboard = context.getSystemService(
        Context.CLIPBOARD_SERVICE
    ) as ClipboardManager
    clipboard.setPrimaryClip(ClipData.newPlainText("密钥", key))
    Toast.makeText(context, "密钥已复制", Toast.LENGTH_SHORT).show()
}

@Composable
private fun ContentRow(
    pal: SdPalette,
    icon: SdIcon,
    title: String,
    detail: String,
    chip: String,
    chipColor: Color,
) {
    Row(
        Modifier.fillMaxWidth()
            .clip(MochiRoundedRectangle(16.dp))
            .background(pal.raisedBg.copy(alpha = 0.45f))
            .semantics { contentDescription = "$title，$detail，$chip" }
            .padding(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier.size(44.dp).clip(MochiRoundedRectangle(12.dp))
                .background(pal.selBg),
            contentAlignment = Alignment.Center,
        ) {
            SdGlyph(icon, pal.accentText, Modifier.size(22.dp))
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                title, color = pal.text, fontSize = 15.sp,
                fontWeight = FontWeight.Bold, maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                detail, color = pal.muted, fontSize = 12.sp, maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Spacer(Modifier.width(8.dp))
        SdChip(chip, chipColor, pal)
    }
}

@Composable
internal fun QueueModule(
    pal: SdPalette,
    queue: List<QueueItem>,
    selected: QueueItem?,
    encryptMode: Boolean,
    processing: Boolean,
    removeEnabled: Boolean,
    cb: DecryptCallbacks,
) {
    val finished = queue.filter { it.state == ItemState.DONE && it.resultFile != null }
    SdCard(pal) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                "批量队列（${queue.size} 个）", color = pal.text, fontSize = 17.sp,
                fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
                modifier = Modifier.weight(1f),
            )
            if (finished.isNotEmpty() && !processing) {
                Row(
                    Modifier.heightIn(min = 48.dp).clip(MochiCapsule)
                        .clickable(role = Role.Button) {
                            cb.onShareResults(finished.mapNotNull { it.resultFile })
                        }
                        .padding(horizontal = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    SdGlyph(SdIcon.SHARE, pal.accentText, Modifier.size(18.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("分享结果", color = pal.accentText, fontSize = 14.sp)
                }
            }
        }
        Spacer(Modifier.height(12.dp))
        queue.forEachIndexed { index, item ->
            Box(Modifier.sdStagger(index, "queue-${item.id}")) {
                QueueRow(
                    pal, item, item.id == selected?.id, encryptMode,
                    processing, removeEnabled, cb,
                )
            }
            if (index < queue.lastIndex) Spacer(Modifier.height(8.dp))
        }
    }
}

@Composable
private fun QueueRow(
    pal: SdPalette,
    item: QueueItem,
    isSelected: Boolean,
    encryptMode: Boolean,
    processing: Boolean,
    removeEnabled: Boolean,
    cb: DecryptCallbacks,
) {
    val blocked = if (item.state == ItemState.WAITING)
        blockedReason(item, encryptMode) else null
    val (icon, iconColor) = when {
        item.state == ItemState.DONE -> SdIcon.CHECK to pal.success
        item.state == ItemState.FAILED -> SdIcon.ERROR to pal.danger
        item.state == ItemState.RUNNING -> SdIcon.CLOCK to pal.accentText
        blocked != null -> SdIcon.BLOCK to pal.warnText
        else -> SdIcon.CLOCK to pal.muted
    }
    val statusText = when {
        item.state == ItemState.DONE -> "完成 · ${item.resultFile?.name ?: ""}"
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
            .clip(MochiRoundedRectangle(16.dp))
            .background(
                if (isSelected) pal.selBg.copy(alpha = 0.65f)
                else pal.raisedBg.copy(alpha = 0.4f)
            )
            .border(
                1.dp,
                if (isSelected) pal.accentText.copy(alpha = 0.55f)
                else Color.Transparent,
                MochiRoundedRectangle(16.dp),
            )
            .semantics {
                selected = isSelected
                contentDescription =
                    "${item.worldName ?: item.displayName}，$statusText"
            }
            .clickable(role = Role.Button) { cb.onSelect(item.id) }
            .padding(12.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (item.state == ItemState.RUNNING) {
                CircularProgressIndicator(
                    color = pal.accentText, strokeWidth = 2.5.dp,
                    modifier = Modifier.size(24.dp),
                )
            } else {
                SdGlyph(icon, iconColor, Modifier.size(24.dp))
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    item.worldName ?: item.displayName, color = pal.text,
                    fontSize = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    statusText,
                    color = if (item.state == ItemState.FAILED) pal.danger
                    else pal.muted,
                    fontSize = 13.sp, maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(formatSize(item.size), color = pal.muted, fontSize = 13.sp)
            if (!processing) {
                Box(
                    Modifier.size(48.dp).clip(MochiCapsule)
                        .semantics {
                            contentDescription = "移除 ${item.displayName}"
                        }
                        .clickable(enabled = removeEnabled, role = Role.Button) {
                            cb.onRemove(item)
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    SdGlyph(SdIcon.CLOSE, pal.muted, Modifier.size(20.dp))
                }
            }
        }
        val integrity = item.integrity
        if (integrity != null &&
            integrity.verdict != SaveDecryptEngine.Verdict.OK_DECRYPTABLE &&
            integrity.verdict != SaveDecryptEngine.Verdict.PLAIN
        ) {
            Spacer(Modifier.height(8.dp))
            Text(
                "完整性检查：${integrity.verdictTitle}",
                color = pal.warnText, fontSize = 13.sp,
                fontWeight = FontWeight.Bold,
            )
        }
        val result = item.resultFile
        SdExpand(visible = item.state == ItemState.DONE && result != null) {
            Column {
                Spacer(Modifier.height(12.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    SdGhostButton("保存到…", pal, modifier = Modifier.weight(1f)) {
                        cb.onSaveResult(result!!)
                    }
                    SdGhostButton("分享", pal, modifier = Modifier.weight(1f)) {
                        cb.onShareResults(listOf(result!!))
                    }
                }
            }
        }
    }
}

@Composable
private fun OptionsModule(
    pal: SdPalette,
    encryptMode: Boolean,
    keyInput: String,
    keyInvalid: Boolean,
    exportMcWorld: Boolean,
    notifyWhenDone: Boolean,
    enabled: Boolean,
    cb: DecryptCallbacks,
) {
    SdCard(pal) {
        SdExpand(visible = encryptMode) {
          Column {
            if (encryptMode) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                SdGlyph(SdIcon.KEY, pal.accentText, Modifier.size(22.dp))
                Spacer(Modifier.width(8.dp))
                Text(
                    "加密密钥", color = pal.text, fontSize = 16.sp,
                    fontWeight = FontWeight.Bold,
                )
            }
            Spacer(Modifier.height(12.dp))
            OutlinedTextField(
                value = keyInput,
                onValueChange = cb.onKeyChange,
                placeholder = { Text("留空用默认密钥", color = pal.muted) },
                singleLine = true,
                enabled = enabled,
                isError = keyInvalid,
                keyboardOptions = KeyboardOptions(
                    capitalization = KeyboardCapitalization.None,
                    autoCorrectEnabled = false,
                ),
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(16.dp),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = pal.accentText,
                    unfocusedBorderColor = pal.controlBorder,
                    focusedTextColor = pal.text,
                    unfocusedTextColor = pal.text,
                    disabledTextColor = pal.muted,
                    disabledBorderColor = pal.border,
                    errorBorderColor = pal.danger,
                    errorTextColor = pal.text,
                    cursorColor = pal.accentText,
                ),
            )
            Spacer(Modifier.height(8.dp))
            Text(
                "密钥留空用默认密钥；填写需为 8 字节字符（如 8 个英文字符），" +
                    "或扫描出的 16 位十六进制。加密只处理 db 数据库文件，" +
                    "不生成网易 config，导入网易版前请先备份原存档。",
                color = pal.muted, fontSize = 13.sp, lineHeight = 20.sp,
            )
            if (keyInvalid) {
                Spacer(Modifier.height(8.dp))
                Text(
                    "当前密钥不合法：需为 8 字节字符（如 8 个英文字符）或 " +
                        "16 位十六进制，改对或清空后才能开始加密。",
                    color = pal.danger, fontSize = 13.sp,
                )
            }
            Spacer(Modifier.height(12.dp))
            }
          }
        }
        SdExpand(visible = !encryptMode) {
            Column {
            SdSwitchRow(
                pal = pal,
                icon = SdIcon.ARCHIVE,
                title = "导出为 .mcworld",
                checked = exportMcWorld,
                enabled = enabled,
                onCheckedChange = cb.onExportChange,
            )
            SdDivider(pal)
            }
        }
        SdSwitchRow(
            pal = pal,
            icon = SdIcon.BELL,
            title = "完成后通知我",
            checked = notifyWhenDone,
            enabled = enabled,
            onCheckedChange = cb.onNotifyChange,
        )
    }
}

/** 平板右栏：队列 + 加密扫描/密钥 + 选文件。 */
@Composable
internal fun RightPanel(
    pal: SdPalette,
    queue: List<QueueItem>,
    selected: QueueItem?,
    encryptMode: Boolean,
    processing: Boolean,
    removeEnabled: Boolean,
    pickEnabled: Boolean,
    cb: DecryptCallbacks,
) {
    val context = LocalContext.current
    LazyColumn(
        Modifier.fillMaxSize().padding(top = 16.dp, end = 24.dp, bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        if (queue.isNotEmpty()) {
            item {
                QueueModule(
                    pal, queue, selected, encryptMode, processing,
                    removeEnabled, cb,
                )
            }
        }
        item {
            SdCard(pal) {
                Text(
                    "加密扫描", color = pal.text, fontSize = 17.sp,
                    fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
                )
                Spacer(Modifier.height(12.dp))
                if (selected == null) {
                    Text(
                        "还没有选择存档。选好后这里会显示扫描结果和密钥。",
                        color = pal.muted, fontSize = 14.sp,
                    )
                } else {
                    ContentRow(
                        pal, SdIcon.SEARCH, "加密扫描",
                        "加密 ${selected.encrypted} · 旧版加密 " +
                            "${selected.oldEncrypted} · 明文 ${selected.plain}",
                        if (selected.oldEncrypted > 0) "含旧版加密" else "完成",
                        if (selected.oldEncrypted > 0) pal.warnText else pal.success,
                    )
                    val key = selected.keyText
                    if (key != null) {
                        Spacer(Modifier.height(16.dp))
                        Text("存档密钥", color = pal.muted, fontSize = 13.sp)
                        Text(
                            key, color = pal.text, fontSize = 20.sp,
                            fontFamily = FontFamily.Monospace,
                            fontWeight = FontWeight.Bold, maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            "点按复制 · 可分享", color = pal.muted, fontSize = 12.sp,
                        )
                        Spacer(Modifier.height(12.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            SdGhostButton("复制密钥", pal, modifier = Modifier.weight(1f)) {
                                copyKey(context, key)
                            }
                            SdGhostButton("分享", pal, modifier = Modifier.weight(1f)) {
                                cb.onShareKey(key)
                            }
                        }
                    }
                }
                Spacer(Modifier.height(16.dp))
                SdGhostButton(
                    "选择存档（可多选）", pal, enabled = pickEnabled,
                    modifier = Modifier.fillMaxWidth(),
                ) { cb.onPick() }
            }
        }
    }
}

/** 完整性检测：逐项通过/警告/失败 + 结论建议，只读不改原文件。 */
@Composable
internal fun IntegrityModule(
    pal: SdPalette,
    item: QueueItem,
    autoIntegrityCheck: Boolean,
    cb: DecryptCallbacks,
) {
    val report = item.integrity
    val verdictColor = when (report?.verdict) {
        SaveDecryptEngine.Verdict.OK_DECRYPTABLE,
        SaveDecryptEngine.Verdict.PLAIN -> pal.success
        SaveDecryptEngine.Verdict.OLD_ENCRYPTED -> pal.warnText
        null -> pal.muted
        else -> pal.danger
    }
    SdCard(pal) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            SdGlyph(SdIcon.FACT, pal.accentText, Modifier.size(22.dp))
            Spacer(Modifier.width(8.dp))
            Text(
                "存档完整性检查", color = pal.text, fontSize = 17.sp,
                fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
                modifier = Modifier.weight(1f),
            )
            SdChip(
                when {
                    item.integrityChecking -> "检测中"
                    report != null -> report.verdictTitle
                    else -> "未检测"
                },
                verdictColor, pal,
            )
        }
        Spacer(Modifier.height(12.dp))
        if (report == null) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (item.integrityChecking) {
                    CircularProgressIndicator(
                        color = pal.accentText, strokeWidth = 2.5.dp,
                        modifier = Modifier.size(20.dp),
                    )
                    Spacer(Modifier.width(12.dp))
                }
                Text(
                    when {
                        item.integrityChecking ->
                            "正在逐项检查文件头、中央目录、CRC 与 db 结构…" +
                                "只读检测，不修改原文件。"
                        autoIntegrityCheck -> "等待检测…"
                        else -> "自动检测已关闭（可在「设置」里打开），" +
                            "也可以手动检测一次。"
                    },
                    color = pal.muted, fontSize = 14.sp,
                    modifier = Modifier.weight(1f),
                )
            }
            if (!item.integrityChecking) {
                Spacer(Modifier.height(12.dp))
                SdGhostButton("手动检测是否损坏", pal, modifier = Modifier.fillMaxWidth()) {
                    cb.onCheckIntegrity(item)
                }
            }
        } else {
            report.items.forEachIndexed { index, check ->
                val (icon, color, label) = when (check.status) {
                    SaveDecryptEngine.CheckStatus.PASS ->
                        Triple(SdIcon.CHECK, pal.success, "通过")
                    SaveDecryptEngine.CheckStatus.WARN ->
                        Triple(SdIcon.WARN, pal.warnText, "警告")
                    SaveDecryptEngine.CheckStatus.FAIL ->
                        Triple(SdIcon.ERROR, pal.danger, "失败")
                }
                Row(
                    Modifier.fillMaxWidth().padding(vertical = 8.dp)
                        .semantics {
                            contentDescription =
                                "${check.title}，$label，${check.detail}"
                        },
                    verticalAlignment = Alignment.Top,
                ) {
                    SdGlyph(icon, color, Modifier.size(20.dp))
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            check.title, color = pal.text, fontSize = 14.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        Text(check.detail, color = pal.muted, fontSize = 12.sp)
                    }
                }
                if (index < report.items.lastIndex) SdDivider(pal)
            }
            Spacer(Modifier.height(12.dp))
            Box(
                Modifier.fillMaxWidth()
                    .clip(MochiRoundedRectangle(16.dp))
                    .background(verdictColor.copy(alpha = 0.12f))
                    .padding(12.dp)
            ) {
                Column {
                    Text(
                        "结论：${report.verdictTitle}", color = verdictColor,
                        fontSize = 16.sp, fontWeight = FontWeight.Bold,
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(report.suggestion, color = pal.text, fontSize = 13.sp)
                }
            }
            Spacer(Modifier.height(8.dp))
            Row(
                Modifier.heightIn(min = 48.dp).clip(MochiCapsule)
                    .clickable(
                        enabled = !item.integrityChecking, role = Role.Button,
                    ) { cb.onCheckIntegrity(item) }
                    .padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    if (item.integrityChecking) "正在重新检测…" else "重新检测",
                    color = pal.accentText, fontSize = 14.sp,
                )
            }
        }
    }
}
