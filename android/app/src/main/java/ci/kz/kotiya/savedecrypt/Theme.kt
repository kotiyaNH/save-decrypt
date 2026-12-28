package ci.kz.kotiya.savedecrypt

import android.provider.Settings
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import io.github.neoruaa.glasmio.glass.GlassEmphasis
import io.github.neoruaa.glasmio.ui.GlasmioButton
import io.github.neoruaa.glasmio.ui.GlasmioButtonSize
import io.github.neoruaa.glasmio.ui.GlasmioSegmentedControl
import io.github.neoruaa.glasmio.ui.GlasmioSwitch
import ui.feice.mochi.basic.MochiSurface
import ui.feice.mochi.shape.MochiCapsule
import ui.feice.mochi.shape.MochiRoundedRectangle
import kotlinx.coroutines.delay
import kotlin.math.sin

// 橙线钥匙齿线主题层：Mochi 管正文实色卡/列表/G2 圆角，
// Glasmio 管玻璃按钮/底栏/分段/开关。内容页实底，玻璃只给承载层。

/** 手机悬浮底栏占高：页面滚动内容全幅滚到胶囊底下（玻璃才有内容可模糊），
 *  滚动末尾用此值留白保证最后一项能滚出胶囊上方。平板为 0。 */
internal val LocalSdBottomInset = compositionLocalOf { 0.dp }

internal object SdOrange {
    val Line = Color(0xFFD97757)
    val LineSoft = Color(0xFFE8A87C)
    // Deep 白字对比 4.948（≥4.8）；DeepText 对纸/卡/选中/芯片合成底均≥4.7
    val Deep = Color(0xFFB5532E)
    val DeepText = Color(0xFF9C4525)
    val Cream = Color(0xFFFAF9F5)
    val WarmBlack = Color(0xFF1C1917)
    val Serif = FontFamily.Serif
}


/** 外观颜色：一套线条色 + 派生的深色/文字色。默认陶土橙保留原值不漂移。 */
internal class SdAccent(
    val id: String,
    val name: String,
    val line: Color,
    val deep: Color,
    val textLight: Color,
    val textDark: Color,
    val selLight: Color,
    val selDark: Color,
)

private fun sdBlend(a: Color, b: Color, k: Float): Color = Color(
    red = a.red + (b.red - a.red) * k,
    green = a.green + (b.green - a.green) * k,
    blue = a.blue + (b.blue - a.blue) * k,
)

private fun sdLuminance(c: Color): Double {
    fun f(v: Float): Double {
        val x = v.toDouble()
        return if (x <= 0.04045) x / 12.92
        else Math.pow((x + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * f(c.red) + 0.7152 * f(c.green) + 0.0722 * f(c.blue)
}

private fun sdContrast(a: Color, b: Color): Double {
    val la = sdLuminance(a)
    val lb = sdLuminance(b)
    return (maxOf(la, lb) + 0.05) / (minOf(la, lb) + 0.05)
}

/** HSL 明度平移，保色相不混灰。 */
private fun sdShiftLightness(c: Color, dl: Float): Color {
    val max = maxOf(c.red, c.green, c.blue)
    val min = minOf(c.red, c.green, c.blue)
    val l = (max + min) / 2f
    val d = max - min
    val sat = if (d == 0f) 0f
    else if (l > 0.5f) d / (2f - max - min) else d / (max + min)
    val hue = when {
        d == 0f -> 0f
        max == c.red -> ((c.green - c.blue) / d) % 6f
        max == c.green -> (c.blue - c.red) / d + 2f
        else -> (c.red - c.green) / d + 4f
    } * 60f
    val hueNorm = ((hue % 360f) + 360f) % 360f
    val nl = (l + dl).coerceIn(0f, 1f)
    val chroma = (1f - kotlin.math.abs(2f * nl - 1f)) * sat
    val x = chroma * (1f - kotlin.math.abs((hueNorm / 60f) % 2f - 1f))
    val m = nl - chroma / 2f
    val (r, g, b) = when {
        hueNorm < 60f -> Triple(chroma, x, 0f)
        hueNorm < 120f -> Triple(x, chroma, 0f)
        hueNorm < 180f -> Triple(0f, chroma, x)
        hueNorm < 240f -> Triple(0f, x, chroma)
        hueNorm < 300f -> Triple(x, 0f, chroma)
        else -> Triple(chroma, 0f, x)
    }
    return Color(r + m, g + m, b + m)
}

/**
 * 芯片合成底：SdChip 文字色 alpha 0.14 叠在承载底上。
 * 承载底取白卡/奶油纸（浅）与深卡/暖黑（深），外加内容行
 * raisedBg 半透明叠卡的合成底（芯片实际落点，取差者兜底）。
 */
private fun sdChipBg(text: Color, under: Color): Color =
    sdBlend(under, text, 0.14f)

/**
 * 由线条色派生整套：deep 白字对比≥4.8（与 iOS 同口径，不贴 4.5 线）；
 * textLight 对奶油纸/白卡/浅选中底/芯片合成底、textDark 对
 * 暖黑/深卡/深选中底/芯片合成底均≥4.7（不四舍五入）。
 */
internal fun sdDeriveAccent(id: String, name: String, line: Color): SdAccent {
    val selLight = sdBlend(line, SdOrange.Cream, 0.82f)
    val selDark = sdBlend(line, SdOrange.WarmBlack, 0.78f)
    // 内容行底：raisedBg alpha 0.45 叠卡（ContentRow 实际承载面）
    val rowLight = sdBlend(Color.White, Color(0xFFF3E7D8), 0.45f)
    val rowDark = sdBlend(Color(0xFF292524), Color(0xFF332C27), 0.45f)
    var deep = line
    while (sdContrast(Color.White, deep) < 4.8) {
        deep = sdShiftLightness(deep, -0.01f)
    }
    var textLight = line
    while (minOf(
            sdContrast(textLight, SdOrange.Cream),
            sdContrast(textLight, Color.White),
            sdContrast(textLight, selLight),
            sdContrast(textLight, sdChipBg(textLight, Color.White)),
            sdContrast(textLight, sdChipBg(textLight, SdOrange.Cream)),
            sdContrast(textLight, sdChipBg(textLight, rowLight)),
        ) < 4.7
    ) {
        textLight = sdShiftLightness(textLight, -0.01f)
    }
    var textDark = line
    while (minOf(
            sdContrast(textDark, SdOrange.WarmBlack),
            sdContrast(textDark, Color(0xFF292524)),
            sdContrast(textDark, selDark),
            sdContrast(textDark, sdChipBg(textDark, Color(0xFF292524))),
            sdContrast(textDark, sdChipBg(textDark, SdOrange.WarmBlack)),
            sdContrast(textDark, sdChipBg(textDark, rowDark)),
        ) < 4.7
    ) {
        textDark = sdShiftLightness(textDark, 0.01f)
    }
    return SdAccent(id, name, line, deep, textLight, textDark, selLight, selDark)
}

/** 色块上的勾选标记色：白/深字取对比高者（浅色线条色上白勾仅 2.6-3.1）。 */
internal fun sdOnColor(bg: Color): Color =
    if (sdContrast(Color.White, bg) >= sdContrast(Color(0xFF292524), bg)) {
        Color.White
    } else {
        Color(0xFF292524)
    }

/** 预设：默认陶土橙 + 五套莫奈色（线条色双端同口径）。 */
internal val sdAccentPresets: List<SdAccent> = listOf(
    SdAccent(
        "terracotta", "陶土橙", SdOrange.Line, SdOrange.Deep,
        SdOrange.DeepText, Color(0xFFF0B48E),
        Color(0xFFF7E3D3), Color(0xFF4A2E20),
    ),
    sdDeriveAccent("waterlily", "睡莲蓝紫", Color(0xFF7A7FC4)),
    sdDeriveAccent("mistgreen", "雾绿", Color(0xFF6FA287)),
    sdDeriveAccent("sunsetgold", "落日金", Color(0xFFC9973F)),
    sdDeriveAccent("sakura", "樱粉", Color(0xFFC97B8E)),
    sdDeriveAccent("nightblue", "夜蓝", Color(0xFF4A6FA5)),
)

internal fun sdAccentById(id: String?, customArgb: Int): SdAccent =
    if (id == "custom") sdDeriveAccent("custom", "自定义", Color(customArgb))
    else sdAccentPresets.firstOrNull { it.id == id } ?: sdAccentPresets[0]

internal class SdPalette(
    val appBg: Color,
    val panelBg: Color,
    val raisedBg: Color,
    val border: Color,
    val text: Color,
    val muted: Color,
    val accent: Color,
    val accentText: Color,
    val line: Color,
    val lineSoft: Color,
    val selBg: Color,
    val inputBg: Color,
    val warnBg: Color,
    val warnText: Color,
    val danger: Color,
    val success: Color,
    val controlBorder: Color,
)

internal fun sdPalette(
    dark: Boolean,
    accent: SdAccent = sdAccentPresets[0],
): SdPalette = if (dark) SdPalette(
    appBg = SdOrange.WarmBlack,
    panelBg = Color(0xFF292524),
    raisedBg = Color(0xFF332C27),
    border = Color(0xFF453C35),
    text = Color(0xFFF5F0E8),
    muted = Color(0xFFB8A99A),
    accent = accent.deep,
    accentText = accent.textDark,
    line = accent.line,
    lineSoft = if (accent.id == "terracotta") Color(0xFFC97B54)
    else sdBlend(accent.line, Color.White, 0.18f),
    selBg = accent.selDark,
    inputBg = Color(0xFF332C27),
    warnBg = Color(0xFF4A3A12),
    warnText = Color(0xFFF2D38A),
    danger = Color(0xFFFF8A80),
    success = Color(0xFF7FD1AE),
    controlBorder = Color(0xFF8A7A6B),
) else SdPalette(
    appBg = SdOrange.Cream,
    panelBg = Color(0xFFFFFFFF),
    raisedBg = Color(0xFFF3E7D8),
    border = Color(0xFFE3D9CB),
    text = Color(0xFF292524),
    muted = Color(0xFF6B5D52),
    accent = accent.deep,
    accentText = accent.textLight,
    line = accent.line,
    lineSoft = if (accent.id == "terracotta") SdOrange.LineSoft
    else sdBlend(accent.line, Color.White, 0.35f),
    selBg = accent.selLight,
    inputBg = Color(0xFFF6F1E8),
    warnBg = Color(0xFFFDF3D6),
    warnText = Color(0xFF7A4D00),
    // danger 压深至芯片合成底（奶油/行底）≥4.7，原 B03A2E 仅 4.63/4.49
    danger = Color(0xFFA8372C),
    success = Color(0xFF1E6B4F),
    controlBorder = if (accent.id == "terracotta") Color(0xFFC97B54)
    else sdBlend(accent.line, Color.Black, 0.12f),
)

@Composable
internal fun rememberReducedMotion(): Boolean {
    val ctx = LocalContext.current
    return try {
        Settings.Global.getFloat(
            ctx.contentResolver,
            Settings.Global.ANIMATOR_DURATION_SCALE, 1f,
        ) == 0f
    } catch (_: Exception) {
        false
    }
}

/**
 * 弹簧动画口径（kotiya 2026-12-28：页面要有弹簧动画）：
 * dampingRatio 0.8 轻微过冲、stiffness 中等，手感自然不僵硬；
 * 减少动态开启时一律降级为短淡入，不位移不缩放。
 */
internal const val SD_SPRING_DAMPING = 0.8f
internal const val SD_SPRING_STIFFNESS = 500f

internal fun sdSpringFloat(reduced: Boolean): FiniteAnimationSpec<Float> =
    if (reduced) tween(160) else spring<Float>(
        dampingRatio = SD_SPRING_DAMPING, stiffness = SD_SPRING_STIFFNESS,
    )

internal fun sdSpringOffset(reduced: Boolean): FiniteAnimationSpec<IntOffset> =
    if (reduced) tween(160) else spring<IntOffset>(
        dampingRatio = SD_SPRING_DAMPING, stiffness = SD_SPRING_STIFFNESS,
    )

internal fun sdSpringColor(reduced: Boolean): FiniteAnimationSpec<Color> =
    if (reduced) tween(160) else spring<Color>(
        dampingRatio = SD_SPRING_DAMPING, stiffness = SD_SPRING_STIFFNESS,
    )

/**
 * 列表/卡片逐项弹簧浮现：错峰上移+淡入（stagger）。
 * 每次进入组合播一次；减少动态直接显示。
 */
@Composable
internal fun Modifier.sdStagger(index: Int): Modifier {
    val reduced = rememberReducedMotion()
    val progress = remember { Animatable(if (reduced) 1f else 0f) }
    LaunchedEffect(Unit) {
        if (!reduced) {
            delay((index.coerceAtMost(8)) * 45L)
            progress.animateTo(
                1f,
                spring(
                    dampingRatio = SD_SPRING_DAMPING,
                    stiffness = SD_SPRING_STIFFNESS,
                ),
            )
        }
    }
    return this.graphicsLayer {
        alpha = progress.value.coerceIn(0f, 1f)
        translationY = (1f - progress.value) * 28f
    }
}

/** 兼容旧调用：首屏逐项浮现同 sdStagger。 */
@Composable
internal fun Modifier.sdRise(index: Int): Modifier = sdStagger(index)

/** 卡片展开/收起：弹簧高度+淡入，减少动态只淡入。 */
@Composable
internal fun SdExpand(
    visible: Boolean,
    content: @Composable () -> Unit,
) {
    val reduced = rememberReducedMotion()
    AnimatedVisibility(
        visible = visible,
        enter = if (reduced) fadeIn(tween(160))
        else expandVertically(
            spring(
                dampingRatio = SD_SPRING_DAMPING,
                stiffness = SD_SPRING_STIFFNESS,
            )
        ) + fadeIn(tween(180)),
        exit = if (reduced) fadeOut(tween(140))
        else shrinkVertically(
            spring(
                dampingRatio = 0.9f, stiffness = SD_SPRING_STIFFNESS,
            )
        ) + fadeOut(tween(140)),
    ) { content() }
}

/**
 * 钥匙齿线：橙线带齿形穿过画面，线即钥匙轨迹。
 * dynamic=true 只用于开屏引导（多线完全动态游荡、横穿打圈）；
 * 内容页只用静态小段作点缀。无圆点、线头平切，不吞触摸。
 */
@Composable
internal fun KeyToothLines(
    dark: Boolean,
    pal: SdPalette,
    modifier: Modifier = Modifier,
    dynamic: Boolean = false,
) {
    val reduced = rememberReducedMotion()
    var phase by remember { mutableStateOf(1.7f) }
    LaunchedEffect(dynamic, reduced) {
        if (dynamic && !reduced) {
            // 封 30fps：帧间隔不足 33ms 不推进相位（不重组重绘），
            // 与 iOS TimelineView 1/30 同口径；减少动态时整段不跑。
            var last = withFrameMillis { it }
            while (true) {
                // 先睡满一帧再等 vsync：唤醒 30 次/秒而非每帧 120 次
                delay(33L)
                val now = withFrameMillis { it }
                phase += (now - last) / 24000f * (Math.PI * 2).toFloat()
                last = now
            }
        }
    }
    Canvas(modifier.fillMaxSize()) {
        val w = size.width
        val h = size.height
        // 两根线：粗线带钥匙齿，细线陪跑；控制点李萨如游走
        val specs = listOf(
            Triple(3f, 0.95f, 0f),
            Triple(1.6f, 0.7f, 2.3f),
        )
        specs.forEachIndexed { lineIndex, (widthDp, alpha, seed) ->
            val speed = if (lineIndex == 0) 1f else 1.37f
            val t = phase * speed + seed
            val pts = Array(9) { i ->
                val fi = i / 8f
                val bx = fi
                val by = 0.14f + fi * 0.72f
                val x = bx + 0.42f * sin(t * 1.31f + i * 1.93f) *
                    sin(t * 0.47f + i * 0.71f)
                val y = by + 0.32f * sin(t * 1.73f + i * 2.41f) *
                    sin(t * 0.59f + i * 1.13f)
                Offset(x * w, y * h)
            }
            val path = Path()
            path.moveTo(pts[0].x, pts[0].y)
            for (i in 1 until pts.size) {
                val prev = pts[i - 1]
                val cur = pts[i]
                val mid = Offset((prev.x + cur.x) / 2f, (prev.y + cur.y) / 2f)
                path.quadraticBezierTo(prev.x, prev.y, mid.x, mid.y)
            }
            path.lineTo(pts.last().x, pts.last().y)
            val color = if (lineIndex == 0) pal.line else pal.lineSoft
            drawPath(
                path, color = color,
                style = Stroke(width = widthDp.dp.toPx(), cap = StrokeCap.Butt),
                alpha = alpha,
            )
            // 钥匙齿：沿粗线下折三段短齿，齿形朝下
            if (lineIndex == 0) {
                listOf(2, 4, 6).forEach { i ->
                    val p = pts[i]
                    val tooth = 26.dp.toPx()
                    val toothPath = Path().apply {
                        moveTo(p.x, p.y)
                        lineTo(p.x, p.y + tooth)
                        lineTo(p.x + tooth * 0.55f, p.y + tooth)
                    }
                    drawPath(
                        toothPath, color = pal.line,
                        style = Stroke(
                            width = widthDp.dp.toPx(), cap = StrokeCap.Butt,
                        ),
                        alpha = alpha,
                    )
                }
            }
        }
    }
}

/** 静态钥匙齿小段：内容页点缀，穿过标题下方，不常驻动画。 */
@Composable
internal fun KeyToothMark(pal: SdPalette, modifier: Modifier = Modifier) {
    Canvas(modifier.fillMaxWidth().height(16.dp)) {
        val y = size.height / 2f
        val w = size.width
        val path = Path().apply {
            moveTo(0f, y)
            lineTo(w * 0.42f, y)
            lineTo(w * 0.42f, y + 8.dp.toPx())
            lineTo(w * 0.52f, y + 8.dp.toPx())
            lineTo(w * 0.52f, y)
            lineTo(w * 0.68f, y)
            lineTo(w * 0.68f, y + 8.dp.toPx())
            lineTo(w * 0.78f, y + 8.dp.toPx())
            lineTo(w * 0.78f, y)
            lineTo(w, y)
        }
        drawPath(
            path, color = pal.line,
            style = Stroke(width = 2.5.dp.toPx(), cap = StrokeCap.Butt),
        )
    }
}

internal enum class SdIcon {
    LOCK, LIST, SLIDERS, FOLDER, CHECK, WARN, ERROR, CLOSE, SHARE, SAVE,
    SEARCH, CHEVRON, KEY, SHIELD, ARCHIVE, DOC, GLOBE, DB, DELETE, BELL,
    FACT, CLEAN, UPDATE, CODE, CLOCK, BLOCK, BACK,
}

/** 自有线形图标集：统一描边、无圆点，不引图标库。 */
@Composable
internal fun SdGlyph(
    icon: SdIcon,
    tint: Color,
    modifier: Modifier = Modifier,
    description: String? = null,
) {
    Canvas(
        modifier.size(24.dp).then(
            if (description != null) Modifier.semantics {
                contentDescription = description
            } else Modifier
        )
    ) {
        val s = size.minDimension
        val stroke = Stroke(width = s * 0.09f, cap = StrokeCap.Butt)
        fun p(x: Float, y: Float) = Offset(x * s, y * s)
        fun line(a: Offset, b: Offset) = drawLine(tint, a, b, stroke.width, StrokeCap.Butt)
        fun path(block: Path.() -> Unit) =
            drawPath(Path().apply(block), tint, style = stroke)
        when (icon) {
            SdIcon.LOCK -> {
                path {
                    moveTo(0.28f * s, 0.52f * s)
                    lineTo(0.28f * s, 0.36f * s)
                    cubicTo(0.28f * s, 0.18f * s, 0.72f * s, 0.18f * s, 0.72f * s, 0.36f * s)
                    lineTo(0.72f * s, 0.52f * s)
                }
                drawRect(tint, p(0.2f, 0.52f),
                    androidx.compose.ui.geometry.Size(0.6f * s, 0.36f * s), style = stroke)
                line(p(0.5f, 0.64f), p(0.5f, 0.76f))
            }
            SdIcon.LIST -> {
                line(p(0.16f, 0.28f), p(0.84f, 0.28f))
                line(p(0.16f, 0.5f), p(0.84f, 0.5f))
                line(p(0.16f, 0.72f), p(0.6f, 0.72f))
            }
            SdIcon.SLIDERS -> {
                line(p(0.14f, 0.34f), p(0.58f, 0.34f))
                line(p(0.74f, 0.34f), p(0.86f, 0.34f))
                line(p(0.38f, 0.24f), p(0.38f, 0.44f))
                line(p(0.14f, 0.66f), p(0.34f, 0.66f))
                line(p(0.5f, 0.66f), p(0.86f, 0.66f))
                line(p(0.66f, 0.56f), p(0.66f, 0.76f))
            }
            SdIcon.FOLDER -> path {
                moveTo(0.12f * s, 0.78f * s)
                lineTo(0.12f * s, 0.28f * s)
                lineTo(0.42f * s, 0.28f * s)
                lineTo(0.52f * s, 0.4f * s)
                lineTo(0.88f * s, 0.4f * s)
                lineTo(0.88f * s, 0.78f * s)
                close()
            }
            SdIcon.CHECK -> path {
                moveTo(0.18f * s, 0.54f * s)
                lineTo(0.42f * s, 0.76f * s)
                lineTo(0.84f * s, 0.26f * s)
            }
            SdIcon.WARN -> {
                path {
                    moveTo(0.5f * s, 0.16f * s)
                    lineTo(0.88f * s, 0.82f * s)
                    lineTo(0.12f * s, 0.82f * s)
                    close()
                }
                line(p(0.5f, 0.42f), p(0.5f, 0.62f))
                line(p(0.5f, 0.72f), p(0.5f, 0.76f))
            }
            SdIcon.ERROR, SdIcon.CLOSE -> {
                line(p(0.24f, 0.24f), p(0.76f, 0.76f))
                line(p(0.76f, 0.24f), p(0.24f, 0.76f))
                if (icon == SdIcon.ERROR) {
                    drawRect(tint, p(0.12f, 0.12f),
                        androidx.compose.ui.geometry.Size(0.76f * s, 0.76f * s),
                        style = stroke)
                }
            }
            SdIcon.SHARE -> {
                path {
                    moveTo(0.5f * s, 0.14f * s)
                    lineTo(0.5f * s, 0.58f * s)
                    moveTo(0.32f * s, 0.32f * s)
                    lineTo(0.5f * s, 0.14f * s)
                    lineTo(0.68f * s, 0.32f * s)
                    moveTo(0.2f * s, 0.46f * s)
                    lineTo(0.2f * s, 0.86f * s)
                    lineTo(0.8f * s, 0.86f * s)
                    lineTo(0.8f * s, 0.46f * s)
                }
            }
            SdIcon.SAVE -> {
                path {
                    moveTo(0.5f * s, 0.14f * s)
                    lineTo(0.5f * s, 0.56f * s)
                    moveTo(0.32f * s, 0.4f * s)
                    lineTo(0.5f * s, 0.58f * s)
                    lineTo(0.68f * s, 0.4f * s)
                    moveTo(0.16f * s, 0.78f * s)
                    lineTo(0.84f * s, 0.78f * s)
                }
            }
            SdIcon.SEARCH -> {
                drawRect(tint, p(0.16f, 0.16f),
                    androidx.compose.ui.geometry.Size(0.52f * s, 0.52f * s),
                    style = stroke)
                line(p(0.62f, 0.62f), p(0.86f, 0.86f))
            }
            SdIcon.CHEVRON -> path {
                moveTo(0.36f * s, 0.2f * s)
                lineTo(0.66f * s, 0.5f * s)
                lineTo(0.36f * s, 0.8f * s)
            }
            SdIcon.KEY -> {
                drawRect(tint, p(0.14f, 0.34f),
                    androidx.compose.ui.geometry.Size(0.34f * s, 0.34f * s),
                    style = stroke)
                line(p(0.48f, 0.5f), p(0.88f, 0.5f))
                line(p(0.68f, 0.5f), p(0.68f, 0.68f))
                line(p(0.84f, 0.5f), p(0.84f, 0.72f))
            }
            SdIcon.SHIELD -> path {
                moveTo(0.5f * s, 0.12f * s)
                lineTo(0.82f * s, 0.24f * s)
                lineTo(0.82f * s, 0.52f * s)
                cubicTo(0.82f * s, 0.72f * s, 0.66f * s, 0.84f * s, 0.5f * s, 0.9f * s)
                cubicTo(0.34f * s, 0.84f * s, 0.18f * s, 0.72f * s, 0.18f * s, 0.52f * s)
                lineTo(0.18f * s, 0.24f * s)
                close()
            }
            SdIcon.ARCHIVE -> {
                drawRect(tint, p(0.14f, 0.2f),
                    androidx.compose.ui.geometry.Size(0.72f * s, 0.2f * s),
                    style = stroke)
                path {
                    moveTo(0.2f * s, 0.4f * s)
                    lineTo(0.2f * s, 0.84f * s)
                    lineTo(0.8f * s, 0.84f * s)
                    lineTo(0.8f * s, 0.4f * s)
                    moveTo(0.4f * s, 0.6f * s)
                    lineTo(0.6f * s, 0.6f * s)
                }
            }
            SdIcon.DOC -> path {
                moveTo(0.28f * s, 0.12f * s)
                lineTo(0.62f * s, 0.12f * s)
                lineTo(0.76f * s, 0.28f * s)
                lineTo(0.76f * s, 0.88f * s)
                lineTo(0.28f * s, 0.88f * s)
                close()
                moveTo(0.62f * s, 0.12f * s)
                lineTo(0.62f * s, 0.28f * s)
                lineTo(0.76f * s, 0.28f * s)
            }
            SdIcon.GLOBE -> {
                drawRect(tint, p(0.14f, 0.14f),
                    androidx.compose.ui.geometry.Size(0.72f * s, 0.72f * s),
                    style = stroke)
                line(p(0.14f, 0.5f), p(0.86f, 0.5f))
                line(p(0.5f, 0.14f), p(0.5f, 0.86f))
            }
            SdIcon.DB -> {
                drawRect(tint, p(0.18f, 0.16f),
                    androidx.compose.ui.geometry.Size(0.64f * s, 0.68f * s),
                    style = stroke)
                line(p(0.18f, 0.38f), p(0.82f, 0.38f))
                line(p(0.18f, 0.62f), p(0.82f, 0.62f))
            }
            SdIcon.DELETE -> path {
                moveTo(0.18f * s, 0.28f * s)
                lineTo(0.82f * s, 0.28f * s)
                moveTo(0.38f * s, 0.28f * s)
                lineTo(0.38f * s, 0.16f * s)
                lineTo(0.62f * s, 0.16f * s)
                lineTo(0.62f * s, 0.28f * s)
                moveTo(0.26f * s, 0.28f * s)
                lineTo(0.3f * s, 0.86f * s)
                lineTo(0.7f * s, 0.86f * s)
                lineTo(0.74f * s, 0.28f * s)
            }
            SdIcon.BELL -> path {
                moveTo(0.5f * s, 0.14f * s)
                cubicTo(0.68f * s, 0.14f * s, 0.74f * s, 0.3f * s, 0.74f * s, 0.48f * s)
                lineTo(0.82f * s, 0.72f * s)
                lineTo(0.18f * s, 0.72f * s)
                lineTo(0.26f * s, 0.48f * s)
                cubicTo(0.26f * s, 0.3f * s, 0.32f * s, 0.14f * s, 0.5f * s, 0.14f * s)
                moveTo(0.42f * s, 0.84f * s)
                lineTo(0.58f * s, 0.84f * s)
            }
            SdIcon.FACT -> {
                drawRect(tint, p(0.2f, 0.14f),
                    androidx.compose.ui.geometry.Size(0.6f * s, 0.72f * s),
                    style = stroke)
                path {
                    moveTo(0.34f * s, 0.52f * s)
                    lineTo(0.46f * s, 0.64f * s)
                    lineTo(0.68f * s, 0.36f * s)
                }
            }
            SdIcon.CLEAN -> path {
                moveTo(0.62f * s, 0.12f * s)
                lineTo(0.4f * s, 0.52f * s)
                moveTo(0.24f * s, 0.6f * s)
                lineTo(0.6f * s, 0.6f * s)
                lineTo(0.72f * s, 0.86f * s)
                lineTo(0.14f * s, 0.86f * s)
                close()
            }
            SdIcon.UPDATE -> path {
                moveTo(0.78f * s, 0.34f * s)
                cubicTo(0.7f * s, 0.18f * s, 0.3f * s, 0.18f * s, 0.22f * s, 0.38f * s)
                moveTo(0.22f * s, 0.66f * s)
                cubicTo(0.3f * s, 0.82f * s, 0.7f * s, 0.82f * s, 0.78f * s, 0.62f * s)
                moveTo(0.78f * s, 0.18f * s)
                lineTo(0.78f * s, 0.36f * s)
                lineTo(0.6f * s, 0.36f * s)
                moveTo(0.22f * s, 0.82f * s)
                lineTo(0.22f * s, 0.64f * s)
                lineTo(0.4f * s, 0.64f * s)
            }
            SdIcon.CODE -> path {
                moveTo(0.34f * s, 0.3f * s)
                lineTo(0.16f * s, 0.5f * s)
                lineTo(0.34f * s, 0.7f * s)
                moveTo(0.66f * s, 0.3f * s)
                lineTo(0.84f * s, 0.5f * s)
                lineTo(0.66f * s, 0.7f * s)
            }
            SdIcon.CLOCK -> {
                drawRect(tint, p(0.14f, 0.14f),
                    androidx.compose.ui.geometry.Size(0.72f * s, 0.72f * s),
                    style = stroke)
                line(p(0.5f, 0.3f), p(0.5f, 0.52f))
                line(p(0.5f, 0.52f), p(0.68f, 0.62f))
            }
            SdIcon.BLOCK -> {
                drawRect(tint, p(0.16f, 0.16f),
                    androidx.compose.ui.geometry.Size(0.68f * s, 0.68f * s),
                    style = stroke)
                line(p(0.2f, 0.8f), p(0.8f, 0.2f))
            }
            SdIcon.BACK -> path {
                moveTo(0.66f * s, 0.2f * s)
                lineTo(0.36f * s, 0.5f * s)
                lineTo(0.66f * s, 0.8f * s)
            }
        }
    }
}

@Composable
internal fun AppIconImage(size: Dp, modifier: Modifier = Modifier) {
    Image(
        painter = painterResource(R.drawable.ic_app_icon),
        contentDescription = "存档解密图标",
        contentScale = ContentScale.Crop,
        modifier = modifier.size(size)
            .clip(MochiRoundedRectangle(size * 0.24f))
            .background(Color.Black),
    )
}

/** 正文实色卡：MochiSurface + G2 圆角，内容区不做玻璃。 */
@Composable
internal fun SdCard(
    pal: SdPalette,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val reduced = rememberReducedMotion()
    MochiSurface(
        modifier = modifier.fillMaxWidth().animateContentSize(
            if (reduced) tween(160) else spring(
                dampingRatio = SD_SPRING_DAMPING,
                stiffness = SD_SPRING_STIFFNESS,
            )
        ),
        shape = MochiRoundedRectangle(24.dp),
        color = pal.panelBg,
        contentColor = pal.text,
    ) {
        Column(
            Modifier.fillMaxWidth()
                .border(1.dp, pal.border, MochiRoundedRectangle(24.dp))
                .padding(16.dp),
            content = content,
        )
    }
}

@Composable
internal fun SdChip(text: String, color: Color, pal: SdPalette) {
    val reduced = rememberReducedMotion()
    val bg by animateColorAsState(
        color.copy(alpha = 0.14f), sdSpringColor(reduced), label = "chipBg",
    )
    Box(
        Modifier.clip(MochiCapsule).background(bg)
            .border(1.dp, color.copy(alpha = 0.45f), MochiCapsule)
            .padding(horizontal = 12.dp, vertical = 4.dp)
    ) {
        Text(
            text, color = color, fontSize = 12.sp,
            fontWeight = FontWeight.Bold, maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun SdPrimaryButton(
    label: String,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    GlasmioButton(
        onClick = onClick,
        modifier = modifier.heightIn(min = 56.dp),
        emphasis = GlassEmphasis.Prominent,
        size = GlasmioButtonSize.Large,
        enabled = enabled,
    ) {
        Text(
            label, fontSize = 16.sp, fontWeight = FontWeight.Bold,
            color = Color.White.copy(alpha = if (enabled) 1f else 0.72f),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun SdGhostButton(
    label: String,
    pal: SdPalette,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    GlasmioButton(
        onClick = onClick,
        modifier = modifier.heightIn(min = 48.dp),
        emphasis = GlassEmphasis.Regular,
        size = GlasmioButtonSize.Large,
        enabled = enabled,
    ) {
        Text(
            label, fontSize = 15.sp, maxLines = 1,
            color = if (enabled) pal.text else pal.muted,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** 分段：Glasmio 玻璃分段透镜，禁用时盖一层吞触摸并降透明。 */
@Composable
internal fun SdSegmented(
    options: List<String>,
    selected: Int,
    enabled: Boolean,
    onSelect: (Int) -> Unit,
) {
    Box(Modifier.fillMaxWidth()) {
        GlasmioSegmentedControl(
            items = options.mapIndexed { i, text -> i to text },
            selected = selected,
            onSelected = onSelect,
            modifier = Modifier.fillMaxWidth()
                .graphicsLayer { alpha = if (enabled) 1f else 0.45f },
            height = 48.dp,
        )
        if (!enabled) {
            Box(
                Modifier.matchParentSize()
                    .semantics { contentDescription = "当前不可切换模式" }
                    .clickable(role = Role.Button) {}
            )
        }
    }
}

/** 开关行：整行可点，Glasmio 开关透镜，禁用吞触摸。 */
@Composable
internal fun SdSwitchRow(
    pal: SdPalette,
    icon: SdIcon,
    title: String,
    checked: Boolean,
    enabled: Boolean = true,
    subtitle: String? = null,
    onCheckedChange: (Boolean) -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp)
            .semantics {
                contentDescription = title
                selected = checked
            }
            .clickable(enabled = enabled, role = Role.Switch) {
                onCheckedChange(!checked)
            }
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SdGlyph(icon, pal.accentText, Modifier.size(24.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                title, color = pal.text, fontSize = 16.sp, maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle != null) {
                Text(subtitle, color = pal.muted, fontSize = 12.sp)
            }
        }
        Box {
            GlasmioSwitch(
                checked = checked,
                onCheckedChange = { if (enabled) onCheckedChange(it) },
                onTintColor = pal.accent,
                modifier = Modifier
                    .graphicsLayer { alpha = if (enabled) 1f else 0.45f }
                    .semantics { contentDescription = "${title}开关" },
            )
            if (!enabled) {
                Box(Modifier.matchParentSize().clickable(role = Role.Switch) {})
            }
        }
    }
}

@Composable
internal fun SdDivider(pal: SdPalette) {
    Box(Modifier.fillMaxWidth().height(1.dp).background(pal.border))
}

@Composable
internal fun SdSectionTitle(text: String, pal: SdPalette) {
    Text(
        text, color = pal.muted, fontSize = 13.sp,
        fontWeight = FontWeight.Bold,
    )
}

/** 对话框：Mochi 实色卡承载，按钮走 Glasmio 玻璃。 */
@Composable
internal fun SdDialog(
    pal: SdPalette,
    title: String,
    onDismiss: () -> Unit,
    confirmLabel: String? = null,
    onConfirm: (() -> Unit)? = null,
    confirmDanger: Boolean = false,
    dismissLabel: String? = "取消",
    content: @Composable () -> Unit,
) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        val maxH = (LocalConfiguration.current.screenHeightDp * 0.92f).dp
        val reduced = rememberReducedMotion()
        val enter = remember { Animatable(if (reduced) 1f else 0f) }
        LaunchedEffect(Unit) {
            if (!reduced) {
                enter.animateTo(
                    1f,
                    spring(
                        dampingRatio = SD_SPRING_DAMPING,
                        stiffness = SD_SPRING_STIFFNESS,
                    ),
                )
            }
        }
        MochiSurface(
            modifier = Modifier.padding(horizontal = 24.dp)
                .widthIn(max = 560.dp).heightIn(max = maxH).fillMaxWidth()
                .graphicsLayer {
                    alpha = enter.value.coerceIn(0f, 1f)
                    val s = 0.92f + 0.08f * enter.value
                    scaleX = s
                    scaleY = s
                    translationY = (1f - enter.value) * 24f
                },
            shape = MochiRoundedRectangle(28.dp),
            color = pal.panelBg,
            contentColor = pal.text,
        ) {
            Column(
                Modifier.padding(24.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Text(
                    title, fontFamily = SdOrange.Serif, fontSize = 21.sp,
                    fontWeight = FontWeight.Bold, color = pal.text,
                )
                Box(
                    Modifier.weight(1f, fill = false)
                        .verticalScroll(rememberScrollState())
                ) { content() }
                if (confirmLabel != null || dismissLabel != null) {
                    Row(
                        Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        if (dismissLabel != null) {
                            SdGhostButton(
                                dismissLabel, pal, modifier = Modifier.weight(1f),
                            ) { onDismiss() }
                        }
                        if (confirmLabel != null && onConfirm != null) {
                            if (confirmDanger) {
                                SdGhostButton(
                                    confirmLabel, pal,
                                    modifier = Modifier.weight(1f),
                                ) { onConfirm() }
                            } else {
                                SdPrimaryButton(
                                    confirmLabel, modifier = Modifier.weight(1f),
                                ) { onConfirm() }
                            }
                        }
                    }
                }
            }
        }
    }
}
