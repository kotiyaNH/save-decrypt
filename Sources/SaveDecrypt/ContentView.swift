import SwiftUI

/// 地图画式窗口骨架：整个 App 住在一块可拖动/缩放的主面板里。
/// 标题栏右侧圆形窗口按钮 −/□/×，标题栏下胶囊菜单栏切换页面，
/// 底部状态栏汇总就绪状态/队列数/损坏检测结论。
/// 页面仍由 TabView 保活（只隐藏系统标签栏），切页不丢队列，
/// DecryptView 的 onAppear/onDisappear 呈现闸门语义不变。
/// 面板收起/关闭时内容只压到 0 高度不卸载，队列与页面状态不丢。
struct ContentView: View {
    @State private var showingSplash = true
    @State private var selectedTab = 0
    /// 外部文件到达时分享面板/清理确认框/设置页弹窗开着：先不切
    /// tab，免得把模态面板顶掉（确认框被顶掉还会让闸门无人释放，
    /// 清理结果弹窗被顶掉则失败信息直接丢失），
    /// 等面板关闭广播到了再切过去。
    @State private var deferredExternalOpen = false
    /// 底部状态栏文案，由 DecryptView 按队列/检测结论实时上报
    @State private var shellStatus = "就绪 · 队列 0 · 检测：未检测"
    // MARK: 面板布局状态（只动 offset/frame，不重建内容层）
    /// 面板相对居中位置的偏移，渲染时钳制在屏内
    @State private var panelOffset: CGSize = .zero
    /// 用户拖右下角定下的面板尺寸；nil = 默认尺寸（随窗口大小）
    @State private var panelSize: CGSize? = nil
    /// − 收起：只剩标题栏，内容压 0 高不卸载
    @State private var panelCollapsed = false
    /// × 在解密页关闭面板：只剩「重新打开」胶囊，内容不卸载
    @State private var panelClosed = false
    /// 拖动/缩放手势起点快照，nil = 手势未开始
    @State private var dragStartOffset: CGSize? = nil
    @State private var resizeStartSize: CGSize? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let pageTitles = ["解密", "记录", "设置"]
    private let pageIcons = ["lock.open", "clock.arrow.circlepath", "gearshape"]
    private let titleBarHeight: CGFloat = 46

    var body: some View {
        ZStack {
            GeometryReader { geo in
                shell(container: geo.size)
            }
            .blur(radius: showingSplash ? 18 : 0)
            .scaleEffect(showingSplash ? 1.04 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: showingSplash)
            // 开屏期间主页不可点、不可被旁白聚焦，避免隔着开屏误操作
            .allowsHitTesting(!showingSplash)
            .accessibilityHidden(showingSplash)
        }
        .onOpenURL { url in
            // 从「文件」/分享菜单打开：切到解密页并把文件交给 DecryptView。
            // 面板收起/关闭时先展开，免得文件进了看不见的页面。
            // 分享面板/清理确认框/设置页弹窗开着时切 tab 会把模态
            // 面板顶掉，文件先暂存（DecryptView 忙碌时也会暂存），
            // 面板关了再切。
            showingSplash = false
            panelClosed = false
            panelCollapsed = false
            if JobGate.sharing || JobGate.confirmingCleanup
                || JobGate.modalAlert {
                if selectedTab != 0 { deferredExternalOpen = true }
            } else {
                selectedTab = 0
                deferredExternalOpen = false
            }
            PendingOpenFile.enqueue([url])
            NotificationCenter.default.post(name: .openSaveFile, object: url)
        }
        .onReceive(NotificationCenter.default.publisher(for: .shareSheetClosed)) { _ in
            resumeDeferredExternalOpen()
        }
        .onReceive(NotificationCenter.default.publisher(for: .cleanupConfirmEnded)) { _ in
            resumeDeferredExternalOpen()
        }
        .onReceive(NotificationCenter.default.publisher(for: .storageCleaned)) { _ in
            // 确认清理并执行完走的是这个广播，不是 cleanupConfirmEnded；
            // 若清理结果弹窗已同步占住 modalAlert，resume 会等它关掉
            resumeDeferredExternalOpen()
        }
        .onReceive(NotificationCenter.default.publisher(for: .modalAlertClosed)) { _ in
            resumeDeferredExternalOpen()
        }
        .onChange(of: selectedTab) { _, tab in
            // 已手动切到解密页，延后的切换作废，别日后突然跳页
            if tab == 0 { deferredExternalOpen = false }
        }
        .overlay {
            if showingSplash {
                SplashView(isShowing: $showingSplash)
                    .zIndex(1)
            }
        }
    }

    // MARK: - 窗口骨架

    @ViewBuilder
    private func shell(container: CGSize) -> some View {
        let size = effectivePanelSize(container: container)
        let offset = clampedOffset(panelOffset, size: size, container: container)
        ZStack {
            // 面板外背景：语义底色 + 祖母绿微光，深浅跟随系统
            LinearGradient(
                colors: [Color.sdEmerald.opacity(0.16), Color.sdBackground],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            panel(container: container, size: size)
                .frame(
                    width: size.width,
                    height: panelClosed ? 0
                        : (panelCollapsed ? titleBarHeight : size.height)
                )
                .background(
                    Color.sdBackground,
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.sdEmerald.opacity(0.35), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: Color.black.opacity(0.18), radius: 18, y: 6)
                .offset(offset)
                .opacity(panelClosed ? 0 : 1)
                .allowsHitTesting(!panelClosed)
                .accessibilityHidden(panelClosed)

            if panelClosed {
                restoreButton
            }
        }
        .frame(width: container.width, height: container.height)
    }

    /// 主内容面板：标题栏 + 胶囊菜单 + 页面 + 底部状态栏。
    /// 收起/关闭时菜单、页面、状态栏压 0 高隐藏但不卸载，
    /// TabView 保活与各页状态（队列/搜索/设置弹窗闸门）不受影响。
    private func panel(container: CGSize, size: CGSize) -> some View {
        let hidden = panelCollapsed || panelClosed
        return VStack(spacing: 0) {
            titleBar(container: container, size: size)
            capsuleMenu
                .frame(height: hidden ? 0 : nil)
                .opacity(hidden ? 0 : 1)
                .clipped()
                .allowsHitTesting(!hidden)
                .accessibilityHidden(hidden)
            tabs
                .frame(maxWidth: .infinity)
                .frame(height: hidden ? 0 : nil)
                .frame(maxHeight: hidden ? 0 : .infinity)
                .opacity(hidden ? 0 : 1)
                .clipped()
                .allowsHitTesting(!hidden)
                .accessibilityHidden(hidden)
            statusBar
                .frame(height: hidden ? 0 : nil)
                .opacity(hidden ? 0 : 1)
                .clipped()
                .allowsHitTesting(!hidden)
                .accessibilityHidden(hidden)
        }
        .overlay(alignment: .bottomTrailing) {
            if !hidden {
                resizeHandle(container: container, size: size)
            }
        }
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            DecryptView(shellStatus: $shellStatus)
                .tabItem { Label("解密", systemImage: "lock.open") }
                .tag(0)
                .toolbar(.hidden, for: .tabBar)
            HistoryView()
                .tabItem { Label("记录", systemImage: "clock.arrow.circlepath") }
                .tag(1)
                .toolbar(.hidden, for: .tabBar)
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(2)
                .toolbar(.hidden, for: .tabBar)
        }
    }

    // MARK: 标题栏：拖动移动 / 双击复位 / 圆形窗口按钮

    private func titleBar(container: CGSize, size: CGSize) -> some View {
        HStack(spacing: 8) {
            // 拖动区（图标+标题+空白）：拖标题栏移动面板，
            // 双击复位布局；窗口按钮不在拖动区内，点按不被手势抢
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.sdEmerald)
                    .frame(width: 10, height: 10)
                Text("存档解密")
                    .font(.headline)
                    .lineLimit(1)
                    .accessibilityIdentifier("homeRoot")
                Text(panelCollapsed
                     ? "已收起 · 点 − 展开"
                     : pageTitles[selectedTab])
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        if dragStartOffset == nil {
                            dragStartOffset = clampedOffset(
                                panelOffset, size: size, container: container
                            )
                        }
                        let start = dragStartOffset ?? .zero
                        panelOffset = clampedOffset(
                            CGSize(
                                width: start.width + value.translation.width,
                                height: start.height + value.translation.height
                            ),
                            size: size, container: container
                        )
                    }
                    .onEnded { _ in dragStartOffset = nil }
            )
            .onTapGesture(count: 2) { resetLayout() }
            .accessibilityLabel("存档解密面板标题栏")
            .accessibilityHint("拖动移动面板，双击复位布局")

            windowButton(
                symbol: "minus", color: Color.sdAmber,
                label: panelCollapsed ? "展开面板" : "收起面板",
                identifier: "windowCollapse"
            ) {
                animateLayout { panelCollapsed.toggle() }
            }
            windowButton(
                symbol: "square", color: Color.sdEmerald,
                label: "复位布局",
                identifier: "windowReset"
            ) {
                resetLayout()
            }
            windowButton(
                symbol: "xmark", color: Color.orange,
                label: selectedTab == 0 ? "关闭面板" : "关闭并回到解密页",
                identifier: "windowClose"
            ) {
                animateLayout {
                    if selectedTab != 0 {
                        // × 先回解密页；在解密页再点才真关闭面板
                        selectedTab = 0
                        panelCollapsed = false
                    } else {
                        panelClosed = true
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: titleBarHeight)
        .background(Color.primary.opacity(0.04))
        .overlay(alignment: .bottom) {
            Divider().overlay(Color.primary.opacity(0.08))
        }
    }

    /// 圆形窗口按钮：彩色描边+浅底，36pt 点按区
    private func windowButton(
        symbol: String, color: Color, label: String, identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.16), in: Circle())
                .overlay(Circle().stroke(color.opacity(0.55), lineWidth: 1))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    // MARK: 胶囊菜单栏

    private var capsuleMenu: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pageTitles.indices, id: \.self) { index in
                    let selected = selectedTab == index
                    Button {
                        selectedTab = index
                    } label: {
                        Label(pageTitles[index], systemImage: pageIcons[index])
                            .font(.subheadline.weight(selected ? .bold : .regular))
                            .lineLimit(1)
                            .foregroundStyle(selected
                                ? Color(uiColor: .systemBackground)
                                : Color.primary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 36)
                            .background(
                                selected
                                    ? Color.sdEmerald
                                    : Color.primary.opacity(0.06),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(
                                    selected
                                        ? Color.sdEmerald
                                        : Color.primary.opacity(0.12),
                                    lineWidth: 1
                                )
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(pageTitles[index])
                    .accessibilityIdentifier(
                        ["tabDecrypt", "tabHistory", "tabSettings"][index])
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(Color.primary.opacity(0.02))
        .overlay(alignment: .bottom) {
            Divider().overlay(Color.primary.opacity(0.08))
        }
    }

    // MARK: 底部状态栏

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.sdEmerald)
                .frame(width: 8, height: 8)
            Text(shellStatus)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        // 右侧给缩放手柄留位，状态文案不被手柄盖住
        .padding(.leading, 14)
        .padding(.trailing, 52)
        .frame(height: 34)
        .background(Color.primary.opacity(0.04))
        .overlay(alignment: .top) {
            Divider().overlay(Color.primary.opacity(0.08))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("状态：\(shellStatus)")
        .accessibilityIdentifier("statusBar")
    }

    // MARK: 右下角缩放手柄

    private func resizeHandle(container: CGSize, size: CGSize) -> some View {
        Image(systemName: "arrow.down.right")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Color(uiColor: .systemBackground))
            .frame(width: 28, height: 28)
            .background(Color.sdEmerald, in: Circle())
            .shadow(color: Color.sdEmerald.opacity(0.45), radius: 6, y: 2)
            // 手柄总高压在状态栏内，不盖底部主按钮右角
            .frame(width: 34, height: 34)
            .contentShape(Circle())
            .padding(2)
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        if resizeStartSize == nil {
                            resizeStartSize = size
                        }
                        let start = resizeStartSize ?? size
                        panelSize = clampedSize(
                            CGSize(
                                width: start.width + value.translation.width,
                                height: start.height + value.translation.height
                            ),
                            container: container
                        )
                        // 缩放后偏移可能出界，立刻钳回屏内
                        panelOffset = clampedOffset(
                            panelOffset,
                            size: effectivePanelSize(container: container),
                            container: container
                        )
                    }
                    .onEnded { _ in resizeStartSize = nil }
            )
            .accessibilityLabel("调整面板大小")
            .accessibilityHint("拖动缩放面板")
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = direction == .increment ? 24 : -24
                panelSize = clampedSize(
                    CGSize(width: size.width + step, height: size.height + step),
                    container: container
                )
            }
    }

    /// × 关闭后的恢复入口：绿色胶囊主按钮，点按重新打开面板
    private var restoreButton: some View {
        VStack(spacing: 14) {
            Image(systemName: "cube.fill")
                .font(.system(size: 40))
                .foregroundStyle(Color.sdEmerald)
            Text("存档解密")
                .font(.title3.bold())
            Button {
                animateLayout {
                    panelClosed = false
                    panelCollapsed = false
                }
            } label: {
                Label("重新打开面板", systemImage: "rectangle.on.rectangle")
                    .font(.headline)
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .padding(.horizontal, 22)
                    .frame(minHeight: 46)
                    .background(Color.sdEmerald, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("restorePanel")
            .shadow(color: Color.sdEmerald.opacity(0.45), radius: 12, y: 4)
        }
        .padding(28)
        .background(
            .ultraThinMaterial,
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.sdEmerald.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - 面板几何：默认尺寸 / 最小尺寸 / 屏内钳制

    /// 默认面板几乎占满可用区（iPad 限宽居中，留拖动余量）；
    /// 用户缩放后用其尺寸，但始终钳在最小尺寸与屏内之间，
    /// 旋转/分屏改变窗口后也不会出界或小到不可用。
    private func effectivePanelSize(container: CGSize) -> CGSize {
        let fallback = CGSize(
            width: min(container.width - 20, 1240),
            height: min(container.height - 20, 1100)
        )
        return clampedSize(panelSize ?? fallback, container: container)
    }

    private func clampedSize(_ proposed: CGSize, container: CGSize) -> CGSize {
        let maxWidth = max(240, container.width - 16)
        let maxHeight = max(320, container.height - 16)
        let minWidth = min(300, maxWidth)
        let minHeight = min(420, maxHeight)
        return CGSize(
            width: min(max(proposed.width, minWidth), maxWidth),
            height: min(max(proposed.height, minHeight), maxHeight)
        )
    }

    /// 偏移钳制：面板四边不超出可用区（安全区内）
    private func clampedOffset(
        _ proposed: CGSize, size: CGSize, container: CGSize
    ) -> CGSize {
        let maxX = max(0, (container.width - size.width) / 2)
        let panelHeight = panelCollapsed ? titleBarHeight : size.height
        let maxY = max(0, (container.height - panelHeight) / 2)
        return CGSize(
            width: min(max(proposed.width, -maxX), maxX),
            height: min(max(proposed.height, -maxY), maxY)
        )
    }

    /// □ / 双击标题栏：偏移清零、尺寸回默认、展开面板
    private func resetLayout() {
        animateLayout {
            panelOffset = .zero
            panelSize = nil
            panelCollapsed = false
            panelClosed = false
        }
    }

    private func animateLayout(_ changes: () -> Void) {
        if reduceMotion {
            changes()
        } else {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                changes()
            }
        }
    }

    private func resumeDeferredExternalOpen() {
        guard deferredExternalOpen,
              !JobGate.sharing, !JobGate.confirmingCleanup,
              !JobGate.modalAlert else { return }
        deferredExternalOpen = false
        selectedTab = 0
    }
}
