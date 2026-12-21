package ci.kz.kotiya.savedecrypt

import android.provider.Settings
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.cos
import kotlin.math.sin
import kotlin.random.Random

/**
 * 开屏照 iOS 时序：草方块图标放大定格 → 方块上移、白锁飞右上、
 * 70 颗祖母绿颗粒散开 → 模糊淡出进主页，全程约 2.2 秒。
 * 系统动画缩放关掉（减弱动态效果）时直接跳过。
 */
@Composable
fun SplashOverlay(onDone: () -> Unit) {
    val context = LocalContext.current
    val animatorScale = remember {
        try {
            Settings.Global.getFloat(
                context.contentResolver,
                Settings.Global.ANIMATOR_DURATION_SCALE, 1f,
            )
        } catch (_: Exception) {
            1f
        }
    }
    val iconScale = remember { Animatable(0.6f) }
    val split = remember { Animatable(0f) }
    val fade = remember { Animatable(1f) }
    val particles = remember {
        val random = Random(42)
        List(70) {
            Triple(
                random.nextFloat() * 360f,
                0.35f + random.nextFloat() * 0.85f,
                3f + random.nextFloat() * 7f,
            )
        }
    }

    LaunchedEffect(Unit) {
        if (animatorScale == 0f) {
            onDone()
            return@LaunchedEffect
        }
        iconScale.animateTo(1f, tween(650))
        delay(350)
        launch { split.animateTo(1f, tween(750)) }
        delay(800)
        fade.animateTo(0f, tween(420))
        onDone()
    }

    BoxWithConstraints(
        Modifier
            .fillMaxSize()
            // 开屏期间吞掉触摸，不能隔着开屏盲点下层
            .pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) {
                        awaitPointerEvent().changes.forEach { it.consume() }
                    }
                }
            }
            .background(Bg)
            .alpha(fade.value)
            .blur(((1f - fade.value) * 18f).dp),
        contentAlignment = Alignment.Center,
    ) {
        // 图标尺寸按窗口短边走，小窗口/分屏不溢出
        val iconSize = (minOf(maxWidth, maxHeight) * 0.82f)
            .coerceAtMost(320.dp)
        Canvas(Modifier.fillMaxSize()) {
            val center = Offset(size.width / 2f, size.height / 2f)
            val spread = split.value
            if (spread > 0f) {
                for ((angleDeg, distance, radius) in particles) {
                    val angle = Math.toRadians(angleDeg.toDouble())
                    val dist = distance * spread * size.minDimension * 0.42f
                    val radiusPx = radius.dp.toPx()
                    drawRect(
                        color = Emerald.copy(alpha = (1f - spread) * 0.9f),
                        topLeft = Offset(
                            center.x + (cos(angle) * dist).toFloat() - radiusPx / 2f,
                            center.y + (sin(angle) * dist).toFloat() - radiusPx / 2f,
                        ),
                        size = androidx.compose.ui.geometry.Size(radiusPx, radiusPx),
                    )
                }
            }
        }
        // 草方块层：放大定格后上移
        Image(
            painter = painterResource(R.drawable.ic_grass_layer),
            contentDescription = null,
            modifier = Modifier
                .size(iconSize)
                .graphicsLayer {
                    scaleX = iconScale.value
                    scaleY = iconScale.value
                    // 位移按 dp 换算，不同密度下视觉距离一致
                    translationY = -split.value * 90.dp.toPx()
                },
        )
        // 白锁层：飞向右上并缩小
        Image(
            painter = painterResource(R.drawable.ic_lock_layer),
            contentDescription = null,
            modifier = Modifier
                .size(iconSize)
                .graphicsLayer {
                    val s = iconScale.value * (1f - split.value * 0.35f)
                    scaleX = s
                    scaleY = s
                    translationX = split.value * 130.dp.toPx()
                    translationY = -split.value * 150.dp.toPx()
                },
        )
    }
}
