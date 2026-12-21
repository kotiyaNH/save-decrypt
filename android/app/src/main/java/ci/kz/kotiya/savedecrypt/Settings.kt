package ci.kz.kotiya.savedecrypt

import android.content.Intent
import android.net.Uri
import android.widget.Toast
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.CleaningServices
import androidx.compose.material.icons.filled.Code
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.SystemUpdate
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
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

@Composable
fun SettingsPane(
    exportMcWorld: Boolean,
    onExportChange: (Boolean) -> Unit,
    notifyWhenDone: Boolean,
    onNotifyChange: (Boolean) -> Unit,
    processing: Boolean,
    onCleanupAll: (onDone: (String) -> Unit) -> Unit,
    onClearTemp: (onDone: () -> Unit) -> Unit,
) {
    val context = LocalContext.current
    var refresh by remember { mutableIntStateOf(0) }
    var confirmCleanup by remember { mutableStateOf(false) }
    var cleanupResult by remember { mutableStateOf<String?>(null) }
    val resultsSize = remember(refresh) { dirSize(resultsDir(context)) }
    val stagingSize = remember(refresh) {
        dirSize(stagingDir(context)) + dirSize(context.cacheDir)
    }
    val versionText = remember {
        try {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName
                ?: "0.1.2"
        } catch (_: Exception) {
            "0.1.2"
        }
    }

    Column(
        Modifier.fillMaxSize().padding(20.dp)
            .verticalScroll(rememberScrollState())
    ) {
        Text("设置", color = TextMain, fontSize = 34.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(20.dp))

        // 版本卡
        GlassCard {
            Row(verticalAlignment = Alignment.CenterVertically) {
                AppIconImage(56.dp, Modifier.size(56.dp))
                Spacer(Modifier.width(14.dp))
                Column {
                    Text("存档解密", color = TextMain, fontSize = 19.sp,
                        fontWeight = FontWeight.Bold)
                    Text("网易 Minecraft 存档解密工具", color = TextSub,
                        fontSize = 13.sp)
                    Text("版本 $versionText · 全部在本机处理", color = TextSub,
                        fontSize = 13.sp)
                }
            }
        }
        Spacer(Modifier.height(22.dp))

        SettingsSection("默认选项") {
            SettingSwitchRow(
                icon = Icons.Filled.Archive,
                title = "导出为 .mcworld",
                checked = exportMcWorld,
                onCheckedChange = onExportChange,
                enabled = !processing,
            )
            DividerLine()
            SettingSwitchRow(
                icon = Icons.Filled.Notifications,
                title = "完成后通知我",
                checked = notifyWhenDone,
                onCheckedChange = onNotifyChange,
                enabled = !processing,
            )
        }
        Spacer(Modifier.height(22.dp))

        SettingsSection("存储管理") {
            StorageRow("解密结果占用", formatSize(resultsSize))
            DividerLine()
            StorageRow("待处理占用", formatSize(stagingSize))
            Spacer(Modifier.height(12.dp))
            OutlinedButton(
                onClick = { confirmCleanup = true },
                enabled = !processing,
                modifier = Modifier.fillMaxWidth().height(50.dp),
                shape = RoundedCornerShape(14.dp),
            ) {
                Icon(Icons.Filled.CleaningServices, null, tint = Danger)
                Spacer(Modifier.width(8.dp))
                Text("清理全部结果文件", color = Danger)
            }
            Spacer(Modifier.height(8.dp))
            TextButton(
                onClick = {
                    onClearTemp {
                        refresh++
                        Toast.makeText(context, "临时文件已清理",
                            Toast.LENGTH_SHORT).show()
                    }
                },
                enabled = !processing,
            ) { Text("只清理临时文件", color = Emerald) }
            Text(
                "清理只删 App 里的结果文件、待处理副本和外部打开时留下的副本，" +
                    "不碰文件管理器里的原始存档；历史记录会保留，但结果文件将无法再分享。",
                color = TextSub, fontSize = 13.sp,
            )
            if (processing) {
                Spacer(Modifier.height(6.dp))
                Text("正在处理存档，清理暂时不可用。", color = Orange, fontSize = 13.sp)
            }
        }
        Spacer(Modifier.height(22.dp))

        SettingsSection("检查更新") {
            StorageRow("当前版本", versionText)
            Spacer(Modifier.height(8.dp))
            Text(
                "仓库是私有的，未登录的 GitHub 接口读不到发布信息，" +
                    "所以这里不做假的自动检查。点下面链接登录后看最新正式版。",
                color = TextSub, fontSize = 13.sp,
            )
            DividerLine()
            LinkRow(
                icon = Icons.Filled.SystemUpdate,
                title = "查看最新正式版",
                subtitle = "GitHub Releases（需登录）",
                url = "https://github.com/kotiyaNH/save-decrypt/releases",
            )
        }
        Spacer(Modifier.height(22.dp))

        SettingsSection("友情链接") {
            LinkRow(
                icon = Icons.Filled.Language,
                title = "kotiya 的个人网站",
                subtitle = "kotiya.kz.ci",
                url = "https://kotiya.kz.ci",
            )
            DividerLine()
            LinkRow(
                icon = Icons.Filled.Code,
                title = "本应用 GitHub 仓库",
                subtitle = "kotiyaNH/save-decrypt",
                url = "https://github.com/kotiyaNH/save-decrypt",
            )
            DividerLine()
            LinkRow(
                icon = Icons.Filled.Code,
                title = "上游项目 NeteaseMcDencrypter",
                subtitle = "Jerbvsjhs · GPL-3.0",
                url = "https://github.com/Jerbvsjhs/NeteaseMcDencrypter",
            )
        }
        Spacer(Modifier.height(22.dp))

        SettingsSection("关于") {
            Text(
                "安卓版「网易存档解密」作者：重炮林杰，同样参考了 Jerbvsjhs 的工具。" +
                    "感谢两位上游作者。本应用与网易及 Mojang 无关，存档文件不会上传到任何服务器。",
                color = TextSub, fontSize = 14.sp,
            )
        }
        Spacer(Modifier.height(24.dp))
    }

    if (confirmCleanup) {
        AlertDialog(
            onDismissRequest = { confirmCleanup = false },
            containerColor = CardBg2,
            title = { Text("清理全部结果文件？", color = TextMain) },
            text = {
                Text(
                    "将删除解密结果（${formatSize(resultsSize)}）和待处理副本" +
                        "（${formatSize(stagingSize)}），历史记录保留，" +
                        "原始存档不受影响。",
                    color = TextSub,
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    confirmCleanup = false
                    onCleanupAll { message ->
                        refresh++
                        cleanupResult = message
                    }
                }) { Text("清理", color = Danger) }
            },
            dismissButton = {
                TextButton(onClick = { confirmCleanup = false }) {
                    Text("取消", color = TextSub)
                }
            },
        )
    }
    val result = cleanupResult
    if (result != null) {
        AlertDialog(
            onDismissRequest = { cleanupResult = null },
            containerColor = CardBg2,
            title = { Text("清理完成", color = TextMain) },
            text = { Text(result, color = TextSub) },
            confirmButton = {
                TextButton(onClick = { cleanupResult = null }) {
                    Text("好", color = Emerald)
                }
            },
        )
    }
}

@Composable
private fun SettingsSection(
    title: String,
    content: @Composable () -> Unit,
) {
    Text(title, color = TextSub, fontSize = 14.sp, fontWeight = FontWeight.Bold)
    Spacer(Modifier.height(8.dp))
    Column(
        Modifier.fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(CardBg)
            .padding(horizontal = 16.dp, vertical = 8.dp)
    ) { content() }
}

@Composable
private fun DividerLine() {
    Box(
        Modifier.fillMaxWidth().height(1.dp)
            .background(Color.White.copy(alpha = 0.07f))
    )
}

@Composable
private fun SettingSwitchRow(
    icon: ImageVector,
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    enabled: Boolean = true,
) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = Emerald, modifier = Modifier.size(24.dp))
        Spacer(Modifier.width(12.dp))
        Text(title, color = TextMain, fontSize = 16.sp,
            modifier = Modifier.weight(1f))
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            enabled = enabled,
            colors = SwitchDefaults.colors(
                checkedThumbColor = Color.Black,
                checkedTrackColor = Emerald,
                uncheckedThumbColor = TextSub,
                uncheckedTrackColor = CardBg2,
            ),
        )
    }
}

@Composable
private fun StorageRow(label: String, value: String) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, color = TextMain, fontSize = 16.sp,
            modifier = Modifier.weight(1f))
        Text(value, color = TextSub, fontSize = 15.sp)
    }
}

@Composable
private fun LinkRow(icon: ImageVector, title: String, subtitle: String, url: String) {
    val context = LocalContext.current
    Row(
        Modifier.fillMaxWidth()
            .clickable {
                try {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                } catch (_: Exception) {
                    Toast.makeText(context, "打不开链接", Toast.LENGTH_SHORT).show()
                }
            }
            .padding(vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = Emerald, modifier = Modifier.size(24.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = TextMain, fontSize = 16.sp)
            Text(subtitle, color = TextSub, fontSize = 13.sp)
        }
        Icon(Icons.Filled.ChevronRight, null, tint = TextSub)
    }
}
