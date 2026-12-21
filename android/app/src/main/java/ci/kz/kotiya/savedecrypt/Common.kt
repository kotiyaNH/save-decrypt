package ci.kz.kotiya.savedecrypt

import android.content.Context
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.text.Normalizer
import java.util.Locale
import kotlin.math.abs

// 深浅跟随系统：MainActivity 按 isSystemInDarkTheme 写入 SdDark，
// 各色读状态取值，切换系统深浅时整树重组。深色保持原纯黑套，
// 浅色用浅灰底+深祖母绿/深琥珀保对比。
val SdDark = mutableStateOf(true)
val Bg: Color get() = if (SdDark.value) Color(0xFF000000) else Color(0xFFF2F2F7)
val CardBg: Color get() = if (SdDark.value) Color(0xFF141518) else Color(0xFFFFFFFF)
val CardBg2: Color get() = if (SdDark.value) Color(0xFF1C1D21) else Color(0xFFE9E9EF)
val Emerald: Color get() = if (SdDark.value) Color(0xFF29F29E) else Color(0xFF05855A)
val Amber: Color get() = if (SdDark.value) Color(0xFFFFB840) else Color(0xFFB86A00)
val TextMain: Color get() = if (SdDark.value) Color(0xFFFFFFFF) else Color(0xFF111114)
val TextSub: Color get() = if (SdDark.value) Color(0xFF9BA0A8) else Color(0xFF5C6068)
val Danger: Color get() = if (SdDark.value) Color(0xFFFF6B6B) else Color(0xFFD92D20)
val Orange: Color get() = if (SdDark.value) Color(0xFFFF9F0A) else Color(0xFFC25700)
/** 强调色按钮上的文字：深色亮绿配黑字，浅色深绿配白字 */
val OnAccent: Color get() = if (SdDark.value) Color(0xFF000000) else Color(0xFFFFFFFF)

enum class ItemState { WAITING, RUNNING, DONE, FAILED, BLOCKED, CANCELLED }

class QueueItem(
    val id: String,
    val displayName: String,
    val stagedFile: File,
    val size: Long,
    val sourceKey: String,
) {
    var state by mutableStateOf(ItemState.WAITING)
    var scanned by mutableStateOf(false)
    var kind by mutableStateOf("未知格式")
    var worldName by mutableStateOf<String?>(null)
    var encrypted by mutableIntStateOf(0)
    var oldEncrypted by mutableIntStateOf(0)
    var plain by mutableIntStateOf(0)
    var totalFiles by mutableIntStateOf(0)
    var keyText by mutableStateOf<String?>(null)
    var scanError by mutableStateOf<String?>(null)
    var resultFile by mutableStateOf<File?>(null)
    var error by mutableStateOf<String?>(null)
    var blockedNote by mutableStateOf<String?>(null)
    var hasDb by mutableStateOf(false)
    var currentEncrypted by mutableStateOf(false)
    var encryptable by mutableIntStateOf(0)
    // 完整性检测报告（null=还没检测/自动检测已关闭）
    var integrity by mutableStateOf<
        ci.kz.kotiya.savedecrypt.engine.SaveDecryptEngine.IntegrityReport?>(null)
    var integrityChecking by mutableStateOf(false)
}

class HistoryRecord(
    val id: String,
    val sourceName: String,
    val sourceSize: Long,
    val resultName: String,
    val resultPath: String,
    val resultSize: Long,
    val modeLabel: String,
    val succeeded: Boolean,
    val error: String?,
    val timeMillis: Long,
) {
    // 兼容旧字段名（v0.1.0 记录只有 name/path/size）
    val name: String get() = resultName.ifEmpty { sourceName }
    val size: Long get() = resultSize
}

fun stagingDir(context: Context): File =
    File(context.filesDir, "待处理").apply { mkdirs() }

fun resultsDir(context: Context): File =
    File(context.filesDir, "解密结果").apply { mkdirs() }

fun formatSize(bytes: Long): String = when {
    bytes < 1024 -> "$bytes B"
    bytes < 1024 * 1024 -> String.format(Locale.ROOT, "%.1f KB", bytes / 1024.0)
    bytes < 1024L * 1024 * 1024 ->
        String.format(Locale.ROOT, "%.1f MB", bytes / 1024.0 / 1024.0)
    else -> String.format(Locale.ROOT, "%.2f GB", bytes / 1024.0 / 1024.0 / 1024.0)
}

fun dirSize(dir: File): Long =
    if (!dir.exists()) 0 else dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }

fun normalizedNameKey(name: String): String =
    Normalizer.normalize(name.lowercase(), Normalizer.Form.NFC)

fun isValidKeyText(text: String): Boolean {
    val trimmed = text.trim()
    if (trimmed.isEmpty()) return true
    if (text.toByteArray(Charsets.UTF_8).size == 8) return true
    if (trimmed.toByteArray(Charsets.UTF_8).size == 8) return true
    return trimmed.length == 16 && trimmed.all {
        it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F'
    }
}

/** 防重复处理拦截，口径与 iOS blockedReason 一致。 */
fun blockedReason(item: QueueItem, encryptMode: Boolean): String? {
    if (item.state == ItemState.BLOCKED) return item.blockedNote ?: "无法处理"
    if (!item.scanned) return "正在扫描存档…" // 扫描没完不放行，防绕过拦截
    if (item.scanError != null) return "无法识别这个文件，可能不是世界存档"
    if (item.oldEncrypted > 0) return "含旧版加密文件，无法处理"
    if (!encryptMode && item.encrypted == 0) return "已是解密状态，无需再次解密"
    if (!encryptMode && !item.currentEncrypted)
        return "存档状态混合（CURRENT 未加密），无法可靠解密"
    if (encryptMode && item.encrypted > 0) return "已是加密状态，无需再次加密"
    if (encryptMode && item.encryptable == 0)
        return "没有可加密的 db 数据库文件，无法加密"
    return null
}

fun loadHistory(context: Context): MutableList<HistoryRecord> {
    val prefs = context.getSharedPreferences("history", Context.MODE_PRIVATE)
    // 类型被写坏（ClassCastException 等）不能让启动直接崩
    val text = try {
        prefs.getString("records", "[]") ?: "[]"
    } catch (_: Exception) {
        "[]"
    }
    val list = mutableListOf<HistoryRecord>()
    val seen = mutableSetOf<String>()
    fun addFrom(obj: JSONObject) {
        if (list.size >= 500) return // 与保存上限一致，载入也截 500
        val id = obj.optString("id")
        if (id.isEmpty() || !seen.add(id)) return
        list.add(
            HistoryRecord(
                id = id,
                sourceName = obj.optString("sourceName").ifEmpty { obj.optString("name") },
                sourceSize = obj.optLong("sourceSize"),
                resultName = obj.optString("resultName").ifEmpty { obj.optString("name") },
                resultPath = obj.optString("path"),
                resultSize = if (obj.has("resultSize")) obj.optLong("resultSize")
                else obj.optLong("size"),
                modeLabel = obj.optString("mode"),
                succeeded = if (obj.has("succeeded")) obj.optBoolean("succeeded") else true,
                error = obj.optString("error").ifEmpty { null },
                timeMillis = obj.optLong("time"),
            )
        )
    }
    try {
        val array = JSONArray(text)
        for (i in 0 until array.length()) {
            // 一条坏记录不拖垮全部：逐条抢救
            try {
                addFrom(array.getJSONObject(i))
            } catch (_: Exception) {
            }
        }
    } catch (_: Exception) {
        // 整体损坏：备份原始数据，再逐个对象抢救
        if (!prefs.contains("records.corrupt-backup")) {
            prefs.edit().putString("records.corrupt-backup", text).apply()
        }
        val objectRegex = Regex("\\{[^{}]*\\}")
        for (match in objectRegex.findAll(text)) {
            try {
                addFrom(JSONObject(match.value))
            } catch (_: Exception) {
            }
        }
    }
    return list
}

private val historySaveMutex = Mutex()

/** 历史保存串行化：并发保存不能互相覆盖，commit 同步落盘不丢。 */
suspend fun saveHistory(context: Context, records: List<HistoryRecord>) {
    historySaveMutex.withLock { saveHistoryLocked(context, records) }
}

private fun saveHistoryLocked(context: Context, records: List<HistoryRecord>) {
    val array = JSONArray()
    for (record in records.take(500)) {
        val obj = JSONObject()
        obj.put("id", record.id)
        obj.put("sourceName", record.sourceName)
        obj.put("sourceSize", record.sourceSize)
        obj.put("resultName", record.resultName)
        obj.put("path", record.resultPath)
        obj.put("resultSize", record.resultSize)
        obj.put("mode", record.modeLabel)
        obj.put("succeeded", record.succeeded)
        if (record.error != null) obj.put("error", record.error)
        obj.put("time", record.timeMillis)
        array.put(obj)
    }
    context.getSharedPreferences("history", Context.MODE_PRIVATE)
        .edit().putString("records", array.toString()).commit()
}

/** 结果文件核对：还在、是普通文件（非符号链接）、大小与记录相符，
 *  且 canonical 路径确实位于应用「解密结果」目录内（前缀带分隔符
 *  边界，同前缀的兄弟目录不能冒充；记录被篡改指向外部时拒绝
 *  分享/删除）。 */
fun verifiedResultFile(context: Context, record: HistoryRecord): File? {
    if (record.resultPath.isEmpty()) return null
    val file = File(record.resultPath)
    if (!file.isFile) return null
    if (Files.isSymbolicLink(file.toPath())) return null
    val resultsCanonical = resultsDir(context).canonicalPath
    val fileCanonical = file.canonicalPath
    if (!fileCanonical.startsWith(resultsCanonical + File.separator)) return null
    // 结果文件只应直接位于结果目录下，子目录里的同名文件不是结果
    if (File(fileCanonical).parent != resultsCanonical) return null
    if (record.resultSize > 0 && file.length() != record.resultSize) return null
    return file
}

fun resultFileStatusText(record: HistoryRecord): String {
    if (!record.succeeded) return "处理失败，没有生成结果文件"
    if (record.resultPath.isEmpty()) return "没有结果文件"
    val file = File(record.resultPath)
    if (!file.exists()) return "结果文件已被清理"
    if (!file.isFile || Files.isSymbolicLink(file.toPath())) return "结果文件不可用"
    if (record.resultSize > 0 && file.length() != record.resultSize) {
        return "结果文件已被同名文件取代"
    }
    return "结果文件完好"
}

fun relativeTimeText(timeMillis: Long): String {
    val diff = System.currentTimeMillis() - timeMillis
    val minutes = diff / 60000
    return when {
        diff < 60000 -> "刚刚"
        minutes < 60 -> "$minutes 分钟前"
        minutes < 60 * 24 -> "${minutes / 60} 小时前"
        minutes < 60 * 24 * 30 -> "${minutes / 60 / 24} 天前"
        else -> "${minutes / 60 / 24 / 30} 个月前"
    }
}

@Composable
fun PixelBackground(modifier: Modifier = Modifier) {
    Canvas(modifier.fillMaxSize()) {
        // 确定性微像素块，照 iOS 的低透明度像素背景
        val cell = 26.dp.toPx()
        val cols = (size.width / cell).toInt() + 1
        val rows = (size.height / cell).toInt() + 1
        for (x in 0 until cols) {
            for (y in 0 until rows) {
                val seed = abs((x * 73856093) xor (y * 19349663))
                if (seed % 9 == 0) {
                    val alpha = 0.025f + (seed % 5) * 0.012f
                    drawRect(
                        color = TextMain.copy(alpha = alpha),
                        topLeft = Offset(x * cell, y * cell),
                        size = androidx.compose.ui.geometry.Size(cell * 0.72f, cell * 0.72f),
                    )
                }
            }
        }
    }
}

@Composable
fun GlassCard(
    modifier: Modifier = Modifier,
    accent: Color = TextMain.copy(alpha = 0.09f),
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(24.dp))
            .background(CardBg.copy(alpha = 0.88f))
            .border(1.dp, accent, RoundedCornerShape(24.dp))
            .padding(16.dp),
        content = content,
    )
}

@Composable
fun StatusChip(text: String, color: Color) {
    Box(
        Modifier
            .clip(CircleShape)
            .background(color.copy(alpha = 0.14f))
            .border(1.dp, color.copy(alpha = 0.4f), CircleShape)
            .padding(horizontal = 10.dp, vertical = 5.dp)
    ) {
        Text(text, color = color, fontSize = 12.sp, fontWeight = FontWeight.Bold,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** 卡片依次上浮淡入（照 iOS entrance）。 */
@Composable
fun Entrance(delayMillis: Int, content: @Composable () -> Unit) {
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(delayMillis.toLong())
        shown = true
    }
    val progress by animateFloatAsState(
        targetValue = if (shown) 1f else 0f,
        animationSpec = tween(450),
        label = "entrance",
    )
    Box(
        Modifier
            .alpha(progress)
            .graphicsLayer { translationY = (1f - progress) * 24f }
    ) { content() }
}

@Composable
fun AppIconImage(size: Dp, modifier: Modifier = Modifier) {
    Image(
        painter = painterResource(R.drawable.ic_app_icon),
        contentDescription = "存档解密图标",
        contentScale = ContentScale.Crop,
        modifier = modifier
            .size(size)
            .clip(RoundedCornerShape(size * 0.24f))
            .background(Color.Black),
    )
}
