package ci.kz.kotiya.savedecrypt

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntOffset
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

/** 手机玻璃底栏：悬浮胶囊，选中底块弹簧滑动，只占自身高度不吞触摸。 */
@Composable
internal fun PhoneBottomNav(
    pal: SdPalette,
    tab: Int,
    compact: Boolean = false,
    onTabChange: (Int) -> Unit,
) {
    val reduced = rememberReducedMotion()
    // 横屏紧凑：胶囊 64→56、格高 56→48，给内容让高度
    val cellH = if (compact) 48.dp else 56.dp
    GlassSurface(
        modifier = Modifier.fillMaxWidth()
            .heightIn(min = if (compact) 56.dp else 64.dp)
            .shadow(12.dp, MochiCapsule),
        shape = MochiCapsule,
        emphasis = GlassEmphasis.Regular,
    ) {
        BoxWithConstraints(
            Modifier.fillMaxWidth().padding(4.dp),
        ) {
            val density = LocalDensity.current
            val cellW = (maxWidth - 8.dp) / SdTabs.size
            val pillX by androidx.compose.animation.core.animateIntOffsetAsState(
                targetValue = IntOffset(
                    with(density) { (cellW * tab + 4.dp * tab).roundToPx() }, 0,
                ),
                animationSpec = sdSpringOffset(reduced),
                label = "tabPill",
            )
            // 选中底块：弹簧滑到当前页，不硬切
            Box(
                Modifier.offset { pillX }
                    .width(cellW).heightIn(min = cellH)
                    .clip(MochiCapsule).background(pal.selBg)
            )
            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                val haptics = LocalHapticFeedback.current
                SdTabs.forEachIndexed { i, (label, icon) ->
                    val sel = i == tab
                    val iconScale by animateFloatAsState(
                        if (sel) 1.12f else 1f,
                        sdSpringFloat(reduced), label = "tabIcon",
                    )
                    val fg by animateColorAsState(
                        if (sel) pal.accentText else pal.muted,
                        sdSpringColor(reduced), label = "tabFg",
                    )
                    Row(
                        Modifier.weight(1f).heightIn(min = cellH)
                            .clip(MochiCapsule)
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
                            icon, fg,
                            Modifier.size(20.dp).graphicsLayer {
                                scaleX = iconScale
                                scaleY = iconScale
                            },
                        )
                        Spacer(Modifier.width(4.dp))
                        Text(
                            label, fontSize = 14.sp,
                            color = if (sel) pal.accentText else pal.text,
                            fontWeight = if (sel) FontWeight.Bold
                            else FontWeight.Normal,
                            maxLines = 1, overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}

/** 平板左侧导航栏：玻璃面（overlay 层采样内容模糊）+ 选中底，底部版本号。 */
@Composable
internal fun TabletRail(
    pal: SdPalette,
    tab: Int,
    appVersionText: String,
    onTabChange: (Int) -> Unit,
) {
    GlassSurface(
        modifier = Modifier.width(216.dp).fillMaxHeight()
            .shadow(12.dp, MochiRoundedRectangle(24.dp)),
        shape = MochiRoundedRectangle(24.dp),
        emphasis = GlassEmphasis.Regular,
    ) {
    Column(
        Modifier.fillMaxHeight().padding(16.dp)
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
            val reduced = rememberReducedMotion()
            val bg by animateColorAsState(
                if (active) pal.selBg else Color.Transparent,
                sdSpringColor(reduced), label = "railBg",
            )
            val iconScale by animateFloatAsState(
                if (active) 1.1f else 1f, sdSpringFloat(reduced),
                label = "railIcon",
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
                    Modifier.size(22.dp).graphicsLayer {
                        scaleX = iconScale
                        scaleY = iconScale
                    },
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
}

/** 状态行：就绪/忙碌 · 队列计数 · 选中项检测结论，文案按真实队列推导。 */
@Composable
@OptIn(ExperimentalLayoutApi::class)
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
    // 实底胶囊承载：此前无底悬浮压滚动内容，文字互相打架
    // （night207 真问题 1）。大字体三段自动换行不截断。
    FlowRow(
        Modifier.fillMaxWidth()
            .shadow(6.dp, MochiCapsule)
            .clip(MochiCapsule)
            .background(pal.panelBg)
            .border(1.dp, pal.border, MochiCapsule)
            .semantics {
                contentDescription = "$stateText，$queueText，$integrityText"
            }
            .padding(horizontal = 12.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        AnimatedContent(
            targetState = stateText,
            transitionSpec = { fadeIn(tween(180)) togetherWith fadeOut(tween(140)) },
            label = "statusText",
        ) { text ->
            Text(
                text, color = pal.text, fontSize = 13.sp,
                fontWeight = FontWeight.Bold, maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Text(
            queueText, color = pal.muted, fontSize = 12.sp, maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            integrityText, color = integrityColor, fontSize = 12.sp,
            fontWeight = FontWeight.Bold, maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
