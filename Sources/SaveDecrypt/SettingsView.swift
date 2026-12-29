import SwiftUI
import UserNotifications

/// 设置模块状态与逻辑：默认选项、存储占用与清理、通知权限、
/// 更新/链接/关于。清理口径与旧版一致：确认数字与执行删除
/// 同一冻结候选集，pending/Inbox 新鲜文件保留并报告。
@MainActor
final class SettingsSession: ObservableObject {
    enum Category: String, CaseIterable, Identifiable {
        case defaults = "默认选项"
        case appearance = "外观"
        case storage = "存储管理"
        case update = "检查更新"
        case links = "友情链接"
        case about = "关于"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .defaults: return "slider.horizontal.3"
            case .appearance: return "paintpalette"
            case .storage: return "internaldrive"
            case .update: return "arrow.down.circle"
            case .links: return "link"
            case .about: return "info.circle"
            }
        }
    }

    let options: OptionsStore
    /// 设置「重看引导」请求，外壳观察后呈现引导并复位
    @Published var rewatchRequested = false

    init(options: OptionsStore) {
        self.options = options
    }

    @Published var selectedCategory: Category = .defaults
    @Published private(set) var outputSizeText = "计算中…"
    @Published private(set) var stagingSizeText = "计算中…"
    @Published var showingCleanupConfirm = false
    @Published var cleanupMessage: String?
    @Published var showingNotifyDeniedAlert = false
    @Published private(set) var isCleaning = false
    @Published private(set) var isRefreshingCleanup = false

    private var refreshGeneration = 0
    private var cleanupAccepted = false
    /// 清理确认轮次令牌：切走页面作废旧轮次，旧刷新任务回来时
    /// 不能冒充新一轮弹框/改状态
    private var cleanupConfirmGeneration = 0
    /// 本页是否可见：不可见时设的 alert 不会真呈现，
    /// 不能计入 JobGate.modalAlert 隐形占用
    private var isVisible = false
    /// 两个 alert 各自是否持有 modalAlert 计数，保证 begin/end 配对
    private var notifyModalHeld = false
    private var cleanupModalHeld = false
    /// 通知被拒/清理结果回调时已有面板开着，先延后到面板关闭再弹
    private var pendingNotifyDeniedAlert = false
    private var pendingCleanupMessage: String?
    /// 通知开关代次令牌：每次拨动作废旧申请/同步回调
    private var notifyGeneration = 0

    /// 刷新占用时冻结的清理候选集：确认数字与执行删除必须是
    /// 同一批文件，连同占用与修改/创建时间一起冻结，执行时
    /// 对不上就保留。nil = 目录枚举失败，执行时点名报告。
    private struct CleanupCandidate {
        let url: URL
        let size: Int64?
        let modified: Date?
        let created: Date?
    }
    private var frozenOutputCandidates: [CleanupCandidate]?
    private var frozenStagingCandidates: [CleanupCandidate]?
    private var frozenInboxCandidates: [CleanupCandidate]?
    private var hasFrozenCleanupSnapshot = false

    /// 版本号读 Bundle，避免发版改了工程版本这里还显示旧号。
    var versionText: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "未知"
    }

    /// 从分享菜单/AirDrop「拷贝到本应用」时系统把副本放这里。
    private static var inboxDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    var cleanupResultBinding: Binding<Bool> {
        Binding(
            get: { self.cleanupMessage != nil },
            set: { if !$0 { self.cleanupMessage = nil } }
        )
    }

    var cleanupConfirmMessage: String {
        var text = "将删除处理结果（\(outputSizeText)）、待处理副本和外部打开副本（Inbox）（共 \(stagingSizeText)），原始存档不受影响。"
        if outputSizeText.hasPrefix("无法统计")
            || stagingSizeText.hasPrefix("无法统计") {
            text += "有目录无法枚举或占用无法统计，清理范围可能不完整；未能清理的目录执行后会点名报告。"
        }
        return text
    }

    // MARK: - 页面生命周期

    func pageAppeared() {
        isVisible = true
        // 已呈现过的过期弹窗不清会在回来时重弹；延后中从未呈现
        // 的提示保留，回来时补弹
        cleanupMessage = nil
        showingNotifyDeniedAlert = false
        releaseModalAlerts()
        isCleaning = JobGate.cleaning
        syncNotifyToggleWithPermission()
        presentPendingPresentations()
        Task { await refreshStorageSizes() }
    }

    func pageDisappeared() {
        isVisible = false
        cleanupMessage = nil
        showingNotifyDeniedAlert = false
        // onChange 在视图移除时可能不回调，计数在这里兜底释放
        releaseModalAlerts()
        // 刷新中或确认框开着就切走：作废本轮并放闸门；
        // 已点「清理」执行中则不碰，cleanupStorage 收尾放闸
        if !cleanupAccepted,
           isRefreshingCleanup || showingCleanupConfirm {
            cleanupConfirmGeneration += 1
            isRefreshingCleanup = false
            if JobGate.confirmingCleanup {
                JobGate.confirmingCleanup = false
                NotificationCenter.default.post(
                    name: .cleanupConfirmEnded, object: nil
                )
            }
            showingCleanupConfirm = false
        }
    }

    func sceneBecameActive() {
        syncNotifyToggleWithPermission()
        Task { await refreshStorageSizes() }
    }

    func handleBroadcast(_ name: Notification.Name) {
        switch name {
        case .shareSheetClosed, .cleanupConfirmEnded, .storageCleaned:
            presentPendingPresentations()
        default:
            break
        }
    }

    // MARK: - 弹窗计数与延后呈现

    func cleanupConfirmChanged(_ showing: Bool) {
        // 点对话框外关闭不走取消按钮，闸门必须在这里放掉
        if !showing, !cleanupAccepted, JobGate.confirmingCleanup {
            JobGate.confirmingCleanup = false
            NotificationCenter.default.post(
                name: .cleanupConfirmEnded, object: nil
            )
        }
        if !showing { presentPendingPresentations() }
    }

    func notifyDeniedAlertChanged(_ showing: Bool) {
        if showing {
            if isVisible, !notifyModalHeld {
                notifyModalHeld = true
                JobGate.beginModalAlert()
            }
        } else if notifyModalHeld {
            notifyModalHeld = false
            JobGate.endModalAlert()
            NotificationCenter.default.post(name: .modalAlertClosed, object: nil)
            presentPendingPresentations()
        }
    }

    func cleanupMessageChanged(_ message: String?) {
        if message != nil {
            if isVisible, !cleanupModalHeld {
                cleanupModalHeld = true
                JobGate.beginModalAlert()
            }
        } else if cleanupModalHeld {
            cleanupModalHeld = false
            JobGate.endModalAlert()
            NotificationCenter.default.post(name: .modalAlertClosed, object: nil)
            presentPendingPresentations()
        }
    }

    private func releaseModalAlerts() {
        var released = false
        if notifyModalHeld {
            notifyModalHeld = false
            JobGate.endModalAlert()
            released = true
        }
        if cleanupModalHeld {
            cleanupModalHeld = false
            JobGate.endModalAlert()
            released = true
        }
        if released {
            NotificationCenter.default.post(name: .modalAlertClosed, object: nil)
        }
    }

    /// 直接呈现清理结果：modalAlert 计数同步占住，不能等
    /// onChange——紧随的广播接收方当场就要靠这个计数判断。
    private func showCleanupMessageNow(_ message: String) {
        pendingCleanupMessage = nil
        if !cleanupModalHeld {
            cleanupModalHeld = true
            JobGate.beginModalAlert()
        }
        cleanupMessage = message
    }

    private func showNotifyDeniedAlertNow() {
        pendingNotifyDeniedAlert = false
        if !notifyModalHeld {
            notifyModalHeld = true
            JobGate.beginModalAlert()
        }
        showingNotifyDeniedAlert = true
    }

    /// 延后的提示在面板都关了之后补弹（清理结果优先）。
    /// 先让出一轮：触发广播可能已让解密页置起自动分享，
    /// 其计数要等 onChange 才落账，当场判断会抢呈现。
    private func presentPendingPresentations() {
        Task {
            await Task.yield()
            presentPendingPresentationsNow()
        }
    }

    private func presentPendingPresentationsNow() {
        guard isVisible, !JobGate.sharing, !JobGate.confirmingCleanup,
              !showingCleanupConfirm, !showingNotifyDeniedAlert,
              cleanupMessage == nil else { return }
        if let message = pendingCleanupMessage {
            pendingCleanupMessage = nil
            showCleanupMessageNow(message)
            return
        }
        if pendingNotifyDeniedAlert {
            pendingNotifyDeniedAlert = false
            guard !options.notifyWhenDone else { return }
            // 查真实权限再决定：已在系统设置开通就不能误报；
            // 查询期间开关被拨动（代次变化）整轮作废
            let generation = notifyGeneration
            Task {
                let settings = await UNUserNotificationCenter.current()
                    .notificationSettings()
                guard generation == notifyGeneration,
                      !options.notifyWhenDone else { return }
                if settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional
                    || settings.authorizationStatus == .ephemeral {
                    return
                }
                guard isVisible, !JobGate.sharing,
                      !JobGate.confirmingCleanup,
                      !showingCleanupConfirm,
                      !showingNotifyDeniedAlert,
                      cleanupMessage == nil else {
                    pendingNotifyDeniedAlert = true
                    return
                }
                showNotifyDeniedAlertNow()
            }
        }
    }

    /// 清理结果不能抢已有面板呈现，冲突/不可见时延后。
    private func setCleanupMessage(_ message: String) {
        guard isVisible else {
            pendingCleanupMessage = message
            return
        }
        if JobGate.sharing || showingNotifyDeniedAlert
            || cleanupMessage != nil {
            pendingCleanupMessage = message
        } else {
            showCleanupMessageNow(message)
        }
    }

    // MARK: - 通知开关

    /// 只在用户拨动本页开关时申请权限（两页共用同一选项）。
    var notifyBinding: Binding<Bool> {
        Binding(
            get: { self.options.notifyWhenDone },
            set: { enabled in
                self.notifyGeneration += 1
                self.pendingNotifyDeniedAlert = false
                self.options.notifyWhenDone = enabled
                if enabled {
                    self.requestNotifyPermission(generation: self.notifyGeneration)
                }
            }
        )
    }

    private func requestNotifyPermission(generation: Int) {
        Task {
            let granted = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])) ?? false
            guard generation == notifyGeneration else { return }
            if !granted {
                options.notifyWhenDone = false
                // 回调落地前已切走页面：延后到回页补弹
                guard isVisible else {
                    pendingNotifyDeniedAlert = true
                    return
                }
                if JobGate.sharing || JobGate.confirmingCleanup
                    || showingCleanupConfirm || cleanupMessage != nil
                    || showingNotifyDeniedAlert {
                    pendingNotifyDeniedAlert = true
                } else {
                    showNotifyDeniedAlertNow()
                }
            }
        }
    }

    private func syncNotifyToggleWithPermission() {
        guard options.notifyWhenDone else { return }
        let generation = notifyGeneration
        Task {
            let settings = await UNUserNotificationCenter.current()
                .notificationSettings()
            guard generation == notifyGeneration else { return }
            if settings.authorizationStatus == .denied
                || settings.authorizationStatus == .notDetermined {
                if options.notifyWhenDone { options.notifyWhenDone = false }
            }
        }
    }

    // MARK: - 存储占用与清理

    func requestCleanup() {
        // 处理/选文件进行中直接拦：任务在确认期间完成会产生
        // 确认数字之外的结果文件，被一并删掉不合理
        guard !JobGate.running, !JobGate.picking, !JobGate.cleaning,
              !JobGate.confirmingCleanup, !JobGate.sharing else {
            setCleanupMessage("正在处理或选择存档，等完成后再清理。")
            return
        }
        // 先刷新占用再弹确认；确认期间上闸，外部文件只暂存、
        // 新任务不能启动，确认数字对应的文件集合不会变
        cleanupConfirmGeneration += 1
        let attempt = cleanupConfirmGeneration
        cleanupAccepted = false
        isRefreshingCleanup = true
        JobGate.confirmingCleanup = true
        Task {
            var adopted = await refreshStorageSizes()
            var retries = 0
            while !adopted, retries < 3,
                  attempt == cleanupConfirmGeneration {
                retries += 1
                adopted = await refreshStorageSizes()
            }
            guard attempt == cleanupConfirmGeneration else { return }
            isRefreshingCleanup = false
            if adopted, JobGate.confirmingCleanup {
                showingCleanupConfirm = true
            } else if adopted {
                setCleanupMessage("已取消清理，请重新点清理。")
            } else {
                JobGate.confirmingCleanup = false
                // 先设弹窗（同步占 modalAlert）再广播
                setCleanupMessage("占用统计一直被刷新打断，请再点一次清理。")
                NotificationCenter.default.post(
                    name: .cleanupConfirmEnded, object: nil
                )
            }
        }
    }

    func confirmCleanup() {
        cleanupAccepted = true
        Task { await cleanupStorage() }
    }

    func cancelCleanup() {
        JobGate.confirmingCleanup = false
        NotificationCenter.default.post(name: .cleanupConfirmEnded, object: nil)
    }

    /// 返回本次统计是否被采用。占用数字与清理候选集同一次
    /// 枚举一起冻结；确认框开着时不刷新。
    @discardableResult
    private func refreshStorageSizes() async -> Bool {
        guard !showingCleanupConfirm else { return false }
        refreshGeneration += 1
        let generation = refreshGeneration
        let inboxDirectory = Self.inboxDirectory
        let snapshots = await Task.detached(priority: .utility) {
            // 待处理占用含外部打开时系统留在 Inbox 的副本
            (output: Self.directorySnapshot(DecryptEngine.outputDirectory),
             staging: Self.directorySnapshot(DecryptEngine.stagingDirectory),
             inbox: Self.directorySnapshot(inboxDirectory))
        }.value
        guard generation == refreshGeneration else { return false }
        frozenOutputCandidates = snapshots.output.items
        frozenStagingCandidates = snapshots.staging.items
        frozenInboxCandidates = snapshots.inbox.items
        hasFrozenCleanupSnapshot = true
        outputSizeText = snapshots.output.size.map {
            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
        } ?? "无法统计（目录无法枚举）"
        let stagingSize: Int64?
        if let staging = snapshots.staging.size,
           let inbox = snapshots.inbox.size {
            stagingSize = staging + inbox
        } else {
            stagingSize = nil
        }
        stagingSizeText = stagingSize.map {
            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
        } ?? "无法统计（目录无法枚举）"
        return true
    }

    private func cleanupStorage() async {
        guard !JobGate.running, !JobGate.picking, !JobGate.cleaning,
              !JobGate.sharing else {
            cleanupAccepted = false
            JobGate.confirmingCleanup = false
            setCleanupMessage(JobGate.cleaning
                ? "正在清理，等完成后再试。"
                : "正在处理、选择或分享存档，等完成后再清理。")
            NotificationCenter.default.post(name: .cleanupConfirmEnded, object: nil)
            await refreshStorageSizes()
            return
        }
        // 没有冻结候选集就不能执行：现快照删的集合与确认数字对不上
        guard hasFrozenCleanupSnapshot else {
            cleanupAccepted = false
            JobGate.confirmingCleanup = false
            setCleanupMessage("清理范围尚未统计，请重新点清理确认。")
            NotificationCenter.default.post(name: .cleanupConfirmEnded, object: nil)
            await refreshStorageSizes()
            return
        }
        JobGate.cleaning = true
        isCleaning = true
        let cleanupStartedAt = Date()
        // 正在等着入队的外部文件不能删，路径比对走去重同口径。
        // pending 在主线程冻结快照后，递归统计与删除整段移后台
        // 线程执行，结果文件多/大时不再冻结界面。清理期间新到
        // 的外部文件不在冻结候选集里不会被删；同路径被新文件
        // 替换时，下面的新鲜度/同名替换核对会保留它。
        let pendingSnapshot = Set(PendingOpenFile.urls.map {
            normalizedFileNameKey(
                $0.resolvingSymlinksInPath().standardizedFileURL.path
            )
        })
        let groups: [(name: String, items: [CleanupCandidate]?, isInbox: Bool)] = [
            ("处理结果", frozenOutputCandidates, false),
            ("待处理", frozenStagingCandidates, false),
            ("外部打开副本（Inbox）", frozenInboxCandidates, true)
        ]
        let outcome = await Task.detached(priority: .userInitiated) {
            Self.performCleanup(
                groups: groups,
                pendingPaths: pendingSnapshot,
                cleanupStartedAt: cleanupStartedAt
            )
        }.value
        let itemFailures = outcome.itemFailures
        let failedDirectories = outcome.failedDirectories
        let retained = outcome.retained
        JobGate.cleaning = false
        JobGate.confirmingCleanup = false
        cleanupAccepted = false
        isCleaning = false
        // 先设结果弹窗（同步占 modalAlert）再广播 storageCleaned；
        // 全清干净静默成功，并作废延后中的旧结果
        if itemFailures > 0 || !failedDirectories.isEmpty || retained > 0 {
            var parts: [String] = []
            for name in failedDirectories {
                parts.append("\(name)目录无法枚举，未能清理其中文件")
            }
            if itemFailures > 0 {
                parts.append("有 \(itemFailures) 项未能删除")
            }
            if retained > 0 {
                parts.append("有 \(retained) 项正在等待导入、刚到达或确认后已变化，已保留")
            }
            setCleanupMessage(parts.joined(separator: "；") + "，其余已清理。")
        } else {
            pendingCleanupMessage = nil
        }
        NotificationCenter.default.post(name: .storageCleaned, object: nil)
        await refreshStorageSizes()
    }

    /// 后台线程执行清理删除：逐项 pending 保护、新鲜度与
    /// 同名替换核对、递归占用统计都在这里，不占主线程。
    /// 只吃冻结候选集与 pending 快照，不碰任何主线程状态。
    private nonisolated static func performCleanup(
        groups: [(name: String, items: [CleanupCandidate]?, isInbox: Bool)],
        pendingPaths: Set<String>,
        cleanupStartedAt: Date
    ) -> (itemFailures: Int, failedDirectories: [String], retained: Int) {
        var itemFailures = 0
        var failedDirectories: [String] = []
        var retained = 0
        for group in groups {
            guard let items = group.items else {
                failedDirectories.append(group.name)
                continue
            }
            for candidate in items {
                let item = candidate.url
                let path = normalizedFileNameKey(
                    item.resolvingSymlinksInPath().standardizedFileURL.path
                )
                if pendingPaths.contains(path)
                    || pendingPaths.contains(where: { $0.hasPrefix(path + "/") }) {
                    retained += 1
                    continue
                }
                if group.isInbox {
                    let values = try? item.resourceValues(
                        forKeys: [.contentModificationDateKey, .creationDateKey]
                    )
                    // 刚落进来（清理开始前 60 秒内、非未来时间）保留；
                    // 修改/创建时间任一新鲜都保留，窗口锚定开始时刻
                    let stamps = [values?.contentModificationDate,
                                  values?.creationDate]
                    if stamps.contains(where: { stamp in
                        guard let stamp else { return false }
                        return stamp <= Date()
                            && stamp >= cleanupStartedAt.addingTimeInterval(-60)
                    }) {
                        retained += 1
                        continue
                    }
                }
                // 同名替换核对：占用或时间戳对不上就不是确认那份，保留
                let currentValues = try? item.resourceValues(
                    forKeys: [.contentModificationDateKey, .creationDateKey]
                )
                let currentSize = itemSize(item)
                let changed =
                    (candidate.size != nil && currentSize != nil
                        && candidate.size != currentSize)
                    || (candidate.modified != nil
                        && currentValues?.contentModificationDate != nil
                        && candidate.modified
                            != currentValues?.contentModificationDate)
                    || (candidate.created != nil
                        && currentValues?.creationDate != nil
                        && candidate.created
                            != currentValues?.creationDate)
                if changed {
                    retained += 1
                    continue
                }
                do {
                    try FileManager.default.removeItem(at: item)
                } catch {
                    // 已被别处删掉 = 目标达成，不算失败
                    if FileManager.default.fileExists(atPath: item.path) {
                        itemFailures += 1
                    }
                }
            }
        }
        return (itemFailures, failedDirectories, retained)
    }

    /// 目录快照：顶层候选清单 + 递归占用同一次枚举产出。
    /// 目录不存在记空/0；枚举失败 items/size 为 nil 明示无法统计。
    private nonisolated static func directorySnapshot(
        _ directory: URL
    ) -> (items: [CleanupCandidate]?, size: Int64?) {
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return ([], 0)
        }
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else { return (nil, nil) }
        var candidates: [CleanupCandidate] = []
        var total: Int64 = 0
        var totalKnown = true
        for item in items {
            let size = itemSize(item)
            let values = try? item.resourceValues(
                forKeys: [.contentModificationDateKey, .creationDateKey]
            )
            candidates.append(CleanupCandidate(
                url: item, size: size,
                modified: values?.contentModificationDate,
                created: values?.creationDate
            ))
            if let size {
                total += size
            } else {
                totalKnown = false
            }
        }
        return (candidates, totalKnown ? total : nil)
    }

    /// 单项递归占用；任一层失败返回 nil。符号链接只算链接本身。
    private nonisolated static func itemSize(_ item: URL) -> Int64? {
        guard let values = try? item.resourceValues(
            forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey]
        ) else { return nil }
        if values.isSymbolicLink == true {
            return Int64(values.fileSize ?? 0)
        }
        if values.isDirectory == true {
            guard let children = try? FileManager.default
                .contentsOfDirectory(at: item, includingPropertiesForKeys: nil)
            else { return nil }
            var total: Int64 = 0
            for child in children {
                guard let size = itemSize(child) else { return nil }
                total += size
            }
            return total
        }
        return Int64(values.fileSize ?? 0)
    }
}

// MARK: - 手机单栏

struct SettingsView: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.sdCompactHeight) private var compactHeight
    @ObservedObject private var session: SettingsSession
    @ObservedObject private var options: OptionsStore
    @Binding private var appearancePreset: String
    @Binding private var appearanceCustomHex: Int
    @Environment(\.scenePhase) private var scenePhase

    init(
        session: SettingsSession,
        appearancePreset: Binding<String>,
        appearanceCustomHex: Binding<Int>
    ) {
        _session = ObservedObject(wrappedValue: session)
        _options = ObservedObject(wrappedValue: session.options)
        _appearancePreset = appearancePreset
        _appearanceCustomHex = appearanceCustomHex
    }

    var body: some View {
        NavigationStack {
            SpineLayout {
            Form {
                SettingsHeader(session: session, showsTitle: true)
                SettingsSections(
                    session: session, options: options,
                    appearancePreset: $appearancePreset,
                    appearanceCustomHex: $appearanceCustomHex,
                    category: nil
                )
            }
            .formStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(accent.paper.ignoresSafeArea())
            .tint(accent.text)
            .frame(maxWidth: compactHeight ? 640 : .infinity)
            .frame(maxWidth: .infinity)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .modifier(SettingsPresentation(session: session))
            .onAppear { session.pageAppeared() }
            .onDisappear { session.pageDisappeared() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { session.sceneBecameActive() }
            }
        }
    }
}

// MARK: - iPad 中栏：分类

struct SettingsCategoryColumn: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var session: SettingsSession

    init(session: SettingsSession) {
        _session = ObservedObject(wrappedValue: session)
    }

    var body: some View {
        List {
            ForEach(SettingsSession.Category.allCases) { category in
                Button {
                    withSDSpring(reduceMotion: reduceMotion) {
                        session.selectedCategory = category
                    }
                } label: {
                    Label(category.rawValue, systemImage: category.icon)
                        .foregroundStyle(
                            session.selectedCategory == category ? accent.text : accent.ink
                        )
                }
                .listRowBackground(
                    session.selectedCategory == category
                        ? accent.selectedFill : accent.paper
                )
                .listRowSeparatorTint(accent.border)
                .animation(
                    SDMotion.animation(reduceMotion: reduceMotion),
                    value: session.selectedCategory
                )
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(accent.paper.ignoresSafeArea())
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - iPad 右栏：分类详情

struct SettingsDetailColumn: View {
    @Environment(\.sdAccent) private var accent
    @ObservedObject private var session: SettingsSession
    @ObservedObject private var options: OptionsStore
    @Binding private var appearancePreset: String
    @Binding private var appearanceCustomHex: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    init(
        session: SettingsSession,
        appearancePreset: Binding<String>,
        appearanceCustomHex: Binding<Int>
    ) {
        _session = ObservedObject(wrappedValue: session)
        _options = ObservedObject(wrappedValue: session.options)
        _appearancePreset = appearancePreset
        _appearanceCustomHex = appearanceCustomHex
    }

    var body: some View {
        SpineLayout {
        Form {
            SettingsHeader(session: session, showsTitle: false)
            SettingsSections(
                session: session, options: options,
                appearancePreset: $appearancePreset,
                appearanceCustomHex: $appearanceCustomHex,
                category: session.selectedCategory
            )
        }
        .formStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(accent.paper.ignoresSafeArea())
        .tint(accent.text)
        }
        .id(session.selectedCategory)
        .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: session.selectedCategory
        )
        .navigationTitle(session.selectedCategory.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SettingsPresentation(session: session))
        .onAppear { session.pageAppeared() }
        .onDisappear { session.pageDisappeared() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { session.sceneBecameActive() }
        }
    }
}

// MARK: - 呈现接线

private struct SettingsPresentation: ViewModifier {
    @ObservedObject var session: SettingsSession

    func body(content: Content) -> some View {
        content
            .alert("清理结果", isPresented: session.cleanupResultBinding) {
                Button("好", role: .cancel) { session.cleanupMessage = nil }
            } message: {
                Text(session.cleanupMessage ?? "")
            }
            .alert("通知权限未开启", isPresented: $session.showingNotifyDeniedAlert) {
                Button("好", role: .cancel) {}
            } message: {
                Text("请在系统「设置」中允许本应用发送通知，再打开此开关。")
            }
            .onChange(of: session.showingCleanupConfirm) { _, showing in
                session.cleanupConfirmChanged(showing)
            }
            .onChange(of: session.showingNotifyDeniedAlert) { _, showing in
                session.notifyDeniedAlertChanged(showing)
            }
            .onChange(of: session.cleanupMessage) { _, message in
                session.cleanupMessageChanged(message)
            }
            .onReceive(NotificationCenter.default.publisher(for: .shareSheetClosed)) { _ in
                session.handleBroadcast(.shareSheetClosed)
            }
            .onReceive(NotificationCenter.default.publisher(for: .cleanupConfirmEnded)) { _ in
                session.handleBroadcast(.cleanupConfirmEnded)
            }
            .onReceive(NotificationCenter.default.publisher(for: .storageCleaned)) { _ in
                session.handleBroadcast(.storageCleaned)
            }
    }
}

// MARK: - 头部与各节

private struct SettingsHeader: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.sdCompactHeight) private var compactHeight
    @ObservedObject var session: SettingsSession
    /// 手机显大衬线「设置」；iPad 详情栏已有分类导航标题
    var showsTitle = true

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: SDTheme.Space.hair) {
                if showsTitle {
                    Text("设置")
                        .font(SDTheme.serifTitle(compactHeight ? 32 : 48))
                        .foregroundStyle(accent.ink)
                }
                Text("存档解密 \(session.versionText) · 全部在本机处理")
                    .font(.subheadline)
                    .foregroundStyle(accent.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.vertical, compactHeight ? 2 : SDTheme.Space.hair)
            .accessibilityElement(children: .combine)
        }
        .listRowBackground(accent.paper)
        .listRowSeparator(.hidden)
    }
}

private struct SettingsSections: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var session: SettingsSession
    @ObservedObject var options: OptionsStore
    @Binding var appearancePreset: String
    @Binding var appearanceCustomHex: Int
    /// nil = 手机全节；非 nil = iPad 只显该分类
    let category: SettingsSession.Category?

    var body: some View {
        if category == nil || category == .appearance {
            Section {
                // 颜色色带：七预设连成一条，选中段下短线 + 名称
                VStack(alignment: .leading, spacing: SDTheme.Space.tight) {
                    HStack(spacing: 0) {
                        ForEach(AppearancePreset.allCases.filter { $0 != .custom }) { preset in
                            colorBandSegment(preset)
                        }
                    }
                    Text("\(selectedPresetName) · 背景与线条一起换")
                        .font(.subheadline)
                        .foregroundStyle(accent.muted)
                        .contentTransition(.opacity)
                        .animation(
                            SDMotion.animation(reduceMotion: reduceMotion),
                            value: appearancePreset
                        )
                }
                .padding(.vertical, SDTheme.Space.hair)
                ColorPicker(
                    selection: customColorBinding, supportsOpacity: false
                ) {
                    HStack(spacing: SDTheme.Space.group) {
                        Rectangle()
                            .fill(Color(hexRGB: appearanceCustomHex))
                            .frame(width: 28, height: 28)
                            .accessibilityHidden(true)
                        Text("自定义颜色")
                            .foregroundStyle(accent.ink)
                        Spacer(minLength: 0)
                        if appearancePreset == AppearancePreset.custom.rawValue {
                            Image(systemName: "checkmark")
                                .foregroundStyle(accent.text)
                                .transition(SDMotion.markTransition(reduceMotion: reduceMotion))
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                Text("背景、钥匙齿线、选中状态和按钮会一起换成这套颜色，深色模式自动配一档亮色文字。选完马上生效，重启也保留。")
                    .font(.footnote)
                    .foregroundStyle(accent.muted)
                    .animation(
                        SDMotion.animation(reduceMotion: reduceMotion),
                        value: appearancePreset
                    )
            } header: {
                SDSectionHeader(title: "外观")
            }
            .listRowBackground(accent.paper)
            .listRowSeparatorTint(accent.border)
        }

        if category == nil || category == .defaults {
            Section {
                Toggle(isOn: $options.exportMcWorld) {
                    Label("导出为 .mcworld", systemImage: "shippingbox")
                }
                Toggle(isOn: session.notifyBinding) {
                    Label("完成后通知我", systemImage: "bell.badge")
                }
                Text("大存档处理时间长时，切到后台或锁屏会被系统暂停，通知要等回到应用处理完才发；处理时请尽量留在应用内。")
                    .font(.footnote)
                    .foregroundStyle(accent.muted)
                Toggle(isOn: $options.autoIntegrityCheck) {
                    Label("选文件后自动检测损坏", systemImage: "checkmark.shield")
                }
                Text("选文件后只读检查存档是否损坏（文件头、中央目录、关键条目 CRC、level.dat、db/CURRENT 与 MANIFEST、加密魔数、世界根），不修改原文件，结果显示在解密页；关闭后仍可在解密页手动检测。")
                    .font(.footnote)
                    .foregroundStyle(accent.muted)
                Button {
                    session.rewatchRequested = true
                } label: {
                    Label("重看引导", systemImage: "play.rectangle")
                        .foregroundStyle(accent.text)
                }
                .accessibilityHint("重新播放首次打开时的三页引导")
            } header: {
                SDSectionHeader(title: "默认选项")
            }
            .listRowBackground(accent.paper)
            .listRowSeparatorTint(accent.border)
        }

        if category == nil || category == .storage {
            Section {
                LabeledContent("处理结果占用") {
                    Text(session.outputSizeText)
                        .foregroundStyle(accent.muted)
                }
                LabeledContent("待处理占用") {
                    Text(session.stagingSizeText)
                        .foregroundStyle(accent.muted)
                }
                Button(role: .destructive) {
                    session.requestCleanup()
                } label: {
                    Label(
                        session.isCleaning ? "清理中…" : "清理结果与副本文件",
                        systemImage: "trash"
                    )
                    .foregroundStyle(accent.danger)
                }
                .disabled(session.isCleaning || session.isRefreshingCleanup)
                .animation(
                    SDMotion.animation(reduceMotion: reduceMotion),
                    value: session.isCleaning
                )
                // 确认框锚在清理按钮上，iPad 上弹出位置跟随按钮
                .confirmationDialog(
                    "清理结果与副本文件？",
                    isPresented: $session.showingCleanupConfirm,
                    titleVisibility: .visible
                ) {
                    Button("清理", role: .destructive) {
                        session.confirmCleanup()
                    }
                    Button("取消", role: .cancel) {
                        session.cancelCleanup()
                    }
                } message: {
                    Text(session.cleanupConfirmMessage)
                }
                Text("清理只删 App 里的结果文件、待处理副本和外部打开时留下的副本（含 Inbox），不碰「文件」里的原始存档；历史记录会保留，但结果文件将无法再分享。")
                    .font(.footnote)
                    .foregroundStyle(accent.muted)
            } header: {
                SDSectionHeader(title: "存储管理")
            }
            .listRowBackground(accent.paper)
            .listRowSeparatorTint(accent.border)
        }

        if category == nil || category == .update {
            Section {
                LabeledContent("当前版本") {
                    Text(session.versionText)
                        .foregroundStyle(accent.muted)
                }
                Text("仓库已公开，点下面链接看最新正式版；这里不做假的自动检查。")
                    .font(.footnote)
                    .foregroundStyle(accent.muted)
                linkRow(
                    title: "查看最新正式版",
                    subtitle: "GitHub Releases",
                    systemImage: "arrow.down.circle",
                    url: "https://github.com/kotiyaNH/save-decrypt/releases"
                )
            } header: {
                SDSectionHeader(title: "检查更新")
            }
            .listRowBackground(accent.paper)
            .listRowSeparatorTint(accent.border)
        }

        if category == nil || category == .links {
            Section {
                linkRow(
                    title: "kotiya 的个人网站",
                    subtitle: "kotiya.kz.ci",
                    systemImage: "globe",
                    url: "https://kotiya.kz.ci"
                )
                linkRow(
                    title: "本应用 GitHub 仓库",
                    subtitle: "kotiyaNH/save-decrypt",
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    url: "https://github.com/kotiyaNH/save-decrypt"
                )
                linkRow(
                    title: "上游项目 NeteaseMcDencrypter",
                    subtitle: "Jerbvsjhs · GPL-3.0",
                    systemImage: "arrow.triangle.branch",
                    url: "https://github.com/Jerbvsjhs/NeteaseMcDencrypter"
                )
            } header: {
                SDSectionHeader(title: "友情链接")
            }
            .listRowBackground(accent.paper)
            .listRowSeparatorTint(accent.border)
        }

        if category == nil || category == .about {
            Section {
                Text("安卓版「网易存档解密」作者：重炮林杰，同样参考了 Jerbvsjhs 的工具。感谢两位上游作者。本应用与网易及 Mojang 无关，存档文件不会上传到任何服务器。")
                    .font(.footnote)
                    .foregroundStyle(accent.muted)
            } header: {
                SDSectionHeader(title: "关于")
            }
            .listRowBackground(accent.paper)
            .listRowSeparatorTint(accent.border)
        }
    }

    private var selectedPresetName: String {
        AppearancePreset(rawValue: appearancePreset)?.displayName ?? "陶土橙"
    }

    private func colorBandSegment(_ preset: AppearancePreset) -> some View {
        let selected = appearancePreset == preset.rawValue
        return Button {
            withSDSpring(reduceMotion: reduceMotion) {
                appearancePreset = preset.rawValue
            }
        } label: {
            VStack(spacing: SDTheme.Space.hair) {
                Rectangle()
                    .fill(preset.lineHex.map { Color(hexRGB: Int($0)) } ?? accent.line)
                    .frame(height: 36)
                Rectangle()
                    .fill(selected ? accent.ink : Color.clear)
                    .frame(width: 20, height: 3)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            selected ? "\(preset.displayName)，已选中" : preset.displayName
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: appearancePreset
        )
    }

    /// 自定义取色：拖动即时生效，自动切到「自定义」并存色值。
    private var customColorBinding: Binding<Color> {
        Binding(
            get: { Color(hexRGB: appearanceCustomHex) },
            set: { newColor in
                appearanceCustomHex = newColor.hexRGB
                appearancePreset = AppearancePreset.custom.rawValue
            }
        )
    }

    private func linkRow(
        title: String, subtitle: String, systemImage: String, url: String
    ) -> some View {
        Link(destination: URL(string: url) ?? URL(string: "https://kotiya.kz.ci")!) {
            HStack(spacing: SDTheme.Space.group) {
                Image(systemName: systemImage)
                    .foregroundStyle(accent.text)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(accent.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(accent.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(accent.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(title)，\(subtitle)")
    }
}
