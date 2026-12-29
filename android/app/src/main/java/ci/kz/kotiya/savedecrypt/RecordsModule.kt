package ci.kz.kotiya.savedecrypt

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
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
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

// 记录模块（方案 B）：平铺行/发丝线搜索/编辑多选/详情/删除确认。
// 删记录保留确认弹窗（FEATURES D15 定口径）。

@Composable
internal fun RecordsPane(
    pal: SdPalette,
    history: List<HistoryRecord>,
    onSave: (File) -> Unit,
    onShare: (File) -> Unit,
    onDelete: (List<HistoryRecord>) -> Unit,
    deleteEnabled: Boolean = true,
) {
    var query by rememberSaveable { mutableStateOf("") }
    var editing by rememberSaveable { mutableStateOf(false) }
    val selectedIds = rememberSaveable(
        saver = listSaver(
            save = { it.toList() },
            restore = { mutableStateListOf<String>().apply { addAll(it) } },
        )
    ) { mutableStateListOf<String>() }
    var detailId by rememberSaveable { mutableStateOf<String?>(null) }
    var pendingDelete by remember { mutableStateOf<List<HistoryRecord>?>(null) }

    BackHandler(enabled = detailId != null) { detailId = null }
    BackHandler(enabled = detailId == null && editing) {
        editing = false
        selectedIds.clear()
    }

    val detail = history.firstOrNull { it.id == detailId }
    // 详情过渡：不用 SharedTransitionLayout 共享元素——该 API 在当前
    // Compose BOM 仍属实验性（OptIn 注解存废随版本变）、且列表是
    // LazyColumn，共享元素在条目回收/重组时易闪断，本批又不构建验证，
    // 风险大于收益。改用 AnimatedContent 弹簧缩放+淡入模拟 zoom：
    // 进详情 0.92→1 弹簧放大，返回反向收缩；减少动态只淡入。
    // 退出动画期间记录可能已被删，shown 兜底用 lastDetail 不闪空。
    var lastDetail by remember { mutableStateOf<HistoryRecord?>(null) }
    LaunchedEffect(detail) { if (detail != null) lastDetail = detail }
    val reduced = rememberReducedMotion()
    AnimatedContent(
        targetState = detail?.id,
        transitionSpec = {
            if (reduced) {
                fadeIn(tween(160)) togetherWith fadeOut(tween(140))
            } else if (targetState != null) {
                (scaleIn(sdSpringFloat(false), initialScale = 0.92f) +
                    fadeIn(tween(200))) togetherWith
                    (scaleOut(sdSpringFloat(false), targetScale = 0.98f) +
                        fadeOut(tween(160)))
            } else {
                (scaleIn(sdSpringFloat(false), initialScale = 0.98f) +
                    fadeIn(tween(200))) togetherWith
                    (scaleOut(sdSpringFloat(false), targetScale = 0.92f) +
                        fadeOut(tween(160)))
            }
        },
        label = "recordDetailZoom",
    ) { targetId ->
        val shown = history.firstOrNull { it.id == targetId }
            ?: lastDetail?.takeIf { it.id == targetId }
        if (shown != null) {
            RecordDetail(
                pal = pal,
                record = shown,
                onBack = { detailId = null },
                onSave = onSave,
                onShare = onShare,
                onDelete = { pendingDelete = listOf(shown) },
                deleteEnabled = deleteEnabled,
            )
        } else {
        val trimmed = query.trim()
        val filtered = history.filter {
            trimmed.isEmpty() ||
                it.sourceName.contains(trimmed, ignoreCase = true) ||
                it.resultName.contains(trimmed, ignoreCase = true)
        }
        Column(
            Modifier.fillMaxSize().imePadding()
                .padding(horizontal = 24.dp)
                .padding(
                    top = 16.dp,
                    // 计数/删除钮停在贴底底栏上方，不钻玻璃下
                    bottom = LocalSdBottomInset.current + 12.dp,
                )
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    "记录", color = pal.text, fontSize = 44.sp,
                    fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
                    modifier = Modifier.weight(1f),
                )
                if (history.isNotEmpty()) {
                    Row(
                        Modifier.heightIn(min = 48.dp)
                            .clickable(role = Role.Button) {
                                editing = !editing
                                if (!editing) selectedIds.clear()
                            }
                            .padding(horizontal = 16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            if (editing) "完成" else "编辑",
                            color = pal.accentText, fontSize = 16.sp,
                        )
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
            // B 发丝线搜索：无框无底，放大镜+输入+下发丝线，
            // 占位 muted 对画布 ≥4.75，命中高 56dp。
            Column(Modifier.fillMaxWidth()) {
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 56.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    SdGlyph(SdIcon.SEARCH, pal.muted, Modifier.size(20.dp))
                    Spacer(Modifier.width(12.dp))
                    Box(
                        Modifier.weight(1f),
                        contentAlignment = Alignment.CenterStart,
                    ) {
                        if (query.isEmpty()) {
                            Text("搜索文件名", color = pal.muted, fontSize = 16.sp)
                        }
                        BasicTextField(
                            value = query,
                            onValueChange = { query = it },
                            singleLine = true,
                            textStyle = TextStyle(
                                color = pal.text, fontSize = 16.sp,
                            ),
                            cursorBrush = SolidColor(pal.accentText),
                            modifier = Modifier.fillMaxWidth()
                                .height(48.dp)
                                .semantics {
                                    contentDescription = "搜索文件名"
                                },
                        )
                    }
                    if (query.isNotEmpty()) {
                        Box(
                            Modifier.size(48.dp)
                                .semantics { contentDescription = "清空搜索" }
                                .clickable(role = Role.Button) { query = "" },
                            contentAlignment = Alignment.Center,
                        ) {
                            SdGlyph(SdIcon.CLOSE, pal.muted, Modifier.size(18.dp))
                        }
                    }
                }
                SdDivider(pal)
            }
            Spacer(Modifier.height(16.dp))
            when {
                history.isEmpty() -> EmptyState(
                    pal, SdIcon.LIST, "还没有处理记录",
                    "解密或加密一个存档后，记录会出现在这里。",
                )
                filtered.isEmpty() -> EmptyState(
                    pal, SdIcon.SEARCH, "没有找到匹配的记录", "换个文件名试试。",
                )
                else -> {
                    val timeFormat = remember {
                        SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.ROOT)
                    }
                    LazyColumn(
                        Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(0.dp),
                        contentPadding = androidx.compose.foundation.layout.PaddingValues(
                            bottom = 16.dp,
                        ),
                    ) {
                        itemsIndexed(filtered, key = { _, it -> it.id }) { index, record ->
                            val checked = selectedIds.contains(record.id)
                            Column(
                                Modifier.fillMaxWidth()
                                    .sdStagger(index, "record-${record.id}")
                            ) {
                            Row(
                                Modifier.fillMaxWidth()
                                    .heightIn(min = 64.dp)
                                    .semantics {
                                        if (editing) selected = checked
                                        contentDescription =
                                            if (editing) "选择 ${record.name}"
                                            else record.name
                                    }
                                    .clickable(role = Role.Button) {
                                        if (editing) {
                                            if (checked) {
                                                selectedIds.remove(record.id)
                                            } else {
                                                selectedIds.add(record.id)
                                            }
                                        } else {
                                            detailId = record.id
                                        }
                                    }
                                    .padding(vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                if (editing) {
                                    Checkbox(
                                        // 整行已承载选中语义，复选框清语义
                                        // 防读屏聚焦 24dp 小节点无标签
                                        modifier = Modifier.clearAndSetSemantics {},
                                        checked = checked,
                                        onCheckedChange = { value ->
                                            if (value) selectedIds.add(record.id)
                                            else selectedIds.remove(record.id)
                                        },
                                        colors = CheckboxDefaults.colors(
                                            checkedColor = pal.accent,
                                            checkmarkColor = androidx.compose.ui.graphics.Color.White,
                                            uncheckedColor = pal.muted,
                                        ),
                                    )
                                    Spacer(Modifier.width(4.dp))
                                }
                                if (editing && checked) {
                                    Box(
                                        Modifier.width(3.dp).height(36.dp)
                                            .background(pal.line)
                                    )
                                    Spacer(Modifier.width(9.dp))
                                } else if (editing) {
                                    Spacer(Modifier.width(12.dp))
                                }
                                Column(Modifier.weight(1f)) {
                                    Text(
                                        record.name, color = pal.text,
                                        fontSize = 16.sp,
                                        fontWeight = FontWeight.Bold, maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Spacer(Modifier.height(4.dp))
                                    Text(
                                        "${record.modeLabel} · " +
                                            (if (record.succeeded)
                                                formatSize(record.resultSize)
                                            else "失败") +
                                            " · " +
                                            SimpleDateFormat(
                                                "HH:mm", Locale.ROOT,
                                            ).format(Date(record.timeMillis)),
                                        color = if (record.succeeded) {
                                            pal.success
                                        } else {
                                            pal.danger
                                        },
                                        fontSize = 13.sp, maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                Spacer(Modifier.width(12.dp))
                                Text(
                                    SimpleDateFormat(
                                        "MM-dd", Locale.ROOT,
                                    ).format(Date(record.timeMillis)),
                                    color = pal.muted, fontSize = 13.sp,
                                    maxLines = 1,
                                )
                            }
                            SdDivider(pal)
                            }
                        }
                    }
                    Text(
                        "共 ${filtered.size} 条", color = pal.muted,
                        fontSize = 13.sp,
                        modifier = Modifier.padding(top = 12.dp),
                    )
                    SdExpand(visible = editing) {
                        Column {
                            Spacer(Modifier.height(12.dp))
                            SdGhostButton(
                                "删除选中的 ${selectedIds.size} 条", pal,
                                danger = true,
                                enabled = selectedIds.isNotEmpty() && deleteEnabled,
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                pendingDelete =
                                    history.filter { selectedIds.contains(it.id) }
                            }
                        }
                    }
                }
            }
        }
        }
    }

    val toDelete = pendingDelete
    if (toDelete != null && toDelete.isNotEmpty()) {
        SdDialog(
            pal = pal,
            title = if (toDelete.size == 1) "删除这条记录？"
            else "删除这 ${toDelete.size} 条记录？",
            onDismiss = { pendingDelete = null },
            confirmLabel = "删除",
            confirmDanger = true,
            onConfirm = {
                onDelete(toDelete)
                selectedIds.removeAll(toDelete.map { it.id }.toSet())
                if (detailId != null && toDelete.any { it.id == detailId }) {
                    detailId = null
                }
                pendingDelete = null
            },
        ) {
            Text(
                "只删 App 里保存的结果文件，不会动你的原存档。",
                color = pal.muted, fontSize = 14.sp,
            )
        }
    }
}

@Composable
private fun EmptyState(
    pal: SdPalette,
    icon: SdIcon,
    title: String,
    detail: String,
) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            SdGlyph(icon, pal.muted, Modifier.size(52.dp))
            Spacer(Modifier.height(16.dp))
            Text(
                title, color = pal.text, fontSize = 18.sp,
                fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
            )
            Spacer(Modifier.height(8.dp))
            Text(detail, color = pal.muted, fontSize = 14.sp,
                modifier = Modifier.padding(horizontal = 24.dp))
        }
    }
}

@Composable
private fun RecordDetail(
    pal: SdPalette,
    record: HistoryRecord,
    onBack: () -> Unit,
    onSave: (File) -> Unit,
    onShare: (File) -> Unit,
    onDelete: () -> Unit,
    deleteEnabled: Boolean = true,
) {
    val context = LocalContext.current
    val timeFormat = remember {
        SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.ROOT)
    }
    var refreshTick by remember { mutableIntStateOf(0) }
    val verified = remember(record.id, record.resultSize, refreshTick) {
        verifiedResultFile(context, record)
    }
    // 矮屏（360×640）紧凑间距：删除钮首屏完整露出，
    // 不被状态胶囊+底栏压住（night207 真问题 10）。
    val compact = LocalConfiguration.current.screenHeightDp < 700
    val gap = if (compact) 12.dp else 16.dp
    Column(
        Modifier.fillMaxSize().imePadding()
            .padding(horizontal = 24.dp, vertical = if (compact) 8.dp else 16.dp)
            .verticalScroll(rememberScrollState())
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier.size(48.dp)
                    .semantics { contentDescription = "返回" }
                    .clickable(role = Role.Button) { onBack() },
                contentAlignment = Alignment.Center,
            ) {
                SdGlyph(SdIcon.BACK, pal.accentText, Modifier.size(24.dp))
            }
            Spacer(Modifier.width(8.dp))
            Text(
                "记录详情", color = pal.text,
                fontSize = if (compact) 24.sp else 28.sp,
                fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
            )
        }
        Spacer(Modifier.height(gap))
        SdFlatSection(pal, Modifier.sdStagger(0, "detail-${record.id}")) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                SdGlyph(
                    if (record.succeeded) SdIcon.CHECK else SdIcon.ERROR,
                    if (record.succeeded) pal.success else pal.danger,
                    Modifier.size(30.dp),
                )
                Spacer(Modifier.width(12.dp))
                Column {
                    Text(
                        when {
                            !record.succeeded -> "处理失败"
                            verified == null -> "处理成功（结果已删）"
                            else -> "处理成功"
                        },
                        color = pal.text, fontSize = 19.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        "${record.modeLabel} · ${relativeTimeText(record.timeMillis)}",
                        color = pal.muted, fontSize = 13.sp,
                    )
                }
            }
            if (!record.succeeded && record.error != null) {
                Spacer(Modifier.height(12.dp))
                Text(record.error, color = pal.danger, fontSize = 14.sp)
            }
        }
        Spacer(Modifier.height(gap))
        SdFlatSection(pal) {
            DetailRow(pal, compact, "处理时间", timeFormat.format(Date(record.timeMillis)))
            DetailRow(pal, compact, "源文件", record.sourceName.ifEmpty { "—" })
            DetailRow(
                pal, compact, "源大小",
                if (record.sourceSize > 0) formatSize(record.sourceSize) else "—",
            )
            DetailRow(pal, compact, "结果文件", record.resultName.ifEmpty { "—" })
            DetailRow(
                pal, compact, "结果大小",
                if (record.resultSize > 0) formatSize(record.resultSize) else "—",
            )
            DetailRow(pal, compact, "结果状态", resultFileStatusText(record), last = true)
        }
        Spacer(Modifier.height(gap))
        if (verified != null) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                SdGhostButton("保存到…", pal, modifier = Modifier.weight(1f)) {
                    val file = verifiedResultFile(context, record)
                    if (file != null) onSave(file) else refreshTick++
                }
                SdGhostButton("分享", pal, modifier = Modifier.weight(1f)) {
                    val file = verifiedResultFile(context, record)
                    if (file != null) onShare(file) else refreshTick++
                }
            }
            Spacer(Modifier.height(12.dp))
        }
        SdGhostButton(
            "删除这条记录", pal, enabled = deleteEnabled, danger = true,
            modifier = Modifier.fillMaxWidth(),
        ) { onDelete() }
        Spacer(Modifier.height(LocalSdBottomInset.current + 16.dp))
    }
}

@Composable
private fun DetailRow(
    pal: SdPalette,
    compact: Boolean,
    label: String,
    value: String,
    last: Boolean = false,
) {
    Row(Modifier.fillMaxWidth()
        .padding(vertical = if (compact) 5.dp else 8.dp)) {
        Text(label, color = pal.muted, fontSize = 14.sp,
            modifier = Modifier.width(96.dp))
        Text(
            value, color = pal.text, fontSize = 14.sp,
            fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f),
            maxLines = 3, overflow = TextOverflow.Ellipsis,
        )
    }
    if (!last) SdDivider(pal)
}
