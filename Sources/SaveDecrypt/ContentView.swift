import SwiftUI

struct ContentView: View {
    @State private var showingSplash = true
    @State private var selectedTab = 0
    /// 外部文件到达时分享面板/清理确认框/设置页弹窗开着：先不切
    /// tab，免得把模态面板顶掉（确认框被顶掉还会让闸门无人释放，
    /// 清理结果弹窗被顶掉则失败信息直接丢失），
    /// 等面板关闭广播到了再切过去。
    @State private var deferredExternalOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // iPad（iOS 18+）侧边栏导航，分屏窄宽自动收回底部标签栏；
            // iPhone 与旧系统保持底部标签栏。各页状态由 TabView 保活，
            // 切页不丢队列。
            Group {
                if #available(iOS 18.0, *) {
                    tabs.tabViewStyle(.sidebarAdaptable)
                } else {
                    tabs
                }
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
            // 分享面板/清理确认框/设置页弹窗开着时切 tab 会把模态
            // 面板顶掉，文件先暂存（DecryptView 忙碌时也会暂存），
            // 面板关了再切。
            showingSplash = false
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

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            DecryptView()
                .tabItem { Label("解密", systemImage: "lock.open") }
                .tag(0)
            HistoryView()
                .tabItem { Label("记录", systemImage: "clock.arrow.circlepath") }
                .tag(1)
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(2)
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
