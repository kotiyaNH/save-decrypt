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
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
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
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.disabled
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
import ui.feice.mochi.basic.MochiSurface
import ui.feice.mochi.shape.MochiRoundedRectangle
import kotlinx.coroutines.delay

// 方案 B 钥匙齿线主题层（2.0.8）：左侧竖齿线脊柱贯穿三页，
// 内容平铺画布、发丝线分行，砍卡片/胶囊套娃；玻璃只留贴底
// 底栏承载层，页内控件一律实底/平铺（空 backdrop 防自采样）。

/** 手机贴底底栏占高：滚动末尾按此留白，最后一项能滚出底栏上方。
 *  平板为 0（左侧栏不占底）。 */
internal val LocalSdBottomInset = compositionLocalOf { 0.dp }

internal object SdOrange {
    val Serif = FontFamily.Serif
}

/**
 * 主题单源派生（与 iOS 逐值同公式）：一个线条色派生整套表面，
 * 画布/卡片/凸起面/输入面/侧栏/底栏玻璃/文字/选中/滑杆/开关
 * 全部随主题色相轻染，不再恒奶油纸/暖黑（kotiya 2026-12-28
 * 真机报：选睡莲蓝紫背景还是暖黑）。表面取线条色 HSL 色相，
 * 饱和 = 线条饱和 × 系数封顶、明度固定档；黑白灰饱和为 0，
 * 整套天然中性灰阶零暖残留。文字类向黑/白混到对全部承载底
 * （画布/卡/凸起/输入/选中 + 芯片 14% 合成底）≥4.75 不四舍五入，
 * 主按钮白字 ≥4.85；状态色保留原色相只微调明度。
 */
internal class SdAccent(
    val id: String,
    val name: String,
    val line: Color,
    val deep: Color,
    val textLight: Color,
    val textDark: Color,
    val selLight: Color,
    val selDark: Color,
    val paperLight: Color,
    val paperDark: Color,
    val cardLight: Color,
    val cardDark: Color,
    val raisedLight: Color,
    val raisedDark: Color,
    val inputLight: Color,
    val inputDark: Color,
    val borderLight: Color,
    val borderDark: Color,
    val inkLight: Color,
    val inkDark: Color,
    val mutedLight: Color,
    val mutedDark: Color,
    val glassLight: Color,
    val glassDark: Color,
    val successLight: Color,
    val successDark: Color,
    val warnLight: Color,
    val warnDark: Color,
    val dangerLight: Color,
    val dangerDark: Color,
)

private fun sdBlend(a: Color, b: Color, k: Float): Color = Color(
    red = a.red + (b.red - a.red) * k,
    green = a.green + (b.green - a.green) * k,
    blue = a.blue + (b.blue - a.blue) * k,
)

private fun sdLuminance(c: Color): Double {
    fun f(v: Float): Double {
        val x = v.toDouble()
        return if (x <= 0.03928) x / 12.92
        else Math.pow((x + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * f(c.red) + 0.7152 * f(c.green) + 0.0722 * f(c.blue)
}

private fun sdContrast(a: Color, b: Color): Double {
    val la = sdLuminance(a)
    val lb = sdLuminance(b)
    return (maxOf(la, lb) + 0.05) / (minOf(la, lb) + 0.05)
}

/** 线条色 HSL 分量（色相 0..1）。 */
private fun sdHsl(c: Color): Triple<Float, Float, Float> {
    val max = maxOf(c.red, c.green, c.blue)
    val min = minOf(c.red, c.green, c.blue)
    val l = (max + min) / 2f
    val d = max - min
    if (d == 0f) return Triple(0f, 0f, l)
    val sat = if (l > 0.5f) d / (2f - max - min) else d / (max + min)
    var hue = when (max) {
        c.red -> ((c.green - c.blue) / d) % 6f
        c.green -> (c.blue - c.red) / d + 2f
        else -> (c.red - c.green) / d + 4f
    } / 6f
    if (hue < 0f) hue += 1f
    return Triple(hue, sat, l)
}

private fun sdHslColor(hue: Float, saturation: Float, lightness: Float): Color {
    val chroma = (1f - kotlin.math.abs(2f * lightness - 1f)) * saturation
    val x = chroma * (1f - kotlin.math.abs((hue * 6f) % 2f - 1f))
    val m = lightness - chroma / 2f
    val (r, g, b) = when {
        hue * 6f < 1f -> Triple(chroma, x, 0f)
        hue * 6f < 2f -> Triple(x, chroma, 0f)
        hue * 6f < 3f -> Triple(0f, chroma, x)
        hue * 6f < 4f -> Triple(0f, x, chroma)
        hue * 6f < 5f -> Triple(x, 0f, chroma)
        else -> Triple(chroma, 0f, x)
    }
    return Color(r + m, g + m, b + m)
}

/** 芯片合成底：SdChip 文字色 alpha 0.14 叠在承载底上。 */
private fun sdChipBg(text: Color, under: Color): Color =
    sdBlend(under, text, 0.14f)

/** 向 target 逐步混色，直到对全部承载底与芯片合成底 ≥ minimum。 */
private fun sdAdjust(
    base: Color,
    target: Color,
    backgrounds: List<Color>,
    chipBases: List<Color>,
    minimum: Double = 4.75,
): Color {
    var k = 0f
    while (k <= 0.95f) {
        val cand = sdBlend(base, target, k)
        if (backgrounds.all { sdContrast(cand, it) >= minimum } &&
            chipBases.all { sdContrast(cand, sdChipBg(cand, it)) >= minimum }
        ) {
            return cand
        }
        k += 0.01f
    }
    return sdBlend(base, target, 0.95f)
}

/** 由线条色派生整套主题（预设与自定义同一公式、双端同值）。 */
internal fun sdDeriveAccent(id: String, name: String, line: Color): SdAccent {
    val (hue, sat, _) = sdHsl(line)
    fun surface(factor: Float, cap: Float, lightness: Float): Color =
        sdHslColor(hue, minOf(sat * factor, cap), lightness)
    // 浅色表面
    val paperL = surface(0.48f, 0.30f, 0.948f)
    val cardL = surface(0.20f, 0.12f, 0.992f)
    val raisedL = surface(0.55f, 0.34f, 0.918f)
    val inputL = surface(0.45f, 0.30f, 0.932f)
    val borderL = surface(0.48f, 0.32f, 0.835f)
    // 深色表面
    val paperD = surface(0.55f, 0.34f, 0.082f)
    val cardD = surface(0.48f, 0.30f, 0.140f)
    val raisedD = surface(0.44f, 0.28f, 0.185f)
    val inputD = raisedD
    val borderD = surface(0.40f, 0.26f, 0.260f)

    val selL = sdBlend(line, paperL, 0.85f)
    val selD = sdBlend(line, paperD, 0.78f)
    // 内容行底：凸起面 45% 叠卡（芯片实际落点，取差者兜底）
    val rowL = sdBlend(cardL, raisedL, 0.45f)
    val rowD = sdBlend(cardD, raisedD, 0.45f)
    val basesL = listOf(paperL, cardL, raisedL, inputL, selL)
    val basesD = listOf(paperD, cardD, raisedD, inputD, selD)
    // 芯片合成底须含全部真实落点：卡/画布/内容行/选中底。
    // muted 芯片（未检测/等待）此前走 plain 不算芯片底，自定义
    // 浅黄绿时对内容行底最低 4.24（night207 theme-perf 复算）。
    val chipsL = listOf(cardL, paperL, rowL, selL)
    val chipsD = listOf(cardD, paperD, rowD, selD)

    fun textLight(base: Color) =
        sdAdjust(base, Color.Black, basesL, chipsL)
    fun textDark(base: Color) =
        sdAdjust(base, Color.White, basesD, chipsD)
    fun plainLight(base: Color) =
        sdAdjust(base, Color.Black, basesL, emptyList())
    fun plainDark(base: Color) =
        sdAdjust(base, Color.White, basesD, emptyList())

    return SdAccent(
        id = id,
        name = name,
        line = line,
        deep = sdAdjust(line, Color.Black, listOf(Color.White), emptyList(), 4.85),
        textLight = textLight(line),
        textDark = textDark(line),
        selLight = selL,
        selDark = selD,
        paperLight = paperL,
        paperDark = paperD,
        cardLight = cardL,
        cardDark = cardD,
        raisedLight = raisedL,
        raisedDark = raisedD,
        inputLight = inputL,
        inputDark = inputD,
        borderLight = borderL,
        borderDark = borderD,
        inkLight = plainLight(surface(0.50f, 0.34f, 0.125f)),
        inkDark = plainDark(surface(0.45f, 0.30f, 0.920f)),
        mutedLight = textLight(surface(0.38f, 0.26f, 0.355f)),
        mutedDark = textDark(surface(0.36f, 0.24f, 0.685f)),
        glassLight = sdBlend(cardL, line, 0.10f),
        glassDark = sdBlend(cardD, line, 0.14f),
        successLight = textLight(Color(0xFF1E6B4F)),
        successDark = textDark(Color(0xFF7FD1AE)),
        warnLight = textLight(Color(0xFF7A4D00)),
        warnDark = textDark(Color(0xFFF2D38A)),
        dangerLight = textLight(Color(0xFFA8372C)),
        dangerDark = textDark(Color(0xFFFF8A80)),
    )
}

/** 色块上的勾选标记色：白/深字取对比高者（浅色线条色上白勾仅 2.6-3.1）。 */
internal fun sdOnColor(bg: Color): Color =
    if (sdContrast(Color.White, bg) >= sdContrast(Color(0xFF242424), bg)) {
        Color.White
    } else {
        Color(0xFF242424)
    }

/** 预设：陶土橙 + 五套莫奈色 + 黑白灰（线条色双端同名同值）。 */
internal val sdAccentPresets: List<SdAccent> = listOf(
    sdDeriveAccent("terracotta", "陶土橙", Color(0xFFD97757)),
    sdDeriveAccent("waterlily", "睡莲蓝紫", Color(0xFF7A7FC4)),
    sdDeriveAccent("mistgreen", "雾绿", Color(0xFF6FA287)),
    sdDeriveAccent("sunsetgold", "落日金", Color(0xFFC9973F)),
    sdDeriveAccent("sakura", "樱粉", Color(0xFFC97B8E)),
    sdDeriveAccent("nightblue", "夜蓝", Color(0xFF4A6FA5)),
    sdDeriveAccent("monoGray", "黑白灰", Color(0xFF808080)),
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
    val glassBg: Color,
    val warnBg: Color,
    val warnText: Color,
    val danger: Color,
    val success: Color,
    val controlBorder: Color,
)

/** 当前深浅 + 主题色板 → 全应用语义色，表面全部来自派生色板。 */
internal fun sdPalette(
    dark: Boolean,
    accent: SdAccent = sdAccentPresets[0],
): SdPalette = if (dark) SdPalette(
    appBg = accent.paperDark,
    panelBg = accent.cardDark,
    raisedBg = accent.raisedDark,
    border = accent.borderDark,
    text = accent.inkDark,
    muted = accent.mutedDark,
    accent = accent.deep,
    accentText = accent.textDark,
    line = accent.line,
    lineSoft = sdBlend(accent.line, Color.White, 0.18f),
    selBg = accent.selDark,
    inputBg = accent.inputDark,
    glassBg = accent.glassDark,
    warnBg = Color(0xFF4A3A12),
    warnText = accent.warnDark,
    danger = accent.dangerDark,
    success = accent.successDark,
    controlBorder = sdBlend(accent.line, Color.White, 0.25f),
) else SdPalette(
    appBg = accent.paperLight,
    panelBg = accent.cardLight,
    raisedBg = accent.raisedLight,
    border = accent.borderLight,
    text = accent.inkLight,
    muted = accent.mutedLight,
    accent = accent.deep,
    accentText = accent.textLight,
    line = accent.line,
    lineSoft = sdBlend(accent.line, Color.White, 0.35f),
    selBg = accent.selLight,
    inputBg = accent.inputLight,
    glassBg = accent.glassLight,
    warnBg = Color(0xFFFDF3D6),
    warnText = accent.warnLight,
    danger = accent.dangerLight,
    success = accent.successLight,
    controlBorder = sdBlend(accent.line, Color.Black, 0.12f),
)

@Composable
internal fun rememberReducedMotion(): Boolean {
    val ctx = LocalContext.current
    // 真缓存：此前每次重组都查 ContentResolver（跨进程 IPC），
    // 列表滚动+进度更新时每帧多次（night207 theme-perf）。
    return remember(ctx) {
        try {
            Settings.Global.getFloat(
                ctx.contentResolver,
                Settings.Global.ANIMATOR_DURATION_SCALE, 1f,
            ) == 0f
        } catch (_: Exception) {
            false
        }
    }
}

/**
 * 主题切换过渡：预设/深浅切换时整套表面色渐变，不硬切
 * （night207：点色块 90ms 中帧已与终态逐像素相同）。
 * 自定义滑杆拖动时目标连续变化，320ms tween 平滑跟随。
 */
@Composable
internal fun sdAnimatedPalette(dark: Boolean, accent: SdAccent): SdPalette {
    val target = sdPalette(dark, accent)
    val reduced = rememberReducedMotion()
    val spec = if (reduced) tween<Color>(160) else tween<Color>(320)
    @Composable fun anim(c: Color, label: String): Color =
        animateColorAsState(c, spec, label = label).value
    return SdPalette(
        appBg = anim(target.appBg, "palAppBg"),
        panelBg = anim(target.panelBg, "palPanelBg"),
        raisedBg = anim(target.raisedBg, "palRaisedBg"),
        border = anim(target.border, "palBorder"),
        text = anim(target.text, "palText"),
        muted = anim(target.muted, "palMuted"),
        accent = anim(target.accent, "palAccent"),
        accentText = anim(target.accentText, "palAccentText"),
        line = anim(target.line, "palLine"),
        lineSoft = anim(target.lineSoft, "palLineSoft"),
        selBg = anim(target.selBg, "palSelBg"),
        inputBg = anim(target.inputBg, "palInputBg"),
        glassBg = anim(target.glassBg, "palGlassBg"),
        warnBg = anim(target.warnBg, "palWarnBg"),
        warnText = anim(target.warnText, "palWarnText"),
        danger = anim(target.danger, "palDanger"),
        success = anim(target.success, "palSuccess"),
        controlBorder = anim(target.controlBorder, "palControlBorder"),
    )
}

/** 禁用态吞触摸层：消费全部指针事件但不进可点语义（读屏只念禁用）。 */
internal fun Modifier.sdSwallowTouch(): Modifier =
    this.pointerInput(Unit) {
        detectTapGestures(onPress = { tryAwaitRelease() })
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
// 已播过的 stagger 键（进程内）：LazyColumn 行滚出再滚回、
// 切页再回来都不重播上浮（night207 theme-perf）。
private val sdStaggerSeen = mutableSetOf<String>()

@Composable
internal fun Modifier.sdStagger(index: Int, key: String? = null): Modifier {
    val reduced = rememberReducedMotion()
    val alreadySeen = key != null && key in sdStaggerSeen
    val progress = remember(key) {
        Animatable(if (reduced || alreadySeen) 1f else 0f)
    }
    LaunchedEffect(key) {
        if (key != null) sdStaggerSeen.add(key)
        if (!reduced && !alreadySeen) {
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
internal fun Modifier.sdRise(index: Int, key: String? = null): Modifier =
    sdStagger(index, key)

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
 * 方案 B 脊柱：左侧竖钥匙齿线，主题线条色，齿口向右错落。
 * 纯装饰：清语义、不挂任何指针输入，永不挡触摸；齿形只在
 * 左侧留白带内（内容左内边距由 SdSpineScaffold 保证）。
 */
@Composable
internal fun SdKeySpine(pal: SdPalette, modifier: Modifier = Modifier) {
    Canvas(
        modifier.width(20.dp).fillMaxHeight().clearAndSetSemantics {}
    ) {
        val x = 2.dp.toPx()
        val toothW = 13.dp.toPx()
        val toothH = 20.dp.toPx()
        val period = 360.dp.toPx()
        // 齿口在周期内错落：位置与齿宽各不相同，不等距排布
        val teeth = listOf(
            0.34f to 1.0f, 0.62f to 0.78f, 0.88f to 1.0f,
        )
        val path = Path()
        path.moveTo(x, 0f)
        var base = 0f
        while (base < size.height) {
            for ((frac, wScale) in teeth) {
                val y = base + period * frac
                if (y > size.height) break
                path.lineTo(x, y)
                path.lineTo(x + toothW * wScale, y)
                path.lineTo(x + toothW * wScale, y + toothH)
                path.lineTo(x, y + toothH)
            }
            base += period
        }
        path.lineTo(x, size.height)
        drawPath(
            path, color = pal.line,
            style = Stroke(width = 2.5.dp.toPx(), cap = StrokeCap.Butt),
        )
    }
}

/**
 * 齿线脊柱脚手架：内容右移让出齿线带，齿线贴左贯穿全高。
 * 手机竖屏齿线在页边、内容总左距约 56dp（与 B 预览一致）；
 * 横屏齿线贴内容边不挤内容；平板在左栏右侧另排。
 * bottomReserve 让齿线停在贴底底栏发丝线处，不钻到玻璃下。
 */
@Composable
internal fun SdSpineScaffold(
    pal: SdPalette,
    spineStart: Dp,
    contentStart: Dp,
    bottomReserve: Dp = 0.dp,
    content: @Composable () -> Unit,
) {
    Box(Modifier.fillMaxSize()) {
        Box(
            Modifier.fillMaxSize().padding(start = contentStart)
        ) { content() }
        SdKeySpine(
            pal,
            Modifier.align(Alignment.TopStart)
                .padding(start = spineStart, bottom = bottomReserve),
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

/**
 * 平铺区块（原卡片位）：无底无框无圆角，内容直接落在画布上，
 * 靠发丝线与间距分行。保留弹簧高度动画（展开/收起不跳）。
 */
@Composable
internal fun SdFlatSection(
    pal: SdPalette,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val reduced = rememberReducedMotion()
    Column(
        modifier.fillMaxWidth().animateContentSize(
            if (reduced) tween(160) else spring(
                dampingRatio = SD_SPRING_DAMPING,
                stiffness = SD_SPRING_STIFFNESS,
            )
        ),
        content = content,
    )
}

/** 状态字：平铺纯文字（砍芯片胶囊），颜色派生对画布 ≥4.75。 */
@Composable
internal fun SdChip(text: String, color: Color, pal: SdPalette) {
    val reduced = rememberReducedMotion()
    val fg by animateColorAsState(color, sdSpringColor(reduced), label = "chipFg")
    Text(
        text, color = fg, fontSize = 13.sp,
        fontWeight = FontWeight.Bold, maxLines = 1,
        overflow = TextOverflow.Ellipsis,
    )
}

/**
 * 主按钮（B）：进内容流的黑白反色方角（小圆角 6dp），
 * 文字左、右箭头。底 = 文字墨色、字 = 画布色，两者派生
 * 对比 ≥4.75（深浅自动反色）；禁用 raised 底 + muted 字。
 */
@Composable
internal fun SdPrimaryButton(
    label: String,
    pal: SdPalette,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    minHeight: Dp = 56.dp,
    onClick: () -> Unit,
) {
    val reduced = rememberReducedMotion()
    val bg by animateColorAsState(
        if (enabled) pal.text else pal.raisedBg,
        sdSpringColor(reduced), label = "primaryBg",
    )
    val fg = if (enabled) pal.appBg else pal.muted
    Row(
        modifier.heightIn(min = minHeight)
            .clip(RoundedCornerShape(6.dp))
            .background(bg)
            .clickable(enabled = enabled, role = Role.Button) { onClick() }
            .padding(horizontal = 20.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            label, fontSize = 16.sp, fontWeight = FontWeight.Bold,
            color = fg, maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Spacer(Modifier.width(12.dp))
        Text(
            "→", fontSize = 18.sp, fontWeight = FontWeight.Bold,
            color = fg, maxLines = 1,
            modifier = Modifier.clearAndSetSemantics {},
        )
    }
}

/** 次按钮（B）：透明底发丝线方角，不做胶囊；danger 红字。 */
@Composable
internal fun SdGhostButton(
    label: String,
    pal: SdPalette,
    enabled: Boolean = true,
    danger: Boolean = false,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    Box(
        modifier.heightIn(min = 48.dp)
            .clip(RoundedCornerShape(6.dp))
            .border(1.dp, pal.controlBorder, RoundedCornerShape(6.dp))
            .clickable(enabled = enabled, role = Role.Button) { onClick() }
            .padding(horizontal = 16.dp, vertical = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label, fontSize = 15.sp, maxLines = 1,
            fontWeight = FontWeight.Bold,
            color = when {
                !enabled -> pal.muted
                danger -> pal.danger
                else -> pal.text
            },
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * 模式大字文字页签（B）：解密/加密衬线大字，选中主题文字色
 * + 下方短线，命中高 56dp；禁用吞触摸并降透明。
 */
@Composable
internal fun SdSegmented(
    pal: SdPalette,
    options: List<String>,
    selected: Int,
    enabled: Boolean,
    onSelect: (Int) -> Unit,
) {
    val reduced = rememberReducedMotion()
    Box(Modifier.fillMaxWidth()) {
        Row(
            Modifier.fillMaxWidth()
                .graphicsLayer { alpha = if (enabled) 1f else 0.45f },
            horizontalArrangement = Arrangement.spacedBy(32.dp),
        ) {
            options.forEachIndexed { i, text ->
                val sel = i == selected
                val fg by animateColorAsState(
                    if (sel) pal.accentText else pal.muted,
                    sdSpringColor(reduced), label = "modeTabFg",
                )
                val mark by animateColorAsState(
                    if (sel) pal.line else Color.Transparent,
                    sdSpringColor(reduced), label = "modeTabMark",
                )
                Column(
                    Modifier.heightIn(min = 56.dp)
                        .semantics {
                            this.selected = sel
                            contentDescription = text
                        }
                        .clickable(enabled = enabled, role = Role.Tab) {
                            onSelect(i)
                        }
                        .padding(vertical = 4.dp),
                ) {
                    Text(
                        text, color = fg, fontSize = 27.sp,
                        fontFamily = SdOrange.Serif,
                        fontWeight = if (sel) FontWeight.Bold
                        else FontWeight.Normal,
                        maxLines = 1,
                    )
                    Spacer(Modifier.height(4.dp))
                    Box(Modifier.width(36.dp).height(3.dp).background(mark))
                }
            }
        }
        if (!enabled) {
            Box(
                Modifier.matchParentSize().sdSwallowTouch()
                    .semantics {
                        disabled()
                        contentDescription = "当前不可切换模式"
                    }
            )
        }
    }
}

/**
 * 开关行（B）：整行可点，原生 Material Switch 保可用性，
 * 轨道走主题派生色（开 = deep 主题色、白钮对比 ≥4.85；
 * 关 = raised 底 + muted 钮），不用「开/关」字。
 */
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
        Column(Modifier.weight(1f)) {
            Text(
                title, color = if (enabled) pal.text else pal.muted,
                fontSize = 16.sp, maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle != null) {
                Text(subtitle, color = pal.muted, fontSize = 12.sp)
            }
        }
        Spacer(Modifier.width(12.dp))
        Switch(
            checked = checked,
            onCheckedChange = { if (enabled) onCheckedChange(it) },
            enabled = enabled,
            colors = SwitchDefaults.colors(
                checkedThumbColor = Color.White,
                checkedTrackColor = pal.accent,
                checkedBorderColor = pal.accent,
                uncheckedThumbColor = pal.muted,
                uncheckedTrackColor = pal.raisedBg,
                uncheckedBorderColor = pal.controlBorder,
                disabledCheckedThumbColor = Color.White,
                disabledCheckedTrackColor = pal.muted,
                disabledUncheckedThumbColor = pal.muted,
                disabledUncheckedTrackColor = pal.raisedBg,
                disabledUncheckedBorderColor = pal.border,
            ),
            // 整行已是 Switch 语义，内层开关清语义防读屏重复聚焦
            modifier = Modifier.clearAndSetSemantics {},
        )
    }
}

@Composable
internal fun SdDivider(pal: SdPalette) {
    Box(Modifier.fillMaxWidth().height(1.dp).background(pal.border))
}

/** 区块标题（B）：衬线大字，不做小字标签。 */
@Composable
internal fun SdSectionTitle(text: String, pal: SdPalette) {
    Text(
        text, color = pal.text, fontSize = 22.sp,
        fontFamily = SdOrange.Serif, fontWeight = FontWeight.Bold,
    )
}

/** 对话框：实色承载层小圆角 6dp，按钮走 B 方角。 */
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
            shape = MochiRoundedRectangle(6.dp),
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
                                    confirmLabel, pal, danger = true,
                                    modifier = Modifier.weight(1f),
                                ) { onConfirm() }
                            } else {
                                SdPrimaryButton(
                                    confirmLabel, pal,
                                    modifier = Modifier.weight(1f),
                                ) { onConfirm() }
                            }
                        }
                    }
                }
            }
        }
    }
}
