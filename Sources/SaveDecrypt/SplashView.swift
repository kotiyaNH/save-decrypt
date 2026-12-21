import SwiftUI

/// 开屏动画：纯黑背景 → 图标放大定格 → 方块上移、锁飞右上
/// → 祖母绿颗粒散开 → 模糊消失进主页。全程约 2.2 秒。
struct SplashView: View {
    @Binding var isShowing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var iconScale: CGFloat = 0.35
    @State private var iconOpacity: Double = 0
    @State private var cubeOffsetY: CGFloat = 0
    @State private var lockOffset: CGSize = .zero
    @State private var lockScale: CGFloat = 1
    @State private var particlesProgress: Double = 0
    @State private var blurRadius: CGFloat = 0
    @State private var wholeOpacity: Double = 1

    private let emerald = Color(red: 0.16, green: 0.95, blue: 0.62)

    private struct Particle {
        let x: Double
        let y: Double
        let dx: Double
        let dy: Double
        let radius: Double
    }

    private let particles: [Particle] = {
        var result: [Particle] = []
        var seed: UInt64 = 0x2545F4914F6CDD1D
        func next() -> Double {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            return Double(seed % 10000) / 10000.0
        }
        for _ in 0..<70 {
            let angle: Double = next() * 6.28318
            let distance: Double = 60 + next() * 260
            result.append(Particle(
                x: 0.5 + (next() - 0.5) * 0.35,
                y: 0.46 + (next() - 0.5) * 0.3,
                dx: cos(angle) * distance,
                dy: sin(angle) * distance,
                radius: 1.5 + next() * 3.5
            ))
        }
        return result
    }()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            Canvas { context, size in
                guard particlesProgress > 0 else { return }
                for particle in particles {
                    let px: Double = particle.x * size.width + particle.dx * particlesProgress
                    let py: Double = particle.y * size.height + particle.dy * particlesProgress
                    let alpha: Double = max(0, 0.9 * (1 - particlesProgress))
                    let rect = CGRect(
                        x: px - particle.radius,
                        y: py - particle.radius,
                        width: particle.radius * 2,
                        height: particle.radius * 2
                    )
                    context.fill(Path(ellipseIn: rect), with: .color(emerald.opacity(alpha)))
                }
            }
            .ignoresSafeArea()

            ZStack {
                Image("GrassBlock")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 150, height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 34, style: .continuous)
                            .stroke(emerald.opacity(0.4), lineWidth: 1)
                    )
                    .shadow(color: emerald.opacity(0.35), radius: 16)
                    .offset(y: cubeOffsetY)

                Image(systemName: "lock.open.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
                    .offset(x: 46 + lockOffset.width, y: 48 + lockOffset.height)
                    .scaleEffect(lockScale)
            }
            .scaleEffect(iconScale)
            .opacity(iconOpacity)
        }
        .blur(radius: blurRadius)
        .opacity(wholeOpacity)
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task {
            await run()
        }
    }

    private func run() async {
        if reduceMotion {
            isShowing = false
            return
        }
        // 1. 图标放大定格
        withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) {
            iconScale = 1
            iconOpacity = 1
        }
        try? await Task.sleep(nanoseconds: 700_000_000)
        if Task.isCancelled { return }

        // 2. 方块上移、锁飞右上，颗粒散开
        withAnimation(.easeInOut(duration: 0.65)) {
            cubeOffsetY = -90
            lockOffset = CGSize(width: 120, height: -190)
            lockScale = 0.55
            particlesProgress = 1
        }
        try? await Task.sleep(nanoseconds: 650_000_000)
        if Task.isCancelled { return }

        // 3. 模糊消失
        withAnimation(.easeIn(duration: 0.45)) {
            blurRadius = 26
            wholeOpacity = 0
        }
        try? await Task.sleep(nanoseconds: 480_000_000)
        isShowing = false
    }
}
