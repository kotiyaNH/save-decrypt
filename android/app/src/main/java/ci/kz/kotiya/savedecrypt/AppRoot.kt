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
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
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
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import ci.kz.kotiya.savedecrypt.engine.SaveDecryptEngine
import io.github.neoruaa.glasmio.core.GlassColors
import io.github.neoruaa.glasmio.core.GlasmioTheme
import io.github.neoruaa.glasmio.core.glasmioColorScheme
import io.github.neoruaa.glasmio.glass.GlasmioBackdropHost
import io.github.neoruaa.glasmio.glass.GlasmioBackdropProvider
import io.github.neoruaa.glasmio.glass.render.backdrops.emptyBackdrop
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import ui.feice.mochi.theme.ColorSchemeMode
import ui.feice.mochi.theme.MochiTheme
import ui.feice.mochi.theme.ThemeController
import java.io.File
import java.util.UUID
import kotlin.coroutines.coroutineContext

// 入口与状态编排：外部打开/选文件/处理/分享/保存/清理/通知。
// 外观模块只收状态与回调，引擎只经 SaveDecryptEngine 调用面。

class MainActivity : ComponentActivity() {
    private val incomingUris = mutableStateListOf<Uri>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (savedInstanceState == null) collectIntent(intent)
        setContent {
            val dark = isSystemInDarkTheme()
            val appearancePrefs = remember {
                getSharedPreferences("options", Context.MODE_PRIVATE)
            }
            var accentId by remember {
                mutableStateOf(
                    appearancePrefs.getString("appearance.accentId", null)
                )
            }
            var customArgb by remember {
                mutableIntStateOf(
                    appearancePrefs.getInt(
                        "appearance.customArgb", 0xFFD97757.toInt()
                    )
                )
            }
            val accent = remember(accentId, customArgb) {
                sdAccentById(accentId, customArgb)
            }
            // 主题/深浅切换整套表面色渐变过渡，不硬切
            val pal = sdAnimatedPalette(dark, accent)
            val animatedDeep by animateColorAsState(
                accent.deep, tween(320), label = "accentDeep",
            )
            SideEffect {
                // 状态/导航栏底随主题画布，不写死暖黑/奶油
                val bar = AndroidColor.rgb(
                    (pal.appBg.red * 255).toInt(),
                    (pal.appBg.green * 255).toInt(),
                    (pal.appBg.blue * 255).toInt(),
                )
                window.statusBarColor = bar
                window.navigationBarColor = bar
                WindowCompat.getInsetsController(window, window.decorView).apply {
                    isAppearanceLightStatusBars = !dark
                    isAppearanceLightNavigationBars = !dark
                }
            }
            // 双库桥接当前外观色：Glasmio 玻璃 accent 用深色，
            // Mochi 正文令牌种子用线条色，静态配色不取壁纸色。
            GlasmioTheme(
                isDark = dark,
                colorScheme = glasmioColorScheme(dark, animatedDeep),
                colors = GlassColors(
                    isDark = dark,
                    accent = animatedDeep,
                    content = pal.text,
                    secondaryContent = pal.muted,
                    container = pal.glassBg.copy(alpha = 0.72f),
                    prominentContainer = animatedDeep.copy(alpha = 1.0f),
                    subtleStroke = pal.border,
                    groupedBackground = pal.appBg,
                    elevatedBackground = pal.panelBg,
                    separator = pal.border,
                    tertiaryContent = pal.muted,
                    destructive = pal.danger,
                ),
            ) {
                val mochiController = remember(accent.line) {
                    ThemeController(
                        ColorSchemeMode.System, keyColor = accent.line,
                    )
                }
                MochiTheme(
                    controller = mochiController, systemBarAppearance = false,
                ) {
                    // 玻璃采样 host 在 AppRoot 外壳层：页面内容进
                    // sampledContent、底栏进 overlayContent。以前这里
                    // sampled 只有纯色底、整页在 overlay，玻璃采到的
                    // 永远是纯色，模糊等于没生效（kotiya 实报）。
                    AppRoot(
                        dark, pal, accent, customArgb, incomingUris,
                        onAccentChange = { id, argb ->
                            accentId = id
                            customArgb = argb
                            appearancePrefs.edit()
                                .putString("appearance.accentId", id)
                                .putInt("appearance.customArgb", argb)
                                .apply()
                        },
                    ) {
                        incomingUris.clear()
                    }
                }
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
private fun AppRoot(
    dark: Boolean,
    pal: SdPalette,
    accent: SdAccent,
    customArgb: Int,
    incomingUris: List<Uri>,
    onAccentChange: (String, Int) -> Unit,
    clearIncoming: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val prefs = remember {
        context.getSharedPreferences("options", Context.MODE_PRIVATE)
    }
    var showOnboarding by rememberSaveable {
        mutableStateOf(!prefs.getBoolean("onboarding.seen", false))
    }
    var onboardingManual by rememberSaveable { mutableStateOf(false) }
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var encryptMode by rememberSaveable { mutableStateOf(false) }
    var keyInput by rememberSaveable { mutableStateOf("") }
    var exportMcWorld by remember {
        mutableStateOf(prefs.getBoolean("option.exportMcWorld", true))
    }
    var notifyWhenDone by remember {
        mutableStateOf(prefs.getBoolean("option.notifyWhenDone", false))
    }
    var autoIntegrityCheck by remember {
        mutableStateOf(prefs.getBoolean("option.autoIntegrityCheck", true))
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

    fun setAutoIntegrityCheck(value: Boolean) {
        autoIntegrityCheck = value
        prefs.edit().putBoolean("option.autoIntegrityCheck", value).apply()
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

    /** 对账：结果/源副本被外部删除后修正状态，杜绝假完成（D06）。 */
    fun reconcileQueue() {
        if (processing) return
        for (item in queue) {
            when (item.state) {
                ItemState.DONE -> {
                    val result = item.resultFile
                    if (result == null || !result.isFile) {
                        item.resultFile = null
                        item.state = ItemState.WAITING
                        item.error = null
                    }
                }
                ItemState.RUNNING -> Unit
                else -> {
                    if (!item.stagedFile.isFile && item.scanError == null) {
                        item.scanError = "源副本已不在本机，请重新选择"
                        item.scanned = true
                    }
                }
            }
        }
    }

    fun shareFiles(files: List<File>) {
        if (files.isEmpty() || shareOpen) return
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

    /** 分享前复查：只分享现存普通文件，去重保序（F084）。 */
    fun shareResultsChecked(files: List<File>) {
        reconcileQueue()
        val seen = mutableSetOf<String>()
        val existing = files.filter {
            it.isFile && seen.add(it.canonicalPath)
        }
        if (existing.isEmpty()) {
            Toast.makeText(context, "结果文件已不在本机", Toast.LENGTH_LONG).show()
            return
        }
        shareFiles(existing)
    }

    fun shareKey(key: String) {
        if (shareOpen) return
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
        val autoCheck = autoIntegrityCheck
        item.integrityChecking = autoCheck
        scope.launch(Dispatchers.IO) {
            var scan: SaveDecryptEngine.Scan? = null
            var scanFailure: String? = null
            try {
                scan = SaveDecryptEngine.scan(item.stagedFile)
            } catch (e: Exception) {
                scanFailure = e.message ?: "无法识别这个文件"
            }
            val report = if (autoCheck) {
                try {
                    SaveDecryptEngine.checkIntegrity(item.stagedFile)
                } catch (_: Exception) {
                    null
                }
            } else null
            val scanned = scan
            withContext(Dispatchers.Main) {
                if (scanned != null) {
                    item.worldName = scanned.worldName
                    item.encrypted = scanned.encrypted
                    item.oldEncrypted = scanned.oldEncrypted
                    item.plain = scanned.plain
                    item.keyText = scanned.keyText
                    item.currentEncrypted = scanned.currentEncrypted
                    item.encryptable = scanned.encryptable
                } else {
                    item.scanError = scanFailure
                }
                if (report != null) item.integrity = report
                item.integrityChecking = false
                item.scanned = true
            }
        }
    }

    fun checkIntegrityItem(item: QueueItem) {
        if (item.integrityChecking || processing || picking) return
        item.integrityChecking = true
        scope.launch(Dispatchers.IO) {
            val report = try {
                SaveDecryptEngine.checkIntegrity(item.stagedFile)
            } catch (_: Exception) {
                null
            }
            withContext(Dispatchers.Main) {
                if (report != null) item.integrity = report
                item.integrityChecking = false
            }
        }
    }

    lateinit var drainPendingExternal: () -> Unit
    lateinit var drainPendingAddsOrExternal: () -> Unit

    fun addUris(rawUris: List<Uri>, replace: Boolean) {
        if (rawUris.isEmpty()) return
        // 队列上限 100（D03）：超了提示分批，只取前 100 个
        val uris = if (rawUris.size > 100) {
            Toast.makeText(
                context, "一次最多 100 个，请分批选择", Toast.LENGTH_LONG,
            ).show()
            rawUris.take(100)
        } else rawUris
        if (picking || cleaning) {
            pendingAdds.add(uris to replace)
            return
        }
        picking = true
        scope.launch {
            try {
                val existingKeys = queue.map { it.sourceKey }.toMutableSet()
                val newItems = mutableListOf<QueueItem>()
                var readFailed = 0
                for (uri in uris) {
                    val item = withContext(Dispatchers.IO) {
                        copyToStaging(context, uri)
                    }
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
                    scope.launch(Dispatchers.IO) {
                        old.forEach { it.stagedFile.delete() }
                    }
                }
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
                if (skippedDuplicates > 0) {
                    Toast.makeText(
                        context, "已跳过 $skippedDuplicates 个重复文件",
                        Toast.LENGTH_SHORT,
                    ).show()
                }
                if (readFailed > 0) {
                    Toast.makeText(
                        context, "有 $readFailed 个文件读取失败",
                        Toast.LENGTH_SHORT,
                    ).show()
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Toast.makeText(
                    context, "读取存档失败：${e.message}", Toast.LENGTH_LONG,
                ).show()
            } finally {
                picking = false
                drainPendingAddsOrExternal()
            }
        }
    }

    drainPendingAddsOrExternal = {
        if (pendingAdds.isNotEmpty() && !picking && !cleaning) {
            val next = pendingAdds.removeAt(0)
            addUris(next.first, next.second)
        } else {
            drainPendingExternal()
        }
    }

    drainPendingExternal = {
        if (!(processing || picking || shareOpen || failureSummary != null ||
                showOnboarding || pickerOpen || saverOpen || cleaning ||
                pendingExternal.isEmpty())
        ) {
            val uris = pendingExternal.toList()
            pendingExternal.clear()
            tab = 0
            addUris(uris, replace = false)
        }
    }

    val lifecycleOwner = context as ComponentActivity
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                if (notifyWhenDone && Build.VERSION.SDK_INT >= 33 &&
                    ContextCompat.checkSelfPermission(
                        context, Manifest.permission.POST_NOTIFICATIONS,
                    ) != PackageManager.PERMISSION_GRANTED
                ) {
                    setNotify(false)
                }
                reconcileQueue()
                if (shareOpen || pendingAutoShare != null) {
                    shareOpen = false
                    scope.launch {
                        kotlinx.coroutines.delay(350)
                        val auto = pendingAutoShare
                        if (auto != null && failureSummary == null &&
                            !processing && !picking && !shareOpen &&
                            !pickerOpen && !saverOpen && !showOnboarding
                        ) {
                            pendingAutoShare = null
                            shareResultsChecked(auto)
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

    LaunchedEffect(incomingUris.size, showOnboarding) {
        if (incomingUris.isNotEmpty()) {
            val uris = incomingUris.toList()
            clearIncoming()
            // 外部打开强制关引导且不标记已看，下次冷启动再看（F003）
            val onboardingBlocking = showOnboarding && onboardingManual
            if (showOnboarding && !onboardingManual) showOnboarding = false
            if (processing || picking || shareOpen || failureSummary != null ||
                onboardingBlocking || pickerOpen || saverOpen || cleaning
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
            try {
                android.provider.DocumentsContract.deleteDocument(
                    context.contentResolver, uri,
                )
            } catch (_: Exception) {
            }
            Toast.makeText(context, "保存已中断，请重新点保存", Toast.LENGTH_LONG)
                .show()
        }
        drainPendingExternal()
        if (uri != null && source != null) {
            scope.launch(Dispatchers.IO) {
                try {
                    if (!source.isFile) {
                        throw IllegalStateException("结果文件已不在本机")
                    }
                    val expected = source.length()
                    val out = context.contentResolver.openOutputStream(uri)
                        ?: throw IllegalStateException("无法打开保存目标")
                    val written = out.use { output ->
                        source.inputStream().use { it.copyTo(output) }
                    }
                    if (written != expected) {
                        throw IllegalStateException(
                            "写入字节数不符（$written/$expected）"
                        )
                    }
                    withContext(Dispatchers.Main) {
                        Toast.makeText(context, "已保存", Toast.LENGTH_SHORT).show()
                    }
                } catch (e: Exception) {
                    try {
                        android.provider.DocumentsContract.deleteDocument(
                            context.contentResolver, uri,
                        )
                    } catch (_: Exception) {
                    }
                    withContext(Dispatchers.Main) {
                        Toast.makeText(
                            context, "保存失败：${e.message}", Toast.LENGTH_LONG,
                        ).show()
                    }
                }
            }
        }
    }

    fun sendDoneNotification(
        modeEncrypt: Boolean,
        doneFiles: List<File>,
        failedCount: Int,
        cancelled: Boolean = false,
    ) {
        try {
            if (!notifyWhenDone) return
            if (Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(
                    context, Manifest.permission.POST_NOTIFICATIONS,
                ) != PackageManager.PERMISSION_GRANTED
            ) return
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(
                    "done", "处理完成", NotificationManager.IMPORTANCE_DEFAULT,
                )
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
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true)
                .build()
            manager.notify(1001, notification)
        } catch (_: Exception) {
        }
    }

    fun addHistory(record: HistoryRecord) {
        history.add(0, record)
        val evicted = mutableListOf<HistoryRecord>()
        while (history.size > 500) {
            evicted.add(history.removeAt(history.lastIndex))
        }
        val snapshot = history.toList()
        val protectedPaths = (queue.mapNotNull { it.resultFile } +
            (pendingAutoShare ?: emptyList()))
            .map { it.canonicalPath }.toSet()
        scope.launch(Dispatchers.IO) {
            saveHistory(context, snapshot)
            for (old in evicted) {
                val file = verifiedResultFile(context, old) ?: continue
                val canonical = file.canonicalPath
                val shared = snapshot.any {
                    it.resultPath.isNotEmpty() &&
                        File(it.resultPath).canonicalPath == canonical
                } || canonical in protectedPaths
                if (!shared) file.delete()
            }
        }
    }

    fun startProcessing() {
        if (processing || cleaning || picking ||
            queue.any { !it.scanned }) return
        reconcileQueue()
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
        val autoCheckSnapshot = autoIntegrityCheck
        processJob = scope.launch {
            val doneFiles = mutableListOf<File>()
            val failures = mutableListOf<Pair<String, String>>()
            try {
                if (autoCheckSnapshot) {
                    for (item in pending) {
                        coroutineContext.ensureActive()
                        if (item.integrity != null) continue
                        progressStage = "正在检查存档是否损坏…"
                        item.integrityChecking = true
                        try {
                            item.integrity = withContext(Dispatchers.IO) {
                                SaveDecryptEngine.checkIntegrity(item.stagedFile)
                            }
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Exception) {
                        } finally {
                            item.integrityChecking = false
                        }
                    }
                }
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
                                    // 进度回调节流：变化 <0.5% 且阶段未变
                                    // 不切主线程不重组（大存档回调很密）
                                    val next =
                                        (index + fraction.toFloat()) / pending.size
                                    if (stage != progressStage ||
                                        kotlin.math.abs(next - progressFraction) >= 0.005f
                                    ) {
                                        scope.launch(Dispatchers.Main) {
                                            progressStage = stage
                                            progressFraction = next
                                        }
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
                        addHistory(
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
                    } catch (e: CancellationException) {
                        item.state = ItemState.CANCELLED
                        throw e
                    } catch (e: Exception) {
                        item.error = e.message ?: "处理失败"
                        item.state = ItemState.FAILED
                        failures.add(item.displayName to (e.message ?: "处理失败"))
                        addHistory(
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
                    }
                }
            } catch (_: CancellationException) {
            } finally {
                processing = false
                progressStage = ""
                if (doneFiles.isNotEmpty() || failures.isNotEmpty()) {
                    progressFraction = 1f
                }
            }
            if (doneFiles.isNotEmpty() || failures.isNotEmpty() || cancelRequested) {
                sendDoneNotification(
                    modeEncrypt, doneFiles, failures.size,
                    cancelled = cancelRequested,
                )
            }
            if (cancelRequested) {
                // 用户主动取消：不自动弹分享、不弹失败汇总
            } else if (failures.isNotEmpty()) {
                failureSummary = failures.joinToString("\n") {
                    "${it.first}：${it.second}"
                }
                if (doneFiles.isNotEmpty()) pendingAutoShare = doneFiles
            } else if (doneFiles.isNotEmpty()) {
                val resumed = (context as ComponentActivity).lifecycle
                    .currentState.isAtLeast(Lifecycle.State.RESUMED)
                if (shareOpen || !resumed || showOnboarding) {
                    pendingAutoShare = doneFiles
                } else {
                    shareResultsChecked(doneFiles)
                }
            }
            drainPendingExternal()
        }
    }

    LaunchedEffect(Unit) {
        withContext(Dispatchers.IO) {
            resultsDir(context).listFiles()?.forEach {
                if (it.name.startsWith(".tmp-")) it.delete()
            }
        }
    }

    fun launchSaver(file: File) {
        if (saverOpen || pickerOpen || shareOpen) return
        if (!file.isFile) {
            reconcileQueue()
            Toast.makeText(context, "结果文件已不在本机", Toast.LENGTH_LONG).show()
            return
        }
        pendingSavePath = file.absolutePath
        saverOpen = true
        try {
            saver.launch(file.name)
        } catch (e: Exception) {
            saverOpen = false
            pendingSavePath = null
            Toast.makeText(
                context, "打不开保存面板：${e.message}", Toast.LENGTH_LONG,
            ).show()
        }
    }

    fun requestCleanupAll(onDone: (String) -> Unit) {
        if (cleaning || processing || picking ||
            queue.any { !it.scanned }) {
            onDone("正在处理、扫描或选择存档，未清理，请稍后再试。")
            return
        }
        cleaning = true
        val snapshot = queue.toList()
        // 冻结候选集（D17）：确认后新落的文件不删，保留数如实报告
        val candidates = cleanupCandidates(context)
        cleanupAll(context, candidates, scope) { message ->
            try {
                queue.removeAll(snapshot)
                if (queue.none { it.id == selectedId }) {
                    selectedId = queue.lastOrNull()?.id
                }
                onDone(message)
            } finally {
                cleaning = false
                drainPendingAddsOrExternal()
            }
        }
    }

    fun requestClearTemp(onDone: (String) -> Unit) {
        if (cleaning || processing || picking ||
            queue.any { !it.scanned }) {
            onDone("正在处理、扫描或选择存档，临时文件未清理。")
            return
        }
        cleaning = true
        val snapshot = queue.toList()
        scope.launch {
            var message = "临时文件已清理"
            try {
                withContext(Dispatchers.IO) { clearTemp(context, snapshot) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                message = "临时文件清理失败：${e.message}"
            } finally {
                cleaning = false
                onDone(message)
                drainPendingAddsOrExternal()
            }
        }
    }

    val selected = queue.firstOrNull { it.id == selectedId } ?: queue.lastOrNull()
    val scanning = queue.any { !it.scanned }
    val busy = processing || picking || cleaning || scanning
    val shareBusy = shareOpen || pickerOpen || saverOpen
    val appVersionText = remember {
        try {
            context.packageManager.getPackageInfo(context.packageName, 0)
                .versionName ?: "未知"
        } catch (_: Exception) {
            "未知"
        }
    }

    val cb = DecryptCallbacks(
        onPick = {
            if (!pickerOpen && !saverOpen && !shareOpen) {
                pickerOpen = true
                try {
                    picker.launch(
                        arrayOf(
                            "application/zip", "application/x-zip-compressed",
                            "application/octet-stream", "*/*",
                        )
                    )
                } catch (e: Exception) {
                    pickerOpen = false
                    Toast.makeText(
                        context, "打不开文件选择器：${e.message}",
                        Toast.LENGTH_LONG,
                    ).show()
                }
            }
        },
        onStart = { startProcessing() },
        onCancel = {
            cancelRequested = true
            processJob?.cancel()
        },
        onRemove = { item ->
            if (queue.none { !it.scanned }) {
                queue.remove(item)
                if (selectedId == item.id) {
                    selectedId = queue.lastOrNull()?.id
                }
                scope.launch(Dispatchers.IO) { item.stagedFile.delete() }
            }
        },
        onRemoveAll = {
            if (queue.none { !it.scanned }) {
                val old = queue.toList()
                queue.clear()
                selectedId = null
                scope.launch(Dispatchers.IO) {
                    old.forEach { it.stagedFile.delete() }
                }
            }
        },
        onSelect = { selectedId = it },
        onSaveResult = { file -> launchSaver(file) },
        onShareResults = { shareResultsChecked(it) },
        onShareKey = { shareKey(it) },
        onModeChange = { newMode ->
            // 切模式副作用（D10）：对账、未完成项重置等待，完成项不动
            if (!busy && !shareBusy) {
                reconcileQueue()
                queue.forEach {
                    if (it.state == ItemState.FAILED ||
                        it.state == ItemState.CANCELLED
                    ) {
                        it.state = ItemState.WAITING
                        it.error = null
                    }
                }
                encryptMode = newMode
            }
        },
        onKeyChange = { keyInput = it },
        onExportChange = { setExport(it) },
        onNotifyChange = { onNotifyChange(it) },
        onCheckIntegrity = { checkIntegrityItem(it) },
    )

    @Composable
    fun MainPaneContent(page: Int, showQueue: Boolean) {
        when (page) {
            0 -> DecryptPane(
                pal, queue, selected, encryptMode, keyInput,
                exportMcWorld, notifyWhenDone, processing, picking, cleaning,
                shareBusy, progressFraction, progressStage, showQueue,
                autoIntegrityCheck, cb,
            )
            1 -> RecordsPane(
                pal, history,
                onSave = { file -> launchSaver(file) },
                onShare = { shareResultsChecked(listOf(it)) },
                onDelete = { records ->
                    deleteHistoryRecords(
                        context, history, records, scope,
                        queue.mapNotNull { it.resultFile } +
                            (pendingAutoShare ?: emptyList()),
                    )
                },
                deleteEnabled = !busy,
            )
            else -> SettingsPane(
                pal, accent, customArgb, onAccentChange, exportMcWorld, { setExport(it) }, notifyWhenDone,
                { onNotifyChange(it) }, autoIntegrityCheck,
                { setAutoIntegrityCheck(it) }, busy,
                onCleanupAll = { onDone -> requestCleanupAll(onDone) },
                onClearTemp = { onDone -> requestClearTemp(onDone) },
                onRewatchOnboarding = {
                    onboardingManual = true
                    showOnboarding = true
                },
            )
        }
    }

    @Composable
    fun MainPane(showQueue: Boolean) {
        // 页面切换弹簧动画：按页序方向滑入+淡入，减少动态只淡入
        val reduced = rememberReducedMotion()
        AnimatedContent(
            targetState = tab,
            transitionSpec = {
                if (reduced) {
                    fadeIn(tween(160)) togetherWith fadeOut(tween(140))
                } else {
                    val dir = if (targetState > initialState) 1 else -1
                    (slideInHorizontally(sdSpringOffset(false)) {
                        dir * it / 4
                    } + fadeIn(tween(200))) togetherWith
                        (slideOutHorizontally(sdSpringOffset(false)) {
                            -dir * it / 4
                        } + fadeOut(tween(160)))
                }
            },
            label = "pageSwitch",
        ) { page ->
            MainPaneContent(page, showQueue)
        }
    }

    if (showOnboarding) {
        val reduced = rememberReducedMotion()
        AnimatedVisibility(
            visible = true,
            enter = if (reduced) fadeIn(tween(160))
            else fadeIn(tween(200)) + scaleIn(
                sdSpringFloat(false), initialScale = 0.96f,
            ),
        ) {
            // 引导页在 BackdropHost 之外，玻璃按钮读不到 backdrop 会抛
            // IllegalStateException 打开即崩；给空 backdrop 兜底。
            GlasmioBackdropProvider(emptyBackdrop()) {
            OnboardingOverlay(dark, pal) {
                prefs.edit().putBoolean("onboarding.seen", true).apply()
                showOnboarding = false
                onboardingManual = false
                drainPendingExternal()
            }
            }
        }
    } else {
        BoxWithConstraints(
            Modifier.fillMaxSize().background(pal.appBg)
                .windowInsetsPadding(WindowInsets.safeDrawing)
        ) {
            // 平板判档看最小边：横屏手机宽 873 但高只有 393，绝不进平板栏
            val tablet = maxWidth >= 840.dp && maxHeight >= 600.dp
            val wide = maxWidth >= 1080.dp && maxHeight >= 600.dp
            val density = LocalDensity.current
            val imeVisible = WindowInsets.ime.getBottom(density) > 0
            // 底栏占高（状态行+胶囊+边距，大字体同步加大）：内容全幅
            // 滚到胶囊底下供玻璃采样模糊，滚动末尾按此留白。
            val shellMaxWidth = maxWidth
            val shellLandscape = maxWidth > maxHeight
            // 横屏悬浮层压缩：状态胶囊+紧凑底栏约 104dp，
            // 竖屏约 132dp（状态胶囊加底后同步加大留白）。
            val fontExtra =
                ((density.fontScale - 1f).coerceAtLeast(0f) * 80).dp
            val bottomInset = if (tablet || imeVisible) 0.dp
            else if (shellLandscape) 104.dp + fontExtra
            else 132.dp + fontExtra
            CompositionLocalProvider(LocalSdBottomInset provides bottomInset) {
                GlasmioBackdropHost(
                    modifier = Modifier.fillMaxSize(),
                    sampledContent = {
                        // 采样层：真实页面内容（滚动时胶囊后内容被捕获模糊）。
                        // 页内玻璃控件（按钮/分段/开关）若采 host 的 backdrop
                        // 会把正在录制的 layer 画回自己自引用递归 native 崩
                        // （2.0.5 打开闪退实锤）；覆盖空 backdrop，overlay
                        // 底栏仍采真实内容保真模糊。
                        GlasmioBackdropProvider(emptyBackdrop()) {
                        Box(Modifier.fillMaxSize().background(pal.appBg)) {
                            if (tablet) {
                                Row(
                                    Modifier.fillMaxSize().padding(16.dp),
                                ) {
                                    // 左栏在 overlay 玻璃层，这里只留占位
                                    Spacer(Modifier.width(232.dp))
                                    Column(Modifier.weight(1f).fillMaxHeight()) {
                                        Box(Modifier.weight(1f).fillMaxWidth()) {
                                            MainPane(showQueue = !(wide && tab == 0))
                                        }
                                        StatusLine(
                                            pal, queue, selected, encryptMode, processing,
                                            picking, cleaning, progressFraction, progressStage,
                                            autoIntegrityCheck,
                                        )
                                    }
                                    if (tab == 0 && wide) {
                                        Box(Modifier.width(360.dp).fillMaxHeight()) {
                                            RightPanel(
                                                pal, queue, selected, encryptMode, processing,
                                                removeEnabled = !scanning && !cleaning,
                                                pickEnabled = !busy && !shareBusy, cb,
                                            )
                                        }
                                    }
                                }
                            } else {
                                // 手机：内容单栏全幅（页边距由各页 24dp 统一，
                                // 底部不预留，滚到悬浮胶囊底下）；横屏限宽居中。
                                Box(
                                    Modifier.align(Alignment.TopCenter)
                                        .widthIn(
                                            max = if (shellLandscape) 640.dp
                                            else shellMaxWidth
                                        )
                                        .fillMaxSize()
                                ) {
                                    MainPane(showQueue = true)
                                }
                            }
                        }
                        }
                    },
                    overlayContent = {
                        // 玻璃层：只放底栏胶囊/平板栏，采样下方真实内容
                        if (tablet) {
                            Box(
                                Modifier.fillMaxHeight().padding(16.dp)
                            ) {
                                TabletRail(pal, tab, appVersionText) { tab = it }
                            }
                        } else if (!imeVisible) {
                            Column(
                                Modifier.align(Alignment.BottomCenter)
                                    .widthIn(max = 560.dp)
                                    .fillMaxWidth()
                                    .padding(horizontal = 16.dp)
                                    .padding(
                                        bottom = if (shellLandscape) 8.dp
                                        else 12.dp
                                    )
                            ) {
                                StatusLine(
                                    pal, queue, selected, encryptMode, processing,
                                    picking, cleaning, progressFraction,
                                    progressStage, autoIntegrityCheck,
                                )
                                Spacer(
                                    Modifier.height(
                                        if (shellLandscape) 6.dp else 8.dp
                                    )
                                )
                                PhoneBottomNav(
                                    pal, tab, compact = shellLandscape,
                                ) { tab = it }
                            }
                        }
                    },
                )
            }
        }
    }

    val summary = failureSummary
    if (summary != null) {
        SdDialog(
            pal = pal,
            title = "处理未完成",
            onDismiss = {
                failureSummary = null
                val auto = pendingAutoShare
                if (auto != null) {
                    pendingAutoShare = null
                    shareResultsChecked(auto)
                } else {
                    drainPendingExternal()
                }
            },
            confirmLabel = "好",
            dismissLabel = null,
            onConfirm = {
                failureSummary = null
                val auto = pendingAutoShare
                if (auto != null) {
                    pendingAutoShare = null
                    shareResultsChecked(auto)
                } else {
                    drainPendingExternal()
                }
            },
        ) {
            Text(summary, color = pal.muted, fontSize = 14.sp)
        }
    }
    if (notifyDeniedAlert) {
        SdDialog(
            pal = pal,
            title = "通知权限未开启",
            onDismiss = { notifyDeniedAlert = false },
            confirmLabel = "好",
            dismissLabel = null,
            onConfirm = { notifyDeniedAlert = false },
        ) {
            Text(
                "请在系统「设置」中允许本应用发送通知，再打开此开关。",
                color = pal.muted, fontSize = 14.sp,
            )
        }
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
    val snapshot = history.toList()
    scope.launch(Dispatchers.IO) {
        saveHistory(context, snapshot)
        for (record in existing) {
            val file = verifiedResultFile(context, record) ?: continue
            val canonical = file.canonicalPath
            val shared = snapshot.any {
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
    resultsDir(context).listFiles()?.forEach {
        if (it.name.startsWith(".tmp-")) it.delete()
    }
}

private class CleanupCandidate(
    val file: File,
    val size: Long,
    val modified: Long,
    val fromResults: Boolean,
)

private fun cleanupCandidates(context: Context): List<CleanupCandidate> {
    val out = mutableListOf<CleanupCandidate>()
    fun add(dir: File, fromResults: Boolean) {
        dir.listFiles()?.forEach { file ->
            out.add(
                CleanupCandidate(
                    file, dirSize(file).let {
                        if (file.isFile) file.length() else it
                    }, file.lastModified(), fromResults,
                )
            )
        }
    }
    add(resultsDir(context), true)
    add(stagingDir(context), false)
    add(context.cacheDir, false)
    return out
}

private fun cleanupAll(
    context: Context,
    candidates: List<CleanupCandidate>,
    scope: kotlinx.coroutines.CoroutineScope,
    onDone: (String) -> Unit,
) {
    scope.launch(Dispatchers.IO) {
        val message = try {
            var resultsBytes = 0L
            var stagingBytes = 0L
            var failed = 0
            var retained = 0
            for (candidate in candidates) {
                val file = candidate.file
                if (!file.exists()) continue
                val currentSize = if (file.isFile) file.length()
                else dirSize(file)
                // 确认后被替换/改动的文件保留，不误删新落结果
                if (currentSize != candidate.size ||
                    file.lastModified() != candidate.modified
                ) {
                    retained++
                    continue
                }
                if (file.deleteRecursively()) {
                    if (candidate.fromResults) resultsBytes += candidate.size
                    else stagingBytes += candidate.size
                } else {
                    failed++
                }
            }
            // 候选集外新落文件计数
            val candidatePaths = candidates.map { it.file.absolutePath }.toSet()
            listOf(resultsDir(context), stagingDir(context), context.cacheDir)
                .forEach { dir ->
                    dir.listFiles()?.forEach { file ->
                        if (file.absolutePath !in candidatePaths) retained++
                    }
                }
            when {
                failed > 0 ->
                    "清理未完全成功：有 $failed 项没删掉，其余已清理。" +
                        "历史记录保留，原始存档不受影响。"
                retained > 0 ->
                    "已清理结果文件 ${formatSize(resultsBytes)}、" +
                        "待处理副本 ${formatSize(stagingBytes)}，" +
                        "另有 $retained 项是清理确认后新出现的，已保留。" +
                        "历史记录保留，原始存档不受影响。"
                else ->
                    "已清理结果文件 ${formatSize(resultsBytes)}、" +
                        "待处理副本 ${formatSize(stagingBytes)}。" +
                        "历史记录保留，原始存档不受影响。"
            }
        } catch (e: Exception) {
            "清理失败：${e.message}。历史记录保留，原始存档不受影响。"
        }
        withContext(Dispatchers.Main) { onDone(message) }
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
        var safeName = name.replace(Regex("[/\\\\:*?\"<>|\\u0000-\\u001F\\u007F]"), "_")
            .trimEnd(' ', '.')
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
        if (size > 0 && stagingDir(context).usableSpace in
            1 until size + 16L * 1024 * 1024
        ) {
            return null
        }
        val staged = File(
            stagingDir(context),
            UUID.randomUUID().toString().substring(0, 8) + "-" + safeName,
        )
        stagedRef = staged
        val crc = java.util.zip.CRC32()
        var copied = 0L
        val inputStream = context.contentResolver.openInputStream(uri)
            ?: run {
                staged.delete()
                return null
            }
        inputStream.use { input ->
            staged.outputStream().use { output ->
                val buf = ByteArray(64 * 1024)
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    crc.update(buf, 0, n)
                    output.write(buf, 0, n)
                    copied += n
                }
            }
        }
        if (copied == 0L || (size > 0 && copied != size)) {
            staged.delete()
            return null
        }
        if (size <= 0) size = copied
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
