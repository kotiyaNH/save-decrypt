package ci.kz.kotiya.savedecrypt

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.SaveAlt
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.SearchOff
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

@Composable
fun HistoryPane(
    history: List<HistoryRecord>,
    onSave: (File) -> Unit,
    onShare: (File) -> Unit,
    onDelete: (List<HistoryRecord>) -> Unit,
    deleteEnabled: Boolean = true,
) {
    var query by rememberSaveable { mutableStateOf("") }
    var editing by rememberSaveable { mutableStateOf(false) }
    val selectedIds = rememberSaveable(
        saver = androidx.compose.runtime.saveable.listSaver(
            save = { it.toList() },
            restore = { mutableStateListOf<String>().apply { addAll(it) } },
        )
    ) { mutableStateListOf<String>() }
    var detailId by rememberSaveable { mutableStateOf<String?>(null) }
    var pendingDelete by remember { mutableStateOf<List<HistoryRecord>?>(null) }

    // 系统返回：详情回列表、编辑态退出编辑，不能直接退 App
    BackHandler(enabled = detailId != null) { detailId = null }
    BackHandler(enabled = detailId == null && editing) {
        editing = false
        selectedIds.clear()
    }

    val detail = history.firstOrNull { it.id == detailId }
    if (detail != null) {
        HistoryDetail(
            record = detail,
            onBack = { detailId = null },
            onSave = onSave,
            onShare = onShare,
            onDelete = { pendingDelete = listOf(detail) },
            deleteEnabled = deleteEnabled,
        )
    } else {
        val filtered = history.filter {
            query.isBlank() ||
                it.sourceName.contains(query, ignoreCase = true) ||
                it.resultName.contains(query, ignoreCase = true)
        }
        Column(Modifier.fillMaxSize().imePadding().padding(20.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("记录", color = TextMain, fontSize = 34.sp,
                    fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                if (history.isNotEmpty()) {
                    TextButton(onClick = {
                        editing = !editing
                        if (!editing) selectedIds.clear()
                    }) {
                        Text(if (editing) "完成" else "编辑", color = Emerald,
                            fontSize = 16.sp)
                    }
                }
            }
            Spacer(Modifier.height(14.dp))
            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                label = { Text("搜索文件名") },
                leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = Emerald,
                    unfocusedBorderColor = TextSub,
                    focusedTextColor = TextMain,
                    unfocusedTextColor = TextMain,
                    focusedLabelColor = Emerald,
                    unfocusedLabelColor = TextSub,
                    focusedLeadingIconColor = Emerald,
                    unfocusedLeadingIconColor = TextSub,
                ),
            )
            Spacer(Modifier.height(16.dp))
            when {
                history.isEmpty() -> EmptyState(
                    icon = { Icon(Icons.Filled.History, null, tint = TextSub,
                        modifier = Modifier.size(52.dp)) },
                    title = "还没有处理记录",
                    detail = "解密或加密一个存档后，记录会出现在这里。",
                )
                filtered.isEmpty() -> EmptyState(
                    icon = { Icon(Icons.Filled.SearchOff, null, tint = TextSub,
                        modifier = Modifier.size(52.dp)) },
                    title = "没有找到匹配的记录",
                    detail = "换个文件名试试。",
                )
                else -> {
                    val timeFormat = remember {
                        SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.ROOT)
                    }
                    LazyColumn(
                        Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        items(filtered, key = { it.id }) { record ->
                            Row(
                                Modifier.fillMaxWidth()
                                    .clip(RoundedCornerShape(16.dp))
                                    .background(CardBg)
                                    .clickable {
                                        if (editing) {
                                            if (selectedIds.contains(record.id)) {
                                                selectedIds.remove(record.id)
                                            } else {
                                                selectedIds.add(record.id)
                                            }
                                        } else {
                                            detailId = record.id
                                        }
                                    }
                                    .padding(14.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                if (editing) {
                                    Checkbox(
                                        checked = selectedIds.contains(record.id),
                                        onCheckedChange = { checked ->
                                            if (checked) selectedIds.add(record.id)
                                            else selectedIds.remove(record.id)
                                        },
                                        colors = CheckboxDefaults.colors(
                                            checkedColor = Emerald,
                                            checkmarkColor = Color.Black,
                                            uncheckedColor = TextSub,
                                        ),
                                    )
                                }
                                Icon(
                                    if (record.succeeded) Icons.Filled.CheckCircle
                                    else Icons.Filled.Error,
                                    contentDescription = null,
                                    tint = if (record.succeeded) Emerald else Danger,
                                    modifier = Modifier.size(26.dp),
                                )
                                Spacer(Modifier.width(12.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(record.name, color = TextMain, fontSize = 16.sp,
                                        fontWeight = FontWeight.Bold, maxLines = 1,
                                        overflow = TextOverflow.Ellipsis)
                                    Spacer(Modifier.height(3.dp))
                                    Text(
                                        "${record.modeLabel} · " +
                                            (if (record.succeeded)
                                                formatSize(record.resultSize)
                                            else "失败") +
                                            " · " + timeFormat.format(Date(record.timeMillis)),
                                        color = TextSub, fontSize = 13.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                Text("›", color = TextSub, fontSize = 22.sp)
                            }
                        }
                    }
                    if (editing) {
                        Spacer(Modifier.height(12.dp))
                        OutlinedButton(
                            onClick = {
                                pendingDelete =
                                    history.filter { selectedIds.contains(it.id) }
                            },
                            enabled = selectedIds.isNotEmpty() && deleteEnabled,
                            modifier = Modifier.fillMaxWidth().height(50.dp),
                            shape = RoundedCornerShape(14.dp),
                        ) {
                            Icon(Icons.Filled.Delete, null, tint = Danger)
                            Spacer(Modifier.width(8.dp))
                            Text("删除选中的 ${selectedIds.size} 条", color = Danger)
                        }
                    }
                }
            }
        }
    }

    val toDelete = pendingDelete
    if (toDelete != null && toDelete.isNotEmpty()) {
        AlertDialog(
            onDismissRequest = { pendingDelete = null },
            containerColor = CardBg2,
            title = {
                Text(
                    if (toDelete.size == 1) "删除这条记录？"
                    else "删除这 ${toDelete.size} 条记录？",
                    color = TextMain,
                )
            },
            text = {
                Text("只删 App 里保存的结果文件，不会动你的原存档。",
                    color = TextSub)
            },
            confirmButton = {
                TextButton(onClick = {
                    onDelete(toDelete)
                    selectedIds.removeAll(toDelete.map { it.id }.toSet())
                    if (detailId != null && toDelete.any { it.id == detailId }) {
                        detailId = null
                    }
                    pendingDelete = null
                }) { Text("删除", color = Danger) }
            },
            dismissButton = {
                TextButton(onClick = { pendingDelete = null }) {
                    Text("取消", color = TextSub)
                }
            },
        )
    }
}

@Composable
private fun EmptyState(icon: @Composable () -> Unit, title: String, detail: String) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            icon()
            Spacer(Modifier.height(14.dp))
            Text(title, color = TextMain, fontSize = 18.sp,
                fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(6.dp))
            Text(detail, color = TextSub, fontSize = 14.sp)
        }
    }
}

@Composable
private fun HistoryDetail(
    record: HistoryRecord,
    onBack: () -> Unit,
    onSave: (File) -> Unit,
    onShare: (File) -> Unit,
    onDelete: () -> Unit,
    deleteEnabled: Boolean = true,
) {
    val context = LocalContext.current
    val timeFormat = remember { SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.ROOT) }
    var refreshTick by remember { mutableStateOf(0) }
    val verified = remember(record.id, record.resultSize, refreshTick) {
        verifiedResultFile(context, record)
    }
    Column(
        Modifier.fillMaxSize().imePadding().padding(20.dp)
            .verticalScroll(rememberScrollState())
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回", tint = Emerald)
            }
            Text("记录详情", color = TextMain, fontSize = 26.sp,
                fontWeight = FontWeight.Bold)
        }
        Spacer(Modifier.height(16.dp))
        GlassCard {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    if (record.succeeded) Icons.Filled.CheckCircle
                    else Icons.Filled.Error,
                    contentDescription = null,
                    tint = if (record.succeeded) Emerald else Danger,
                    modifier = Modifier.size(30.dp),
                )
                Spacer(Modifier.width(12.dp))
                Column {
                    Text(
                        if (record.succeeded) "转换成功" else "转换失败",
                        color = TextMain, fontSize = 19.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        "${record.modeLabel} · ${relativeTimeText(record.timeMillis)}",
                        color = TextSub, fontSize = 13.sp,
                    )
                }
            }
            if (!record.succeeded && record.error != null) {
                Spacer(Modifier.height(12.dp))
                Text(record.error, color = Danger, fontSize = 14.sp)
            }
        }
        Spacer(Modifier.height(14.dp))
        GlassCard {
            DetailRow("转换时间", timeFormat.format(Date(record.timeMillis)))
            DetailRow("源文件", record.sourceName.ifEmpty { "—" })
            DetailRow("源大小",
                if (record.sourceSize > 0) formatSize(record.sourceSize) else "—")
            DetailRow("结果文件", record.resultName.ifEmpty { "—" })
            DetailRow("结果大小",
                if (record.resultSize > 0) formatSize(record.resultSize) else "—")
            DetailRow("结果状态", resultFileStatusText(record), last = true)
        }
        Spacer(Modifier.height(16.dp))
        if (verified != null) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(
                    // 点按时复查：文件可能已被清理/同名取代，
                    // 不能拿打开详情时的旧核对结果去保存
                    onClick = {
                        val file = verifiedResultFile(context, record)
                        if (file != null) onSave(file) else refreshTick++
                    },
                    modifier = Modifier.weight(1f).height(52.dp),
                    shape = RoundedCornerShape(14.dp),
                ) {
                    Icon(Icons.Filled.SaveAlt, null, tint = Emerald)
                    Spacer(Modifier.width(8.dp))
                    Text("保存到…", color = Emerald)
                }
                OutlinedButton(
                    onClick = {
                        val file = verifiedResultFile(context, record)
                        if (file != null) onShare(file) else refreshTick++
                    },
                    modifier = Modifier.weight(1f).height(52.dp),
                    shape = RoundedCornerShape(14.dp),
                ) {
                    Icon(Icons.Filled.Share, null, tint = Emerald)
                    Spacer(Modifier.width(8.dp))
                    Text("分享", color = Emerald)
                }
            }
            Spacer(Modifier.height(12.dp))
        }
        OutlinedButton(
            onClick = onDelete,
            enabled = deleteEnabled,
            modifier = Modifier.fillMaxWidth().height(52.dp),
            shape = RoundedCornerShape(14.dp),
        ) {
            Icon(Icons.Filled.Delete, null, tint = Danger)
            Spacer(Modifier.width(8.dp))
            Text("删除这条记录", color = Danger)
        }
    }
}

@Composable
private fun DetailRow(label: String, value: String, last: Boolean = false) {
    Row(Modifier.fillMaxWidth().padding(vertical = 7.dp)) {
        Text(label, color = TextSub, fontSize = 14.sp,
            modifier = Modifier.width(96.dp))
        Text(value, color = TextMain, fontSize = 14.sp,
            fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f),
            maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
    if (!last) {
        Box(Modifier.fillMaxWidth().height(1.dp)
            .background(Color.White.copy(alpha = 0.07f)))
    }
}
