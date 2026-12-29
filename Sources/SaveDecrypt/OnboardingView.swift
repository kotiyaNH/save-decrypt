import SwiftUI

/// 开屏引导三帧：选网易存档 / 先扫描再检测损坏 / 处理导出。
/// 首次只看一遍（外壳用 AppStorage 标记），设置里可重看，
/// 绝不每次冷启动都放。橙线完全动态游荡只在这里，
/// 线层不吃触摸，跳过/继续按钮恒可点，不卡首屏。
struct OnboardingView: View {
    @Environment(\.sdAccent) private var accent
    let onFinish: () -> Void
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sdCompactHeight) private var compactHeight

    private struct Page {
        let title: String
        let body: String
    }

    private let pages = [
        Page(
            title: "选一份\n网易存档",
            body: ".zip / .mcworld 都行，可多选排队处理，全程在本机。"
        ),
        Page(
            title: "先扫描\n再检测损坏",
            body: "加密扫描认出密钥，损坏检测只读文件结构，不动原存档。"
        ),
        Page(
            title: "处理完成\n导出结果",
            body: "解密可导出 .mcworld 导入国际版（选项里也能改成 .zip）；加密导出 .zip。记录里随时再分享。"
        ),
    ]

    var body: some View {
        ZStack {
            accent.paper.ignoresSafeArea()
            WanderingKeyLines(variant: page)
                .ignoresSafeArea()
                .animation(
                    SDMotion.animation(reduceMotion: reduceMotion),
                    value: page
                )

            VStack(alignment: .leading, spacing: 0) {
                TabView(selection: $page) {
                    ForEach(pages.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: compactHeight ? SDTheme.Space.tight : SDTheme.Space.group) {
                            Spacer()
                            LockArcMark()
                                .stroke(
                                    accent.line,
                                    style: StrokeStyle(
                                        lineWidth: 5, lineCap: .butt, lineJoin: .miter
                                    )
                                )
                                .frame(width: compactHeight ? 44 : 72, height: compactHeight ? 44 : 72)
                                .accessibilityHidden(true)
                            Text(pages[index].title)
                                .font(SDTheme.serifTitle(compactHeight ? 28 : 38))
                                .foregroundStyle(accent.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(pages[index].body)
                                .font(.body)
                                .foregroundStyle(accent.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, compactHeight ? SDTheme.Space.card : SDTheme.Space.page)
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                VStack(spacing: compactHeight ? SDTheme.Space.tight : SDTheme.Space.card) {
                    // 进度用线段不用圆点
                    HStack(spacing: SDTheme.Space.tight) {
                        ForEach(pages.indices, id: \.self) { index in
                            Rectangle()
                                .fill(index == page ? accent.text : accent.border)
                                .frame(height: 3)
                                .animation(
                                    SDMotion.animation(reduceMotion: reduceMotion),
                                    value: page
                                )
                        }
                    }
                    .accessibilityHidden(true)

                    PrimaryActionButton(
                        title: page == pages.count - 1 ? "开始使用" : "继续"
                    ) {
                        if page == pages.count - 1 {
                            onFinish()
                        } else {
                            withSDSpring(reduceMotion: reduceMotion) {
                                page += 1
                            }
                        }
                    }
                    .accessibilityIdentifier("onboardingNext")

                    Group {
                    if page < pages.count - 1 {
                        Button("跳过") { onFinish() }
                            .font(.subheadline)
                            .foregroundStyle(accent.muted)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                            .accessibilityIdentifier("onboardingSkip")
                    } else {
                        Text("设置里可重看引导")
                            .font(.caption)
                            .foregroundStyle(accent.muted)
                            .frame(minHeight: 44)
                    }
                    }
                    .transition(SDMotion.markTransition(reduceMotion: reduceMotion))
                    .animation(
                        SDMotion.animation(reduceMotion: reduceMotion),
                        value: page
                    )
                }
                .padding(.horizontal, compactHeight ? SDTheme.Space.card : SDTheme.Space.page)
                .padding(.bottom, compactHeight ? SDTheme.Space.group : SDTheme.Space.page)
            }
            .frame(maxWidth: compactHeight ? 640 : .infinity)
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("开屏引导，第 \(page + 1) 页，共 \(pages.count) 页")
    }
}
