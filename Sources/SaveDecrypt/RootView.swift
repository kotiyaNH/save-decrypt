import SwiftUI
import UIKit

/// 外壳导航：手机系统 TabView 三页单栏，iPad NavigationSplitView
/// 三栏（左导航 + 中队列/列表/分类 + 右详情），
/// 手机绝不做多窗口/悬浮外壳。外部打开文件在此接线：引导不挡、模态忙时
/// 延后切页，文件经 PendingOpenFile + 广播交给解密模块。
struct RootView: View {
    enum AppSection: String, CaseIterable, Identifiable {
        case decrypt = "解密"
        case history = "记录"
        case settings = "设置"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .decrypt: return "lock"
            case .history: return "list.bullet"
            case .settings: return "gearshape"
            }
        }
        var identifier: String {
            switch self {
            case .decrypt: return "tabDecrypt"
            case .history: return "tabHistory"
            case .settings: return "tabSettings"
            }
        }
    }

    @StateObject private var store: RecordStore
    @StateObject private var options: OptionsStore
    @StateObject private var decryptSession: DecryptSession
    @StateObject private var historySession: HistorySession
    @StateObject private var settingsSession: SettingsSession

    @State private var section: AppSection = .decrypt
    @State private var editMode: EditMode = .inactive
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// 外部文件到达时分享面板/清理确认/设置弹窗开着：先不切页，
    /// 免得把模态面板顶掉，等面板关闭广播到了再切。
    @State private var deferredExternalOpen = false
    @AppStorage("onboarding.seen.v1") private var seenOnboarding = false
    /// 外观颜色：预设名 + 自定义色（0xRRGGBB），重启保留
    @AppStorage("appearance.preset") private var appearancePreset =
        AppearancePreset.terracotta.rawValue
    @AppStorage("appearance.customHex") private var appearanceCustomHex = 0xD97757

    private var accent: AccentPalette {
        AppearancePreset.resolve(
            presetRaw: appearancePreset, customHex: appearanceCustomHex
        )
    }
    @State private var showingOnboarding: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = RecordStore()
        let options = OptionsStore()
        _store = StateObject(wrappedValue: store)
        _options = StateObject(wrappedValue: options)
        _decryptSession = StateObject(
            wrappedValue: DecryptSession(store: store, options: options)
        )
        _historySession = StateObject(wrappedValue: HistorySession())
        _settingsSession = StateObject(
            wrappedValue: SettingsSession(options: options)
        )
        // 首次打开才放引导；模拟器验收运行跳过（不写标记）
        let seen = UserDefaults.standard.bool(forKey: "onboarding.seen.v1")
        let acceptance = ProcessInfo.processInfo.environment["SIM_ACCEPTANCE"] == "1"
        _showingOnboarding = State(initialValue: !seen && !acceptance)
    }

    /// 三栏只给 iPad：大屏 iPhone（Plus/Max）横屏是 regular 宽 +
    /// compact 高，只看宽度会误入 iPad 三栏挤在手机横屏里。
    /// 判档三条件全满足才分栏：iPad 设备 + regular 宽 + 非
    /// compact 高；iPad 分屏窄窗（compact 宽）走手机单栏。
    private var useSplitShell: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
            && horizontalSizeClass == .regular
            && verticalSizeClass != .compact
    }

    var body: some View {
        Group {
            if useSplitShell {
                splitShell
            } else {
                tabShell
            }
        }
        .environmentObject(store)
        .environment(\.sdAccent, accent)
        // iPhone 横屏 compact 高才收紧；iPad 三栏恒 regular 高不受影响
        .environment(\.sdCompactHeight, verticalSizeClass == .compact)
        .tint(accent.text)
        // 只对预设切换挂整壳弹簧；自定义取色拖动每 tick 都写
        // customHex，挂上会全应用弹簧追手指、松手还晃，拖动直达
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: appearancePreset
        )
        .fullScreenCover(isPresented: $showingOnboarding) {
            OnboardingView {
                seenOnboarding = true
                withSDSpring(reduceMotion: reduceMotion) {
                    showingOnboarding = false
                }
            }
            .interactiveDismissDisabled(true)
        }
        .onChange(of: settingsSession.rewatchRequested) { _, requested in
            if requested {
                settingsSession.rewatchRequested = false
                withSDSpring(reduceMotion: reduceMotion) {
                    showingOnboarding = true
                }
            }
        }
        .onOpenURL { url in
            // 外部打开不被引导挡住：关引导并标记已看，直接进解密页。
            // 分享面板/清理确认/设置弹窗开着时切页会把模态顶掉，
            // 文件先暂存，面板关了再切。
            showingOnboarding = false
            seenOnboarding = true
            if JobGate.sharing || JobGate.confirmingCleanup
                || JobGate.modalAlert {
                if section != .decrypt { deferredExternalOpen = true }
            } else {
                section = .decrypt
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
            resumeDeferredExternalOpen()
        }
        .onReceive(NotificationCenter.default.publisher(for: .modalAlertClosed)) { _ in
            resumeDeferredExternalOpen()
        }
        .onChange(of: section) { _, newSection in
            // 已手动切到解密页，延后的切换作废，别日后突然跳页
            if newSection == .decrypt { deferredExternalOpen = false }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                decryptSession.sceneBecameActive()
            }
        }
    }

    // MARK: - 手机：自定义贴底栏（B：发丝线 + 选中短线，零悬浮）

    /// 系统 TabView 无法贴合 B 形态（贴底发丝线+选中短线），
    /// 改自定义底栏：三页常驻 ZStack 保导航/编辑状态，
    /// 非当前页关触摸与无障碍；底栏在安全区内、背景延到屏底。
    private var tabShell: some View {
        VStack(spacing: 0) {
            ZStack {
                DecryptView(session: decryptSession)
                    .sdTabTransition(
                        isActive: section == .decrypt, reduceMotion: reduceMotion
                    )
                    .allowsHitTesting(section == .decrypt)
                    .accessibilityHidden(section != .decrypt)
                HistoryView(session: historySession)
                    .sdTabTransition(
                        isActive: section == .history, reduceMotion: reduceMotion
                    )
                    .allowsHitTesting(section == .history)
                    .accessibilityHidden(section != .history)
                SettingsView(session: settingsSession, appearancePreset: $appearancePreset, appearanceCustomHex: $appearanceCustomHex)
                    .sdTabTransition(
                        isActive: section == .settings, reduceMotion: reduceMotion
                    )
                    .allowsHitTesting(section == .settings)
                    .accessibilityHidden(section != .settings)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            bottomBar
        }
        .environment(\.editMode, $editMode)
        .background(accent.paper.ignoresSafeArea())
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 0) {
                ForEach(AppSection.allCases) { item in
                    bottomBarButton(item)
                }
            }
        }
        .background(accent.paper.ignoresSafeArea(edges: .bottom))
    }

    private func bottomBarButton(_ item: AppSection) -> some View {
        let selected = section == item
        return Button {
            withSDSpring(reduceMotion: reduceMotion) { section = item }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item.icon)
                    .font(.body)
                    .accessibilityHidden(true)
                Text(item.rawValue)
                    .font(.caption.weight(selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? accent.ink : accent.muted)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(selected ? accent.line : Color.clear)
                    .frame(width: 36, height: 3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.rawValue)
        .accessibilityIdentifier(item.identifier)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion), value: section
        )
    }

    // MARK: - iPad：NavigationSplitView 三栏

    private var splitShell: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List {
                Section {
                    ForEach(AppSection.allCases) { item in
                        Button {
                            withSDSpring(reduceMotion: reduceMotion) {
                                section = item
                            }
                        } label: {
                            Label(item.rawValue, systemImage: item.icon)
                                .foregroundStyle(section == item ? accent.text : accent.ink)
                        }
                        .listRowBackground(
                            section == item ? accent.selectedFill : accent.paper
                        )
                        .listRowSeparatorTint(accent.border)
                        .animation(
                            SDMotion.animation(reduceMotion: reduceMotion),
                            value: section
                        )
                        .accessibilityIdentifier(item.identifier)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: SDTheme.Space.tight) {
                        Text("存档解密")
                            .font(SDTheme.serifHeadline(24))
                            .foregroundStyle(accent.ink)
                            .textCase(nil)
                        Text(".zip / .mcworld · 本地离线")
                            .font(.caption)
                            .foregroundStyle(accent.muted)
                            .textCase(nil)
                    }
                    .padding(.vertical, SDTheme.Space.tight)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(accent.paper.ignoresSafeArea())
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
        } content: {
            Group {
            switch section {
            case .decrypt:
                DecryptQueueColumn(session: decryptSession)
            case .history:
                HistoryListColumn(session: historySession)
            case .settings:
                SettingsCategoryColumn(session: settingsSession)
            }
            }
            .id(section)
            .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
            .animation(
                SDMotion.animation(reduceMotion: reduceMotion), value: section
            )
        } detail: {
            Group {
            switch section {
            case .decrypt:
                DecryptDetailColumn(session: decryptSession)
            case .history:
                historyDetail
            case .settings:
                SettingsDetailColumn(session: settingsSession, appearancePreset: $appearancePreset, appearanceCustomHex: $appearanceCustomHex)
            }
            }
            .id(section)
            .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
            .animation(
                SDMotion.animation(reduceMotion: reduceMotion), value: section
            )
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private var historyDetail: some View {
        if let id = historySession.selectedRecordID,
           let record = store.records.first(where: { $0.id == id }) {
            RecordDetailView(
                record: record,
                session: historySession,
                dismissAfterDelete: false
            )
        } else {
            SpineLayout {
            ContentUnavailableView {
                Label("选择一条记录", systemImage: "clock.arrow.circlepath")
            } description: {
                Text("在左侧列表点一条记录，这里显示转换详情与结果文件。")
                    .foregroundStyle(accent.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(accent.paper.ignoresSafeArea())
            }
        }
    }

    private func resumeDeferredExternalOpen() {
        guard deferredExternalOpen,
              !JobGate.sharing, !JobGate.confirmingCleanup,
              !JobGate.modalAlert else { return }
        deferredExternalOpen = false
        section = .decrypt
    }
}
