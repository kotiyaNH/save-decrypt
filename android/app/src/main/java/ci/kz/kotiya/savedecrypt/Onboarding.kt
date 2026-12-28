package ci.kz.kotiya.savedecrypt

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeContent
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ui.feice.mochi.shape.MochiCapsule

/**
 * 开屏引导三帧功能叙事：选网易存档 → 先扫描再检测损坏 →
 * 解密完成分享 .mcworld。首次只看一遍，设置可重看，绝不每次放。
 * 橙线钥匙齿线完全动态游荡只在这里，内容页停常驻线。
 */
@Composable
internal fun OnboardingOverlay(
    dark: Boolean,
    pal: SdPalette,
    onDone: () -> Unit,
) {
    var frame by remember { mutableIntStateOf(0) }
    BackHandler { onDone() }
    Box(
        Modifier.fillMaxSize()
            .background(if (dark) SdOrange.WarmBlack else SdOrange.Cream)
            .windowInsetsPadding(WindowInsets.safeContent)
    ) {
        KeyToothLines(dark, pal, dynamic = true)
        Column(
            Modifier.align(Alignment.Center)
                .widthIn(max = 560.dp)
                .fillMaxWidth().fillMaxHeight()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 24.dp),
            verticalArrangement = Arrangement.Center,
        ) {
            val reduced = rememberReducedMotion()
            AnimatedContent(
                targetState = frame,
                transitionSpec = {
                    if (reduced) {
                        fadeIn(tween(160)) togetherWith fadeOut(tween(140))
                    } else {
                        val dir = if (targetState > initialState) 1 else -1
                        (slideInHorizontally(sdSpringOffset(false)) {
                            dir * it / 3
                        } + fadeIn(tween(200))) togetherWith
                            (slideOutHorizontally(sdSpringOffset(false)) {
                                -dir * it / 3
                            } + fadeOut(tween(160)))
                    }
                },
                label = "onboardingFrame",
            ) { currentFrame ->
            Column {
            when (currentFrame) {
                0 -> {
                    Text(
                        "存档解密", fontFamily = SdOrange.Serif,
                        fontSize = 40.sp, fontWeight = FontWeight.Bold,
                        color = pal.text, modifier = Modifier.sdRise(0),
                    )
                    Spacer(Modifier.height(16.dp))
                    KeyToothMark(pal, Modifier.sdRise(1))
                    Spacer(Modifier.height(24.dp))
                    Text(
                        "选一份网易存档", fontFamily = SdOrange.Serif,
                        fontSize = 24.sp, fontWeight = FontWeight.Bold,
                        color = pal.text, modifier = Modifier.sdRise(2),
                    )
                    Spacer(Modifier.height(12.dp))
                    Text(
                        "从文件管理器选 .zip / .mcworld，可多选批量排队；" +
                            "也能从分享菜单直接发送进来。原存档不动，全程在本机处理。",
                        color = pal.muted, fontSize = 14.sp, lineHeight = 22.sp,
                        modifier = Modifier.sdRise(3),
                    )
                }
                1 -> {
                    Text(
                        "先扫描，再检测损坏", fontFamily = SdOrange.Serif,
                        fontSize = 32.sp, fontWeight = FontWeight.Bold,
                        color = pal.text, modifier = Modifier.sdRise(0),
                    )
                    Spacer(Modifier.height(16.dp))
                    KeyToothMark(pal, Modifier.sdRise(1))
                    Spacer(Modifier.height(24.dp))
                    Text(
                        "加密扫描数清加密、旧版加密与明文，密钥自动反推；" +
                            "完整性检查逐项看文件头、中央目录、CRC 与 db 结构，" +
                            "只读检测，不修改原文件。",
                        color = pal.muted, fontSize = 14.sp, lineHeight = 22.sp,
                        modifier = Modifier.sdRise(2),
                    )
                }
                else -> {
                    Text(
                        "解密完成，分享 .mcworld", fontFamily = SdOrange.Serif,
                        fontSize = 32.sp, fontWeight = FontWeight.Bold,
                        color = pal.text, modifier = Modifier.sdRise(0),
                    )
                    Spacer(Modifier.height(16.dp))
                    KeyToothMark(pal, Modifier.sdRise(1))
                    Spacer(Modifier.height(24.dp))
                    Text(
                        "结果可保存到指定位置，也可分享导入国际版；" +
                            "反过来能加密回网易格式。记录里随时再分享、再保存。",
                        color = pal.muted, fontSize = 14.sp, lineHeight = 22.sp,
                        modifier = Modifier.sdRise(2),
                    )
                    Spacer(Modifier.height(12.dp))
                    Text(
                        "设置里可重看引导",
                        color = pal.accentText, fontSize = 13.sp,
                        modifier = Modifier.sdRise(3),
                    )
                }
            }
            }
            }
            Spacer(Modifier.height(32.dp))
            // 细线进度 + 帧号（不用圆点）
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier.weight(1f).height(2.dp).background(pal.border)
                ) {
                    val progress by animateFloatAsState(
                        (frame + 1) / 3f, sdSpringFloat(reduced),
                        label = "onboardingProgress",
                    )
                    Box(
                        Modifier.fillMaxWidth(progress.coerceIn(0f, 1f))
                            .height(2.dp).background(pal.accent)
                    )
                }
                Spacer(Modifier.width(12.dp))
                Text("${frame + 1}/3", color = pal.muted, fontSize = 13.sp)
            }
            Spacer(Modifier.height(16.dp))
            SdPrimaryButton(
                if (frame < 2) "继续" else "开始使用",
                modifier = Modifier.fillMaxWidth(),
            ) {
                if (frame < 2) frame++ else onDone()
            }
            if (frame < 2) {
                Spacer(Modifier.height(8.dp))
                Box(
                    Modifier.fillMaxWidth().heightIn(min = 48.dp)
                        .clip(MochiCapsule)
                        .clickable(role = Role.Button) { onDone() },
                    contentAlignment = Alignment.Center,
                ) {
                    Text("跳过", fontSize = 14.sp, color = pal.muted)
                }
            }
        }
    }
}
