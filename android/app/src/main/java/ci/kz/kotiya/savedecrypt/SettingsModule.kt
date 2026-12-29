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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// 设置模块（方案 B）：颜色色带/平铺行/默认选项/存储/链接/关于。

@Composable
internal fun SettingsPane(
    pal: SdPalette,
    accent: SdAccent,
    customArgb: Int,
    onAccentChange: (String, Int) -> Unit,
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
    var customOpen by remember { mutableStateOf(false) }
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
            // 右边距下放到各分区：外观色带要出血到屏边，
            // 每块命中宽才够 48dp（内容宽 313/7 只有 45dp）
            .padding(start = 24.dp)
            .padding(top = 16.dp)
            .verticalScroll(rememberScrollState())
    ) {
        Text(
            "设置", color = pal.text, fontSize = 44.sp,
            fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
        )
        Text(
            "存档解密 $versionText · 全部在本机处理",
            color = pal.muted, fontSize = 13.sp, maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            "网易 Minecraft 存档解密工具", color = pal.muted,
            fontSize = 13.sp, maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.height(28.dp))

        SettingsSection(pal, "外观", bleedEnd = true) {
            Spacer(Modifier.height(12.dp))
            // B 色带：七预设色块连排成一条，选中短线标记，
            // 名称行在下；色带向右出血到屏边，每块命中
            // 宽 ≥48dp（内容宽 313/7 只有 45dp）、高 48dp。
            Row(
                Modifier.align(Alignment.Start)
                    .fillMaxWidth().widthIn(max = 560.dp)
            ) {
                sdAccentPresets.forEach { preset ->
                    Box(
                        Modifier.weight(1f).heightIn(min = 48.dp)
                            .background(preset.line)
                            .semantics {
                                selected = accent.id == preset.id
                                contentDescription = preset.name
                            }
                            .clickable(role = Role.RadioButton) {
                                onAccentChange(preset.id, customArgb)
                            }
                    )
                }
            }
            Row(
                Modifier.align(Alignment.Start)
                    .fillMaxWidth().widthIn(max = 560.dp)
                    .height(14.dp)
            ) {
                sdAccentPresets.forEach { preset ->
                    Box(
                        Modifier.weight(1f).height(14.dp),
                        contentAlignment = Alignment.TopCenter,
                    ) {
                        if (accent.id == preset.id) {
                            Box(
                                Modifier.padding(top = 6.dp)
                                    .width(28.dp).height(3.dp)
                                    .background(pal.text)
                            )
                        }
                    }
                }
            }
            Text(
                "${accent.name} · 背景与线条一起换",
                color = pal.muted, fontSize = 13.sp,
                modifier = Modifier.padding(end = 24.dp),
            )
            Spacer(Modifier.height(8.dp))
            Box(Modifier.padding(end = 24.dp)) { SdDivider(pal) }
            Row(
                Modifier.fillMaxWidth().padding(end = 24.dp)
                    .heightIn(min = 56.dp)
                    .semantics {
                        selected = accent.id == "custom"
                        contentDescription = "自定义颜色"
                    }
                    .clickable(role = Role.Button) { customOpen = true }
                    .padding(vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    Modifier.size(28.dp)
                        .background(Color(customArgb))
                )
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text("自定义颜色", color = pal.text, fontSize = 16.sp)
                    Text(
                        if (accent.id == "custom") "正在用你选的颜色"
                        else "自己调一个颜色",
                        color = pal.muted, fontSize = 13.sp,
                    )
                }
                SdGlyph(SdIcon.CHEVRON, pal.muted, Modifier.size(20.dp))
            }
            Box(Modifier.padding(end = 24.dp)) { SdDivider(pal) }
        }
        Spacer(Modifier.height(28.dp))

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
        Spacer(Modifier.height(28.dp))

        SettingsSection(pal, "引导") {
            LinkLikeRow(
                pal, SdIcon.KEY, "重看引导", "开屏三帧功能叙事",
            ) { onRewatchOnboarding() }
        }
        Spacer(Modifier.height(28.dp))

        SettingsSection(pal, "存储管理") {
            StorageRow(
                pal, "结果文件占用",
                resultsSize?.let { formatSize(it) } ?: "计算中…",
            )
            SdDivider(pal)
            StorageRow(
                pal, "待处理占用",
                stagingSize?.let { formatSize(it) } ?: "计算中…",
            )
            Spacer(Modifier.height(12.dp))
            SdGhostButton(
                "清理全部结果与副本", pal, danger = true,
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
                Text(
                    "只清理临时文件",
                    color = if (busy) pal.muted else pal.accentText,
                    fontSize = 15.sp,
                )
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
        Spacer(Modifier.height(28.dp))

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
        Spacer(Modifier.height(28.dp))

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
        Spacer(Modifier.height(28.dp))

        SettingsSection(pal, "关于") {
            Text(
                "安卓版「网易存档解密」作者：重炮林杰，同样参考了 Jerbvsjhs 的工具。" +
                    "感谢两位上游作者。本应用与网易及 Mojang 无关，" +
                    "存档文件不会上传到任何服务器。",
                color = pal.muted, fontSize = 14.sp, lineHeight = 22.sp,
            )
        }
        Spacer(Modifier.height(LocalSdBottomInset.current + 16.dp))
    }


    if (customOpen) {
        CustomColorDialog(
            pal = pal,
            initialArgb = customArgb,
            initialId = accent.id,
            onApply = onAccentChange,
            onClose = { customOpen = false },
        )
    }
    if (confirmCleanup) {
        SdDialog(
            pal = pal,
            title = "清理全部结果与副本？",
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
                "将删除结果文件（${formatSize(resultsSize ?: 0)}）和待处理副本" +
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


/** 自定义颜色：HSV 三滑杆，拖动即时生效，取消恢复进来前的颜色。 */
@Composable
private fun CustomColorDialog(
    pal: SdPalette,
    initialArgb: Int,
    initialId: String,
    onApply: (String, Int) -> Unit,
    onClose: () -> Unit,
) {
    val hsv = remember {
        FloatArray(3).also {
            android.graphics.Color.colorToHSV(initialArgb, it)
        }
    }
    var hue by remember { mutableFloatStateOf(hsv[0]) }
    var saturation by remember { mutableFloatStateOf(hsv[1]) }
    var value by remember { mutableFloatStateOf(hsv[2]) }
    val picked = Color.hsv(hue, saturation, value)
    fun applyPicked(h: Float, s: Float, v: Float) {
        onApply("custom", Color.hsv(h, s, v).toArgb())
    }
    SdDialog(
        pal = pal,
        title = "自定义颜色",
        onDismiss = {
            onApply(initialId, initialArgb)
            onClose()
        },
        confirmLabel = "用这个颜色",
        dismissLabel = "取消",
        onConfirm = {
            applyPicked(hue, saturation, value)
            onClose()
        },
    ) {
        Column {
            Box(
                Modifier.fillMaxWidth().height(56.dp)
                    .clip(RoundedCornerShape(6.dp))
                    .background(picked)
            )
            Spacer(Modifier.height(16.dp))
            HsvSlider(pal, "色相", hue, 0f..360f) {
                hue = it
                applyPicked(it, saturation, value)
            }
            HsvSlider(pal, "鲜艳程度", saturation, 0f..1f) {
                saturation = it
                applyPicked(hue, it, value)
            }
            HsvSlider(pal, "明暗", value, 0.15f..1f) {
                value = it
                applyPicked(hue, saturation, it)
            }
            Text(
                "文字颜色会自动调到看得清，不用担心太浅。",
                color = pal.muted, fontSize = 13.sp,
            )
        }
    }
}

@Composable
private fun HsvSlider(
    pal: SdPalette,
    label: String,
    value: Float,
    range: ClosedFloatingPointRange<Float>,
    onChange: (Float) -> Unit,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = pal.text, fontSize = 14.sp)
        Spacer(Modifier.width(12.dp))
        Slider(
            value = value,
            onValueChange = onChange,
            valueRange = range,
            modifier = Modifier.weight(1f)
                .semantics { contentDescription = label },
            colors = SliderDefaults.colors(
                thumbColor = pal.accent,
                // 线条色作轨道在白卡上仅 2.6-3.1，改 accentText（≥4.7）；
                // 未选轨道用 controlBorder（对卡≥3.1），不用装饰边框色
                activeTrackColor = pal.accentText,
                inactiveTrackColor = pal.controlBorder,
            ),
        )
    }
}

@Composable
private fun SettingsSection(
    pal: SdPalette,
    title: String,
    bleedEnd: Boolean = false,
    content: @Composable () -> Unit,
) {
    // B 平铺分区：衬线大标题 + 内容直落画布，无卡底；
    // 右边距 24dp 在此补回，外观区色带出血除外
    Box(Modifier.padding(end = 24.dp)) { SdSectionTitle(title, pal) }
    Spacer(Modifier.height(8.dp))
    Column(
        Modifier.fillMaxWidth()
            .padding(end = if (bleedEnd) 0.dp else 24.dp)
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
