package ci.kz.kotiya.savedecrypt

import androidx.compose.animation.core.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ci.kz.kotiya.savedecrypt.engine.SaveDecryptEngine
import io.github.neoruaa.glasmio.glass.GlassEmphasis
import io.github.neoruaa.glasmio.glass.GlassSurface
import ui.feice.mochi.shape.MochiCapsule
import ui.feice.mochi.shape.MochiRoundedRectangle

// 外壳导航：手机单栏 + 玻璃底栏三页；平板左侧导航栏。
// 手机绝不做多窗口，平板才多栏（队列/详情在解密模块右栏）。

internal val SdTabs = listOf(
    "解密" to SdIcon.LOCK,
    "记录" to SdIcon.LIST,
    "设置" to SdIcon.SLIDERS,
)

/** 手机玻璃底栏：只占自身高度，不吞顶部触摸。 */
@Composable
internal fun PhoneBottomNav(
    pal: SdPalette,
    tab: Int,
    onTabChange: (Int) -> Unit,
) {
    GlassSurface(
        modifier = Modifier.fillMaxWidth().heightIn(min = 64.dp),
        shape = MochiCapsule,
        emphasis = GlassEmphasis.Regular,
    ) {
        Row(
            Modifier.fillMaxWidth().padding(4.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            val haptics = LocalHapticFeedback.current
            SdTabs.forEachIndexed { i, (label, icon) ->
                val sel = i == tab
                val tabBg by animateColorAsState(
                    if (sel) pal.selBg else Color.Transparent, label = "tabBg",
                )
                Row(
                    Modifier.weight(1f).heightIn(min = 52.dp)
                        .clip(MochiCapsule).background(tabBg)
                        .semantics {
                            selected = sel
                            contentDescription = label
                        }
                        .clickable(role = Role.Tab) {
                            onTabChange(i)
                            haptics.performHapticFeedback(
                                HapticFeedbackType.TextHandleMove
                            )
                        },
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    SdGlyph(
                        icon,
                        if (sel) pal.accentText else pal.muted,
                        Modifier.size(20.dp),
                    )
                    Spacer(Modifier.width(4.dp))
                    Text(
                        label, fontSize = 14.sp,
                        color = if (sel) pal.accentText else pal.text,
                        fontWeight = if (sel) FontWeight.Bold else FontWeight.Normal,
                    )
                }
            }
        }
    }
}

/** 平板左侧导航栏：实色面 + 选中橙底，底部版本号。 */
@Composable
internal fun TabletRail(
    pal: SdPalette,
    tab: Int,
    appVersionText: String,
    onTabChange: (Int) -> Unit,
) {
    Column(
        Modifier.width(216.dp).fillMaxHeight()
            .clip(MochiRoundedRectangle(24.dp))
            .background(pal.panelBg)
            .padding(16.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            AppIconImage(36.dp, Modifier.size(36.dp))
            Spacer(Modifier.width(12.dp))
            Text(
                "存档解密", color = pal.text, fontSize = 20.sp,
                fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
            )
        }
        Spacer(Modifier.height(12.dp))
        KeyToothMark(pal)
        Spacer(Modifier.height(20.dp))
        SdTabs.forEachIndexed { index, (label, icon) ->
            val active = tab == index
            val bg by animateColorAsState(
                if (active) pal.selBg else Color.Transparent, label = "railBg",
            )
            Row(
                Modifier.fillMaxWidth().heightIn(min = 52.dp)
                    .clip(MochiRoundedRectangle(16.dp)).background(bg)
                    .semantics {
                        selected = active
                        contentDescription = label
                    }
                    .clickable(role = Role.Tab) { onTabChange(index) }
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SdGlyph(
                    icon, if (active) pal.accentText else pal.muted,
                    Modifier.size(22.dp),
                )
                Spacer(Modifier.width(12.dp))
                Text(
                    label, fontSize = 16.sp,
                    color = if (active) pal.accentText else pal.text,
                    fontWeight = FontWeight.Bold,
                )
            }
            Spacer(Modifier.height(8.dp))
        }
        Spacer(Modifier.weight(1f))
        Text("v$appVersionText 安卓", color = pal.muted, fontSize = 13.sp)
    }
}

/** 状态行：就绪/忙碌 · 队列计数 · 选中项检测结论，文案按真实队列推导。 */
@Composable
internal fun StatusLine(
    pal: SdPalette,
    queue: List<QueueItem>,
    selected: QueueItem?,
    encryptMode: Boolean,
    processing: Boolean,
    picking: Boolean,
    cleaning: Boolean,
    progressFraction: Float,
    progressStage: String,
    autoIntegrityCheck: Boolean,
) {
    val scanning = queue.any { !it.scanned }
    val checking = queue.any { it.integrityChecking }
    val done = queue.count { it.state == ItemState.DONE }
    val waiting = queue.count { it.state == ItemState.WAITING }
    val stateText = when {
        processing -> {
            val pct = (progressFraction.coerceIn(0f, 1f) * 100).toInt()
            if (progressStage.isEmpty()) "处理中 $pct%"
            else "处理中 $pct% · $progressStage"
        }
        picking -> "正在读取存档…"
        cleaning -> "正在清理…"
        checking -> "正在检测存档是否损坏…"
        scanning -> "正在扫描存档…"
        queue.isEmpty() -> "就绪 · 等待选择存档"
        done > 0 && waiting == 0 -> "就绪 · 处理完成"
        else -> if (encryptMode) "就绪 · 可以加密" else "就绪 · 可以解密"
    }
    val queueText = if (queue.isEmpty()) "队列空"
    else "队列 ${queue.size} · 完成 $done · 待处理 $waiting"
    val report = selected?.integrity
    val integrityText = when {
        selected == null -> "检测：未选存档"
        selected.integrityChecking -> "检测：进行中…"
        report != null -> "检测：${report.verdictTitle}"
        !autoIntegrityCheck -> "检测：自动已关"
        else -> "检测：未检测"
    }
    val integrityColor = when {
        selected?.integrityChecking == true -> pal.warnText
        report == null -> pal.muted
        report.verdict == SaveDecryptEngine.Verdict.OK_DECRYPTABLE ||
            report.verdict == SaveDecryptEngine.Verdict.PLAIN -> pal.success
        report.verdict == SaveDecryptEngine.Verdict.OLD_ENCRYPTED -> pal.warnText
        else -> pal.danger
    }
    Row(
        Modifier.fillMaxWidth()
            .semantics {
                contentDescription = "$stateText，$queueText，$integrityText"
            }
            .padding(horizontal = 4.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            stateText, color = pal.text, fontSize = 13.sp,
            fontWeight = FontWeight.Bold, maxLines = 1,
            overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1.2f),
        )
        Text(
            queueText, color = pal.muted, fontSize = 12.sp, maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = 8.dp),
        )
        Text(
            integrityText, color = integrityColor, fontSize = 12.sp,
            fontWeight = FontWeight.Bold, maxLines = 1,
            overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
        )
    }
}
