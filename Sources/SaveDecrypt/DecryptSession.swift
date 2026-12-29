import Foundation
import SwiftUI
import UIKit
import UserNotifications

/// 解密模块状态与逻辑：队列、模式、处理、呈现闸门与延后呈现。
/// 引擎只经 DecryptEngine 公开调用面接入，本层不碰引擎内部。
/// 呈现互斥口径与旧版一致：分享/清理确认/设置弹窗/失败弹窗
/// 任一开着时，自动分享与外部文件一律延后，关闭后排水补呈现，
/// 不抢呈现、不静默丢失。
@MainActor
final class DecryptSession: ObservableObject {
    enum Mode: String, CaseIterable {
        case decrypt = "解密"
        case encrypt = "加密"
    }

    struct QueueItem: Identifiable {
        enum Status: Equatable {
            case waiting
            case running
            case done(URL)
            case failed(String)
            case blocked(String)
        }
        let id = UUID()
        let file: PickedFile
        let scan: DecryptEngine.ScanResult?
        var status: Status = .waiting
        /// 损坏检测报告（只读检测）；nil = 未检测（自动检测关闭
        /// 或还没手动检测），开始处理前会自动补检（开关开时）。
        var integrity: DecryptEngine.IntegrityReport? = nil
    }

    private let store: RecordStore
    let options: OptionsStore

    init(store: RecordStore, options: OptionsStore) {
        self.store = store
        self.options = options
    }

    // MARK: - 可观察状态

    @Published private(set) var queue: [QueueItem] = []
    /// 点行选中：内容/检测详情随选中项，默认首项。
    @Published private(set) var selectedID: UUID?
    @Published private(set) var mode: Mode = .decrypt
    @Published var customKey = ""
    @Published private(set) var state: JobState = .idle
    @Published var showingImporter = false
    @Published var showingShare = false
    @Published var showingKeyShare = false
    @Published var showingNotifyDeniedAlert = false
    @Published private(set) var shareURLs: [URL] = []
    @Published private(set) var keyShareText = ""
    @Published private(set) var isPicking = false
    /// JobGate.cleaning 的可观察镜像：静态量变化不会刷新界面，
    /// 靠页面出现同步、storageCleaned 通知清掉（清理只在设置页发起）。
    @Published private(set) var isCleaning = false
    /// JobGate.confirmingCleanup 的可观察镜像：确认期间禁用
    /// 选择/开始/分享/密钥/移除/模式切换。
    @Published private(set) var isConfirmingCleanup = false
    /// 手动检测进行中（自动检测在选文件后台任务里，不用这个标记）
    @Published private(set) var isCheckingIntegrity = false

    // MARK: - 闸门与延后呈现（不可观察，逻辑专用）

    /// 本页两个分享面板各自是否持有 JobGate 计数，保证 begin/end 配对
    private var resultShareGateHeld = false
    private var keyShareGateHeld = false
    /// 完成自动分享/失败弹窗与已有面板冲突时先延后，面板关闭后再呈现
    private var pendingAutoShare = false
    private var deferredFailureAlert = false
    /// 通知被拒回调回来时已有面板开着，先延后到面板关闭再弹
    private var pendingNotifyDeniedAlert = false
    /// 通知开关代次令牌：每次拨动递增，旧申请/同步任务的回调
    /// 代次对不上就作废，不能拨回新一轮开关或弹过期提示
    private var notifyGeneration = 0
    /// 本页是否正显示。离屏时设 sheet/alert 状态不会真呈现，
    /// 却会占住 JobGate.sharing 把排水卡死；离屏一律延后。
    private var isVisible = false
    private var runTask: Task<Void, Never>?
    private var cancelRequested = false
    /// 进度节流：引擎每 20 个文件回调一次，每次写 @Published
    /// state 会唤醒全部订阅视图；阶段文案没变且进度变化
    /// <0.005 时不发布（与安卓同口径），整批主线程更新封顶
    private var lastPublishedStep: String?
    private var lastPublishedProgress = -1.0
    /// 面板/alert 消失动画进行中：这段时间里立刻补呈现下一个
    /// sheet/alert 会被系统吞掉，状态却卡在 true。过渡期内延后。
    private var presentationTransitioning = false
    /// 延后呈现已排期（等消失动画/切页后再弹），排期内同样锁定
    /// 会改队列/抢呈现的操作。
    private var deferredPresentationScheduled = false
    private var presentationLocked: Bool {
        presentationTransitioning || deferredPresentationScheduled
    }

    // MARK: - 选中项与队列推导

    var selectedItem: QueueItem? {
        queue.first { $0.id == selectedID } ?? queue.first
    }
    var picked: PickedFile? { selectedItem?.file }
    var scan: DecryptEngine.ScanResult? { selectedItem?.scan }

    func select(_ item: QueueItem) {
        // 行移除按钮与整行点按可能同触发：已不在队列就不选
        guard queue.contains(where: { $0.id == item.id }) else { return }
        selectedID = item.id
    }

    private func normalizeSelection() {
        if let selectedID, queue.contains(where: { $0.id == selectedID }) {
            return
        }
        selectedID = queue.first?.id
    }

    var finishedURLs: [URL] {
        var urls: [URL] = []
        for item in queue {
            if case .done(let url) = item.status,
               (try? url.resourceValues(forKeys: [.isRegularFileKey]))?
                   .isRegularFile == true {
                urls.append(url)
            }
        }
        return Self.dedupedURLs(urls)
    }

    /// 同一结果被多个队列项引用时分享列表不能重复，按规范化
    /// 路径去重、保留首次出现顺序。
    nonisolated static func dedupedURLs(_ urls: [URL]) -> [URL] {
        var seen: Set<String> = []
        return urls.filter {
            seen.insert(normalizedPath($0)).inserted
        }
    }

    // 完成态文案按队列真实状态推导，不看当前模式：切模式/追加新
    // 文件后 state 落回 idle、mode 已变，照 mode 写会把已生成结果
    // 标错格式、把混合队列说成全部完成。
    var doneCount: Int {
        queue.filter { if case .done = $0.status { return true }; return false }.count
    }
    var failedCount: Int {
        queue.filter { if case .failed = $0.status { return true }; return false }.count
    }
    var waitingCount: Int {
        queue.filter { if case .waiting = $0.status { return true }; return false }.count
    }
    var blockedCount: Int {
        queue.filter { if case .blocked = $0.status { return true }; return false }.count
    }
    /// 状态还是等待、但按当前模式/扫描结论其实跑不了的项数。
    private var waitingBlockedCount: Int {
        queue.filter { item in
            if case .waiting = item.status {
                return blockedReason(for: item) != nil
            }
            return false
        }.count
    }
    private var finishedExtensions: [String] {
        var exts: [String] = []
        for url in finishedURLs {
            let ext = url.pathExtension.lowercased()
            if !ext.isEmpty, !exts.contains(ext) { exts.append(ext) }
        }
        return exts
    }
    /// 已生成结果的格式说法（按真实扩展名，不猜模式）
    private var finishedFormatText: String {
        finishedExtensions.map { ".\($0)" }.joined(separator: " / ")
    }
    /// 还能跑的项数（按钮文案用，不含已完成/被拦）
    var runnableCount: Int {
        queue.filter { item in
            if case .done = item.status { return false }
            if case .blocked = item.status { return false }
            return blockedReason(for: item) == nil
        }.count
    }

    /// 加密密钥非法（非空且既不是 8 字节也不是 16 位十六进制）：
    /// 行内提示 + 禁用开始，不能等点了开始才弹窗报错
    var customKeyInvalid: Bool {
        mode == .encrypt && !DecryptEngine.isValidKeyText(customKey)
    }

    var isFinished: Bool {
        if case .finished = state { return true }
        return false
    }
    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }
    var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    /// 防止重复操作与无意义处理。拦截只用引擎现有扫描字段
    /// （encrypted/oldEncrypted/plain）推导，不造假数据：
    /// 无法识别、含旧版加密、无可处理 db 文件、已明文再解密、
    /// 已加密再加密。安卓引擎另有 CURRENT 混合态字段，iOS
    /// ScanResult 没有该字段，混合态在加密模式已被
    /// encrypted>0 拦住、解密模式交引擎完整校验。
    func blockedReason(for item: QueueItem) -> String? {
        guard let itemScan = item.scan else {
            return "无法识别这个文件，可能不是世界存档"
        }
        if itemScan.oldEncrypted > 0 {
            return "含旧版加密文件，无法处理"
        }
        if itemScan.encrypted == 0, itemScan.plain == 0 {
            return "未找到可处理的 db 文件，可能不是世界存档"
        }
        if mode == .decrypt, itemScan.encrypted == 0 {
            return "已是解密状态，无需再次解密"
        }
        if mode == .encrypt, itemScan.encrypted > 0 {
            return "已是加密状态，无需再次加密"
        }
        return nil
    }

    /// 队列里未完成项全部被拦时才整体禁用；部分被拦的跳过、
    /// 其余照常处理。已完成项不参与判断。
    var overallBlockedReason: String? {
        let pending = queue.filter {
            if case .done = $0.status { return false }
            return true
        }
        guard !pending.isEmpty else { return nil }
        for item in pending {
            if case .blocked = item.status { continue }
            if blockedReason(for: item) == nil { return nil }
        }
        for item in pending {
            if case .blocked(let reason) = item.status { return reason }
        }
        return pending.first.flatMap { blockedReason(for: $0) }
    }

    /// 还有可处理的未完成项吗
    var hasRunnable: Bool {
        queue.contains { item in
            if case .done = item.status { return false }
            if case .blocked = item.status { return false }
            return blockedReason(for: item) == nil
        }
    }

    var progress: Double {
        if case .running(_, let value) = state { return value }
        guard !queue.isEmpty else { return 0 }
        // 非运行态只按真正生成结果的项算：没开始就是 0%，不造
        // 12% 假进度；失败/被拦不推高百分比（部分完成就停在
        // 真实完成比例）；追加待处理项后也不能还停在 100%。
        return Double(doneCount) / Double(queue.count)
    }

    var statusTitle: String {
        if isPicking { return "正在读取存档…" }
        if isCleaning { return "正在清理存储…" }
        if isRunning { return mode == .decrypt ? "正在解密中…" : "正在加密中…" }
        if isFailed { return "处理未完成" }
        if doneCount > 0 {
            if waitingCount > 0 {
                return "已完成 \(doneCount) 个，还有 \(waitingCount) 个待处理"
            }
            if failedCount > 0 || blockedCount > 0 { return "部分完成" }
            if finishedExtensions == ["mcworld"] { return "解密完成" }
            return "处理完成"
        }
        if let overallBlockedReason { return overallBlockedReason }
        return picked == nil
            ? "等待选择存档"
            : (mode == .decrypt ? "已就绪，可以解密" : "已就绪，可以加密")
    }

    var statusDetail: String {
        if isPicking { return "正在复制并扫描所选存档，请稍候" }
        if isCleaning { return "清理完成前暂时不能选择或处理存档" }
        switch state {
        case .running(let step, _): return step
        case .failed(let message): return message
        case .idle, .finished:
            break
        }
        if doneCount > 0 {
            let format = finishedFormatText.isEmpty
                ? "结果文件" : "\(finishedFormatText) 结果"
            if waitingCount > 0 {
                let waitingText = waitingCount > waitingBlockedCount
                    ? "待处理项可继续处理" : "待处理项已被拦住"
                return "已生成 \(format)，可先导出；\(waitingText)"
                    + (failedCount > 0 || blockedCount > 0
                        || waitingBlockedCount > 0
                        ? "，失败/被拦项原因见队列" : "")
            }
            if failedCount > 0 || blockedCount > 0 {
                return "已生成 \(format)，失败/被拦项原因见队列"
            }
            return finishedExtensions == ["mcworld"]
                ? "导出 .mcworld 后可导入国际版"
                : "已生成 \(format)，可保存或分享"
        }
        if picked == nil {
            return mode == .decrypt
                ? "选择网易版存档 .zip / .mcworld，全程在本机处理"
                : "选择国际版存档 .mcworld / .zip，加密其中的 db 数据库文件"
        }
        if overallBlockedReason != nil {
            return "请移除被拦文件后重新选择，或切换模式后重试"
        }
        return "已检测到存档结构，可以开始"
    }

    var ringCaption: String {
        if isRunning { return mode == .decrypt ? "解密进度" : "加密进度" }
        if isFailed { return "处理未完成" }
        if doneCount > 0 {
            return waitingCount == 0 && failedCount == 0 && blockedCount == 0
                ? "全部完成" : "部分完成"
        }
        if overallBlockedReason != nil { return "无法处理" }
        return picked == nil ? "未开始" : "已就绪"
    }

    /// 状态汇总行：就绪状态 · 队列数 · 选中项检测结论。
    var shellStatusText: String {
        let readiness: String
        if isPicking {
            readiness = "读取中"
        } else if isRunning {
            readiness = "处理中"
        } else if isCheckingIntegrity {
            readiness = "检测中"
        } else if isFailed {
            readiness = "处理未完成"
        } else if doneCount > 0, waitingCount == 0 {
            readiness = "已完成"
        } else {
            readiness = "就绪"
        }
        let conclusion: String
        if queue.isEmpty {
            conclusion = "未检测"
        } else if let report = selectedItem?.integrity {
            let checked = queue.filter { $0.integrity != nil }.count
            conclusion = queue.count > 1
                ? "\(report.conclusion.title)（已检 \(checked)/\(queue.count)）"
                : report.conclusion.title
        } else {
            conclusion = "未检测"
        }
        return "\(readiness) · 队列 \(queue.count)"
            + "（待 \(waitingCount) · 完成 \(doneCount)）"
            + " · 检测：\(conclusion)"
    }

    // MARK: - 选中项内容行文案（看选中项真实状态，不猜模式）

    var dbChip: String {
        switch selectedItem?.status {
        case .done(let url):
            return url.pathExtension.lowercased() == "mcworld"
                ? "已解密" : "已处理"
        case .running: return "处理中"
        case .failed: return "处理失败"
        case .blocked: return "已拦截"
        case .waiting:
            if let item = selectedItem, blockedReason(for: item) != nil {
                return "无法处理"
            }
            return mode == .decrypt ? "待解密" : "待加密"
        case nil:
            return mode == .decrypt ? "待解密" : "待加密"
        }
    }

    var dbDetail: String {
        switch selectedItem?.status {
        case .done: return "LevelDB 数据 · 结果已生成"
        case .running: return "LevelDB 数据 · 处理中"
        case .failed: return "LevelDB 数据 · 处理失败"
        case .blocked: return "LevelDB 数据 · 已拦截"
        case .waiting:
            if let item = selectedItem, blockedReason(for: item) != nil {
                return "LevelDB 数据 · 无法处理"
            }
            return (scan?.encrypted ?? 0) > 0
                ? "LevelDB 数据 · 含网易加密" : "LevelDB 数据 · 明文"
        case nil:
            return "LevelDB 数据"
        }
    }

    var exportChip: String {
        finishedURLs.isEmpty ? "待生成" : "可导出"
    }

    var exportRowTitle: String {
        if !finishedURLs.isEmpty {
            return finishedExtensions.count == 1
                ? "导出 \(finishedFormatText)" : "导出结果"
        }
        if mode == .encrypt { return "导出 .zip" }
        return options.exportMcWorld ? "导出 .mcworld" : "导出 .zip"
    }

    var exportRowDetail: String {
        if !finishedURLs.isEmpty {
            return waitingCount > 0
                ? "已生成结果可导出，队列还有待处理项"
                : "已生成结果，可保存或分享"
        }
        return mode == .encrypt
            ? "网易结构 · db 将加密"
            : "标准结构 · 去掉网易 config"
    }

    func queueStatusText(for item: QueueItem) -> String {
        switch item.status {
        case .waiting:
            if let reason = blockedReason(for: item) { return reason }
            if let integrity = item.integrity {
                return "等待处理 · 检测：\(integrity.conclusion.title)"
            }
            return "等待处理"
        case .running: return mode == .decrypt ? "解密中…" : "加密中…"
        case .done(let url): return "完成 · \(url.lastPathComponent)"
        case .failed(let message): return message
        case .blocked(let reason): return reason
        }
    }

    // MARK: - 禁用口径（双端取并集，更严）

    var modePickerDisabled: Bool {
        isRunning || isConfirmingCleanup || isPicking || isCleaning
            || presentationLocked
    }
    var pickDisabled: Bool {
        // isFailed（失败弹窗延后中）也禁用：这时选文件会被
        // handlePicked 因忙碌直接丢弃，必须先确认失败原因
        isRunning || isPicking || isCleaning || isConfirmingCleanup
            || isFailed || presentationLocked
    }
    var optionsDisabled: Bool {
        isRunning || isPicking || isCleaning || isConfirmingCleanup
            || presentationLocked
    }
    var integrityCheckDisabled: Bool {
        isCheckingIntegrity || isRunning || isPicking || isCleaning
            || isConfirmingCleanup || presentationLocked
    }
    var removeDisabled: Bool {
        isRunning || isConfirmingCleanup || isPicking || isCleaning
            || presentationLocked
    }
    var exportDisabled: Bool {
        isCleaning || isConfirmingCleanup || isPicking || presentationLocked
    }
    var startDisabled: Bool {
        queue.isEmpty || isPicking || isCleaning || isConfirmingCleanup
            || overallBlockedReason != nil || !hasRunnable
            || customKeyInvalid || presentationLocked
    }

    // MARK: - 页面生命周期（外壳驱动）

    func pageAppeared() {
        isVisible = true
        isCleaning = JobGate.cleaning
        isConfirmingCleanup = JobGate.confirmingCleanup
        // 结果文件可能已在记录页被删：逐项对账完成态
        reconcileDoneItems()
        syncNotifyToggleWithPermission()
        // 离屏期间延后的呈现回到本页补上；先呈现再取外部文件，
        // 面板开着时外部文件经 handlePicked 暂存、关闭后排水追加
        presentDeferredPresentations()
        let pending = PendingOpenFile.takeAll()
        if !pending.isEmpty {
            handlePicked(pending, stashIfBusy: true)
        } else if !isPicking {
            Self.cleanupTemporaryFiles()
        }
    }

    func pageDisappeared() {
        isVisible = false
        // 分享面板开着时本页被移除，sheet 的 onChange 可能不回调：
        // 闸门必须在这里释放并广播，否则外部文件入队/清理被
        // 隐形占用卡死（重复广播幂等无害）
        if showingShare {
            showingShare = false
            if resultShareGateHeld {
                resultShareGateHeld = false
                JobGate.endSharing()
            }
            NotificationCenter.default.post(name: .shareSheetClosed, object: nil)
        }
        if showingKeyShare {
            showingKeyShare = false
            if keyShareGateHeld {
                keyShareGateHeld = false
                JobGate.endSharing()
            }
            NotificationCenter.default.post(name: .shareSheetClosed, object: nil)
        }
    }

    func sceneBecameActive() {
        // 从「文件」App 删了结果再回来页面出现不触发，
        // 回前台同样对账完成态并同步闸门镜像
        isCleaning = JobGate.cleaning
        isConfirmingCleanup = JobGate.confirmingCleanup
        reconcileDoneItems()
        syncNotifyToggleWithPermission()
        presentDeferredPresentations()
        drainPending()
    }

    /// 队列里有与文件系统对不上的项吗（供视图重渲染时触发对账）
    var needsReconcile: Bool {
        queue.contains { item in
            switch item.status {
            case .done(let url):
                return (try? url.resourceValues(
                    forKeys: [.isRegularFileKey]
                ))?.isRegularFile != true
            case .waiting, .failed:
                return !FileManager.default.fileExists(
                    atPath: item.file.url.path
                )
            case .running, .blocked:
                return false
            }
        }
    }

    func reconcileIfNeeded() {
        if needsReconcile { reconcileDoneItems() }
    }

    // MARK: - 模式切换

    var modeBinding: Binding<Mode> {
        Binding(
            get: { self.mode },
            set: { self.switchMode($0) }
        )
    }

    private func switchMode(_ newMode: Mode) {
        guard newMode != mode else { return }
        mode = newMode
        let wasFailed = isFailed
        state = .idle
        deferredFailureAlert = false
        if wasFailed {
            presentDeferredPresentations()
            drainPending()
        }
        reconcileDoneItems()
        for index in queue.indices {
            if case .done = queue[index].status { continue }
            if case .blocked = queue[index].status,
               !FileManager.default.fileExists(
                   atPath: queue[index].file.url.path
               ) {
                continue
            }
            queue[index].status = .waiting
        }
    }

    // MARK: - 队列操作

    func removeItem(_ item: QueueItem) {
        let removedIndex = queue.firstIndex { $0.id == item.id }
        removeStagingCopy(of: item)
        queue.removeAll { $0.id == item.id }
        // 选中项被删：下一个顶上（没有下一个取最后一个）
        if selectedID == item.id {
            if let removedIndex, queue.indices.contains(removedIndex) {
                selectedID = queue[removedIndex].id
            } else {
                selectedID = queue.last?.id
            }
        }
        normalizeSelection()
        // 删掉最后一个已完成项后完成态落回 idle
        if isFinished, finishedURLs.isEmpty {
            state = .idle
        }
        if pendingAutoShare {
            shareURLs = finishedURLs
            if shareURLs.isEmpty {
                pendingAutoShare = false
            }
        }
    }

    func removeAllItems() {
        for item in queue { removeStagingCopy(of: item) }
        queue = []
        selectedID = nil
        state = .idle
        pendingAutoShare = false
        deferredFailureAlert = false
        pendingNotifyDeniedAlert = false
    }

    /// 导出 = 打开系统分享面板分享已生成结果（不是注入存档）。
    func exportResults() {
        reconcileDoneItems()
        pendingAutoShare = false
        shareURLs = finishedURLs
        if !shareURLs.isEmpty { showingShare = true }
    }

    func shareKey(_ keyText: String) {
        keyShareText = keyText
        showingKeyShare = true
    }

    var mainActionTitle: String {
        if isRunning {
            return "取消处理（当前文件处理完即停）"
        }
        if !finishedURLs.isEmpty, !hasRunnable {
            return finishedURLs.count > 1
                ? "导出全部 \(finishedURLs.count) 个结果"
                : (finishedURLs.first?.pathExtension.lowercased() == "mcworld"
                    ? "导出 .mcworld"
                    : "导出 .zip")
        }
        if queue.count > 1 {
            return mode == .decrypt
                ? "全部解密（\(runnableCount) 个）"
                : "全部加密（\(runnableCount) 个）"
        }
        return mode == .decrypt ? "开始解密" : "开始加密"
    }

    var mainActionIsExport: Bool {
        !isRunning && !finishedURLs.isEmpty && !hasRunnable
    }

    func mainAction() {
        if isRunning {
            cancelRequested = true
            runTask?.cancel()
        } else if mainActionIsExport {
            exportResults()
        } else {
            startDecrypt()
        }
    }

    // MARK: - 损坏检测（手动）

    /// 手动检测：后台逐个只读检测，结果按队列项 id 回填，
    /// 检测期间移除的文件回填时找不到就丢弃，不串到别的文件。
    func runIntegrityCheck() {
        guard !integrityCheckDisabled else { return }
        let recheckAll = selectedItem?.integrity != nil
        var targets: [UUID: URL] = [:]
        for item in queue where recheckAll || item.integrity == nil {
            targets[item.id] = item.file.url
        }
        guard !targets.isEmpty else { return }
        isCheckingIntegrity = true
        Task {
            let results = await Task.detached(priority: .userInitiated) {
                targets.mapValues { url in
                    DecryptEngine.checkIntegrity(url: url)
                }
            }.value
            for (id, report) in results {
                if let index = queue.firstIndex(where: { $0.id == id }) {
                    queue[index].integrity = report
                }
            }
            isCheckingIntegrity = false
        }
    }

    // MARK: - 呈现回调（视图 sheet/alert 的 onChange 转发）

    func importerPicked(_ urls: [URL]) {
        showingImporter = false
        // 先入队再补呈现：反过来延后的通知提示先弹，
        // handlePicked 会因忙碌把刚选的文件丢掉
        handlePicked(urls)
        beginPresentationTransition()
        presentDeferredPresentations()
    }

    func importerCancelled() {
        showingImporter = false
        // 选择器开着时从外部打开的文件暂存在 pending，
        // 取消选择后追加入队，别让它一直挂着
        let pending = PendingOpenFile.takeAll()
        if !pending.isEmpty {
            handlePicked(pending, stashIfBusy: true, append: true)
        }
        beginPresentationTransition()
        presentDeferredPresentations()
    }

    func keyShareChanged(_ showing: Bool) {
        if showing {
            if !keyShareGateHeld {
                keyShareGateHeld = true
                JobGate.beginSharing()
            }
        } else {
            if keyShareGateHeld {
                keyShareGateHeld = false
                JobGate.endSharing()
            }
            beginPresentationTransition()
            presentDeferredPresentations()
            drainPending()
            NotificationCenter.default.post(name: .shareSheetClosed, object: nil)
        }
    }

    func resultShareChanged(_ showing: Bool) {
        if showing {
            if !resultShareGateHeld {
                resultShareGateHeld = true
                JobGate.beginSharing()
            }
        } else {
            if resultShareGateHeld {
                resultShareGateHeld = false
                JobGate.endSharing()
            }
            beginPresentationTransition()
            presentDeferredPresentations()
            drainPending()
            NotificationCenter.default.post(name: .shareSheetClosed, object: nil)
        }
    }

    func notifyDeniedAlertChanged(_ showing: Bool) {
        // 通知被拒弹窗关掉必须补呈现并排水，否则延后的失败
        // 原因永远不弹、外部文件还被 isFailed 挡住静默丢弃
        if !showing {
            beginPresentationTransition()
            presentDeferredPresentations()
            drainPending()
        }
    }

    /// 跨页广播转发：记录分享关闭 / 设置弹窗关闭 / 清理确认结束 /
    /// 外部打开 / 存储清理完成。
    func handleBroadcast(_ name: Notification.Name, object: Any?) {
        switch name {
        case .shareSheetClosed, .modalAlertClosed:
            presentDeferredPresentations()
            drainPending()
        case .cleanupConfirmEnded:
            isConfirmingCleanup = false
            presentDeferredPresentations()
            drainPending()
        case .openSaveFile:
            // 离屏时不直接处理：留在 PendingOpenFile，回到本页
            // pageAppeared 再取，避免抢在切页前替换队列
            guard isVisible else { return }
            if let url = object as? URL, PendingOpenFile.urls.contains(url) {
                PendingOpenFile.remove(url)
                handlePicked([url], stashIfBusy: true)
            }
        case .storageCleaned:
            isCleaning = false
            isConfirmingCleanup = false
            if !isRunning {
                queue = []
                selectedID = nil
                state = .idle
                shareURLs = []
                showingShare = false
                // 结果已被清理，延后的自动分享/失败弹窗不能再补弹
                pendingAutoShare = false
                deferredFailureAlert = false
                pendingNotifyDeniedAlert = false
                showingNotifyDeniedAlert = false
                let pending = PendingOpenFile.takeAll()
                if !pending.isEmpty {
                    handlePicked(pending, stashIfBusy: true)
                }
            }
        default:
            break
        }
    }

    // MARK: - 失败弹窗绑定与延后呈现

    var failureBinding: Binding<Bool> {
        Binding(
            get: {
                if case .failed = self.state { return !self.deferredFailureAlert }
                return false
            },
            set: { shown in
                if !shown {
                    self.state = .idle
                    self.beginPresentationTransition()
                    self.presentDeferredPresentations()
                    // 失败弹窗关掉后再入队外部文件，别把失败原因顶掉
                    let pending = PendingOpenFile.takeAll()
                    if !pending.isEmpty {
                        self.handlePicked(pending, stashIfBusy: true, append: true)
                    }
                }
            }
        )
    }

    var failureMessage: String {
        if case .failed(let message) = state { return message }
        return ""
    }

    /// 已有面板开着时自动分享与失败弹窗不能抢呈现，先记下来
    /// 等面板关闭。不含消失过渡/排期锁定的忙碌判断：延后呈现
    /// 的排期资格看这个，否则面板一关就因过渡锁定永远排不上。
    private var presentationBusyCore: Bool {
        showingShare || showingKeyShare || showingNotifyDeniedAlert
            || showingImporter
            || JobGate.sharing || JobGate.confirmingCleanup
            || JobGate.modalAlert
    }
    private var presentationBusy: Bool {
        presentationBusyCore || presentationLocked
    }

    private func beginPresentationTransition() {
        presentationTransitioning = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.presentationTransitioning = false
            self.presentDeferredPresentations()
            self.drainPending()
        }
    }

    private func presentFailure(_ message: String) {
        state = .failed(message)
        // 离屏同样延后：alert 设在非选中页不会真呈现，
        // 却会让 isFailed 把外部文件排水一直挡住
        deferredFailureAlert = presentationBusy || !isVisible
    }

    /// 面板关闭后补呈现延后的失败弹窗/自动分享（失败优先）。
    /// 排期 0.5 秒等上一个呈现消失动画完再弹，排期内锁定
    /// 抢呈现/改队列的操作与外部文件入队（暂存，弹完排水）。
    private func presentDeferredPresentations() {
        guard isVisible, !presentationBusyCore,
              !(isFailed && !deferredFailureAlert),
              deferredFailureAlert || pendingAutoShare
                || pendingNotifyDeniedAlert,
              !deferredPresentationScheduled else { return }
        deferredPresentationScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.deferredPresentationScheduled = false
            self.presentDeferredPresentationsNow()
        }
    }

    private func presentDeferredPresentationsNow() {
        guard isVisible, !presentationBusy,
              !(isFailed && !deferredFailureAlert) else {
            drainPending()
            return
        }
        if deferredFailureAlert {
            deferredFailureAlert = false
            drainPending()
            return
        }
        if pendingAutoShare {
            pendingAutoShare = false
            // 延后期间结果可能已被删：分享列表过滤之外队列也要对账
            reconcileDoneItems()
            shareURLs = Self.dedupedURLs(shareURLs.filter { url in
                (try? url.resourceValues(forKeys: [.isRegularFileKey]))?
                    .isRegularFile == true
            })
            if !shareURLs.isEmpty {
                showingShare = true
                drainPending()
                return
            }
            reconcileDoneItems()
        }
        if pendingNotifyDeniedAlert {
            pendingNotifyDeniedAlert = false
            // 队列已清空或开关已成功打开时过期提示不再弹；
            // 还要查真实权限，已在系统设置开通就不能误报。
            // 查询期间借排期锁挡住抢呈现/改队列的操作。
            if !queue.isEmpty, !options.notifyWhenDone {
                deferredPresentationScheduled = true
                let generation = notifyGeneration
                Task {
                    let settings = await UNUserNotificationCenter.current()
                        .notificationSettings()
                    deferredPresentationScheduled = false
                    let authorized =
                        settings.authorizationStatus == .authorized
                        || settings.authorizationStatus == .provisional
                        || settings.authorizationStatus == .ephemeral
                    if authorized || queue.isEmpty || options.notifyWhenDone
                        || generation != notifyGeneration {
                        presentDeferredPresentations()
                        drainPending()
                        return
                    }
                    if isVisible, !presentationBusy,
                       !(isFailed && !deferredFailureAlert) {
                        showingNotifyDeniedAlert = true
                    } else {
                        pendingNotifyDeniedAlert = true
                        presentDeferredPresentations()
                    }
                    drainPending()
                }
                return
            }
        }
        drainPending()
    }

    /// 结果/源副本被删后对账：源还在回等待可重跑，源也没了
    /// 标被拦并说明，不能留假完成/假就绪。
    private func reconcileDoneItems() {
        var changed = false
        for index in queue.indices {
            guard case .done(let url) = queue[index].status,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]))?
                      .isRegularFile != true else {
                continue
            }
            if FileManager.default.fileExists(
                atPath: queue[index].file.url.path
            ) {
                queue[index].status = .waiting
            } else {
                queue[index].status = .blocked(
                    "结果文件已删除，源副本也不在了，请移除后重新选择存档"
                )
            }
            changed = true
        }
        for index in queue.indices {
            switch queue[index].status {
            case .waiting, .failed:
                if !FileManager.default.fileExists(
                    atPath: queue[index].file.url.path
                ) {
                    queue[index].status = .blocked(
                        "源副本已不在本机，请移除后重新选择存档"
                    )
                    changed = true
                }
            default:
                break
            }
        }
        if changed, isFinished, finishedURLs.isEmpty {
            state = .idle
        }
    }

    // MARK: - 通知开关

    /// 只在用户拨动本页开关时申请权限：两页共用同一选项，
    /// 用 onChange 会让另一页也触发，重复申请、提示弹两次。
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
            // 代次对不上 = 用户已关掉或重新拨动，本轮结果作废。
            // 不能再加开关守卫：系统提示框消失触发的同步可能
            // 抢先拨回开关，回调再被守卫吞掉提示就永远不弹
            guard generation == notifyGeneration else { return }
            if !granted {
                options.notifyWhenDone = false
                guard !queue.isEmpty else { return }
                if presentationBusy || isFailed || !isVisible {
                    pendingNotifyDeniedAlert = true
                } else {
                    showingNotifyDeniedAlert = true
                }
            }
        }
    }

    /// 权限后来在系统设置里被关掉时，开关不能还开着装作能通知。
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

    // MARK: - 临时目录清理（新鲜窗口保护外部打开副本）

    private static var didCleanupOnLaunch = false

    static func cleanupTemporaryFiles(force: Bool = false) {
        if !force {
            guard !didCleanupOnLaunch else { return }
            didCleanupOnLaunch = true
        }
        let tmp = FileManager.default.temporaryDirectory
        let items = (try? FileManager.default.contentsOfDirectory(
            at: tmp,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey]
        )) ?? []
        for item in items {
            // 跳过刚落进 tmp 的文件：冷启动外部打开的源副本就在
            // tmp 里，删掉就打不开了。修改/创建时间任一新鲜都
            // 保留（拷贝保留旧 mtime 时靠创建时间判新旧）；
            // 未来时间不算新鲜，否则永远删不掉。
            let freshWindow: TimeInterval = force ? 30 : 120
            let values = try? item.resourceValues(
                forKeys: [.contentModificationDateKey, .creationDateKey]
            )
            let stamps = [values?.contentModificationDate, values?.creationDate]
            if stamps.contains(where: { stamp in
                guard let stamp else { return false }
                let age = Date().timeIntervalSince(stamp)
                return age >= 0 && age < freshWindow
            }) {
                continue
            }
            try? FileManager.default.removeItem(at: item)
        }
    }

    private func drainPending() {
        let pending = PendingOpenFile.takeAll()
        if !pending.isEmpty {
            handlePicked(pending, stashIfBusy: true, append: true)
        }
    }

    // MARK: - 路径规范化与暂存副本

    /// 路径规范化共用一处：解析符号链接 + 标准化 + 小写化 +
    /// Unicode 预组合。暂存删除、旧批次清理与分享去重同一套，
    /// 等价路径绕不过保护、不会在分享列表重复出现。
    nonisolated static func normalizedPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
            .lowercased()
            .precomposedStringWithCanonicalMapping
    }

    private nonisolated static func path(_ path: String, isEqualOrUnder parent: String) -> Bool {
        path == parent || path.hasPrefix(parent + "/")
    }

    /// 移除队列项时删掉它的待处理副本，别只增不减占空间。
    private func removeStagingCopy(of item: QueueItem) {
        let folder = item.file.url.deletingLastPathComponent()
        // 只删待处理目录下的子目录，绝不碰外部原文件；
        // 前缀带斜杠边界，同前缀目录不能误伤，也不能删根目录
        let folderPath = Self.normalizedPath(folder)
        let stagingPath = Self.normalizedPath(DecryptEngine.stagingDirectory)
        // 含 pending 外部文件源的目录不能删，源可能就是这份副本
        let hasPending = PendingOpenFile.urls.contains {
            Self.path(Self.normalizedPath($0), isEqualOrUnder: folderPath)
        }
        if folderPath.hasPrefix(stagingPath + "/"), !hasPending {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// 替换队列时清掉旧批次目录。只在主线程同步调用，
    /// 与分享判断同一临界区；追加/分享开着时不调用。
    private func clearOldStagingBatches(keepingBatchOf items: [QueueItem]) {
        guard let first = items.first else { return }
        let batch = first.file.url
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let parent = DecryptEngine.stagingDirectory
        guard Self.normalizedPath(batch.deletingLastPathComponent())
                == Self.normalizedPath(parent) else { return }
        let pendingPaths = PendingOpenFile.urls.map {
            Self.normalizedPath($0)
        }
        let siblings = (try? FileManager.default
            .contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
        for sibling in siblings
        where sibling.lastPathComponent != batch.lastPathComponent
            // 只删自家 UUID 批次目录，用户自己放进「待处理」的文件不碰
            && UUID(uuidString: sibling.lastPathComponent) != nil {
            let siblingPath = Self.normalizedPath(sibling)
            if pendingPaths.contains(where: {
                Self.path($0, isEqualOrUnder: siblingPath)
            }) { continue }
            try? FileManager.default.removeItem(at: sibling)
        }
    }

    // MARK: - 入队（复制暂存 + 扫描 + 自动检测）

    private func handlePicked(
        _ urls: [URL], stashIfBusy: Bool = false, append: Bool = false
    ) {
        // 分享面板/文件选择器/失败弹窗开着时也算忙：直接入队会
        // 替换队列把失败原因和分享入口顶掉，暂存后排水追加。
        let uiBusy = showingShare || showingKeyShare || showingImporter || isFailed
            || showingNotifyDeniedAlert || presentationLocked
            || JobGate.sharing || JobGate.confirmingCleanup
            || JobGate.modalAlert
        guard !urls.isEmpty, !isRunning, !isPicking, !JobGate.cleaning, !uiBusy else {
            if stashIfBusy, (isRunning || isPicking || JobGate.cleaning || uiBusy) {
                PendingOpenFile.enqueue(urls)
            }
            return
        }
        // 数量/空间预检：别复制到把磁盘写满才失败
        if urls.count > 100 {
            presentFailure("一次最多选择 100 个存档，请分批处理。")
            return
        }
        let totalBytes = urls.reduce(Int64(0)) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?
                .fileSize ?? 0)
        }
        if totalBytes > 0,
           let available = try? DecryptEngine.stagingDirectory
               .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
               .volumeAvailableCapacityForImportantUsage,
           totalBytes > available {
            presentFailure("本机可用空间不足，无法复制所选存档，请先清理空间。")
            return
        }
        isPicking = true
        JobGate.picking = true
        // 快照自动检测开关：复制期间去设置页改开关不影响本批口径
        let runAutoIntegrityCheck = options.autoIntegrityCheck
        // 复制+扫描大存档可能耗时，放后台线程，避免界面卡死
        Task {
            let result: Result<[QueueItem], Error> =
                await Task.detached(priority: .userInitiated) {
                    let staging = DecryptEngine.stagingDirectory
                        .appendingPathComponent(UUID().uuidString, isDirectory: true)
                    do {
                        // 每个文件独立子目录，同名存档不会互相覆盖；
                        // 本批独立目录，成功后才清旧批次，失败不毁旧队列
                        try FileManager.default.createDirectory(
                            at: staging, withIntermediateDirectories: true
                        )
                        var items: [QueueItem] = []
                        for url in urls {
                            // 逐文件兜底：一个坏文件不能让整批全军覆没
                            let folder = staging.appendingPathComponent(
                                UUID().uuidString, isDirectory: true
                            )
                            let copy = folder.appendingPathComponent(url.lastPathComponent)
                            do {
                                try FileManager.default.createDirectory(
                                    at: folder, withIntermediateDirectories: true
                                )
                                let scoped = url.startAccessingSecurityScopedResource()
                                do {
                                    // 导入只认普通文件，目录直接拒绝
                                    let sourceValues = try? url.resourceValues(
                                        forKeys: [.isRegularFileKey, .isDirectoryKey]
                                    )
                                    guard sourceValues?.isRegularFile == true,
                                          sourceValues?.isDirectory != true else {
                                        throw DecryptEngine.EngineError.notWorldSave
                                    }
                                    try FileManager.default.copyItem(at: url, to: copy)
                                } catch {
                                    if scoped { url.stopAccessingSecurityScopedResource() }
                                    throw error
                                }
                                if scoped { url.stopAccessingSecurityScopedResource() }
                                let pickedFile = try DecryptEngine.inspect(url: copy)
                                let scanResult = try? DecryptEngine.scan(url: copy)
                                // 自动检测只读副本，不改原文件；
                                // 结论只展示不拦截，用户仍可开始处理
                                let integrity = runAutoIntegrityCheck
                                    ? DecryptEngine.checkIntegrity(url: copy)
                                    : nil
                                items.append(QueueItem(
                                    file: pickedFile, scan: scanResult,
                                    integrity: integrity
                                ))
                            } catch {
                                // 不删 folder：副本还在，删掉会让对账把
                                // 「无法识别」误报成「源副本已不在」
                                let copySize = (try? copy.resourceValues(
                                    forKeys: [.fileSizeKey]
                                ))?.fileSize.map(Int64.init) ?? 0
                                let integrity = runAutoIntegrityCheck
                                    ? DecryptEngine.checkIntegrity(url: copy)
                                    : nil
                                items.append(QueueItem(
                                    file: PickedFile(
                                        url: copy,
                                        name: url.lastPathComponent,
                                        size: copySize,
                                        kind: .unknown
                                    ),
                                    scan: nil,
                                    integrity: integrity
                                ))
                            }
                        }
                        return .success(items)
                    } catch {
                        // 本批失败清掉本批残留；旧队列不动
                        try? FileManager.default.removeItem(at: staging)
                        return .failure(error)
                    }
                }.value
            isPicking = false
            JobGate.picking = false
            // 有外部打开的文件等着时不能清 tmp，它的源可能就在里面
            if PendingOpenFile.url == nil {
                Self.cleanupTemporaryFiles(force: true)
            }
            switch result {
            case .success(let items):
                // 复制期间打开了分享面板：追加而不是替换，不能把
                // 面板下的旧结果入口顶掉。分享判断、旧批次清理、
                // 队列替换都在这段主线程同步代码里完成。
                let shareOpen = showingShare || showingKeyShare || JobGate.sharing
                if append || shareOpen {
                    reconcileDoneItems()
                    queue = queue + items
                    normalizeSelection()
                } else {
                    // 替换队列后上一轮延后的自动分享作废
                    pendingAutoShare = false
                    shareURLs = []
                    clearOldStagingBatches(keepingBatchOf: items)
                    queue = items
                    selectedID = items.first?.id
                }
                // 新文件已入队等待处理，完成态落回 idle
                state = .idle
                let pending = PendingOpenFile.takeAll()
                if !pending.isEmpty {
                    handlePicked(pending, stashIfBusy: true, append: true)
                }
            case .failure(let error):
                // 失败先弹窗，pending 留给弹窗关闭时处理
                presentFailure(error.localizedDescription)
            }
        }
    }

    // MARK: - 处理

    private func notifyFinished(outputName: String, runMode: Mode) {
        // 只查不申请，避免完成瞬间授权弹窗和分享面板抢呈现
        let title = runMode == .decrypt ? "解密完成" : "加密完成"
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
                || settings.authorizationStatus == .ephemeral else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = outputName
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: UUID().uuidString,
                content: content,
                trigger: nil
            )
            center.add(request)
        }
    }

    /// 节流发布运行进度：阶段变化或进度变化 ≥0.005 才写 state。
    private func publishProgress(step: String, progress: Double) {
        guard step != lastPublishedStep
            || abs(progress - lastPublishedProgress) >= 0.005 else { return }
        lastPublishedStep = step
        lastPublishedProgress = progress
        state = .running(step: step, progress: progress)
    }

    private func startDecrypt() {
        guard !queue.isEmpty, !isRunning, !isPicking, !JobGate.cleaning,
              !JobGate.confirmingCleanup, !presentationLocked,
              hasRunnable else { return }
        if mode == .encrypt, !DecryptEngine.isValidKeyText(customKey) {
            presentFailure("密钥需要是 8 字节字符（如 8 个英文字符）或扫描出的 16 位十六进制，留空使用默认密钥。")
            return
        }
        // 新一轮开始，上一轮延后的呈现作废（旧结果仍可手动导出）
        pendingAutoShare = false
        deferredFailureAlert = false
        // 快照本批参数：处理中去设置页改开关不能让同一批前后不一致
        let runMode = mode
        let runExportMcWorld = options.exportMcWorld
        let runNotify = options.notifyWhenDone
        let runKey = customKey
        let runAutoIntegrityCheck = options.autoIntegrityCheck
        JobGate.running = true
        cancelRequested = false
        state = .running(step: "准备中…", progress: 0.05)
        lastPublishedStep = nil
        lastPublishedProgress = -1
        // 切后台/锁屏只申请系统约 30 秒宽限保活：小存档能跑完
        // 及时通知，大存档超时会被系统挂起、回前台续跑完才通知，
        // 开关旁文案已如实说明，不承诺后台必达
        var backgroundID: UIBackgroundTaskIdentifier = .invalid
        backgroundID = UIApplication.shared.beginBackgroundTask {
            if backgroundID != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundID)
                backgroundID = .invalid
            }
        }
        runTask = Task {
            defer {
                if backgroundID != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundID)
                    backgroundID = .invalid
                }
                runTask = nil
            }
            // 已完成项不重跑；分享列表带上旧结果，但完成判断只看
            // 本轮新结果，否则本轮全失败也会误报完成
            var outputs: [URL] = finishedURLs
            var newOutputs: [URL] = []
            var failures: [String] = []
            let total = queue.count
            for index in queue.indices {
                if cancelRequested || Task.isCancelled { break }
                let item = queue[index]
                if case .done = item.status { continue }
                if case .blocked = item.status { continue }
                if let reason = blockedReason(for: item) {
                    queue[index].status = .blocked(reason)
                    continue
                }
                // 开始处理前补检（开关开且未检）：结论只展示不拦截
                if runAutoIntegrityCheck, item.integrity == nil {
                    state = .running(
                        step: total > 1
                            ? "（\(index + 1)/\(total)）正在检查存档是否损坏…"
                            : "正在检查存档是否损坏…",
                        progress: Double(index) / Double(total)
                    )
                    let itemURL = item.file.url
                    let report = await Task.detached(priority: .userInitiated) {
                        DecryptEngine.checkIntegrity(url: itemURL)
                    }.value
                    if queue.indices.contains(index),
                       queue[index].id == item.id {
                        queue[index].integrity = report
                    }
                    if cancelRequested || Task.isCancelled { break }
                }
                queue[index].status = .running
                let base = Double(index) / Double(total)
                let span = 1.0 / Double(total)
                do {
                    let output: URL
                    if runMode == .decrypt {
                        output = try await DecryptEngine.decrypt(
                            file: item.file,
                            exportAsMcWorld: runExportMcWorld
                        ) { step, progress in
                            self.publishProgress(
                                step: total > 1 ? "（\(index + 1)/\(total)）\(step)" : step,
                                progress: base + span * progress
                            )
                        }
                    } else {
                        output = try await DecryptEngine.encrypt(
                            file: item.file,
                            keyText: runKey
                        ) { step, progress in
                            self.publishProgress(
                                step: total > 1 ? "（\(index + 1)/\(total)）\(step)" : step,
                                progress: base + span * progress
                            )
                        }
                    }
                    queue[index].status = .done(output)
                    outputs.append(output)
                    newOutputs.append(output)
                    let outputSize = (try? output.resourceValues(
                        forKeys: [.fileSizeKey]
                    ))?.fileSize.map(Int64.init)
                    store.add(DecryptRecord(
                        id: UUID(), fileName: item.file.name,
                        size: item.file.size, date: .now, succeeded: true,
                        outputFileName: output.lastPathComponent,
                        outputSize: outputSize
                    ))
                } catch {
                    queue[index].status = .failed(error.localizedDescription)
                    failures.append("\(item.file.name)：\(error.localizedDescription)")
                    store.add(DecryptRecord(
                        id: UUID(), fileName: item.file.name,
                        size: item.file.size, date: .now, succeeded: false
                    ))
                }
            }
            if cancelRequested || Task.isCancelled {
                // iOS 引擎无取消参数：当前文件处理完即停，
                // 剩余回等待，不写失败记录、不弹窗
                for index in queue.indices {
                    if case .running = queue[index].status {
                        queue[index].status = .waiting
                    }
                }
                JobGate.running = false
                state = .idle
                cancelRequested = false
                let pending = PendingOpenFile.takeAll()
                if !pending.isEmpty {
                    handlePicked(pending, stashIfBusy: true, append: true)
                }
                return
            }
            // 运行期间结果可能被删：收尾前对账并按现存文件过滤
            reconcileDoneItems()
            outputs = outputs.filter {
                (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?
                    .isRegularFile == true
            }
            newOutputs = newOutputs.filter {
                (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?
                    .isRegularFile == true
            }
            JobGate.running = false
            if newOutputs.isEmpty {
                if failures.isEmpty {
                    state = .idle
                    let pending = PendingOpenFile.takeAll()
                    if !pending.isEmpty {
                        handlePicked(pending, stashIfBusy: true, append: true)
                    }
                } else {
                    presentFailure(failures.joined(separator: "\n"))
                }
                return
            }
            if let last = newOutputs.last {
                state = .finished(last)
                if runNotify {
                    notifyFinished(outputName: newOutputs.count > 1
                        ? (failures.isEmpty
                            ? "共 \(newOutputs.count) 个存档处理完成"
                            : "共 \(newOutputs.count) 个成功，\(failures.count) 个失败")
                        : last.lastPathComponent, runMode: runMode)
                }
                // 完成自动弹分享；已有面板/离屏时延后，不抢呈现
                shareURLs = Self.dedupedURLs(outputs.filter {
                    (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?
                        .isRegularFile == true
                })
                if shareURLs.isEmpty {
                    let pending = PendingOpenFile.takeAll()
                    if !pending.isEmpty {
                        handlePicked(pending, stashIfBusy: true, append: true)
                    }
                } else if presentationBusy || !isVisible {
                    pendingAutoShare = true
                } else {
                    showingShare = true
                }
            }
        }
    }
}
