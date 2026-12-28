import SwiftUI
import UIKit

/// 橙线主题：陶土橙 + 浅色奶油纸 / 深色暖黑，衬线大标题。
/// 语义色深浅双套，数值经对比度计算（正文 ≥4.5:1）：
/// 浅：墨 #2B2118/纸 #FAF9F5 = 14.95，次级 #6E5D4C/纸 = 5.98，
/// 橙字 #A84E2B/纸 = 5.26，主按钮底 #B4552D/白字 = 4.91。
/// 深：墨 #F3EAE0/暖黑 #1C1712 = 14.95，次级 #B8A48E/暖黑 = 7.40，
/// 橙字 #E89B78/暖黑 = 7.95。装饰橙线 #D97757 只作线条与大图形，
/// 不承载小字（浅底上仅 2.96:1）。
enum SDTheme {
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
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
    /// 陶土橙：钥匙齿线、选中描边、大图形
    static let orange = dynamic(light: 0xD97757, dark: 0xD97757)
    /// 橙色文字（小字用深一档保对比）
    static let orangeText = dynamic(light: 0xA84E2B, dark: 0xE89B78)
    /// 主按钮底色（白字对比 4.91:1）
    static let buttonFill = dynamic(light: 0xB4552D, dark: 0xB4552D)
    /// 完好 / 成功
    static let success = dynamic(light: 0x2E6B34, dark: 0x8FCB9B)
    /// 警告 / 旧版加密
    static let warning = dynamic(light: 0x9A6200, dark: 0xE3B341)
    /// 损坏 / 失败
    static let danger = dynamic(light: 0xB3261E, dark: 0xF2B8B5)
    /// 选中行底色
    static let selectedFill = dynamic(light: 0xF3E7D8, dark: 0x3A2C20)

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
