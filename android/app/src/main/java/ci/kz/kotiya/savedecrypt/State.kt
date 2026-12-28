package ci.kz.kotiya.savedecrypt

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import ci.kz.kotiya.savedecrypt.engine.SaveDecryptEngine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.text.Normalizer
import java.util.Locale

// 状态层：队列/记录模型、持久化键与拦截口径。外观全拆重建时
// 语义与键名原样保留，升级安装记录与选项不丢（FEATURES F123/F124）。

enum class ItemState { WAITING, RUNNING, DONE, FAILED, CANCELLED }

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
    var keyText by mutableStateOf<String?>(null)
    var scanError by mutableStateOf<String?>(null)
    var resultFile by mutableStateOf<File?>(null)
    var error by mutableStateOf<String?>(null)
    var currentEncrypted by mutableStateOf(false)
    var encryptable by mutableIntStateOf(0)
    // 完整性检测报告（null = 还没检测/自动检测已关闭）
    var integrity by mutableStateOf<SaveDecryptEngine.IntegrityReport?>(null)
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
    if (!dir.exists()) 0
    else dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }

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

/** 防重复处理拦截八条（FEATURES F064/D12，取安卓更全口径）。 */
fun blockedReason(item: QueueItem, encryptMode: Boolean): String? {
    if (!item.scanned) return "正在扫描存档…"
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
        if (list.size >= 500) return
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
 *  且 canonical 路径确实直接位于应用「解密结果」目录内。 */
fun verifiedResultFile(context: Context, record: HistoryRecord): File? {
    if (record.resultPath.isEmpty()) return null
    val file = File(record.resultPath)
    if (!file.isFile) return null
    if (Files.isSymbolicLink(file.toPath())) return null
    val resultsCanonical = resultsDir(context).canonicalPath
    val fileCanonical = file.canonicalPath
    if (!fileCanonical.startsWith(resultsCanonical + File.separator)) return null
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
