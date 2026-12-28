import SwiftUI
import UIKit

// MARK: - 钥匙齿线（存档解密自己的橙线语言）

/// 静态钥匙齿线：横线下折出钥匙齿，线即钥匙轨迹。
/// 内容页只作点缀、静止；动态游荡只在开屏引导。
/// 线头 butt 截断，不带任何圆点。
struct KeyTeethLine: Shape {
    var teeth: Int = 2

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let top = rect.minY + rect.height * 0.25
        let bottom = rect.minY + rect.height * 0.85
        let toothWidth: CGFloat = 14
        let segment = rect.width / CGFloat(teeth + 1)
        path.move(to: CGPoint(x: rect.minX, y: top))
        for index in 0..<teeth {
            let toothX = rect.minX + segment * CGFloat(index + 1) - toothWidth
            path.addLine(to: CGPoint(x: toothX, y: top))
            path.addLine(to: CGPoint(x: toothX, y: bottom))
            path.addLine(to: CGPoint(x: toothX + toothWidth, y: bottom))
            path.addLine(to: CGPoint(x: toothX + toothWidth, y: top))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: top))
        return path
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

/// 开屏引导的完全动态游荡线：三条橙线持续横穿、摆动、带钥匙齿。
/// 只在引导页出现；减少动态时静止。不吃触摸、不进无障碍树。
struct WanderingKeyLines: View {
    @Environment(\.sdAccent) private var accent
    var variant: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // 后台/非活跃暂停：看不见不跑（30fps 封顶不变）
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || scenePhase != .active)) { timeline in
            Canvas { context, size in
                let time = reduceMotion
                    ? 0
                    : timeline.date.timeIntervalSinceReferenceDate
                drawLine(
                    context: context, size: size, time: time,
                    phase: Double(variant) * 2.1, amplitude: 0.16,
                    baseY: 0.34, speed: 0.55, width: 5,
                    opacity: 1, teeth: true
                )
                drawLine(
                    context: context, size: size, time: time,
                    phase: Double(variant) * 3.7 + 1.3, amplitude: 0.22,
                    baseY: 0.58, speed: -0.4, width: 3,
                    opacity: 0.45, teeth: false
                )
                drawLine(
                    context: context, size: size, time: time,
                    phase: Double(variant) * 5.3 + 2.6, amplitude: 0.12,
                    baseY: 0.78, speed: 0.32, width: 2,
                    opacity: 0.25, teeth: true
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawLine(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval,
        phase: Double,
        amplitude: Double,
        baseY: Double,
        speed: Double,
        width: CGFloat,
        opacity: Double,
        teeth: Bool
    ) {
        var path = Path()
        let steps = 48
        let drift = sin(time * 0.35 + phase) * 0.08
        for step in 0...steps {
            let fraction = Double(step) / Double(steps)
            let x = (fraction * 1.16 - 0.08) * size.width
            var y = baseY + drift
                + sin(fraction * 5.2 + phase + time * speed) * amplitude
                + sin(fraction * 11.0 - phase - time * speed * 0.7) * amplitude * 0.35
            // 钥匙齿：在两个位置向下折出齿形，齿随时间沿线游走
            if teeth {
                let toothPhase = (fraction * 2 + time * speed * 0.08 + phase)
                    .truncatingRemainder(dividingBy: 1)
                if toothPhase > 0.42, toothPhase < 0.5 {
                    y += 0.09
                }
            }
            let point = CGPoint(x: x, y: y * size.height)
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        context.stroke(
            path,
            with: .color(accent.line.opacity(opacity)),
            style: StrokeStyle(lineWidth: width, lineCap: .butt, lineJoin: .miter)
        )
    }
}

// MARK: - 卡片与行

/// 正文实色卡：玻璃只给承载层，正文不用玻璃叠玻璃。
struct CardModifier: ViewModifier {
    @Environment(\.sdAccent) private var accent
    @Environment(\.sdCompactHeight) private var compactHeight

    func body(content: Content) -> some View {
        content
            .padding(compactHeight ? SDTheme.Space.group : SDTheme.Space.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                accent.card,
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(accent.border, lineWidth: 1)
            )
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

/// 状态芯片：实色浅底 + 深色字，深浅都保对比。
struct StatusChip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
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
            .font(.footnote.weight(.semibold))
            .foregroundStyle(accent.muted)
            .textCase(nil)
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

/// 信息行：图标 + 标题/说明 + 右侧芯片，行间发丝线分隔由调用方加。
struct InfoRow: View {
    @Environment(\.sdAccent) private var accent
    let icon: String
    let title: String
    let detail: String
    var chip: String? = nil
    var chipColor: Color? = nil

    var body: some View {
        HStack(spacing: SDTheme.Space.group) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(accent.text)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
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

// MARK: - 主操作按钮（原生 Liquid Glass 承载层）

struct PrimaryActionButton: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                }
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(accent.buttonFill)
        .contentTransition(.opacity)
        .animation(SDMotion.animation(reduceMotion: reduceMotion), value: title)
        .animation(SDMotion.animation(reduceMotion: reduceMotion), value: accent.lineHex)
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
