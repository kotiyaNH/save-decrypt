import SwiftUI
import UIKit

// MARK: - 钥匙齿线（存档解密自己的橙线语言）

/// B 方案左侧竖钥匙齿线脊柱：竖线向右错落折出齿口，
/// 齿深/齿长逐个不同（钥匙齿错落），主题线条色绘制。
/// 只作骨架不挡触摸：布局里占独立窄列，本身 hitTesting 关。
struct KeyTeethSpine: Shape {
    /// 齿口位置（占高比例）与齿深（占宽比例），错落排布
    private static let teeth: [(at: Double, depth: Double, length: Double)] = [
        (0.16, 0.72, 0.030), (0.34, 0.45, 0.020), (0.47, 0.85, 0.038),
        (0.63, 0.52, 0.024), (0.78, 0.68, 0.032), (0.90, 0.40, 0.018),
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let spineX = rect.minX + rect.width * 0.18
        path.move(to: CGPoint(x: spineX, y: rect.minY))
        for tooth in Self.teeth {
            let toothY = rect.minY + rect.height * tooth.at
            let toothBottom = toothY + rect.height * tooth.length
            let toothX = spineX + rect.width * tooth.depth
            path.addLine(to: CGPoint(x: spineX, y: toothY))
            path.addLine(to: CGPoint(x: toothX, y: toothY))
            path.addLine(to: CGPoint(x: toothX, y: toothBottom))
            path.addLine(to: CGPoint(x: spineX, y: toothBottom))
        }
        path.addLine(to: CGPoint(x: spineX, y: rect.maxY))
        return path
    }
}

/// 脊柱布局：左窄列齿线 + 右主内容，齿线贯穿整页高。
/// 横屏紧凑时窄列收窄、内容不挤。iPad 只挂主内容区，
/// 侧栏/中栏不挂。齿线列不吃触摸、不进无障碍树。
struct SpineLayout<Content: View>: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.sdCompactHeight) private var compactHeight
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) {
            KeyTeethSpine()
                .stroke(
                    accent.line,
                    style: StrokeStyle(
                        lineWidth: 3, lineCap: .butt, lineJoin: .miter
                    )
                )
                .frame(width: compactHeight ? 26 : 36)
                .frame(maxHeight: .infinity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(accent.paper.ignoresSafeArea())
    }
}

/// 发丝线：平铺分行用，主题边框色 1pt。
struct Hairline: View {
    @Environment(\.sdAccent) private var accent
    var body: some View {
        Rectangle()
            .fill(accent.border)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// 锁扣弧标记：线勾出锁梁与锁体底边，无圆点。
struct LockArcMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let inset = rect.width * 0.22
        let arcRect = CGRect(
            x: rect.minX + inset,
            y: rect.minY + rect.height * 0.08,
            width: rect.width - inset * 2,
            height: rect.height * 0.84
        )
        path.move(to: CGPoint(x: arcRect.minX, y: arcRect.maxY))
        path.addLine(to: CGPoint(x: arcRect.minX, y: arcRect.minY + arcRect.width / 2))
        path.addArc(
            center: CGPoint(x: arcRect.midX, y: arcRect.minY + arcRect.width / 2),
            radius: arcRect.width / 2,
            startAngle: .degrees(180),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: arcRect.maxX, y: arcRect.maxY))
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.08, y: arcRect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.08, y: arcRect.maxY))
        return path
    }
}

// MARK: - 平铺模块与行

/// B 方案平铺模块：砍卡片，只在模块顶压一条发丝线分行，
/// 内容直接落在画布上。保留 sdCard 调用名免全仓改名。
struct CardModifier: ViewModifier {
    @Environment(\.sdAccent) private var accent
    @Environment(\.sdCompactHeight) private var compactHeight

    func body(content: Content) -> some View {
        content
            .padding(.vertical, compactHeight ? SDTheme.Space.tight : SDTheme.Space.group)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(accent.border)
                    .frame(height: 1)
            }
    }
}

extension View {
    func sdCard() -> some View { modifier(CardModifier()) }

    /// 入场：依次上浮淡入（渐亮不硬切），减少动态时直接呈现。
    /// Tab 页切换过渡：新页从轻微下沉+缩小弹簧浮正，
    /// 减少动态时只淡入。挂在每个 Tab 内容上，isActive 翻转即触发。
    func sdTabTransition(isActive: Bool, reduceMotion: Bool) -> some View {
        opacity(isActive ? 1 : 0)
            .scaleEffect(reduceMotion || isActive ? 1 : 0.98)
            .offset(y: reduceMotion || isActive ? 0 : 12)
            .animation(
                SDMotion.animation(reduceMotion: reduceMotion),
                value: isActive
            )
    }

    func entrance(_ appeared: Bool, delay: Double, reduceMotion: Bool) -> some View {
        opacity(reduceMotion || appeared ? 1 : 0)
            .offset(y: reduceMotion || appeared ? 0 : 20)
            .animation(
                reduceMotion
                    ? .easeInOut(duration: 0.2)
                    : SDMotion.entrance.delay(delay),
                value: appeared
            )
    }
}

/// 状态文字：砍胶囊底，只留状态色文字平铺在行右。
/// 对比按画布算，派生口径比旧芯片合成底更严，仍 ≥4.75。
struct StatusChip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(color)
            .contentTransition(.opacity)
            .animation(SDMotion.animation(reduceMotion: reduceMotion), value: text)
            .animation(SDMotion.animation(reduceMotion: reduceMotion), value: color)
    }
}

/// Form/List 节标题：系统默认次级标签色在奶油纸上只有约 3.37:1，
/// 改用 muted（纸上 5.98:1）保小字对比，字形仍是系统节标题口径。
struct SDSectionHeader: View {
    @Environment(\.sdAccent) private var accent
    let title: String

    var body: some View {
        Text(title)
            .font(SDTheme.serifHeadline(22))
            .foregroundStyle(accent.ink)
            .textCase(nil)
            .padding(.top, SDTheme.Space.tight)
    }
}

/// 模块小标题：衬线 + 钥匙齿短线点缀。
struct ModuleTitle: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.sdCompactHeight) private var compactHeight
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SDTheme.Space.tight) {
            Text(title)
                .font(SDTheme.serifHeadline(compactHeight ? 17 : 19))
                .foregroundStyle(accent.ink)
            if let trailing {
                Text(trailing)
                    .font(.caption)
                    .foregroundStyle(accent.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
    }
}

/// 信息行：标题/说明左、状态文字右，发丝线分隔由调用方加。
struct InfoRow: View {
    @Environment(\.sdAccent) private var accent
    let title: String
    let detail: String
    var chip: String? = nil
    var chipColor: Color? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SDTheme.Space.group) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(accent.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(accent.muted)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if let chip {
                StatusChip(text: chip, color: chipColor ?? accent.text)
            }
        }
        .padding(.vertical, SDTheme.Space.tight)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 主操作按钮（B：黑白反色方角，进内容流零悬浮）

/// 主按钮：ink 底 paper 字（深浅自动反色，对比同 ink/paper
/// 派生 ≥4.75），方角小圆角，标题左、主题色右箭头。
/// 禁用时整钮降透明但文字仍可读；命中高 56 ≥44。
struct PrimaryActionButton: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let systemImage: String?
    let action: () -> Void

    init(title: String, systemImage: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: SDTheme.Space.tight) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Image(systemName: "arrow.right")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(accent.inverseAccent)
                    .accessibilityHidden(true)
            }
            .font(.headline)
            .foregroundStyle(accent.paper)
            .padding(.horizontal, SDTheme.Space.page)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(accent.ink, in: RoundedRectangle(cornerRadius: 4))
            .contentShape(RoundedRectangle(cornerRadius: 4))
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .contentTransition(.opacity)
        .animation(SDMotion.animation(reduceMotion: reduceMotion), value: title)
        .animation(SDMotion.animation(reduceMotion: reduceMotion), value: accent.lineHex)
        .animation(SDMotion.animation(reduceMotion: reduceMotion), value: isEnabled)
    }
}

/// 系统分享面板（结果文件 / 密钥文本）。
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}
