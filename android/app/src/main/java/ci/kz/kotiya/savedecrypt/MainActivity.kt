package ci.kz.kotiya.savedecrypt

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color as AndroidColor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.LockOpen
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import ci.kz.kotiya.savedecrypt.engine.SaveDecryptEngine
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID
import kotlin.coroutines.coroutineContext

class MainActivity : ComponentActivity() {
    private val incomingUris = mutableStateListOf<Uri>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 边到边 + 纯黑状态栏/导航栏 + 白色状态栏图标，内容靠 insets 避让
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = AndroidColor.BLACK
        window.navigationBarColor = AndroidColor.BLACK
        WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = false
            isAppearanceLightNavigationBars = false
        }
        if (savedInstanceState == null) collectIntent(intent)
        setContent {
            MaterialTheme(
                colorScheme = darkColorScheme(
                    primary = Emerald,
                    background = Bg,
                    surface = CardBg,
                    onBackground = TextMain,
                    onSurface = TextMain,
                )
            ) {
                AppRoot(incomingUris) { incomingUris.clear() }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        collectIntent(intent)
    }

    private fun collectIntent(intent: Intent?) {
        if (intent == null) return
        when (intent.action) {
            Intent.ACTION_VIEW -> intent.data?.let { incomingUris.add(it) }
            Intent.ACTION_SEND -> {
                @Suppress("DEPRECATION")
                val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                if (uri != null) incomingUris.add(uri)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                @Suppress("DEPRECATION")
                val uris = intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                if (uris != null) incomingUris.addAll(uris)
            }
        }
    }
}

@Composable
private fun AppRoot(incomingUris: List<Uri>, clearIncoming: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val prefs = remember {
        context.getSharedPreferences("options", Context.MODE_PRIVATE)
    }
    var showSplash by rememberSaveable { mutableStateOf(true) }
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var encryptMode by rememberSaveable { mutableStateOf(false) }
    var keyInput by rememberSaveable { mutableStateOf("") }
    var exportMcWorld by remember {
        mutableStateOf(prefs.getBoolean("option.exportMcWorld", true))
    }
    var notifyWhenDone by remember {
        mutableStateOf(prefs.getBoolean("option.notifyWhenDone", false))
    }
    val queue = remember { mutableStateListOf<QueueItem>() }
    var selectedId by rememberSaveable { mutableStateOf<String?>(null) }
    var processing by remember { mutableStateOf(false) }
    var picking by remember { mutableStateOf(false) }
    var progressStage by remember { mutableStateOf("") }
    var progressFraction by remember { mutableFloatStateOf(0f) }
    var processJob by remember { mutableStateOf<Job?>(null) }
    val history = remember {
        mutableStateListOf<HistoryRecord>().apply { addAll(loadHistory(context)) }
    }
    var pendingSavePath by rememberSaveable { mutableStateOf<String?>(null) }
    val pendingSaveFile: File? = pendingSavePath?.let { File(it) }
    var failureSummary by remember { mutableStateOf<String?>(null) }
    var pendingAutoShare by remember { mutableStateOf<List<File>?>(null) }
    var shareOpen by remember { mutableStateOf(false) }
    var notifyDeniedAlert by remember { mutableStateOf(false) }
    val pendingExternal = remember { mutableStateListOf<Uri>() }
    var notifyRequestFromSettings by remember { mutableStateOf(false) }
    var pickerOpen by remember { mutableStateOf(false) }
    var saverOpen by remember { mutableStateOf(false) }
    var cleaning by remember { mutableStateOf(false) }
    var cancelRequested by remember { mutableStateOf(false) }
    val pendingAdds = remember { mutableStateListOf<Pair<List<Uri>, Boolean>>() }

    fun setExport(value: Boolean) {
        exportMcWorld = value
        prefs.edit().putBoolean("option.exportMcWorld", value).apply()
    }

    fun setNotify(value: Boolean) {
        notifyWhenDone = value
        prefs.edit().putBoolean("option.notifyWhenDone", value).apply()
    }

    val notifyPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted ->
        if (granted) {
            setNotify(true)
        } else {
            setNotify(false)
            notifyDeniedAlert = true
        }
        notifyRequestFromSettings = false
    }

    fun onNotifyChange(value: Boolean) {
        if (!value) {
            setNotify(false)
            return
        }
        if (Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(
                context, Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            setNotify(true)
        } else {
            notifyPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    fun shareFiles(files: List<File>) {
        if (files.isEmpty()) return
        try {
            val uris = ArrayList(files.map {
                FileProvider.getUriForFile(
                    context, context.packageName + ".fileprovider", it,
                )
            })
            val intent = if (uris.size == 1) {
                Intent(Intent.ACTION_SEND).apply {
                    type = "application/octet-stream"
                    putExtra(Intent.EXTRA_STREAM, uris[0])
                }
            } else {
                Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                    type = "application/octet-stream"
                    putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                }
            }
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            intent.clipData = ClipData.newUri(
                context.contentResolver, "存档结果", uris[0],
            ).apply {
                for (i in 1 until uris.size) addItem(ClipData.Item(uris[i]))
            }
            shareOpen = true
            context.startActivity(Intent.createChooser(intent, "分享存档"))
        } catch (e: Exception) {
            shareOpen = false
            Toast.makeText(context, "分享失败：${e.message}", Toast.LENGTH_LONG).show()
        }
    }

    fun shareKey(key: String) {
        try {
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, key)
            }
            shareOpen = true
            context.startActivity(Intent.createChooser(intent, "分享密钥"))
        } catch (e: Exception) {
            shareOpen = false
            Toast.makeText(context, "分享失败：${e.message}", Toast.LENGTH_LONG).show()
        }
    }

    fun scanItem(item: QueueItem) {
        scope.launch(Dispatchers.IO) {
            try {
                val scan = SaveDecryptEngine.scan(item.stagedFile)
                withContext(Dispatchers.Main) {
                    item.worldName = scan.worldName
                    item.encrypted = scan.encrypted
                    item.oldEncrypted = scan.oldEncrypted
                    item.plain = scan.plain
                    item.totalFiles = scan.totalFiles
                    item.keyText = scan.keyText
                    item.hasDb = scan.hasDb
                    item.currentEncrypted = scan.currentEncrypted
                    item.encryptable = scan.encryptable
                    item.scanned = true
                }
            } catch (e: Exception) {
                withContext(Dispatchers.Main) {
                    item.scanError = e.message ?: "无法识别这个文件"
                    item.scanned = true
                }
            }
        }
    }

    // addUris 与 drainPendingExternal 互递归，本地函数不能前向引用，先声明后赋值
    lateinit var drainPendingExternal: () -> Unit

    // 选文件默认替换旧队列（分享面板开着才追加），同文件去重
    fun addUris(uris: List<Uri>, replace: Boolean) {
        if (uris.isEmpty()) return
        if (picking || cleaning) {
            // 并发选文件/清理中：排队串行，不能互踩队列
            pendingAdds.add(uris to replace)
            return
        }
        picking = true
        scope.launch {
            val existingKeys = queue.map { it.sourceKey }.toMutableSet()
            val newItems = mutableListOf<QueueItem>()
            var readFailed = 0
            for (uri in uris) {
                val item = withContext(Dispatchers.IO) { copyToStaging(context, uri) }
                if (item == null) {
                    readFailed++
                    continue
                }
                if (!existingKeys.add(item.sourceKey) && !replace) {
                    withContext(Dispatchers.IO) { item.stagedFile.delete() }
                    continue
                }
                newItems.add(item)
            }
            if (replace && !shareOpen) {
                val old = queue.toList()
                queue.clear()
                scope.launch(Dispatchers.IO) { old.forEach { it.stagedFile.delete() } }
            }
            // 替换时也要与新一批内部去重，被淘汰的副本要删
            val seenKeys = mutableSetOf<String>()
            val deduped = mutableListOf<QueueItem>()
            var skippedDuplicates = 0
            for (item in newItems) {
                if (seenKeys.add(item.sourceKey)) {
                    deduped.add(item)
                } else {
                    skippedDuplicates++
                    scope.launch(Dispatchers.IO) { item.stagedFile.delete() }
                }
            }
            queue.addAll(deduped)
            deduped.lastOrNull()?.let { selectedId = it.id }
            deduped.forEach { scanItem(it) }
            picking = false
            if (skippedDuplicates > 0) {
                Toast.makeText(context, "已跳过 $skippedDuplicates 个重复文件",
                    Toast.LENGTH_SHORT).show()
            }
            // 排队的选文件与外部文件依次排水，不能无限期搁置
            if (pendingAdds.isNotEmpty()) {
                val next = pendingAdds.removeAt(0)
                addUris(next.first, next.second)
            } else {
                drainPendingExternal()
            }
            if (readFailed > 0) {
                Toast.makeText(context, "有 $readFailed 个文件读取失败",
                    Toast.LENGTH_SHORT).show()
            }
        }
    }

    drainPendingExternal = {
        if (!(processing || picking || shareOpen || failureSummary != null ||
            showSplash || pickerOpen || saverOpen || cleaning ||
            pendingExternal.isEmpty())
        ) {
            val uris = pendingExternal.toList()
            pendingExternal.clear()
            tab = 0
            addUris(uris, replace = false)
        }
    }

    // 分享面板关闭（回到前台）后排水暂存的外部文件、补自动分享
    val lifecycleOwner = context as ComponentActivity
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                // 通知权限被系统收回时同步开关，不假开
                if (notifyWhenDone && Build.VERSION.SDK_INT >= 33 &&
                    ContextCompat.checkSelfPermission(
                        context, Manifest.permission.POST_NOTIFICATIONS,
                    ) != PackageManager.PERMISSION_GRANTED
                ) {
                    setNotify(false)
                }
                if (shareOpen || pendingAutoShare != null) {
                    shareOpen = false
                    scope.launch {
                        kotlinx.coroutines.delay(350)
                        val auto = pendingAutoShare
                        if (auto != null && failureSummary == null &&
                            !processing && !picking && !shareOpen &&
                            !pickerOpen && !saverOpen
                        ) {
                            pendingAutoShare = null
                            shareFiles(auto)
                        } else if (auto == null) {
                            drainPendingExternal()
                        }
                    }
                }
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    LaunchedEffect(incomingUris.size, showSplash) {
        if (incomingUris.isNotEmpty()) {
            val uris = incomingUris.toList()
            clearIncoming()
            if (processing || picking || shareOpen || failureSummary != null ||
                showSplash || pickerOpen || saverOpen || cleaning
            ) {
                pendingExternal.addAll(uris)
            } else {
                tab = 0
                addUris(uris, replace = false)
            }
        }
    }

    val picker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments()
    ) { uris ->
        pickerOpen = false
        if (uris.isNotEmpty()) addUris(uris, replace = true)
        else drainPendingExternal()
    }

    val saver = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("application/octet-stream")
    ) { uri ->
        saverOpen = false
        val source = pendingSaveFile
        pendingSavePath = null
        if (uri != null && source == null) {
            // 进程被杀恢复后源丢失：删掉 SAF 建的空文件并提示
            try {
                android.provider.DocumentsContract.deleteDocument(
                    context.contentResolver, uri)
            } catch (_: Exception) {
            }
            Toast.makeText(context, "保存已中断，请重新点保存",
                Toast.LENGTH_LONG).show()
        }
        drainPendingExternal()
        if (uri != null && source != null) {
            scope.launch(Dispatchers.IO) {
                try {
                    context.contentResolver.openOutputStream(uri)?.use { out ->
                        source.inputStream().use { it.copyTo(out) }
                    }
                    withContext(Dispatchers.Main) {
                        Toast.makeText(context, "已保存", Toast.LENGTH_SHORT).show()
                    }
                } catch (e: Exception) {
                    withContext(Dispatchers.Main) {
                        Toast.makeText(context, "保存失败：${e.message}",
                            Toast.LENGTH_LONG).show()
                    }
                }
            }
        }
    }

    fun sendDoneNotification(modeEncrypt: Boolean, doneFiles: List<File>,
                             failedCount: Int, cancelled: Boolean = false) {
        if (!notifyWhenDone) return
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(
                context, Manifest.permission.POST_NOTIFICATIONS,
            ) != PackageManager.PERMISSION_GRANTED
        ) return
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel("done", "处理完成",
                NotificationManager.IMPORTANCE_DEFAULT)
        )
        val title = when {
            cancelled -> "已取消，完成 ${doneFiles.size} 个"
            modeEncrypt -> "加密完成"
            else -> "解密完成"
        }
        val body = when {
            doneFiles.size == 1 && failedCount == 0 -> doneFiles[0].name
            failedCount == 0 -> "成功 ${doneFiles.size} 个"
            doneFiles.isEmpty() -> "失败 $failedCount 个"
            else -> "成功 ${doneFiles.size} 个，失败 $failedCount 个"
        }
        val notification = NotificationCompat.Builder(context, "done")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .build()
        manager.notify(1001, notification)
    }

    fun startProcessing() {
        if (processing || cleaning || picking) return
        val modeEncrypt = encryptMode
        val pending = queue.filter {
            (it.state == ItemState.WAITING || it.state == ItemState.FAILED ||
                it.state == ItemState.CANCELLED) &&
                blockedReason(it, modeEncrypt) == null
        }
        if (pending.isEmpty()) return
        pending.forEach { it.state = ItemState.WAITING; it.error = null }
        cancelRequested = false
        processing = true
        progressFraction = 0f
        val mode = if (modeEncrypt) SaveDecryptEngine.Mode.ENCRYPT
        else SaveDecryptEngine.Mode.DECRYPT
        val keySnapshot = keyInput
        val mcWorldSnapshot = exportMcWorld
        processJob = scope.launch {
            val doneFiles = mutableListOf<File>()
            val failures = mutableListOf<Pair<String, String>>()
            try {
                pending.forEachIndexed { index, item ->
                    coroutineContext.ensureActive()
                    item.state = ItemState.RUNNING
                    item.error = null
                    try {
                        val result = withContext(Dispatchers.IO) {
                            SaveDecryptEngine.process(
                                item.stagedFile, resultsDir(context), mode,
                                keySnapshot, mcWorldSnapshot,
                                { stage, fraction ->
                                scope.launch(Dispatchers.Main) {
                                    progressStage = stage
                                    progressFraction =
                                        (index + fraction.toFloat()) / pending.size
                                }
                                },
                                { cancelRequested },
                                item.displayName,
                            )
                        }
                        item.resultFile = result.output
                        item.state = ItemState.DONE
                        if (result.keyText != null) item.keyText = result.keyText
                        if (result.worldName != null) item.worldName = result.worldName
                        doneFiles.add(result.output)
                        history.add(
                            0,
                            HistoryRecord(
                                id = UUID.randomUUID().toString(),
                                sourceName = item.displayName,
                                sourceSize = item.size,
                                resultName = result.output.name,
                                resultPath = result.output.absolutePath,
                                resultSize = result.output.length(),
                                modeLabel = if (modeEncrypt) "加密" else "解密",
                                succeeded = true,
                                error = null,
                                timeMillis = System.currentTimeMillis(),
                            ),
                        )
                        while (history.size > 500) history.removeAt(history.lastIndex)
                        val snapshot = history.toList()
                        scope.launch(Dispatchers.IO) { saveHistory(context, snapshot) }
                    } catch (e: CancellationException) {
                        item.state = ItemState.CANCELLED
                        throw e
                    } catch (e: Exception) {
                        item.error = e.message ?: "处理失败"
                        item.state = ItemState.FAILED
                        failures.add(item.displayName to (e.message ?: "处理失败"))
                        history.add(
                            0,
                            HistoryRecord(
                                id = UUID.randomUUID().toString(),
                                sourceName = item.displayName,
                                sourceSize = item.size,
                                resultName = "",
                                resultPath = "",
                                resultSize = 0,
                                modeLabel = if (modeEncrypt) "加密" else "解密",
                                succeeded = false,
                                error = e.message,
                                timeMillis = System.currentTimeMillis(),
                            ),
                        )
                        while (history.size > 500) history.removeAt(history.lastIndex)
                        val snapshot = history.toList()
                        scope.launch(Dispatchers.IO) { saveHistory(context, snapshot) }
                    }
                }
            } catch (_: CancellationException) {
                // 取消：未跑的保持等待，当前项已标已取消
            } finally {
                processing = false
                progressStage = ""
                if (doneFiles.isNotEmpty() || failures.isNotEmpty()) {
                    progressFraction = 1f
                }
            }
            if (doneFiles.isNotEmpty() || failures.isNotEmpty() || cancelRequested) {
                sendDoneNotification(modeEncrypt, doneFiles, failures.size,
                    cancelled = cancelRequested)
            }
            if (cancelRequested) {
                // 用户主动取消：不自动弹分享、不弹失败汇总
            } else if (failures.isNotEmpty()) {
                failureSummary = failures.joinToString("\n") { "· ${it.first}：${it.second}" }
                if (doneFiles.isNotEmpty()) pendingAutoShare = doneFiles
            } else if (doneFiles.isNotEmpty()) {
                // 完成自动弹分享；不在前台时先挂起，回前台再弹
                val resumed = (context as ComponentActivity).lifecycle
                    .currentState.isAtLeast(Lifecycle.State.RESUMED)
                if (shareOpen || !resumed) pendingAutoShare = doneFiles
                else shareFiles(doneFiles)
            }
            drainPendingExternal()
        }
    }

    val selected = queue.firstOrNull { it.id == selectedId } ?: queue.lastOrNull()
    val accent = if (encryptMode) Amber else Emerald

    val cb = DecryptCallbacks(
        onPick = {
            pickerOpen = true
            picker.launch(
                arrayOf(
                    "application/zip", "application/x-zip-compressed",
                    "application/octet-stream", "*/*",
                )
            )
        },
        onStart = { startProcessing() },
        onCancel = {
            cancelRequested = true
            processJob?.cancel()
        },
        onRemove = { item ->
            queue.remove(item)
            scope.launch(Dispatchers.IO) { item.stagedFile.delete() }
        },
        onRemoveAll = {
            val old = queue.toList()
            queue.clear()
            selectedId = null
            scope.launch(Dispatchers.IO) { old.forEach { it.stagedFile.delete() } }
        },
        onSelect = { selectedId = it },
        onSaveResult = { file ->
            pendingSavePath = file.absolutePath
            saverOpen = true
            saver.launch(file.name)
        },
        onShareResults = { shareFiles(it) },
        onShareKey = { shareKey(it) },
        onModeChange = { encryptMode = it },
        onKeyChange = { keyInput = it },
        onExportChange = { setExport(it) },
        onNotifyChange = { onNotifyChange(it) },
    )

    Box(Modifier.fillMaxSize().background(Bg)) {
        PixelBackground()
        BoxWithConstraints(
            Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)
        ) {
            val tablet = maxWidth >= 840.dp
            // 840–1080 只两栏（导航+主栏，队列回主栏），避免中栏被挤压
            val wide = maxWidth >= 1080.dp
            if (tablet) {
                Row(Modifier.fillMaxSize()) {
                    Column(
                        Modifier.width(216.dp).fillMaxHeight().padding(16.dp)
                            .clip(RoundedCornerShape(20.dp)).background(CardBg)
                            .padding(16.dp)
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            AppIconImage(36.dp, Modifier.size(36.dp))
                            Spacer(Modifier.width(10.dp))
                            Text("存档解密", color = TextMain, fontSize = 21.sp,
                                fontWeight = FontWeight.Bold)
                        }
                        Spacer(Modifier.height(28.dp))
                        navItems().forEachIndexed { index, (label, icon) ->
                            val active = tab == index
                            Row(
                                Modifier.fillMaxWidth()
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(
                                        if (active) accent.copy(alpha = 0.16f)
                                        else Color.Transparent
                                    )
                                    .clickable { tab = index }
                                    .padding(horizontal = 14.dp, vertical = 13.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Icon(icon, label,
                                    tint = if (active) accent else TextSub,
                                    modifier = Modifier.size(23.dp))
                                Spacer(Modifier.width(12.dp))
                                Text(label,
                                    color = if (active) accent else TextSub,
                                    fontSize = 17.sp, fontWeight = FontWeight.Bold)
                            }
                            Spacer(Modifier.height(8.dp))
                        }
                        Spacer(Modifier.weight(1f))
                        Text("v0.1.2 安卓", color = TextSub, fontSize = 13.sp)
                    }
                    Box(Modifier.weight(1f).fillMaxHeight()) {
                        MainPane(
                            tab, queue, selected, encryptMode, keyInput,
                            exportMcWorld, notifyWhenDone, processing, picking,
                            progressFraction, progressStage, showQueue = !wide,
                            history = history, cb = cb, busy = processing || picking || cleaning,
                            onSaveHistory = { file ->
                                pendingSavePath = file.absolutePath
                                saverOpen = true
                                saver.launch(file.name)
                            },
                            onShareHistory = { shareFiles(listOf(it)) },
                            onDeleteHistory = { records ->
                                deleteHistoryRecords(context, history, records, scope,
                                queue.mapNotNull { it.resultFile } +
                                    (pendingAutoShare ?: emptyList()))
                            },
                            onExportChange = { setExport(it) },
                            onNotifyChange = { onNotifyChange(it) },
                            onCleanupAll = { onDone ->
                                if (!cleaning && !processing && !picking) {
                                    cleaning = true
                                    val snapshot = queue.toList()
                                    cleanupAll(context, snapshot, scope) { message ->
                                        queue.removeAll(snapshot)
                                        if (queue.none { it.id == selectedId }) {
                                            selectedId = queue.lastOrNull()?.id
                                        }
                                        cleaning = false
                                        onDone(message)
                                        drainPendingExternal()
                                    }
                                }
                            },
                            onClearTemp = { onDone ->
                                if (!cleaning && !processing && !picking) {
                                    cleaning = true
                                    val snapshot = queue.toList()
                                    scope.launch(Dispatchers.IO) {
                                        clearTemp(context, snapshot)
                                        withContext(Dispatchers.Main) {
                                            cleaning = false
                                            onDone()
                                            drainPendingExternal()
                                        }
                                    }
                                } else {
                                    onDone()
                                }
                            },
                        )
                    }
                    if (tab == 0 && wide) {
                        Box(Modifier.width(360.dp).fillMaxHeight()) {
                            RightPanel(queue, selected, encryptMode,
                                processing || picking || cleaning, cb)
                        }
                    }
                }
            } else {
                Scaffold(
                    containerColor = Color.Transparent,
                    contentWindowInsets = WindowInsets(0, 0, 0, 0),
                    bottomBar = {
                        NavigationBar(containerColor = CardBg) {
                            navItems().forEachIndexed { index, (label, icon) ->
                                NavigationBarItem(
                                    selected = tab == index,
                                    onClick = { tab = index },
                                    icon = { Icon(icon, label) },
                                    label = { Text(label) },
                                    colors = NavigationBarItemDefaults.colors(
                                        selectedIconColor = accent,
                                        selectedTextColor = accent,
                                        unselectedIconColor = TextSub,
                                        unselectedTextColor = TextSub,
                                        indicatorColor = accent.copy(alpha = 0.16f),
                                    ),
                                )
                            }
                        }
                    },
                ) { padding ->
                    Box(Modifier.fillMaxSize().padding(padding)) {
                        MainPane(
                            tab, queue, selected, encryptMode, keyInput,
                            exportMcWorld, notifyWhenDone, processing, picking,
                            progressFraction, progressStage, showQueue = true,
                            history = history, cb = cb, busy = processing || picking || cleaning,
                            onSaveHistory = { file ->
                                pendingSavePath = file.absolutePath
                                saverOpen = true
                                saver.launch(file.name)
                            },
                            onShareHistory = { shareFiles(listOf(it)) },
                            onDeleteHistory = { records ->
                                deleteHistoryRecords(context, history, records, scope,
                                queue.mapNotNull { it.resultFile } +
                                    (pendingAutoShare ?: emptyList()))
                            },
                            onExportChange = { setExport(it) },
                            onNotifyChange = { onNotifyChange(it) },
                            onCleanupAll = { onDone ->
                                if (!cleaning && !processing && !picking) {
                                    cleaning = true
                                    val snapshot = queue.toList()
                                    cleanupAll(context, snapshot, scope) { message ->
                                        queue.removeAll(snapshot)
                                        if (queue.none { it.id == selectedId }) {
                                            selectedId = queue.lastOrNull()?.id
                                        }
                                        cleaning = false
                                        onDone(message)
                                        drainPendingExternal()
                                    }
                                }
                            },
                            onClearTemp = { onDone ->
                                if (!cleaning && !processing && !picking) {
                                    cleaning = true
                                    val snapshot = queue.toList()
                                    scope.launch(Dispatchers.IO) {
                                        clearTemp(context, snapshot)
                                        withContext(Dispatchers.Main) {
                                            cleaning = false
                                            onDone()
                                            drainPendingExternal()
                                        }
                                    }
                                } else {
                                    onDone()
                                }
                            },
                        )
                    }
                }
            }
        }

        if (showSplash) {
            SplashOverlay {
                showSplash = false
                drainPendingExternal()
            }
        }
    }

    val summary = failureSummary
    if (summary != null) {
        AlertDialog(
            onDismissRequest = {
                failureSummary = null
                val auto = pendingAutoShare
                if (auto != null) {
                    pendingAutoShare = null
                    shareFiles(auto)
                } else {
                    drainPendingExternal()
                }
            },
            containerColor = CardBg2,
            title = { Text("处理未完成", color = TextMain) },
            text = { Text(summary, color = TextSub) },
            confirmButton = {
                TextButton(onClick = {
                    failureSummary = null
                    val auto = pendingAutoShare
                    if (auto != null) {
                        pendingAutoShare = null
                        shareFiles(auto)
                    } else {
                        drainPendingExternal()
                    }
                }) { Text("好", color = Emerald) }
            },
        )
    }
    if (notifyDeniedAlert) {
        AlertDialog(
            onDismissRequest = { notifyDeniedAlert = false },
            containerColor = CardBg2,
            title = { Text("通知权限未开启", color = TextMain) },
            text = {
                Text("请在系统「设置」中允许本应用发送通知，再打开此开关。",
                    color = TextSub)
            },
            confirmButton = {
                TextButton(onClick = { notifyDeniedAlert = false }) {
                    Text("好", color = Emerald)
                }
            },
        )
    }
}

private fun navItems(): List<Pair<String, ImageVector>> = listOf(
    "解密" to Icons.Filled.LockOpen,
    "记录" to Icons.Filled.History,
    "设置" to Icons.Filled.Settings,
)

@Composable
private fun MainPane(
    tab: Int,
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
    history: List<HistoryRecord>,
    cb: DecryptCallbacks,
    onSaveHistory: (File) -> Unit,
    onShareHistory: (File) -> Unit,
    onDeleteHistory: (List<HistoryRecord>) -> Unit,
    onExportChange: (Boolean) -> Unit,
    onNotifyChange: (Boolean) -> Unit,
    onCleanupAll: (onDone: (String) -> Unit) -> Unit,
    onClearTemp: (onDone: () -> Unit) -> Unit,
    busy: Boolean = false,
) {
    when (tab) {
        0 -> DecryptPane(
            queue, selected, encryptMode, keyInput, exportMcWorld,
            notifyWhenDone, processing, picking, progress, progressStage,
            showQueue, cb,
        )
        1 -> HistoryPane(history, onSaveHistory, onShareHistory, onDeleteHistory,
            deleteEnabled = !busy)
        else -> SettingsPane(
            exportMcWorld, onExportChange, notifyWhenDone, onNotifyChange,
            busy, onCleanupAll, onClearTemp,
        )
    }
}

private fun deleteHistoryRecords(
    context: Context,
    history: MutableList<HistoryRecord>,
    records: List<HistoryRecord>,
    scope: kotlinx.coroutines.CoroutineScope,
    protectedFiles: List<File> = emptyList(),
) {
    val ids = records.map { it.id }.toSet()
    val existing = history.filter { ids.contains(it.id) }
    history.removeAll { ids.contains(it.id) }
    saveHistory(context, history)
    scope.launch(Dispatchers.IO) {
        for (record in existing) {
            val file = verifiedResultFile(record) ?: continue
            // 另一条记录/队列/待分享还引用同一结果文件时不删（比完整路径）
            val canonical = file.canonicalPath
            val shared = history.any {
                it.resultPath.isNotEmpty() &&
                    File(it.resultPath).canonicalPath == canonical
            } || protectedFiles.any { it.canonicalPath == canonical }
            if (!shared) file.delete()
        }
    }
}

private fun clearTemp(context: Context, queue: List<QueueItem>) {
    stagingDir(context).listFiles()?.forEach { file ->
        if (queue.none { it.stagedFile == file }) file.delete()
    }
    context.cacheDir.listFiles()?.forEach { it.deleteRecursively() }
    // 引擎取消/进程被杀遗留的临时结果
    resultsDir(context).listFiles()?.forEach {
        if (it.name.startsWith(".tmp-")) it.delete()
    }
}

private fun cleanupAll(
    context: Context,
    queue: List<QueueItem>,
    scope: kotlinx.coroutines.CoroutineScope,
    onDone: (String) -> Unit,
) {
    scope.launch(Dispatchers.IO) {
        val resultsBytes = dirSize(resultsDir(context))
        val stagingBytes = dirSize(stagingDir(context)) + dirSize(context.cacheDir)
        resultsDir(context).listFiles()?.forEach { it.deleteRecursively() }
        stagingDir(context).listFiles()?.forEach { it.deleteRecursively() }
        context.cacheDir.listFiles()?.forEach { it.deleteRecursively() }
        withContext(Dispatchers.Main) {
            onDone(
                "已清理结果文件 ${formatSize(resultsBytes)}、" +
                    "待处理副本 ${formatSize(stagingBytes)}。" +
                    "历史记录保留，原始存档不受影响。"
            )
        }
    }
}

private fun copyToStaging(context: Context, uri: Uri): QueueItem? {
    var stagedRef: File? = null
    return try {
        var name = "存档.zip"
        var size = 0L
        context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (nameIndex >= 0) cursor.getString(nameIndex)?.let { name = it }
                if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) {
                    size = cursor.getLong(sizeIndex)
                }
            }
        }
        var safeName = name.replace(Regex("[/\\\\]"), "_")
        // 按字节截断保留扩展名，避免超 255 字节必失败
        while (safeName.toByteArray(Charsets.UTF_8).size > 200 &&
            safeName.length > 1
        ) {
            val dot = safeName.lastIndexOf('.')
            safeName = if (dot > 0) {
                safeName.substring(0, dot - 1) + safeName.substring(dot)
            } else {
                safeName.dropLast(1)
            }
        }
        if (size > 0 && stagingDir(context).usableSpace in 1 until size + 16L * 1024 * 1024) {
            return null
        }
        val staged = File(
            stagingDir(context),
            UUID.randomUUID().toString().substring(0, 8) + "-" + safeName,
        )
        stagedRef = staged
        val crc = java.util.zip.CRC32()
        context.contentResolver.openInputStream(uri)?.use { input ->
            staged.outputStream().use { output ->
                val buf = ByteArray(64 * 1024)
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    crc.update(buf, 0, n)
                    output.write(buf, 0, n)
                }
            }
        } ?: run {
            staged.delete()
            return null
        }
        if (size <= 0) size = staged.length()
        val kind = detectKind(staged)
        QueueItem(
            id = UUID.randomUUID().toString(),
            displayName = name,
            stagedFile = staged,
            size = size,
            sourceKey = normalizedNameKey(name) + "|" + size + "|" + crc.value,
        ).also { it.kind = kind }
    } catch (_: Exception) {
        stagedRef?.delete()
        null
    }
}

private fun detectKind(file: File): String {
    return try {
        val head = ByteArray(4)
        val read = file.inputStream().use { it.read(head) }
        when {
            read >= 4 && head[0] == 'P'.code.toByte() &&
                head[1] == 'K'.code.toByte() -> "ZIP 容器"
            read >= 2 && head[0] == 0x1F.toByte() &&
                head[1] == 0x8B.toByte() -> "GZIP 压缩"
            else -> "未知格式"
        }
    } catch (_: Exception) {
        "未知格式"
    }
}
