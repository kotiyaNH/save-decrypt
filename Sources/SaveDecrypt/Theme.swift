import SwiftUI
import UIKit

/// 橙线主题：陶土橙 + 浅色奶油纸 / 深色暖黑，衬线大标题。
/// 语义色深浅双套，数值经对比度计算（文字四类底 ≥4.7:1，
/// 含芯片 14% 合成底）：浅：墨 #2B2118/纸 #FAF9F5 = 14.95，
/// 次级 #6E5D4C/纸 = 5.98，橙字 #9E4928/纸 = 5.80、
/// 芯片合成底最差 4.74，主按钮底 #B4552D/白字 = 4.91。
/// 深：墨 #F3EAE0/暖黑 #1C1712 = 14.95，次级 #B8A48E/暖黑 = 7.40，
/// 橙字 #E89B78/暖黑 = 7.95。装饰橙线 #D97757 只作线条与大图形，
/// 不承载小字（浅底上仅 2.96:1）。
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

    /// 页底：奶油纸 / 暖黑
    static let paper = dynamic(light: 0xFAF9F5, dark: 0x1C1712)
    /// 正文实色卡
    static let card = dynamic(light: 0xFFFFFF, dark: 0x2A221B)
    /// 主文字
    static let ink = dynamic(light: 0x2B2118, dark: 0xF3EAE0)
    /// 次级文字
    static let muted = dynamic(light: 0x6E5D4C, dark: 0xB8A48E)
    /// 分隔线与卡边
    static let line = dynamic(light: 0xE8DFD2, dark: 0x3E332A)
    /// 强调色不再写死：见 AccentPalette / AppearancePreset，
    /// 经 Environment(\.sdAccent) 全应用跟随用户选择。
    /// 完好 / 成功
    static let success = dynamic(light: 0x2E6B34, dark: 0x8FCB9B)
    /// 警告 / 旧版加密
    static let warning = dynamic(light: 0x895700, dark: 0xE3B341)
    /// 损坏 / 失败
    static let danger = dynamic(light: 0xB3261E, dark: 0xF2B8B5)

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

// MARK: - 外观颜色（默认陶土橙 + 莫奈预设 + 自定义）

/// 一套强调色：线条色（钥匙齿/选中描边/大图形）、文字色
/// （小字，深浅双值保对比 ≥4.5）、主按钮底（白字 ≥4.5）、
/// 选中行底（线条色向纸/暖黑混的浅 tint）。
struct AccentPalette {
    let lineHex: UInt32
    let textLightHex: UInt32
    let textDarkHex: UInt32
    let buttonHex: UInt32
    let selectedLightHex: UInt32
    let selectedDarkHex: UInt32

    var line: Color { SDTheme.dynamic(light: lineHex, dark: lineHex) }
    var text: Color { SDTheme.dynamic(light: textLightHex, dark: textDarkHex) }
    var buttonFill: Color { SDTheme.dynamic(light: buttonHex, dark: buttonHex) }
    var selectedFill: Color {
        SDTheme.dynamic(light: selectedLightHex, dark: selectedDarkHex)
    }

    /// 由任意线条色推导整套：文字色向黑/白混到四类底全部达标
    /// （纸/卡/选中底 + 芯片合成底，即文字色 14% 叠卡与叠纸、
    /// 深色叠深卡与叠暖黑，取差者），下限 4.7 不四舍五入；
    /// 按钮底向黑混到白字达标，选中底向纸/暖黑混浅。
    /// 自定义颜色走这条；预设用预先算好的同口径数值。
    static func derived(fromLineHex hex: UInt32) -> AccentPalette {
        let selectedLight = mix(hex, toward: 0xFAF9F5, fraction: 0.85)
        let selectedDark = mix(hex, toward: 0x1C1712, fraction: 0.78)
        return AccentPalette(
            lineHex: hex,
            textLightHex: mixUntilContrast(
                hex, toward: 0x000000,
                backgrounds: [0xFAF9F5, 0xFFFFFF, selectedLight],
                chipBases: [0xFFFFFF, 0xFAF9F5], minimum: 4.7
            ),
            textDarkHex: mixUntilContrast(
                hex, toward: 0xFFFFFF,
                backgrounds: [0x1C1712, 0x2A221B, selectedDark],
                chipBases: [0x2A221B, 0x1C1712], minimum: 4.7
            ),
            buttonHex: mixUntilContrast(
                hex, toward: 0x000000,
                backgrounds: [0xFFFFFF], chipBases: [], minimum: 4.8
            ),
            selectedLightHex: selectedLight,
            selectedDarkHex: selectedDark
        )
    }

    private static func components(_ hex: UInt32) -> (Double, Double, Double) {
        (Double((hex >> 16) & 0xFF) / 255,
         Double((hex >> 8) & 0xFF) / 255,
         Double(hex & 0xFF) / 255)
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
    /// 芯片合成底（chipBases）的对比都 ≥ minimum。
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
        while !passes(result), fraction < 0.9 {
            fraction += 0.01
            result = mix(hex, toward: target, fraction: fraction)
        }
        return result
    }
}

/// 外观预设：默认陶土橙 + 五套莫奈色，线条色与安卓同名同值。
/// 文字数值按 derived 新口径预先算好：四类底（纸/卡/选中/
/// 芯片合成底）全部 ≥4.7；陶土橙文字只微调一档过芯片底，
/// 线条色与选中底不变。
enum AppearancePreset: String, CaseIterable, Identifiable {
    case terracotta = "terracotta"
    case waterLily = "waterLily"
    case mistGreen = "mistGreen"
    case sunsetGold = "sunsetGold"
    case sakura = "sakura"
    case nightBlue = "nightBlue"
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
        case .custom: return "自定义"
        }
    }

    /// 预设色板；自定义返回 nil，由用户选的色推导。
    var palette: AccentPalette? {
        switch self {
        case .terracotta:
            return AccentPalette(
                lineHex: 0xD97757, textLightHex: 0x9E4928, textDarkHex: 0xE89B78,
                buttonHex: 0xB4552D, selectedLightHex: 0xF3E7D8, selectedDarkHex: 0x3A2C20
            )
        case .waterLily:
            return AccentPalette(
                lineHex: 0x7A7FC4, textLightHex: 0x5A5E91, textDarkHex: 0x999CD2,
                buttonHex: 0x696DA9, selectedLightHex: 0xE7E7EE, selectedDarkHex: 0x312E39
            )
        case .mistGreen:
            return AccentPalette(
                lineHex: 0x6FA287, textLightHex: 0x486958, textDarkHex: 0x7CAA92,
                buttonHex: 0x537A65, selectedLightHex: 0xE5ECE4, selectedDarkHex: 0x2E362C
            )
        case .sunsetGold:
            return AccentPalette(
                lineHex: 0xC9973F, textLightHex: 0x7D5E27, textDarkHex: 0xCA9943,
                buttonHex: 0x8F6B2D, selectedLightHex: 0xF3EADA, selectedDarkHex: 0x42331C
            )
        case .sakura:
            return AccentPalette(
                lineHex: 0xC97B8E, textLightHex: 0x87525F, textDarkHex: 0xD18D9E,
                buttonHex: 0x9D606F, selectedLightHex: 0xF3E6E6, selectedDarkHex: 0x422D2D
            )
        case .nightBlue:
            return AccentPalette(
                lineHex: 0x4A6FA5, textLightHex: 0x436495, textDarkHex: 0x8BA3C5,
                buttonHex: 0x4A6FA5, selectedLightHex: 0xE0E4E9, selectedDarkHex: 0x262A32
            )
        case .custom:
            return nil
        }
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
