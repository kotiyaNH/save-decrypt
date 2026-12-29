package ci.kz.kotiya.savedecrypt

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.ui.graphics.graphicsLayer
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
import androidx.compose.ui.graphics.RectangleShape

// 外壳导航（方案 B）：手机单栏 + 贴底平铺底栏三页；平板左侧平铺栏。
// 手机绝不做多窗口，平板才多栏（队列/详情在解密模块右栏）。

/** 贴底底栏占高（内容滚动末尾留白口径，AppRoot 与验收共用）。 */
internal fun sdBottomInsetDp(
    tablet: Boolean,
    imeVisible: Boolean,
    landscape: Boolean,
    fontScale: Float,
): androidx.compose.ui.unit.Dp {
    if (tablet || imeVisible) return 0.dp
    val fontExtra = ((fontScale - 1f).coerceAtLeast(0f) * 80).dp
    return (if (landscape) 56.dp else 64.dp) + fontExtra
}

internal val SdTabs = listOf(
    "解密" to SdIcon.LOCK,
    "记录" to SdIcon.LIST,
    "设置" to SdIcon.SLIDERS,
)

/**
 * 手机底栏（B）：贴底平铺、顶部发丝线、选中短线标记，
 * 图标在上文字在下。保留玻璃模糊承载（overlay 采样真实
 * 内容），形态方角贴底，不做悬浮胶囊。
 */
@Composable
internal fun PhoneBottomNav(
    pal: SdPalette,
    tab: Int,
    compact: Boolean = false,
    onTabChange: (Int) -> Unit,
) {
    val reduced = rememberReducedMotion()
    GlassSurface(
        modifier = Modifier.fillMaxWidth()
            .heightIn(min = if (compact) 56.dp else 64.dp),
        shape = RectangleShape,
        emphasis = GlassEmphasis.Regular,
    ) {
        Column(
            Modifier.fillMaxWidth()
                // 贴底平铺近实底：玻璃模糊保留但不让滚动文字
                // 透到标签下打架（B 预览为实底）
                .background(pal.appBg.copy(alpha = 0.88f))
        ) {
            Box(Modifier.fillMaxWidth().height(1.dp).background(pal.border))
            Row(Modifier.fillMaxWidth()) {
                val haptics = LocalHapticFeedback.current
                SdTabs.forEachIndexed { i, (label, icon) ->
                    val sel = i == tab
                    val iconScale by animateFloatAsState(
                        if (sel) 1.12f else 1f,
                        sdSpringFloat(reduced), label = "tabIcon",
                    )
                    val fg by animateColorAsState(
                        if (sel) pal.text else pal.muted,
                        sdSpringColor(reduced), label = "tabFg",
                    )
                    val mark by animateColorAsState(
                        if (sel) pal.line else Color.Transparent,
                        sdSpringColor(reduced), label = "tabMark",
                    )
                    Column(
                        Modifier.weight(1f)
                            .heightIn(min = if (compact) 55.dp else 63.dp)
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
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        // 选中短线：贴发丝线下，弹簧渐显不硬切
                        Box(
                            Modifier.width(36.dp).height(3.dp)
                                .background(mark)
                        )
                        Spacer(Modifier.height(4.dp))
                        SdGlyph(
                            icon, fg,
                            Modifier.size(20.dp).graphicsLayer {
                                scaleX = iconScale
                                scaleY = iconScale
                            },
                        )
                        Text(
                            label, fontSize = 13.sp, color = fg,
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

/** 平板左侧导航栏（B）：平铺画布、右侧发丝线、选中短线，底部版本号。 */
@Composable
internal fun TabletRail(
    pal: SdPalette,
    tab: Int,
    appVersionText: String,
    onTabChange: (Int) -> Unit,
) {
    Row(
        Modifier.width(216.dp).fillMaxHeight().background(pal.appBg)
    ) {
        Column(
            Modifier.weight(1f).fillMaxHeight().padding(20.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                AppIconImage(36.dp, Modifier.size(36.dp))
                Spacer(Modifier.width(12.dp))
                Text(
                    "存档解密", color = pal.text, fontSize = 20.sp,
                    fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
                )
            }
            Spacer(Modifier.height(32.dp))
            SdTabs.forEachIndexed { index, (label, icon) ->
                val active = tab == index
                val reduced = rememberReducedMotion()
                val mark by animateColorAsState(
                    if (active) pal.line else Color.Transparent,
                    sdSpringColor(reduced), label = "railMark",
                )
                val iconScale by animateFloatAsState(
                    if (active) 1.1f else 1f, sdSpringFloat(reduced),
                    label = "railIcon",
                )
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 52.dp)
                        .semantics {
                            selected = active
                            contentDescription = label
                        }
                        .clickable(role = Role.Tab) { onTabChange(index) }
                        .padding(vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        Modifier.width(3.dp).height(28.dp)
                            .background(mark)
                    )
                    Spacer(Modifier.width(12.dp))
                    SdGlyph(
                        icon, if (active) pal.text else pal.muted,
                        Modifier.size(22.dp).graphicsLayer {
                            scaleX = iconScale
                            scaleY = iconScale
                        },
                    )
                    Spacer(Modifier.width(12.dp))
                    Text(
                        label, fontSize = 16.sp,
                        color = if (active) pal.text else pal.muted,
                        fontWeight = if (active) FontWeight.Bold
                        else FontWeight.Normal,
                    )
                }
                Spacer(Modifier.height(4.dp))
            }
            Spacer(Modifier.weight(1f))
            Text("v$appVersionText 安卓", color = pal.muted, fontSize = 13.sp)
        }
        Box(
            Modifier.width(1.dp).fillMaxHeight().background(pal.border)
        )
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
    // B：状态并入进度下一行平铺，不再悬浮胶囊。
    // 大字体三段自动换行不截断。
    FlowRow(
        Modifier.fillMaxWidth()
            .semantics {
                contentDescription = "$stateText，$queueText，$integrityText"
            }
            .padding(vertical = 2.dp),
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
