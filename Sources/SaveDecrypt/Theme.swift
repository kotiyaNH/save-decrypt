import SwiftUI
import UIKit

/// 主题单源派生：一个线条色（预设或自定义）派生整套表面，
/// 画布/卡片/边框/主次文字/选中底全部随主题色相轻染，
/// 不再恒奶油纸/暖黑（kotiya 2026-12-28 真机报：选睡莲蓝紫
/// 背景还是暖黑）。派生口径与安卓同公式：取线条色 HSL 色相，
/// 表面饱和 = 线条饱和 × 系数并封顶、明度固定档位；黑白灰
/// 线条饱和为 0，整套天然中性灰阶零暖残留。
/// 文字类（主/次/强调/状态）再向黑/白混到对全部承载底
/// （画布/卡/凸起/输入/选中 + 芯片 14% 合成底，含选中行底）
/// ≥4.75:1 不四舍五入，主按钮白字 ≥4.85；钥匙齿线向黑/白
/// 混到对画布/卡 ≥3:1（非文字图形下限），浅色预设与选白/
/// 黄/青的自定义线不再淡到看不见。状态色保留原色相只微调明度。
enum SDTheme {
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }

    /// 间距：4 的倍数层层递减（页边 24、卡间 16、标题说明 8、文字图标 4）
    enum Space {
        static let page: CGFloat = 24
        static let card: CGFloat = 16
        static let group: CGFloat = 12
        static let tight: CGFloat = 8
        static let hair: CGFloat = 4
    }

    static func serifTitle(_ size: CGFloat = 40) -> Font {
        .system(size: size, weight: .semibold, design: .serif)
    }

    static func serifHeadline(_ size: CGFloat = 20) -> Font {
        .system(size: size, weight: .semibold, design: .serif)
    }
}

/// 全应用弹簧动画口径：页面切换、卡片展开/折叠、列表出现、
/// 选中态变化统一走这一套（response 0.35、dampingFraction 0.8，
/// 自然不僵硬）。减少动态开启时降级为短淡入，不位移不缩放。
/// sheet / alert / confirmationDialog 的出现动画由系统呈现接管，
/// 本身即弹簧手感，不另加（强行套动画会与系统呈现打架）。
enum SDMotion {
    static let spring = Animation.spring(response: 0.35, dampingFraction: 0.8)
    /// 入场上浮稍慢一档，仍是同一弹簧性格
    static let entrance = Animation.spring(response: 0.45, dampingFraction: 0.8)

    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : spring
    }

    /// 卡片/列表项出现与消失：上浮 + 淡入，消失只淡出不回弹占位
    static func cardTransition(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity),
            removal: .opacity
        )
    }

    /// 选中标记（对勾等）出现：缩放 + 淡入
    static func markTransition(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .scale(scale: 0.6).combined(with: .opacity)
    }
}

/// 带弹簧（或减少动态降级）的状态变更，调用点统一走这里。
@MainActor
func withSDSpring(reduceMotion: Bool, _ body: () -> Void) {
    withAnimation(SDMotion.animation(reduceMotion: reduceMotion), body)
}

/// 三个默认选项的共享状态：解密页与设置页共用同一份，
/// 持久化键与默认值与旧版一致，升级不丢设置。
@MainActor
final class OptionsStore: ObservableObject {
    @Published var exportMcWorld: Bool {
        didSet { UserDefaults.standard.set(exportMcWorld, forKey: "option.exportMcWorld") }
    }
    @Published var notifyWhenDone: Bool {
        didSet { UserDefaults.standard.set(notifyWhenDone, forKey: "option.notifyWhenDone") }
    }
    @Published var autoIntegrityCheck: Bool {
        didSet { UserDefaults.standard.set(autoIntegrityCheck, forKey: "option.autoIntegrityCheck") }
    }

    init() {
        let defaults = UserDefaults.standard
        exportMcWorld = defaults.object(forKey: "option.exportMcWorld") as? Bool ?? true
        notifyWhenDone = defaults.object(forKey: "option.notifyWhenDone") as? Bool ?? false
        autoIntegrityCheck = defaults.object(forKey: "option.autoIntegrityCheck") as? Bool ?? true
    }
}

// MARK: - 外观颜色（陶土橙 + 莫奈预设 + 黑白灰 + 自定义）

/// 一套完整主题：线条色 + 派生的整套表面与文字色（深浅双值）。
/// 表面随色相轻染、克制不花；陶土橙与旧奶油纸/暖黑观感近似
/// （浅画布 #F6F0EE、深画布 #1C110E）。经 Environment(\.sdAccent)
/// 全应用跟随，卡片/侧栏/底栏/滑杆/开关无一处写死暖色。
struct AccentPalette {
    /// 原始线条色（预设/自定义身份色，动画与缓存键用）
    let lineHex: UInt32
    /// 实际绘制的钥匙齿线色：深浅各向黑/白混到对画布/卡 ≥3:1
    let lineLightHex: UInt32
    let lineDarkHex: UInt32
    let textLightHex: UInt32
    let textDarkHex: UInt32
    let buttonHex: UInt32
    let selectedLightHex: UInt32
    let selectedDarkHex: UInt32
    let paperLightHex: UInt32
    let paperDarkHex: UInt32
    let cardLightHex: UInt32
    let cardDarkHex: UInt32
    let borderLightHex: UInt32
    let borderDarkHex: UInt32
    let inkLightHex: UInt32
    let inkDarkHex: UInt32
    let mutedLightHex: UInt32
    let mutedDarkHex: UInt32
    let successLightHex: UInt32
    let successDarkHex: UInt32
    let warningLightHex: UInt32
    let warningDarkHex: UInt32
    let dangerLightHex: UInt32
    let dangerDarkHex: UInt32
    /// 反色底（ink）上的主题色图形（主按钮右箭头）：对 ink ≥3:1
    let inverseAccentLightHex: UInt32
    let inverseAccentDarkHex: UInt32

    var line: Color {
        SDTheme.dynamic(light: lineLightHex, dark: lineDarkHex)
    }
    var text: Color { SDTheme.dynamic(light: textLightHex, dark: textDarkHex) }
    var buttonFill: Color { SDTheme.dynamic(light: buttonHex, dark: buttonHex) }
    var selectedFill: Color {
        SDTheme.dynamic(light: selectedLightHex, dark: selectedDarkHex)
    }
    /// 页底画布
    var paper: Color { SDTheme.dynamic(light: paperLightHex, dark: paperDarkHex) }
    /// 正文实色卡 / 侧栏行底
    var card: Color { SDTheme.dynamic(light: cardLightHex, dark: cardDarkHex) }
    /// 分隔线与卡边
    var border: Color { SDTheme.dynamic(light: borderLightHex, dark: borderDarkHex) }
    /// 主文字
    var ink: Color { SDTheme.dynamic(light: inkLightHex, dark: inkDarkHex) }
    /// 次级文字
    var muted: Color { SDTheme.dynamic(light: mutedLightHex, dark: mutedDarkHex) }
    /// 完好 / 成功（状态色保留，只微调明度保对比）
    var success: Color {
        SDTheme.dynamic(light: successLightHex, dark: successDarkHex)
    }
    /// 警告 / 旧版加密
    var warning: Color {
        SDTheme.dynamic(light: warningLightHex, dark: warningDarkHex)
    }
    /// 损坏 / 失败
    var danger: Color {
        SDTheme.dynamic(light: dangerLightHex, dark: dangerDarkHex)
    }
    /// ink 反色底上的主题色（主按钮箭头），深浅各对 ink ≥3:1
    var inverseAccent: Color {
        SDTheme.dynamic(
            light: inverseAccentLightHex, dark: inverseAccentDarkHex
        )
    }

    /// 派生缓存：RootView body 每次求值都访问色板（environment
    /// + tint），设置页色块也不再整套派生；按线条色 memoize，
    /// 同色只算一次。自定义拖动会产生大量新色，超限整表清掉
    /// 防无界增长（清掉只是下次重算，不影响正确性）。
    private final class DerivedCache: @unchecked Sendable {
        private let lock = NSLock()
        private var palettes: [UInt32: AccentPalette] = [:]
        func palette(for hex: UInt32) -> AccentPalette? {
            lock.lock()
            defer { lock.unlock() }
            return palettes[hex]
        }
        func store(_ palette: AccentPalette, for hex: UInt32) {
            lock.lock()
            defer { lock.unlock() }
            if palettes.count >= 64 { palettes.removeAll() }
            palettes[hex] = palette
        }
    }
    private static let derivedCache = DerivedCache()

    /// 由任意线条色推导整套主题（预设与自定义同一公式、双端同值）。
    /// 表面：HSL 色相取线条色，饱和 = 线条饱和 × 系数封顶，
    /// 明度固定档；选中底 = 线条向画布混。
    /// 文字：向黑/白混到对全部承载底与芯片合成底 ≥4.75，
    /// 按钮底向黑混到白字 ≥4.85，齿线对画布/卡 ≥3。
    /// 黑白灰饱和 0 → 全中性。结果按线条色缓存。
    static func derived(fromLineHex hex: UInt32) -> AccentPalette {
        if let cached = derivedCache.palette(for: hex) { return cached }
        let palette = deriveUncached(fromLineHex: hex)
        derivedCache.store(palette, for: hex)
        return palette
    }

    private static func deriveUncached(fromLineHex hex: UInt32) -> AccentPalette {
        let hsl = hslComponents(hex)
        func surface(_ factor: Double, _ cap: Double, _ lightness: Double) -> UInt32 {
            hslHex(
                hue: hsl.hue,
                saturation: min(hsl.saturation * factor, cap),
                lightness: lightness
            )
        }
        // 浅色表面
        let paperL = surface(0.48, 0.30, 0.948)
        let cardL = surface(0.20, 0.12, 0.992)
        let raisedL = surface(0.55, 0.34, 0.918)
        let inputL = surface(0.45, 0.30, 0.932)
        let borderL = surface(0.48, 0.32, 0.835)
        // 深色表面
        let paperD = surface(0.55, 0.34, 0.082)
        let cardD = surface(0.48, 0.30, 0.140)
        let raisedD = surface(0.44, 0.28, 0.185)
        let inputD = raisedD
        let borderD = surface(0.40, 0.26, 0.260)

        let selectedL = mix(hex, toward: paperL, fraction: 0.85)
        let selectedD = mix(hex, toward: paperD, fraction: 0.78)
        // 内容行底：凸起面 45% 叠卡（芯片实际落点，取差者兜底）
        let rowL = mix(cardL, toward: raisedL, fraction: 0.45)
        let rowD = mix(cardD, toward: raisedD, fraction: 0.45)
        // 凸起/输入面只作对比兜底底色参与派生，不再导出死字段
        let basesL = [paperL, cardL, raisedL, inputL, selectedL]
        let basesD = [paperD, cardD, raisedD, inputD, selectedD]
        // 芯片合成底必须含 selected：记录页选中行正是选中底 +
        // StatusChip，漏算时七预设芯片对比只有 4.02–4.25（night207
        // theme-perf 实算），补上后派生自动把芯片字混到 ≥4.75
        let chipBasesL = [cardL, paperL, rowL, selectedL]
        let chipBasesD = [cardD, paperD, rowD, selectedD]

        func textLight(_ base: UInt32) -> UInt32 {
            mixUntilContrast(
                base, toward: 0x000000,
                backgrounds: basesL, chipBases: chipBasesL, minimum: 4.75
            )
        }
        func textDark(_ base: UInt32) -> UInt32 {
            mixUntilContrast(
                base, toward: 0xFFFFFF,
                backgrounds: basesD, chipBases: chipBasesD, minimum: 4.75
            )
        }
        func plainLight(_ base: UInt32) -> UInt32 {
            mixUntilContrast(
                base, toward: 0x000000,
                backgrounds: basesL, chipBases: [], minimum: 4.75
            )
        }
        func plainDark(_ base: UInt32) -> UInt32 {
            mixUntilContrast(
                base, toward: 0xFFFFFF,
                backgrounds: basesD, chipBases: [], minimum: 4.75
            )
        }

        let inkL = plainLight(surface(0.50, 0.34, 0.125))
        let inkD = plainDark(surface(0.45, 0.30, 0.920))
        return AccentPalette(
            lineHex: hex,
            lineLightHex: mixUntilContrast(
                hex, toward: 0x000000,
                backgrounds: [paperL, cardL], chipBases: [], minimum: 3.0
            ),
            lineDarkHex: mixUntilContrast(
                hex, toward: 0xFFFFFF,
                backgrounds: [paperD, cardD], chipBases: [], minimum: 3.0
            ),
            textLightHex: textLight(hex),
            textDarkHex: textDark(hex),
            buttonHex: mixUntilContrast(
                hex, toward: 0x000000,
                backgrounds: [0xFFFFFF], chipBases: [], minimum: 4.85
            ),
            selectedLightHex: selectedL,
            selectedDarkHex: selectedD,
            paperLightHex: paperL,
            paperDarkHex: paperD,
            cardLightHex: cardL,
            cardDarkHex: cardD,
            borderLightHex: borderL,
            borderDarkHex: borderD,
            inkLightHex: inkL,
            inkDarkHex: inkD,
            // muted 也走芯片兜底路径：「未检测/等待」芯片正是
            // muted 字，plain 路径不算芯片合成底，浅黄绿自定义
            // 色下芯片对卡会掉到 4.44（night207 theme-perf 实算）
            mutedLightHex: textLight(surface(0.38, 0.26, 0.355)),
            mutedDarkHex: textDark(surface(0.36, 0.24, 0.685)),
            successLightHex: textLight(0x2E6B34),
            successDarkHex: textDark(0x8FCB9B),
            warningLightHex: textLight(0x895700),
            warningDarkHex: textDark(0xE3B341),
            dangerLightHex: textLight(0xB3261E),
            dangerDarkHex: textDark(0xF2B8B5),
            inverseAccentLightHex: mixUntilContrast(
                hex, toward: 0xFFFFFF,
                backgrounds: [inkL], chipBases: [], minimum: 3.0
            ),
            inverseAccentDarkHex: mixUntilContrast(
                hex, toward: 0x000000,
                backgrounds: [inkD], chipBases: [], minimum: 3.0
            )
        )
    }

    private static func components(_ hex: UInt32) -> (Double, Double, Double) {
        (Double((hex >> 16) & 0xFF) / 255,
         Double((hex >> 8) & 0xFF) / 255,
         Double(hex & 0xFF) / 255)
    }

    private static func hslComponents(
        _ hex: UInt32
    ) -> (hue: Double, saturation: Double, lightness: Double) {
        let c = components(hex)
        let maxV = max(c.0, c.1, c.2)
        let minV = min(c.0, c.1, c.2)
        let lightness = (maxV + minV) / 2
        let d = maxV - minV
        if d == 0 { return (0, 0, lightness) }
        let saturation = lightness > 0.5
            ? d / (2 - maxV - minV) : d / (maxV + minV)
        var hue: Double
        if maxV == c.0 {
            hue = ((c.1 - c.2) / d).truncatingRemainder(dividingBy: 6)
        } else if maxV == c.1 {
            hue = (c.2 - c.0) / d + 2
        } else {
            hue = (c.0 - c.1) / d + 4
        }
        hue /= 6
        if hue < 0 { hue += 1 }
        return (hue, saturation, lightness)
    }

    private static func hslHex(
        hue: Double, saturation: Double, lightness: Double
    ) -> UInt32 {
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        let x = chroma
            * (1 - abs((hue * 6).truncatingRemainder(dividingBy: 2) - 1))
        let m = lightness - chroma / 2
        let rgb: (Double, Double, Double)
        switch hue * 6 {
        case ..<1: rgb = (chroma, x, 0)
        case ..<2: rgb = (x, chroma, 0)
        case ..<3: rgb = (0, chroma, x)
        case ..<4: rgb = (0, x, chroma)
        case ..<5: rgb = (x, 0, chroma)
        default: rgb = (chroma, 0, x)
        }
        func channel(_ value: Double) -> UInt32 {
            UInt32(max(0, min(255, (value + m) * 255 + 0.5)))
        }
        return (channel(rgb.0) << 16) | (channel(rgb.1) << 8) | channel(rgb.2)
    }

    private static func mix(_ hex: UInt32, toward target: UInt32, fraction: Double) -> UInt32 {
        let a = components(hex)
        let b = components(target)
        func channel(_ x: Double, _ y: Double) -> UInt32 {
            UInt32((x + (y - x) * fraction) * 255 + 0.5)
        }
        return (channel(a.0, b.0) << 16) | (channel(a.1, b.1) << 8) | channel(a.2, b.2)
    }

    private static func luminance(_ hex: UInt32) -> Double {
        let c = components(hex)
        func f(_ x: Double) -> Double {
            x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * f(c.0) + 0.7152 * f(c.1) + 0.0722 * f(c.2)
    }

    private static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a)
        let lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// 芯片合成底对比：文字色以 14% 不透明度叠在底色上
    /// （StatusChip 的 color.opacity(0.14)），合成按 sRGB 通道
    /// 线性混合不取整，再算文字色对合成底的对比。
    private static func chipContrast(_ text: UInt32, over base: UInt32) -> Double {
        let a = components(text)
        let b = components(base)
        func f(_ x: Double) -> Double {
            x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        let composite = (
            0.14 * a.0 + 0.86 * b.0,
            0.14 * a.1 + 0.86 * b.1,
            0.14 * a.2 + 0.86 * b.2
        )
        let chipLuminance = 0.2126 * f(composite.0)
            + 0.7152 * f(composite.1) + 0.0722 * f(composite.2)
        let textLuminance = luminance(text)
        return (max(textLuminance, chipLuminance) + 0.05)
            / (min(textLuminance, chipLuminance) + 0.05)
    }

    /// 向 target 逐步混色，直到对全部 backgrounds 与全部
    /// 芯片合成底（chipBases）的对比都 ≥ minimum（不四舍五入）。
    private static func mixUntilContrast(
        _ hex: UInt32, toward target: UInt32,
        backgrounds: [UInt32], chipBases: [UInt32], minimum: Double
    ) -> UInt32 {
        func passes(_ candidate: UInt32) -> Bool {
            backgrounds.allSatisfy { contrast(candidate, $0) >= minimum }
                && chipBases.allSatisfy { chipContrast(candidate, over: $0) >= minimum }
        }
        var fraction = 0.0
        var result = hex
        while !passes(result), fraction < 0.95 {
            fraction += 0.01
            result = mix(hex, toward: target, fraction: fraction)
        }
        return result
    }
}

/// 外观预设：陶土橙 + 五套莫奈色 + 黑白灰，线条色与安卓同名同值，
/// 整套表面由 derived 同公式派生；自定义按用户色同路推导。
enum AppearancePreset: String, CaseIterable, Identifiable {
    case terracotta = "terracotta"
    case waterLily = "waterLily"
    case mistGreen = "mistGreen"
    case sunsetGold = "sunsetGold"
    case sakura = "sakura"
    case nightBlue = "nightBlue"
    case monoGray = "monoGray"
    case custom = "custom"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .terracotta: return "陶土橙"
        case .waterLily: return "睡莲蓝紫"
        case .mistGreen: return "雾绿"
        case .sunsetGold: return "落日金"
        case .sakura: return "樱粉"
        case .nightBlue: return "夜蓝"
        case .monoGray: return "黑白灰"
        case .custom: return "自定义"
        }
    }

    /// 预设线条色；自定义返回 nil，由用户选的色推导。
    var lineHex: UInt32? {
        switch self {
        case .terracotta: return 0xD97757
        case .waterLily: return 0x7A7FC4
        case .mistGreen: return 0x6FA287
        case .sunsetGold: return 0xC9973F
        case .sakura: return 0xC97B8E
        case .nightBlue: return 0x4A6FA5
        case .monoGray: return 0x808080
        case .custom: return nil
        }
    }

    /// 预设色板；自定义返回 nil。
    var palette: AccentPalette? {
        lineHex.map { AccentPalette.derived(fromLineHex: $0) }
    }

    /// 当前生效色板：自定义按用户色推导，其余用预设。
    static func resolve(presetRaw: String, customHex: Int) -> AccentPalette {
        let preset = AppearancePreset(rawValue: presetRaw) ?? .terracotta
        if let palette = preset.palette { return palette }
        return AccentPalette.derived(fromLineHex: UInt32(customHex & 0xFFFFFF))
    }
}

private struct AccentPaletteKey: EnvironmentKey {
    static let defaultValue: AccentPalette =
        AppearancePreset.terracotta.palette!
}

extension EnvironmentValues {
    /// 全应用当前强调色板，RootView 按 @AppStorage 选择注入。
    var sdAccent: AccentPalette {
        get { self[AccentPaletteKey.self] }
        set { self[AccentPaletteKey.self] = newValue }
    }
}

private struct CompactHeightKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// 横屏紧凑高度（iPhone 横屏 verticalSizeClass == .compact），
    /// RootView 读系统 size class 后注入三页； iPad 恒 regular
    /// 不受影响。各页据此收紧大标题/卡片间距并限宽 640 居中。
    var sdCompactHeight: Bool {
        get { self[CompactHeightKey.self] }
        set { self[CompactHeightKey.self] = newValue }
    }
}

/// Color 与 0xRRGGBB 互转（自定义颜色持久化用）。
extension Color {
    init(hexRGB hex: Int) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    var hexRGB: Int {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func channel(_ value: CGFloat) -> Int {
            min(255, max(0, Int((value * 255).rounded())))
        }
        return (channel(r) << 16) | (channel(g) << 8) | channel(b)
    }
}
