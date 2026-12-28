package ci.kz.kotiya.savedecrypt

import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import ui.feice.mochi.shape.MochiRoundedRectangle

// 设置模块：默认选项/重看引导/存储清理/更新/链接/关于。

@Composable
internal fun SettingsPane(
    pal: SdPalette,
    exportMcWorld: Boolean,
    onExportChange: (Boolean) -> Unit,
    notifyWhenDone: Boolean,
    onNotifyChange: (Boolean) -> Unit,
    autoIntegrityCheck: Boolean,
    onAutoIntegrityCheckChange: (Boolean) -> Unit,
    busy: Boolean,
    onCleanupAll: (onDone: (String) -> Unit) -> Unit,
    onClearTemp: (onDone: (String) -> Unit) -> Unit,
    onRewatchOnboarding: () -> Unit,
) {
    val context = LocalContext.current
    var refresh by remember { mutableIntStateOf(0) }
    var confirmCleanup by remember { mutableStateOf(false) }
    var cleanupResult by remember { mutableStateOf<String?>(null) }
    var resultsSize by remember { mutableStateOf<Long?>(null) }
    var stagingSize by remember { mutableStateOf<Long?>(null) }
    LaunchedEffect(refresh) {
        val (results, staging) = withContext(Dispatchers.IO) {
            dirSize(resultsDir(context)) to
                (dirSize(stagingDir(context)) + dirSize(context.cacheDir))
        }
        resultsSize = results
        stagingSize = staging
    }
    val versionText = remember {
        try {
            context.packageManager.getPackageInfo(context.packageName, 0)
                .versionName ?: "未知"
        } catch (_: Exception) {
            "未知"
        }
    }

    Column(
        Modifier.fillMaxSize().imePadding()
            .padding(horizontal = 24.dp, vertical = 16.dp)
            .verticalScroll(rememberScrollState())
    ) {
        Text(
            "设置", color = pal.text, fontSize = 36.sp,
            fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
        )
        Spacer(Modifier.height(8.dp))
        KeyToothMark(pal)
        Spacer(Modifier.height(20.dp))

        SdCard(pal) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                AppIconImage(56.dp, Modifier.size(56.dp))
                Spacer(Modifier.width(16.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        "存档解密", color = pal.text, fontSize = 19.sp,
                        fontFamily = SdOrange.Serif,
                        fontWeight = FontWeight.Bold, maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        "网易 Minecraft 存档解密工具", color = pal.muted,
                        fontSize = 13.sp, maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        "版本 $versionText · 全部在本机处理", color = pal.muted,
                        fontSize = 13.sp, maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
        Spacer(Modifier.height(24.dp))

        SettingsSection(pal, "默认选项") {
            SdSwitchRow(
                pal = pal, icon = SdIcon.ARCHIVE, title = "导出为 .mcworld",
                checked = exportMcWorld, enabled = !busy,
                onCheckedChange = onExportChange,
            )
            SdDivider(pal)
            SdSwitchRow(
                pal = pal, icon = SdIcon.BELL, title = "完成后通知我",
                checked = notifyWhenDone, enabled = !busy,
                onCheckedChange = onNotifyChange,
            )
            SdDivider(pal)
            SdSwitchRow(
                pal = pal, icon = SdIcon.FACT,
                title = "自动检查存档是否损坏",
                subtitle = "选文件后逐项检测文件头、CRC 与 db 结构，只读不改原文件",
                checked = autoIntegrityCheck, enabled = !busy,
                onCheckedChange = onAutoIntegrityCheckChange,
            )
        }
        Spacer(Modifier.height(24.dp))

        SettingsSection(pal, "引导") {
            LinkLikeRow(
                pal, SdIcon.KEY, "重看引导", "开屏三帧功能叙事",
            ) { onRewatchOnboarding() }
        }
        Spacer(Modifier.height(24.dp))

        SettingsSection(pal, "存储管理") {
            StorageRow(
                pal, "解密结果占用",
                resultsSize?.let { formatSize(it) } ?: "计算中…",
            )
            SdDivider(pal)
            StorageRow(
                pal, "待处理占用",
                stagingSize?.let { formatSize(it) } ?: "计算中…",
            )
            Spacer(Modifier.height(12.dp))
            SdGhostButton(
                "清理全部结果文件", pal,
                enabled = !busy && resultsSize != null,
                modifier = Modifier.fillMaxWidth(),
            ) { confirmCleanup = true }
            Spacer(Modifier.height(8.dp))
            Row(
                Modifier.heightIn(min = 48.dp)
                    .clickable(enabled = !busy, role = Role.Button) {
                        onClearTemp { message ->
                            refresh++
                            Toast.makeText(context, message, Toast.LENGTH_SHORT)
                                .show()
                        }
                    }
                    .padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("只清理临时文件", color = pal.accentText, fontSize = 15.sp)
            }
            Text(
                "清理只删 App 里的结果文件、待处理副本和外部打开时留下的副本，" +
                    "不碰文件管理器里的原始存档；历史记录会保留，但结果文件将无法再分享。",
                color = pal.muted, fontSize = 13.sp, lineHeight = 20.sp,
            )
            if (busy) {
                Spacer(Modifier.height(8.dp))
                Text(
                    "正在处理或扫描存档，清理暂时不可用。",
                    color = pal.warnText, fontSize = 13.sp,
                )
            }
        }
        Spacer(Modifier.height(24.dp))

        SettingsSection(pal, "检查更新") {
            StorageRow(pal, "当前版本", versionText)
            Spacer(Modifier.height(8.dp))
            Text(
                "仓库已公开，点下面链接看最新正式版；这里不做假的自动检查。",
                color = pal.muted, fontSize = 13.sp,
            )
            SdDivider(pal)
            LinkRow(
                pal, SdIcon.UPDATE, "查看最新正式版", "GitHub Releases",
                "https://github.com/kotiyaNH/save-decrypt/releases",
            )
        }
        Spacer(Modifier.height(24.dp))

        SettingsSection(pal, "友情链接") {
            LinkRow(
                pal, SdIcon.GLOBE, "kotiya 的个人网站", "kotiya.kz.ci",
                "https://kotiya.kz.ci",
            )
            SdDivider(pal)
            LinkRow(
                pal, SdIcon.CODE, "本应用 GitHub 仓库",
                "kotiyaNH/save-decrypt",
                "https://github.com/kotiyaNH/save-decrypt",
            )
            SdDivider(pal)
            LinkRow(
                pal, SdIcon.CODE, "上游项目 NeteaseMcDencrypter",
                "Jerbvsjhs · GPL-3.0",
                "https://github.com/Jerbvsjhs/NeteaseMcDencrypter",
            )
        }
        Spacer(Modifier.height(24.dp))

        SettingsSection(pal, "关于") {
            Text(
                "安卓版「网易存档解密」作者：重炮林杰，同样参考了 Jerbvsjhs 的工具。" +
                    "感谢两位上游作者。本应用与网易及 Mojang 无关，" +
                    "存档文件不会上传到任何服务器。",
                color = pal.muted, fontSize = 14.sp, lineHeight = 22.sp,
            )
        }
        Spacer(Modifier.height(24.dp))
    }

    if (confirmCleanup) {
        SdDialog(
            pal = pal,
            title = "清理全部结果文件？",
            onDismiss = { confirmCleanup = false },
            confirmLabel = "清理",
            confirmDanger = true,
            onConfirm = {
                confirmCleanup = false
                onCleanupAll { message ->
                    refresh++
                    cleanupResult = message
                }
            },
        ) {
            Text(
                "将删除解密结果（${formatSize(resultsSize ?: 0)}）和待处理副本" +
                    "（${formatSize(stagingSize ?: 0)}），历史记录保留，" +
                    "原始存档不受影响。",
                color = pal.muted, fontSize = 14.sp,
            )
        }
    }
    val result = cleanupResult
    if (result != null) {
        SdDialog(
            pal = pal,
            title = if (result.startsWith("已清理")) "清理完成" else "清理未完成",
            onDismiss = { cleanupResult = null },
            confirmLabel = "好",
            dismissLabel = null,
            onConfirm = { cleanupResult = null },
        ) {
            Text(result, color = pal.muted, fontSize = 14.sp)
        }
    }
}

@Composable
private fun SettingsSection(
    pal: SdPalette,
    title: String,
    content: @Composable () -> Unit,
) {
    SdSectionTitle(title, pal)
    Spacer(Modifier.height(8.dp))
    Column(
        Modifier.fillMaxWidth()
            .clip(MochiRoundedRectangle(24.dp))
            .background(pal.panelBg)
            .padding(horizontal = 16.dp, vertical = 8.dp)
    ) { content() }
}

@Composable
private fun StorageRow(pal: SdPalette, label: String, value: String) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            label, color = pal.text, fontSize = 16.sp,
            modifier = Modifier.weight(1f), maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            value, color = pal.muted, fontSize = 15.sp, maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun LinkLikeRow(
    pal: SdPalette,
    icon: SdIcon,
    title: String,
    subtitle: String,
    onClick: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp)
            .semantics { contentDescription = title }
            .clickable(role = Role.Button) { onClick() }
            .padding(vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SdGlyph(icon, pal.accentText, Modifier.size(24.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                title, color = pal.text, fontSize = 16.sp, maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                subtitle, color = pal.muted, fontSize = 13.sp, maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        SdGlyph(SdIcon.CHEVRON, pal.muted, Modifier.size(20.dp))
    }
}

@Composable
private fun LinkRow(
    pal: SdPalette,
    icon: SdIcon,
    title: String,
    subtitle: String,
    url: String,
) {
    val context = LocalContext.current
    LinkLikeRow(pal, icon, title, subtitle) {
        try {
            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
        } catch (_: Exception) {
            Toast.makeText(context, "打不开链接", Toast.LENGTH_SHORT).show()
        }
    }
}
