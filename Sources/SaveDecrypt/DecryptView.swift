import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// C 方案「深色极客版」：深色底 + 祖母绿光效 + 进度圆环 + 存档内容清单。
/// 组件仍全部是官方的：NavigationStack / Toggle / ProgressView /
/// UIDocumentPicker（系统「文件」选择器）/ ShareLink（系统分享面板），
/// 卡片用系统材质（.ultraThinMaterial），iOS 26 上按钮与 TabBar 自动呈现 Liquid Glass。
struct DecryptView: View {
    @EnvironmentObject private var store: RecordStore
    /// 底部状态栏文案上报给窗口骨架（就绪/队列数/检测结论）
    @Binding var shellStatus: String

    /// 批量队列：一次可多选，逐个处理并显示各自状态。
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

    @State private var queue: [QueueItem] = []
    @State private var shareURLs: [URL] = []
    @State private var showingShare = false
    @State private var keyShareText = ""
    @State private var showingKeyShare = false
    @State private var isPicking = false
    /// JobGate.cleaning 的可观察镜像：静态量变化不会刷新界面，
    /// 靠 onAppear 同步、storageCleaned 通知清掉（清理只在设置页发起）。
    @State private var isCleaning = false
    /// JobGate.confirmingCleanup 的可观察镜像：确认期间禁用
    /// 选择/开始/分享/密钥/移除/模式切换，靠 onAppear 同步、
    /// cleanupConfirmEnded / storageCleaned 通知清掉。
    @State private var isConfirmingCleanup = false
    /// 本页两个分享面板各自是否持有 JobGate 计数，保证 begin/end 配对
    @State private var resultShareGateHeld = false
    @State private var keyShareGateHeld = false
    /// 完成自动分享/失败弹窗与已有面板（密钥/记录分享/清理确认）
    /// 冲突时先延后，面板关闭后再呈现，不能互相顶掉或静默丢失
    @State private var pendingAutoShare = false
    @State private var deferredFailureAlert = false
    @State private var showingNotifyDeniedAlert = false
    /// 通知被拒回调回来时已有面板开着，先延后到面板关闭再弹，
    /// 不能无条件弹 alert 抢呈现把分享/失败弹窗顶掉
    @State private var pendingNotifyDeniedAlert = false
    /// 通知开关代次令牌：每次拨动递增，旧申请/同步任务的回调
    /// 代次对不上就作废，不能拨回新一轮开关或弹过期提示
    @State private var notifyGeneration = 0
    /// 本页是否正显示（tab 选中）。离屏 tab 上设 sheet/alert 状态
    /// 不会真呈现，却会经 onChange 占住 JobGate.sharing、把
    /// presentationBusy 卡真，外部文件排水与清理全被隐形面板挡住；
    /// 离屏时一律延后，回到本页 onAppear 再补呈现。
    @State private var isVisible = false
    @State private var runTask: Task<Void, Never>? = nil
    @State private var cancelRequested = false
    /// 面板/alert 消失动画进行中：onChange 的 false 只代表开始消失，
    /// 不是消失完成。这段时间里立刻补呈现下一个 sheet/alert 会被
    /// 系统吞掉，状态却卡在 true（分享闸隐形占用、外部文件一直
    /// 暂存、清理被挡）。过渡期内一律延后，动画完再补呈现+排水。
    @State private var presentationTransitioning = false
    /// 延后呈现已排期（等消失动画/切 tab 后再弹），排期内同样锁定
    /// 会改队列/抢呈现的操作，免得用户在窗口里把延后呈现作废或抢弹。
    @State private var deferredPresentationScheduled = false
    private var presentationLocked: Bool {
        presentationTransitioning || deferredPresentationScheduled
    }
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var keyFieldFocused: Bool

    private var picked: PickedFile? { queue.first?.file }
    private var scan: DecryptEngine.ScanResult? { queue.first?.scan }
    private var finishedURLs: [URL] {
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

    /// 同一结果被多个队列项引用（追加同文件重跑覆盖同路径）时
    /// 分享列表不能重复，按规范化路径去重、保留首次出现顺序；
    /// 只标准化不够，APFS 上只差大小写/NFC-NFD 的路径是同一文件。
    static func dedupedURLs(_ urls: [URL]) -> [URL] {
        var seen: Set<String> = []
        return urls.filter {
            seen.insert(normalizedPath($0)).inserted
        }
    }

    // 完成态文案按队列真实状态推导，不看当前模式：切模式/追加新
    // 文件后 state 落回 idle、mode 已变，照 mode 写会把已生成结果
    // 标错格式、把混合队列说成全部完成。
    private var doneCount: Int {
        queue.filter { if case .done = $0.status { return true }; return false }.count
    }
    private var failedCount: Int {
        queue.filter { if case .failed = $0.status { return true }; return false }.count
    }
    private var waitingCount: Int {
        queue.filter { if case .waiting = $0.status { return true }; return false }.count
    }
    private var blockedCount: Int {
        queue.filter { if case .blocked = $0.status { return true }; return false }.count
    }
    /// 状态还是等待、但按当前模式/扫描结论其实跑不了的项数：
    /// 文案不能把它们说成「可继续处理」，原因在队列行里。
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
    private var runnableCount: Int {
        queue.filter { item in
            if case .done = item.status { return false }
            if case .blocked = item.status { return false }
            return blockedReason(for: item) == nil
        }.count
    }
    @State private var mode: Mode = .decrypt
    @State private var customKey = ""
    @State private var showingImporter = false
    @State private var state: JobState = .idle
    @State private var appeared = false
    @State private var pulsing = false

    @AppStorage("option.exportMcWorld") private var exportMcWorld = true
    @AppStorage("option.notifyWhenDone") private var notifyWhenDone = false
    /// 选文件后自动检测存档是否损坏（设置里可关，默认开）
    @AppStorage("option.autoIntegrityCheck")
    private var autoIntegrityCheck = true
    /// 手动检测进行中（自动检测在选文件后台任务里，不用这个标记）
    @State private var isCheckingIntegrity = false

    private let emerald: Color = Color.sdEmerald
    private let amber: Color = Color.sdAmber
    /// 解密用祖母绿、加密用琥珀色，一眼分清模式。
    private var accent: Color { mode == .decrypt ? emerald : amber }

    enum Mode: String, CaseIterable {
        case decrypt = "解密"
        case encrypt = "加密"
    }

    /// 加密密钥非法（非空且既不是 8 字节也不是 16 位十六进制）：
    /// 行内提示 + 禁用开始，不能等点了开始才弹窗报错
    private var customKeyInvalid: Bool {
        mode == .encrypt && !DecryptEngine.isValidKeyText(customKey)
    }

    private var isFinished: Bool {
        if case .finished = state { return true }
        return false
    }

    /// 防止重复操作：已解密的不能再解密，已加密的不能再加密。
    private func blockedReason(for item: QueueItem) -> String? {
        guard let itemScan = item.scan else {
            return "无法识别这个文件，可能不是世界存档"
        }
        if itemScan.oldEncrypted > 0 {
            return "含旧版加密文件，无法处理"
        }
        if mode == .decrypt, itemScan.encrypted == 0 {
            return "已是解密状态，无需再次解密"
        }
        if mode == .encrypt, itemScan.encrypted > 0 {
            return "已是加密状态，无需再次加密"
        }
        return nil
    }

    /// 队列里未完成项全部被拦时才整体禁用；部分被拦的跳过、其余照常处理。
    /// 已完成项不参与判断（切模式后分享入口不能被误拦）。
    private var blockedReason: String? {
        let pending = queue.filter {
            if case .done = $0.status { return false }
            return true
        }
        guard !pending.isEmpty else { return nil }
        for item in pending {
            // .blocked 状态项（如结果与源副本都被删）不可跑，
            // 不能只看扫描结论就当它还能处理
            if case .blocked = item.status { continue }
            if blockedReason(for: item) == nil { return nil }
        }
        for item in pending {
            if case .blocked(let reason) = item.status { return reason }
        }
        return pending.first.flatMap { blockedReason(for: $0) }
    }

    /// 还有可处理的未完成项吗
    private var hasRunnable: Bool {
        queue.contains { item in
            if case .done = item.status { return false }
            if case .blocked = item.status { return false }
            return blockedReason(for: item) == nil
        }
    }

    private var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    private var progress: Double {
        if case .running(_, let value) = state { return value }
        guard !queue.isEmpty else { return 0 }
        // 非运行态按队列真实构成算：追加待处理项后不能还停在
        // 100%，切模式落回 idle 也不能掉回 12% 假装没完成过。
        // 已处理 = 完成 + 失败 + 被拦，等待/运行中的不算。
        let processed = queue.filter { item in
            switch item.status {
            case .done, .failed, .blocked: return true
            case .waiting, .running: return false
            }
        }.count
        if processed == 0 { return 0.12 }
        return Double(processed) / Double(queue.count)
    }

    private var statusTitle: String {
        if isPicking { return "正在读取存档…" }
        if isCleaning { return "正在清理存储…" }
        if isRunning { return mode == .decrypt ? "正在解密中…" : "正在加密中…" }
        if isFailed { return "处理未完成" }
        // 以下按队列真实状态，不看 mode/state 完成标记
        if doneCount > 0 {
            if waitingCount > 0 {
                return "已完成 \(doneCount) 个，还有 \(waitingCount) 个待处理"
            }
            if failedCount > 0 || blockedCount > 0 { return "部分完成" }
            if finishedExtensions == ["mcworld"] { return "解密完成" }
            return "处理完成"
        }
        if let blockedReason { return blockedReason }
        return picked == nil
            ? "等待选择存档"
            : (mode == .decrypt ? "已就绪，可以解密" : "已就绪，可以加密")
    }

    private var statusDetail: String {
        if isPicking { return "正在复制并扫描所选存档，请稍候" }
        if isCleaning { return "清理完成前暂时不能选择或处理存档" }
        switch state {
        case .running(let step, _): return step
        case .failed(let message): return message
        case .idle, .finished:
            break
        }
        if doneCount > 0 {
            // 按已生成文件的真实扩展名说，不按当前模式猜格式
            let format = finishedFormatText.isEmpty
                ? "结果文件" : "\(finishedFormatText) 结果"
            if waitingCount > 0 {
                // 等待项可能全被当前模式/扫描结论拦住，不能一律
                // 说「可继续处理」，否则开始按钮是灰的、文案却
                // 让用户以为能直接跑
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
                : "选择国际版存档 .mcworld / .zip，加密回网易格式"
        }
        if blockedReason != nil {
            return "请移除被拦文件后重新选择，或切换模式后重试"
        }
        return "已检测到存档结构，可以开始"
    }

    /// 窗口骨架底部状态栏：就绪状态 · 队列数 · 损坏检测结论。
    /// 结论口径与检测卡片一致（首个文件详情），多文件附已检数。
    private var shellStatusText: String {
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
        } else if let report = queue.first?.integrity {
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

    var body: some View {
        NavigationStack {
            GeometryReader { outerGeo in
            GeometryReader { geo in
            ScrollView {
                // iPad 横屏/台前调度宽窗口：左栏状态与选项、右栏
                // 存档清单与队列双栏并排；窄宽（分屏/iPhone）单栏
                if geo.size.width >= 1024 {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) {
                            header.entrance(appeared, delay: 0, reduceMotion: reduceMotion)
                            modePicker
                            statusCard.entrance(appeared, delay: 0.08, reduceMotion: reduceMotion)
                            if picked != nil {
                                optionsCard
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }
                            footerNote.entrance(appeared, delay: 0.32, reduceMotion: reduceMotion)
                        }
                        .frame(width: 440)
                        VStack(spacing: 16) {
                            contentCard.entrance(appeared, delay: 0.16, reduceMotion: reduceMotion)
                            if picked != nil {
                                integrityCard
                            }
                            if queue.count > 1 {
                                queueCard
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .animation(.spring(response: 0.45, dampingFraction: 0.85), value: picked != nil)
                    .frame(maxWidth: 1180)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                } else {
                VStack(spacing: 16) {
                    header.entrance(appeared, delay: 0, reduceMotion: reduceMotion)
                    modePicker
                    statusCard.entrance(appeared, delay: 0.08, reduceMotion: reduceMotion)
                    contentCard.entrance(appeared, delay: 0.16, reduceMotion: reduceMotion)
                    if picked != nil {
                        integrityCard
                    }
                    if queue.count > 1 {
                        queueCard
                    }
                    if picked != nil {
                        optionsCard
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    footerNote.entrance(appeared, delay: 0.32, reduceMotion: reduceMotion)
                }
                .animation(.spring(response: 0.45, dampingFraction: 0.85), value: picked != nil)
                // iPad regular 宽度下内容限宽居中，不拉满整屏
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
                }
            }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(background)
            .overlay(alignment: .top) {
                // 顶部同样是模糊渐变消散，内容滚到状态栏下时柔和淡出
                ZStack {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .mask(
                            LinearGradient(
                                colors: [.black, .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    LinearGradient(
                        colors: [Color.sdBackground.opacity(0.5), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .frame(height: 110)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            }
            .safeAreaInset(edge: .bottom) {
                actionArea
                    // 底栏宽跟随内容栏：双栏 1180、单栏 760，
                    // 不比内容宽出一截；minHeight 不裁大字号文案
                    .frame(maxWidth: outerGeo.size.width >= 1024 ? 1180 : 760)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 54)
                    .transaction { $0.animation = nil }
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 6)
                    .background {
                        // iOS 26 风格：模糊渐变消散，没有硬边色块
                        ZStack {
                            Rectangle()
                                .fill(.ultraThinMaterial)
                                .mask(
                                    LinearGradient(
                                        colors: [.clear, .black],
                                        startPoint: .top,
                                        endPoint: .center
                                    )
                                )
                            LinearGradient(
                                colors: [.clear, Color.sdBackground.opacity(0.55)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                        .ignoresSafeArea(edges: .bottom)
                    }
            }
            .tint(accent)
            .onChange(of: shellStatusText, initial: true) { _, text in
                if shellStatus != text { shellStatus = text }
            }
            .navigationTitle("")
            .onAppear {
                isVisible = true
                isCleaning = JobGate.cleaning
                isConfirmingCleanup = JobGate.confirmingCleanup
                // 结果文件可能已在记录页被删：逐项对账完成态，
                // 否则进度停在 100%、底栏还是个点不动的开始按钮
                reconcileDoneItems()
                syncNotifyToggleWithPermission()
                // 离屏期间延后的自动分享/失败/通知提示回到本页补
                // 呈现；先呈现再取外部文件，面板开着时外部文件经
                // handlePicked 暂存、面板关闭排水追加，不会替换队列
                // 把延后的自动分享作废、把旧结果入口顶掉
                presentDeferredPresentations()
                let pending = PendingOpenFile.takeAll()
                    if !pending.isEmpty {
                    handlePicked(pending, stashIfBusy: true)
                } else if !isPicking {
                    Self.cleanupTemporaryFiles()
                }
                if reduceMotion {
                    // 减弱动态效果：关入场与脉冲，直接呈现
                    appeared = true
                    pulsing = false
                } else {
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
                        appeared = true
                    }
                    withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                        pulsing = true
                    }
                }
            }
            .onDisappear {
                isVisible = false
                // 分享面板开着时本页被移除（切 tab 等），sheet 的
                // onChange 可能不回调：闸门必须在这里释放并广播，
                // 否则外部文件入队/清理被隐形占用卡死（与记录
                // 详情同口径，重复广播幂等无害）
                if showingShare {
                    showingShare = false
                    if resultShareGateHeld {
                        resultShareGateHeld = false
                        JobGate.endSharing()
                    }
                    NotificationCenter.default.post(
                        name: .shareSheetClosed, object: nil
                    )
                }
                if showingKeyShare {
                    showingKeyShare = false
                    if keyShareGateHeld {
                        keyShareGateHeld = false
                        JobGate.endSharing()
                    }
                    NotificationCenter.default.post(
                        name: .shareSheetClosed, object: nil
                    )
                }
            }
            // 面板开着时结果/源副本被删（iPad 分屏在「文件」里删、
            // 分享目标移走结果）不会触发 onAppear/回前台对账，关
            // 面板后队列还挂假完成/假就绪、文案说可导出但导出入口
            // 已消失。任一重渲染发现与对账同口径的缺失就对账；
            // 对账后条件翻假，不会循环触发。
            .task(id: needsReconcile) {
                if needsReconcile { reconcileDoneItems() }
            }
            .onChange(of: scenePhase) { _, phase in
                // 从「文件」App 删了结果再回来 onAppear 不触发，
                // 回前台同样对账完成态并同步闸门镜像
                if phase == .active {
                    isCleaning = JobGate.cleaning
                    isConfirmingCleanup = JobGate.confirmingCleanup
                    reconcileDoneItems()
                    syncNotifyToggleWithPermission()
                    presentDeferredPresentations()
                    drainPending()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showingImporter) {
                DocumentPicker(onPick: { urls in
                    showingImporter = false
                    // 先入队再补呈现：反过来延后的通知提示先弹，
                    // handlePicked 会因 uiBusy 把刚选的文件丢掉
                    //（选择器文件不暂存）
                    handlePicked(urls)
                    beginPresentationTransition()
                    presentDeferredPresentations()
                }, onCancel: {
                    showingImporter = false
                    // 选择器开着时从外部打开的文件暂存在 pending，
                    // 取消选择后追加入队，别让它一直挂着
                    let pending = PendingOpenFile.takeAll()
                        if !pending.isEmpty {
                        handlePicked(pending, stashIfBusy: true, append: true)
                    }
                    beginPresentationTransition()
                    presentDeferredPresentations()
                })
                .ignoresSafeArea()
                // 下滑关闭不走 onPick/onCancel，暂存的外部文件会挂住，禁用
                .interactiveDismissDisabled(true)
            }
            .sheet(isPresented: $showingKeyShare) {
                ShareSheet(items: [keyShareText])
                    .ignoresSafeArea()
            }
            .onChange(of: showingKeyShare) { _, showing in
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
                    // 先呈现延后的完成分享/失败弹窗，再排水外部文件
                    presentDeferredPresentations()
                    drainPending()
                    NotificationCenter.default.post(
                        name: .shareSheetClosed, object: nil
                    )
                }
            }
            .sheet(isPresented: $showingShare) {
                ShareSheet(items: shareURLs)
                    .ignoresSafeArea()
            }
            .onChange(of: showingShare) { _, showing in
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
                    // 处理中从外部打开的文件，等分享面板关掉再入队
                    drainPending()
                    // 通知 ContentView 切到解密页（外部打开延后切 tab）
                    NotificationCenter.default.post(
                        name: .shareSheetClosed, object: nil
                    )
                }
            }
            .onChange(of: showingNotifyDeniedAlert) { _, showing in
                // 通知被拒弹窗也算 presentationBusy：处理在它开着时
                // 完成/失败会延后自动分享/失败弹窗。关掉它必须补
                // 呈现并排水，否则延后的失败原因永远不弹、外部
                // 文件还被 isFailed 挡住静默丢弃，自动分享则会在
                // 之后任一面板关闭时突然冒出来
                if !showing {
                    beginPresentationTransition()
                    presentDeferredPresentations()
                    drainPending()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .shareSheetClosed)) { _ in
                // 记录详情的分享面板关了：延后的呈现先补上，再排水
                presentDeferredPresentations()
                drainPending()
            }
            .onReceive(NotificationCenter.default.publisher(for: .modalAlertClosed)) { _ in
                // 设置页弹窗关了：延后的自动分享/失败弹窗补呈现，再排水
                presentDeferredPresentations()
                drainPending()
            }
            .onReceive(NotificationCenter.default.publisher(for: .cleanupConfirmEnded)) { _ in
                isConfirmingCleanup = false
                presentDeferredPresentations()
                drainPending()
            }
            .onReceive(NotificationCenter.default.publisher(for: .openSaveFile)) { note in
                // 离屏时不直接处理：通知是同步投递的，会抢在切 tab 的
                // onAppear 前面替换队列，把延后的自动分享作废（onAppear
                // 本是先补呈现再取文件来防这个）。留在 PendingOpenFile，
                // 回到本页 onAppear 再取；面板忙时 ContentView 延后切
                // tab，面板关闭排水走追加，同样不会丢。
                guard isVisible else { return }
                // 只处理仍挂在 PendingOpenFile 上的那次打开，
                // 避免 onAppear 已取走后通知又重复处理一遍
                if let url = note.object as? URL, PendingOpenFile.urls.contains(url) {
                    PendingOpenFile.remove(url)
                    handlePicked([url], stashIfBusy: true)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .storageCleaned)) { _ in
                isCleaning = false
                isConfirmingCleanup = false
                if !isRunning {
                    queue = []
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
            }
            .alert("处理未完成", isPresented: failureBinding) {
                Button("好", role: .cancel) { state = .idle }
            } message: {
                if case .failed(let message) = state { Text(message) }
            }
            // 通知被拒弹窗锚在 NavigationStack 层，不能锚在开关行上：
            // 选项卡不在时（队列清空）锚点消失，alert 不会真呈现
            .alert("通知权限未开启", isPresented: $showingNotifyDeniedAlert) {
                Button("好", role: .cancel) {}
            } message: {
                Text("请在系统「设置」中允许本应用发送通知，再打开此开关。")
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { keyFieldFocused = false }
                }
            }
            }
        }
    }

    // MARK: - 背景：深色渐变 + 微像素块

    /// 模式选择器（单栏/双栏共用一份，逻辑不复制）
    private var modePicker: some View {
        Picker("模式", selection: $mode) {
            ForEach(Mode.allCases, id: \.self) { item in
                Text(item.rawValue).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .disabled(isRunning || isConfirmingCleanup || isPicking || isCleaning || presentationLocked)
        .onChange(of: mode) { _, _ in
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
    }

    private var background: some View {
        ZStack {
Color.sdBackground
            Canvas { context, size in
                let cell: CGFloat = 26
                var seed: UInt64 = 0x9E3779B97F4A7C15
                func next() -> UInt64 {
                    seed ^= seed << 13
                    seed ^= seed >> 7
                    seed ^= seed << 17
                    return seed
                }
                var y: CGFloat = 0
                while y < size.height {
                    var x: CGFloat = 0
                    while x < size.width {
                        if next() % 9 == 0 {
                            let alpha = 0.03 + Double(next() % 5) * 0.012
                            context.fill(
                                Path(CGRect(x: x, y: y, width: cell - 2, height: cell - 2)),
                                with: .color(Color.primary.opacity(alpha * 0.7))
                            )
                        }
                        x += cell
                    }
                    y += cell
                }
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(accent.opacity(0.45), lineWidth: 1)
                    )
                Image(systemName: "cube.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(accent)
                    .shadow(color: accent.opacity(pulsing ? 0.95 : 0.45), radius: pulsing ? 13 : 7)
                    .symbolEffect(.bounce, value: isFinished)
            }
            .frame(width: 62, height: 62)

            VStack(alignment: .leading, spacing: 3) {
                Text("存档解密")
                    .font(.title2.bold())
                Text("网易 Minecraft 存档解密工具")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("支持 .zip / .mcworld 存档")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                showingImporter = true
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.title3)
                    .foregroundStyle(accent)
                    .padding(12)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Circle())
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(accent.opacity(0.4), lineWidth: 1))
            }
            // isFailed（失败弹窗延后中）也禁用：这时选文件 handlePicked
            // 会因 uiBusy 直接丢弃所选文件（选择器文件不暂存），
            // 必须先确认失败原因再选
            .disabled(isRunning || isPicking || isCleaning || isConfirmingCleanup || isFailed || presentationLocked)
            .accessibilityLabel("选择存档文件")
        }
    }

    // MARK: - 状态卡：进度圆环 + 统计

    private var statusCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 18) {
                ZStack {
                    Circle()
                        .stroke(accent.opacity(0.18), lineWidth: 12)
                    Circle()
                        .trim(from: 0, to: max(progress, 0.001))
                        .stroke(
                            accent,
                            style: StrokeStyle(lineWidth: 12, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .shadow(color: accent.opacity(0.65), radius: 7)
                        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: progress)
                    VStack(spacing: 1) {
                        Text("\(Int(progress * 100))%")
                            .font(.title.bold())
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.snappy, value: progress)
                        Text(ringCaption)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 118, height: 118)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(statusTitle)
                            .font(.headline)
                            .lineLimit(2)
                            .truncationMode(.tail)
                        if isRunning {
                            Circle()
                                .fill(accent)
                                .frame(width: 8, height: 8)
                                .scaleEffect(pulsing ? 1.45 : 0.8)
                                .opacity(pulsing ? 1 : 0.45)
                                .shadow(color: accent, radius: 5)
                        }
                    }
                    Text(statusDetail)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.25), value: statusDetail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if isRunning {
                        ProgressView(value: progress)
                            .tint(accent)
                    }
                }
                Spacer(minLength: 0)
            }

            Divider().overlay(accent.opacity(0.18))

            HStack {
                statItem(title: "文件大小", value: picked?.sizeText ?? "—")
                Spacer()
                statItem(title: "识别结果", value: picked?.kind.rawValue ?? "—")
                Spacer()
                statItem(title: "处理方式", value: "本地离线")
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(accent.opacity(0.28), lineWidth: 1)
        )
    }

    private var ringCaption: String {
        if isRunning { return mode == .decrypt ? "解密进度" : "加密进度" }
        if isFailed { return "处理未完成" }
        if doneCount > 0 {
            return waitingCount == 0 && failedCount == 0 && blockedCount == 0
                ? "全部完成" : "部分完成"
        }
        if blockedReason != nil { return "无法处理" }
        return picked == nil ? "未开始" : "已就绪"
    }

    private func statItem(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.bold())
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    // MARK: - 存档内容清单

    private var contentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("存档内容")
                    .font(.headline)
                Spacer()
                if let picked {
                    Text(picked.name)
                        .font(.caption)
                        .foregroundStyle(accent)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            if picked == nil {
                Button {
                    showingImporter = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "folder")
                            .foregroundStyle(accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("从「文件」选择存档（可多选）")
                                .foregroundStyle(.primary)
                            Text(mode == .decrypt
                                ? "网易版世界存档 .zip / .mcworld"
                                : "国际版世界存档 .mcworld / .zip")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.tertiary)
                    }
                    .padding(14)
                    .background(
                        accent.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(accent.opacity(0.3), style: .init(lineWidth: 1, dash: [5, 4]))
                    )
                }
                // isFailed 禁用理由同头部选择按钮：延后失败弹窗未确认
                // 前选文件会被 handlePicked 静默丢弃
                .disabled(isRunning || isPicking || isCleaning || isConfirmingCleanup || isFailed || presentationLocked)
            } else {
                if let worldName = scan?.worldName {
                    contentRow(
                        icon: "globe.asia.australia.fill",
                        title: "世界名",
                        detail: worldName,
                        chip: picked?.sizeText ?? "—",
                        chipColor: accent
                    )
                }
                contentRow(
                    icon: "doc.fill",
                    title: "level.dat",
                    detail: "世界数据 · LevelDB 入口",
                    chip: scan == nil ? "未识别" : "已识别",
                    chipColor: scan == nil ? .orange : accent
                )
                contentRow(
                    icon: "externaldrive.fill",
                    title: "db 文件夹",
                    detail: dbDetail,
                    chip: dbChip,
                    chipColor: dbChipColor
                )
                contentRow(
                    icon: "shippingbox.fill",
                    // 已有结果按真实扩展名标（切模式/改开关不改变已
                    // 生成文件）；没有结果才按当前模式说将导出什么。
                    // 加密固定导出 .zip，不受解密 .mcworld 开关影响。
                    title: exportRowTitle,
                    detail: exportRowDetail,
                    chip: exportChip,
                    chipColor: accent
                )
                if let scan {
                    contentRow(
                        icon: "magnifyingglass",
                        title: "加密扫描",
                        detail: "加密 \(scan.encrypted) · 旧版加密 \(scan.oldEncrypted) · 明文 \(scan.plain)",
                        chip: scan.oldEncrypted > 0 ? "含旧版加密" : "扫描完成",
                        chipColor: scan.oldEncrypted > 0 ? .orange : accent
                    )
                    if let keyText = scan.keyText {
                        HStack(spacing: 12) {
                            Image(systemName: "key.fill")
                                .foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("存档密钥")
                                    .font(.subheadline.bold())
                                Text(keyText)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            Spacer()
                            Button {
                                keyShareText = keyText
                                showingKeyShare = true
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                                    .foregroundStyle(accent)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .disabled(isRunning || isPicking || isCleaning || isConfirmingCleanup || presentationLocked)
                            .accessibilityLabel("分享密钥")
                        }
                        .padding(10)
                        .background(
                            Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                    }
                }
                Button(role: .destructive) {
                    for item in queue { removeStagingCopy(of: item) }
                    queue = []
                    state = .idle
                    pendingAutoShare = false
                    deferredFailureAlert = false
                    pendingNotifyDeniedAlert = false
                } label: {
                    Label(queue.count > 1 ? "移除全部文件" : "移除文件", systemImage: "trash")
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(isRunning || isConfirmingCleanup || isPicking || isCleaning || presentationLocked)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.primary.opacity(0.09), lineWidth: 1)
        )
    }

    /// db 芯片看首项真实状态：已完成项切模式后不能从「已解密」
    /// 变「已加密」，追加待处理项后首项完成也不能说成待处理。
    /// .mcworld 只能是解密结果可直说；.zip 两种模式都能生成，
    /// 只说「已处理」不猜。
    private var dbChip: String {
        switch queue.first?.status {
        case .done(let url):
            return url.pathExtension.lowercased() == "mcworld"
                ? "已解密" : "已处理"
        case .running: return "处理中"
        case .failed: return "处理失败"
        case .blocked: return "已拦截"
        case .waiting:
            // 等待但被当前模式/扫描结论拦住的不能标「待解密/
            // 待加密」装作能跑，队列行里有具体原因
            if let first = queue.first,
               blockedReason(for: first) != nil {
                return "无法处理"
            }
            return mode == .decrypt ? "待解密" : "待加密"
        case nil:
            return mode == .decrypt ? "待解密" : "待加密"
        }
    }

    private var dbChipColor: Color {
        switch queue.first?.status {
        case .done: return accent
        case .running, .failed, .blocked: return .orange
        case .waiting:
            if let first = queue.first,
               blockedReason(for: first) != nil {
                return .orange
            }
            return .secondary
        case nil: return .secondary
        }
    }

    /// db 行详情同样看首项真实状态与扫描结论：加密模式选的
    /// 明文档不能写「网易加密」，已生成结果也不能还写源状态。
    private var dbDetail: String {
        switch queue.first?.status {
        case .done: return "LevelDB 数据 · 结果已生成"
        case .running: return "LevelDB 数据 · 处理中"
        case .failed: return "LevelDB 数据 · 处理失败"
        case .blocked: return "LevelDB 数据 · 已拦截"
        case .waiting:
            if let first = queue.first,
               blockedReason(for: first) != nil {
                return "LevelDB 数据 · 无法处理"
            }
            return (scan?.encrypted ?? 0) > 0
                ? "LevelDB 数据 · 含网易加密" : "LevelDB 数据 · 明文"
        case nil:
            return "LevelDB 数据"
        }
    }

    private var exportChip: String {
        finishedURLs.isEmpty ? "待生成" : "可导出"
    }

    private var exportRowTitle: String {
        if !finishedURLs.isEmpty {
            return finishedExtensions.count == 1
                ? "导出 \(finishedFormatText)" : "导出结果"
        }
        if mode == .encrypt { return "导出 .zip" }
        return exportMcWorld ? "导出 .mcworld" : "导出 .zip"
    }

    private var exportRowDetail: String {
        if !finishedURLs.isEmpty {
            return waitingCount > 0
                ? "已生成结果可导出，队列还有待处理项"
                : "已生成结果，可保存或分享"
        }
        return mode == .encrypt
            ? "网易结构 · db 将加密"
            : "标准结构 · 去掉网易 config"
    }

    private func contentRow(
        icon: String,
        title: String,
        detail: String,
        chip: String,
        chipColor: Color
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .background(
                    accent.opacity(0.1),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.bold())
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
            Spacer()
            Text(chip)
                .font(.caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(chipColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(chipColor.opacity(0.14), in: Capsule())
                .overlay(Capsule().stroke(chipColor.opacity(0.4), lineWidth: 1))
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: chip)
        }
        .padding(10)
        .background(
            Color.primary.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    // MARK: - 存档损坏检测卡片

    /// 结论颜色：完好/明文祖母绿，有警告琥珀，截断/损坏/不是
    /// 存档包橙色，旧版加密/格式不支持琥珀。全部语义色，
    /// 深浅跟随系统；显式 Color. 前缀避免推断歧义。
    private func integrityConclusionColor(
        _ report: DecryptEngine.IntegrityReport
    ) -> Color {
        switch report.conclusion {
        case .intactEncrypted, .plain:
            return report.hasWarning ? Color.sdAmber : Color.sdEmerald
        case .truncated, .corrupted, .notArchive:
            return Color.orange
        case .oldEncryption, .unsupported:
            return Color.sdAmber
        }
    }

    private func integrityStatusStyle(
        _ status: DecryptEngine.IntegrityReport.ItemStatus
    ) -> (icon: String, color: Color, text: String) {
        switch status {
        case .passed:
            return ("checkmark.circle.fill", Color.sdEmerald, "通过")
        case .failed:
            return ("xmark.circle.fill", Color.orange, "失败")
        case .warning:
            return ("exclamationmark.triangle.fill", Color.sdAmber, "警告")
        }
    }

    private var integrityCheckDisabled: Bool {
        isCheckingIntegrity || isRunning || isPicking || isCleaning
            || isConfirmingCleanup || presentationLocked
    }

    /// 损坏检测结果卡：首个文件逐项详情 + 结论 + 建议；
    /// 多文件时每个文件都已逐个检测，卡内附队列汇总，
    /// 移除首个后下一个文件的详情自动顶上。
    private var integrityCard: some View {
        let report = queue.first?.integrity
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("存档损坏检测", systemImage: "checkmark.shield")
                    .font(.headline)
                Spacer()
                if isCheckingIntegrity {
                    ProgressView()
                } else if let report {
                    Text(report.conclusion.title)
                        .font(.caption.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(integrityConclusionColor(report))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            integrityConclusionColor(report).opacity(0.14),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().stroke(
                                integrityConclusionColor(report)
                                    .opacity(0.4),
                                lineWidth: 1
                            )
                        )
                } else {
                    Text("未检测")
                        .font(.caption.bold())
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Color.secondary.opacity(0.14), in: Capsule()
                        )
                }
            }

            if let report {
                VStack(alignment: .leading, spacing: 4) {
                    Text(report.conclusion.title)
                        .font(.subheadline.bold())
                        .foregroundStyle(integrityConclusionColor(report))
                    Text(report.suggestion)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(Color.primary.opacity(0.08))
                ForEach(report.items) { item in
                    integrityItemRow(item)
                }
                if queue.count > 1 {
                    Divider().overlay(Color.primary.opacity(0.08))
                    Text("队列检测汇总（逐个检测，上方详情为首个文件）")
                        .font(.caption.bold())
                        .foregroundStyle(Color.secondary)
                    ForEach(queue) { item in
                        HStack(spacing: 8) {
                            Text(item.file.name)
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer()
                            if let itemReport = item.integrity {
                                Text(itemReport.conclusion.title)
                                    .font(.caption.bold())
                                    .lineLimit(1)
                                    .foregroundStyle(
                                        integrityConclusionColor(itemReport)
                                    )
                            } else {
                                Text("未检测")
                                    .font(.caption)
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                    }
                }
            } else {
                Text(autoIntegrityCheck
                    ? "尚未检测。检测只读文件结构与关键条目，"
                        + "不修改原文件。"
                    : "自动检测已关闭（可在设置里打开）。手动检测"
                        + "只读文件结构与关键条目，不修改原文件。")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Text("只读检测，不修改原文件")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                Spacer()
                Button {
                    runIntegrityCheck(recheckAll: report != nil)
                } label: {
                    Label(
                        isCheckingIntegrity
                            ? "检测中…"
                            : (report == nil ? "检测存档损坏" : "重新检测"),
                        systemImage: "stethoscope"
                    )
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .disabled(integrityCheckDisabled)
            }
        }
        .padding(16)
        .background(
            .ultraThinMaterial,
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.primary.opacity(0.09), lineWidth: 1)
        )
    }

    private func integrityItemRow(
        _ item: DecryptEngine.IntegrityReport.Item
    ) -> some View {
        let style = integrityStatusStyle(item.status)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: style.icon)
                .foregroundStyle(style.color)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Text(style.text)
                        .font(.caption.bold())
                        .foregroundStyle(style.color)
                }
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            Color.primary.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(item.title)：\(style.text)。\(item.detail)"
        )
    }

    /// 手动检测：后台逐个只读检测，结果按队列项 id 回填，
    /// 检测期间移除的文件回填时找不到就丢弃，不串到别的文件。
    /// recheckAll 为真时全部重检，否则只补未检测的。
    private func runIntegrityCheck(recheckAll: Bool) {
        guard !integrityCheckDisabled else { return }
        var targets: [UUID: URL] = [:]
        for item in queue where recheckAll || item.integrity == nil {
            targets[item.id] = item.file.url
        }
        guard !targets.isEmpty else { return }
        isCheckingIntegrity = true
        Task {
            let results = await Task.detached(
                priority: .userInitiated
            ) {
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

    // MARK: - 批量队列

    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("批量队列（\(queue.count) 个）")
                    .font(.headline)
                Spacer()
                if !finishedURLs.isEmpty, !isRunning {
                    Button {
                        reconcileDoneItems()
                        pendingAutoShare = false
                        shareURLs = finishedURLs
                        if !shareURLs.isEmpty { showingShare = true }
                    } label: {
                        Label("导出结果", systemImage: "square.and.arrow.up")
                            .font(.subheadline)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(isCleaning || isConfirmingCleanup || isPicking || presentationLocked)
                }
            }
            ForEach(queue) { item in
                HStack(spacing: 10) {
                    Image(systemName: queueIcon(for: item))
                        .foregroundStyle(queueColor(for: item))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.scan?.worldName ?? item.file.name)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(queueStatusText(for: item))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer()
                    Text(item.file.sizeText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !isRunning {
                        Button(role: .destructive) {
                            removeStagingCopy(of: item)
                            queue.removeAll { $0.id == item.id }
                            // 删掉最后一个已完成项后完成态要落回 idle，
                            // 不然进度停在 100%、状态还写着已完成
                            if isFinished, finishedURLs.isEmpty {
                                state = .idle
                            }
                            if pendingAutoShare {
                                shareURLs = finishedURLs
                                if shareURLs.isEmpty {
                                    pendingAutoShare = false
                                }
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .disabled(isConfirmingCleanup || isPicking || isCleaning || presentationLocked)
                        .accessibilityLabel("移除 \(item.file.name)")
                    }
                }
                .padding(10)
                .background(
                    Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.primary.opacity(0.09), lineWidth: 1)
        )
    }

    /// 路径规范化共用一处：解析符号链接 + 标准化 + 小写化 +
    /// Unicode 预组合。removeStagingCopy、clearOldStagingBatches
    /// 与 shareURLs 去重必须同一套，否则 pending 源写成含 `..`/
    /// 符号链接、或只差大小写/NFC-NFD 的等价路径（APFS 上是
    /// 同一文件）就能绕过保护被删、或在分享列表里重复出现。
    /// 不能用 folding(.caseInsensitive)：那是全量折叠（ß→ss、
    /// ﬀ→ff），会把 APFS 上能共存的两个结果文件误判同一文件，
    /// 分享去重静默丢掉一个；与 Models 的 normalizedFileNameKey
    /// 同口径用 lowercased。
    private static func normalizedPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
            .lowercased()
            .precomposedStringWithCanonicalMapping
    }

    private static func path(_ path: String, isEqualOrUnder parent: String) -> Bool {
        path == parent || path.hasPrefix(parent + "/")
    }

    /// 移除队列项时删掉它的待处理副本，别只增不减占空间。
    private func removeStagingCopy(of item: QueueItem) {
        let folder = item.file.url.deletingLastPathComponent()
        // 只删待处理目录下的子目录，绝不碰外部原文件；
        // 前缀必须带斜杠边界，「待处理X」这类同前缀目录不能误伤，
        // 也不能把待处理根目录本身删掉（会连带其他队列副本）
        let folderPath = Self.normalizedPath(folder)
        let stagingPath = Self.normalizedPath(DecryptEngine.stagingDirectory)
        // 含 pending 外部文件源的目录不能删，源可能就是这份副本；
        // pending 与 folder 都先规范化再比，等价路径绕不过去
        let hasPending = PendingOpenFile.urls.contains {
            Self.path(Self.normalizedPath($0), isEqualOrUnder: folderPath)
        }
        if folderPath.hasPrefix(stagingPath + "/"), !hasPending {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func queueIcon(for item: QueueItem) -> String {
        switch item.status {
        case .waiting: return "clock"
        case .running: return "arrow.triangle.2.circlepath"
        case .done: return "checkmark.circle.fill"
        case .failed, .blocked: return "exclamationmark.circle.fill"
        }
    }

    private func queueColor(for item: QueueItem) -> Color {
        switch item.status {
        case .done: return accent
        case .failed, .blocked: return .orange
        default: return .secondary
        }
    }

    private func queueStatusText(for item: QueueItem) -> String {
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

    // MARK: - 导出选项

    private var optionsCard: some View {
        VStack(spacing: 4) {
            if mode == .encrypt {
                HStack(spacing: 12) {
                    Label("加密密钥", systemImage: "key")
                    Spacer()
                    TextField("留空用默认密钥", text: $customKey)
                        .focused($keyFieldFocused)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .frame(maxWidth: 170)
                }
                .padding(.vertical, 6)
                Text("密钥留空用默认密钥；填写需为 8 字节字符（如 8 个英文字符），或扫描出的 16 位十六进制。加密只处理 db 数据库文件，不生成网易 config，导入网易版前请先备份原存档。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if customKeyInvalid {
                    Text("当前密钥不合法：需为 8 字节字符（如 8 个英文字符）或 16 位十六进制，改对或清空后才能开始加密。")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 6)
                } else {
                    Spacer().frame(height: 6)
                }
                Divider().overlay(Color.primary.opacity(0.08))
            }
            // .mcworld 开关只是解密的导出默认；加密固定导出 .zip，
            // 加密模式下隐藏，免得以为加密也能导出 .mcworld
            if mode == .decrypt {
                Toggle(isOn: $exportMcWorld) {
                    Label("导出为 .mcworld", systemImage: "shippingbox")
                }
                Divider().overlay(Color.primary.opacity(0.08))
            }
            Toggle(isOn: notifyBinding) {
                Label("完成后通知我", systemImage: "bell")
            }
        }
        .tint(accent)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.primary.opacity(0.09), lineWidth: 1)
        )
        .disabled(isRunning || presentationLocked)
    }

    // MARK: - 主操作

    @ViewBuilder
    private var actionArea: some View {
        if !finishedURLs.isEmpty, !isRunning, !hasRunnable {
            Button {
                reconcileDoneItems()
                pendingAutoShare = false
                shareURLs = finishedURLs
                if !shareURLs.isEmpty { showingShare = true }
            } label: {
                Label(
                    // 文案按结果文件的真实扩展名走：切模式/改导出开关后
                    // 已生成的结果不会变，按当前模式写会标错格式
                    finishedURLs.count > 1
                        ? "导出全部 \(finishedURLs.count) 个结果"
                        : (finishedURLs.first?.pathExtension.lowercased() == "mcworld"
                            ? "导出 .mcworld"
                            : "导出 .zip"),
                    systemImage: "square.and.arrow.up"
                )
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            // 主按钮统一绿色（地图画样式），不随加密模式变琥珀
            .tint(Color.sdEmerald)
            .disabled(isCleaning || isConfirmingCleanup || isPicking || presentationLocked)
            .shadow(color: Color.sdEmerald.opacity(0.45), radius: 14, y: 4)
        } else {
            PrimaryGlassButton(
                title: isRunning
                    ? "取消处理（当前文件处理完即停）"
                    : (queue.count > 1
                        ? (mode == .decrypt ? "全部解密（\(runnableCount) 个）" : "全部加密（\(runnableCount) 个）")
                        : (mode == .decrypt ? "开始解密" : "开始加密"))
            ) {
                if isRunning {
                    cancelRequested = true
                    runTask?.cancel()
                } else {
                    startDecrypt()
                }
            }
            // !hasRunnable 兜底：队列只剩结果已被删的 done 项时
            // blockedReason 为 nil，不加这一条按钮亮着却点不动
            .disabled(queue.isEmpty || isPicking || isCleaning
                || isConfirmingCleanup || blockedReason != nil || !hasRunnable
                || customKeyInvalid || presentationLocked)
            .shadow(color: Color.sdEmerald.opacity(picked == nil ? 0 : 0.4), radius: 14, y: 4)
        }
    }

    private var footerNote: some View {
        HStack(spacing: 14) {
            Label("本地离线处理", systemImage: "shield.fill")
            Label("不上传服务器", systemImage: "lock.fill")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
    }

    // MARK: - 逻辑（与之前一致）

    private var failureBinding: Binding<Bool> {
        Binding(
            get: {
                // 与已有面板冲突时先延后，面板关闭后才呈现
                if case .failed = state { return !deferredFailureAlert }
                return false
            },
            set: { shown in
                if !shown {
                    state = .idle
                    beginPresentationTransition()
                    presentDeferredPresentations()
                    // 失败弹窗关掉后再入队外部文件，别把失败原因顶掉
                    let pending = PendingOpenFile.takeAll()
                        if !pending.isEmpty {
                        handlePicked(pending, stashIfBusy: true, append: true)
                    }
                }
            }
        )
    }

    /// 已有面板（密钥/结果/记录分享、清理确认、设置页弹窗）开着时，
    /// 自动分享与失败弹窗不能抢呈现，先记下来等面板关闭。
    /// 设置页两个 alert 靠 JobGate.modalAlert 计数纳入，否则自动
    /// 分享会把 showingShare 置真却弹不出来，分享闸隐形占用。
    /// 不含消失过渡/排期锁定的忙碌判断：延后呈现的排期资格看这个，
    /// 否则面板一关就因过渡锁定永远排不上期。
    private var presentationBusyCore: Bool {
        showingShare || showingKeyShare || showingNotifyDeniedAlert
            || showingImporter
            || JobGate.sharing || JobGate.confirmingCleanup
            || JobGate.modalAlert
    }
    private var presentationBusy: Bool {
        presentationBusyCore || presentationLocked
    }

    /// 面板/alert 开始消失时调用：动画期间锁定呈现与改队列的操作，
    /// 动画完再补呈现延后的弹窗并排水暂存的外部文件。没有这段
    /// 过渡，关闭瞬间补弹的 sheet/alert 会被系统吞掉而状态卡真。
    private func beginPresentationTransition() {
        presentationTransitioning = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            presentationTransitioning = false
            presentDeferredPresentations()
            drainPending()
        }
    }

    private func presentFailure(_ message: String) {
        state = .failed(message)
        // 离屏同样延后：alert 状态设在非选中 tab 上不会真呈现，
        // 却会让 isFailed 把外部文件排水一直挡住
        deferredFailureAlert = presentationBusy || !isVisible
    }

    /// 面板关闭后补呈现延后的失败弹窗/自动分享（失败优先，
    /// 弹窗关掉时 failureBinding 会再调一次补分享）。
    /// 不立刻弹：调用点多在面板/alert 关闭瞬间或刚切回本页，
    /// 上一个呈现的消失动画还没完（或别页的面板还在消失），
    /// 立刻弹会被系统吞掉且状态卡真。排期 0.5 秒后再弹，
    /// 排期内 presentationLocked 挡住抢呈现/改队列的操作与
    /// 外部文件入队（暂存，弹完再排水追加）。
    private func presentDeferredPresentations() {
        // 失败弹窗正呈现（非延后中）时也不能补弹抢它，
        // 等它关闭时再调一次；延后中的失败弹窗正是要在这里补弹
        guard isVisible, !presentationBusyCore,
              !(isFailed && !deferredFailureAlert),
              deferredFailureAlert || pendingAutoShare
                || pendingNotifyDeniedAlert,
              !deferredPresentationScheduled else { return }
        deferredPresentationScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            deferredPresentationScheduled = false
            presentDeferredPresentationsNow()
        }
    }

    private func presentDeferredPresentationsNow() {
        guard isVisible, !presentationBusy,
              !(isFailed && !deferredFailureAlert) else {
            // 离屏/又有面板开着：延后呈现留待下次触发，
            // 暂存的外部文件先排水追加（忙时 handlePicked 会再暂存）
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
            // 延后期间结果可能已被删：分享列表过滤之外队列也要
            // 对账，否则分享面板开着时队列行还写着假完成，
            // 关掉后状态标题也按已删结果报完成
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
            // 队列已清空时选项卡不在了，过期提示不再弹；
            // 延后期间已在设置页把开关成功打开的同样过期，
            // 不能开关开着还弹「通知权限未开启」
            if !queue.isEmpty, !notifyWhenDone {
                // 只查开关不够：延后期间可能已在系统设置里开通
                // 权限（开关仍关着），再弹「权限未开启」就是
                // 误报。查真实权限再决定，与设置页同口径；
                // 查询期间借排期锁挡住抢呈现/改队列的操作，
                // 外部文件暂存、决定后统一排水。查询期间切走
                // 页面/又有面板开着就重新延后，等关闭广播/回页
                // 再补，不能把 alert 设在离屏或已有面板上。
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
                    if authorized || queue.isEmpty || notifyWhenDone
                        || generation != notifyGeneration {
                        // 提示已过期：期间新到的延后失败/分享
                        // 仍要补呈现，不能只排水把它们挂住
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

    /// 队列里有与文件系统对不上的项吗（判定与 reconcileDoneItems
    /// 同口径）：done 结果已不是普通文件，或 waiting/failed 源
    /// 副本已不在。供 .task(id:) 在重渲染时触发对账。
    private var needsReconcile: Bool {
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

    /// 结果文件被删后对账完成项：源副本还在就回到等待可重跑，
    /// 源副本也不在了就标被拦并说明，不能留着假完成态。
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
        // waiting/failed 项源副本被删也要对账，不能显示假就绪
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

    /// 只在用户拨动本页开关时申请权限：两页共用同一个 AppStorage，
    /// 用 onChange 会让另一页也触发，重复申请、被拒提示弹两次。
    private var notifyBinding: Binding<Bool> {
        Binding(
            get: { notifyWhenDone },
            set: { enabled in
                // 每次拨动作废上一轮申请/同步回调；新一轮决定
                // 开关与提示，旧回调不能拨回或弹过期 alert。
                // 延后中的被拒提示也随新拨动作废。
                notifyGeneration += 1
                pendingNotifyDeniedAlert = false
                notifyWhenDone = enabled
                if enabled { requestNotifyPermission(generation: notifyGeneration) }
            }
        )
    }

    /// 打开通知开关时申请权限；被拒（或申请出错）拨回开关并提示。
    /// 回调时已有面板开着就延后提示，不能无条件弹 alert 抢呈现。
    private func requestNotifyPermission(generation: Int) {
        Task {
            let granted = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])) ?? false
            // 代次对不上 = 用户已关掉或重新拨动，本轮结果作废。
            // 不能再加 notifyWhenDone 守卫：系统提示框消失触发的
            // scenePhase 同步可能抢先把开关拨回（denied），
            // 回调再被守卫吞掉，被拒提示就永远不弹
            guard generation == notifyGeneration else { return }
            if !granted {
                notifyWhenDone = false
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
        guard notifyWhenDone else { return }
        let generation = notifyGeneration
        Task {
            let settings = await UNUserNotificationCenter.current()
                .notificationSettings()
            // 同步期间用户重新拨动过开关就别再替他拨回
            guard generation == notifyGeneration else { return }
            if settings.authorizationStatus == .denied
                || settings.authorizationStatus == .notDetermined {
                if notifyWhenDone { notifyWhenDone = false }
            }
        }
    }

    /// 清空 App 自己的临时目录，防止选过的存档副本越积越大。
    /// 只删沙盒 tmp 里的文件，不碰用户「文件」里的原始存档，
    /// 也不碰 Documents/解密结果 里的结果文件。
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
            // 启动清理时跳过刚落进 tmp 的文件：冷启动从外部打开时
            // onAppear 可能抢在 onOpenURL 前面，源文件副本就在 tmp 里，
            // 这时删掉外部文件就打不开了。force 清理（已确认无 pending）照删。
            // force 清理也保留短暂新鲜窗口：系统刚落进 tmp、onOpenURL
            // 还没投递的外部副本不能删；旧副本照删，不会越积越大。
            // 只看 mtime 不够：拷贝保留旧 mtime 的存档刚落进来时
            // mtime 看着很旧，会被当旧副本删掉、onOpenURL 投递死
            // URL；创建时间是落进来的时刻，任一新鲜都保留。
            // 未来时间不算新鲜：未来 mtime 的选择器副本只看
            // mtime 会永远删不掉、越积越大，靠创建时间判新旧。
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

    /// 替换队列时清掉旧批次目录，避免待处理越积越大。
    /// 只在主线程同步调用（见 handlePicked 成功分支），与分享
    /// 判断同一临界区；追加/分享开着时不调用，旧副本保留可重跑。
    private func clearOldStagingBatches(keepingBatchOf items: [QueueItem]) {
        // 本批目录由新项副本路径推导：待处理/<批次>/<项>/<文件>；
        // 推导不出或不在待处理目录下就宁可不清，不能误删别处
        guard let first = items.first else { return }
        let batch = first.file.url
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let parent = DecryptEngine.stagingDirectory
        guard Self.normalizedPath(batch.deletingLastPathComponent())
                == Self.normalizedPath(parent) else { return }
        // pending 外部文件的源可能在旧批次里（从「文件」打开
        // Documents/待处理 里的副本），含 pending 的批次不能删；
        // 规范化与 removeStagingCopy 共用 normalizedPath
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

    private func handlePicked(_ urls: [URL], stashIfBusy: Bool = false, append: Bool = false) {
        // 分享面板/文件选择器/失败弹窗开着时也算忙：这时直接入队会
        // 替换队列、把状态打回 idle，失败原因和分享入口就被顶掉了。
        // 暂存后分别由分享关闭、选择器取消/选完、失败弹窗关闭时追加入队。
        let uiBusy = showingShare || showingKeyShare || showingImporter || isFailed
            || showingNotifyDeniedAlert || presentationLocked
            || JobGate.sharing || JobGate.confirmingCleanup
            || JobGate.modalAlert
        guard !urls.isEmpty, !isRunning, !isPicking, !JobGate.cleaning, !uiBusy else {
            // 忙碌时从外部打开的文件先存着，忙完再入队，别直接丢掉；
            // 文件选择器的重复点选不暂存，否则会顶掉刚选好的队列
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
        let runAutoIntegrityCheck = autoIntegrityCheck
        // 复制+扫描大存档可能耗时，放后台线程，避免界面卡死
        Task {
            let result: Result<[QueueItem], Error> =
                await Task.detached(priority: .userInitiated) {
                    let staging = DecryptEngine.stagingDirectory
                        .appendingPathComponent(UUID().uuidString, isDirectory: true)
                    do {
                        // 先逐个复制到 Documents/待处理/<uuid>/ 再清临时目录：
                        // 文件选择器的副本就在 tmp 里，先清会把源文件删掉。
                        // 每个文件独立子目录，同名存档不会互相覆盖。
                        // 本批用独立目录；成功后才清旧批次，失败不毁旧队列
                        try FileManager.default.createDirectory(
                            at: staging, withIntermediateDirectories: true
                        )
                        var items: [QueueItem] = []
                        for url in urls {
                            // 逐文件兜底：一个坏文件不能让整批多选全军覆没，
                            // 坏的生成无法识别的被拦项，其余正常入队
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
                                // 选文件后默认自动检测是否损坏（设置里
                                // 可关）：逐个只读检测副本，不改原文件；
                                // 结论只展示不拦截，用户仍可开始处理
                                let integrity = runAutoIntegrityCheck
                                    ? DecryptEngine.checkIntegrity(url: copy)
                                    : nil
                                items.append(QueueItem(
                                    file: pickedFile, scan: scanResult,
                                    integrity: integrity
                                ))
                            } catch {
                                // 不删 folder：复制成功但 inspect 失败时
                                // 副本还在，删掉会让 reconcile 把「无法
                                // 识别」误报成「源副本已不在」。副本随
                                // 移除队列项/清旧批次一并清理，不泄漏。
                                // 大小按副本实际字节数报，不能恒写 0
                                // 把大存档标成 0 字节
                                let copySize = (try? copy.resourceValues(
                                    forKeys: [.fileSizeKey]
                                ))?.fileSize.map(Int64.init) ?? 0
                                // 复制/inspect 失败的副本也检测：能
                                // 区分截断/不是存档包/无法读取，卡片
                                // 给出原因而不是只有「无法识别」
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
                        // 旧批次清理不在这里做：后台先查分享状态、再逐个
                        // 删目录，期间分享面板可能刚打开（或本页分享的
                        // JobGate 计数还没经 onChange 落账），主线程随后
                        // 按「有分享」追加保留旧队列，旧源副本却已删掉。
                        // 清理移到主线程成功分支，与分享判断、队列替换
                        // 同步完成，中间不给点按/外部打开插队的机会。
                        return .success(items)
                    } catch {
                        // 本批失败就清掉本批残留，别越积越大；旧队列不动
                        try? FileManager.default.removeItem(at: staging)
                        return .failure(error)
                    }
                }.value
            isPicking = false
            JobGate.picking = false
            // 有外部打开的文件等着时不能清 tmp，它的源文件可能就在里面
            if PendingOpenFile.url == nil {
                Self.cleanupTemporaryFiles(force: true)
            }
            switch result {
            case .success(let items):
                // 复制期间用户打开了分享面板：追加而不是替换，
                // 不能把面板下的旧结果入口顶掉。分享判断、旧批次
                // 清理、队列替换都在这段主线程同步代码里完成：
                // 判断完到删完之间分享面板/外部打开无法插队，
                // 不会出现「追加保留旧队列、旧源副本却已删」。
                let shareOpen = showingShare || showingKeyShare || JobGate.sharing
                if append || shareOpen {
                    // 追加前先对账旧队列：分享/复制期间结果或源副本
                    // 可能已被删，不能带着假完成/假就绪继续挂着
                    reconcileDoneItems()
                    queue = queue + items
                } else {
                    // 替换队列后上一轮延后的自动分享作废，否则之后
                    // 任一面板关闭会突然弹出旧结果的分享面板
                    pendingAutoShare = false
                    shareURLs = []
                    clearOldStagingBatches(keepingBatchOf: items)
                    queue = items
                }
                // 新文件已入队等待处理，完成态必须落回 idle：
                // 分享开着时保留 finished 会让新文件挂着 100%
                // 「已完成」状态，分享面板内容是快照不受影响
                state = .idle
                let pending = PendingOpenFile.takeAll()
                    if !pending.isEmpty {
                    handlePicked(pending, stashIfBusy: true, append: true)
                }
            case .failure(let error):
                // 失败先弹窗，pending 留给弹窗关闭时处理（failureBinding）
                presentFailure(error.localizedDescription)
            }
        }
    }

    private func notifyFinished(outputName: String, runMode: Mode) {
        // 权限在打开开关时已申请（见 notifyWhenDone 的 onChange）；
        // 这里只查不申请，避免完成瞬间授权弹窗和分享面板抢呈现，
        // 把分享面板顶掉、pending 也跟着挂住。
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
        // 快照本批参数：处理中去设置页改开关不能让同一批前后格式不一致
        let runMode = mode
        let runExportMcWorld = exportMcWorld
        let runNotify = notifyWhenDone
        let runKey = customKey
        let runAutoIntegrityCheck = autoIntegrityCheck
        JobGate.running = true
        cancelRequested = false
        state = .running(step: "准备中…", progress: 0.05)
        // 切后台/锁屏时申请保活，完成通知能及时来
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
            // 已完成项不重跑；分享列表带上旧结果，但完成判断只看本轮新结果，
            // 否则本轮全失败也会误报完成并自动分享旧文件
            var outputs: [URL] = finishedURLs
            var newOutputs: [URL] = []
            var failures: [String] = []
            let total = queue.count
            for index in queue.indices {
                if cancelRequested || Task.isCancelled { break }
                let item = queue[index]
                if case .done = item.status { continue }
                // 已被拦项不重跑（源副本已删的更不能硬跑出文件错误）
                if case .blocked = item.status { continue }
                if let reason = blockedReason(for: item) {
                    queue[index].status = .blocked(reason)
                    continue
                }
                // 开始处理前补检：选文件时开关关着、之后才打开的，
                // 处理前默认自动检测一次；结论只展示不拦截，
                // 真正处理时引擎仍会完整校验
                if runAutoIntegrityCheck, item.integrity == nil {
                    state = .running(
                        step: total > 1
                            ? "（\(index + 1)/\(total)）正在检查存档是否损坏…"
                            : "正在检查存档是否损坏…",
                        progress: Double(index) / Double(total)
                    )
                    let itemURL = item.file.url
                    let report = await Task.detached(
                        priority: .userInitiated
                    ) {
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
                            state = .running(
                                step: total > 1 ? "（\(index + 1)/\(total)）\(step)" : step,
                                progress: base + span * progress
                            )
                        }
                    } else {
                        output = try await DecryptEngine.encrypt(
                            file: item.file,
                            keyText: runKey
                        ) { step, progress in
                            state = .running(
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
            // 运行期间结果可能被删（记录页删记录/「文件」里删）：
            // 收尾前对账完成项并按现存普通文件过滤输出，否则
            // 唯一结果已删还报「完成」、通知和自动分享全落空，
            // 队列项却已回到等待，状态与队列对不上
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
                    // 没有结果要分享时直接追加外部文件；有结果时等分享面板关掉
                    let pending = PendingOpenFile.takeAll()
                        if !pending.isEmpty {
                        handlePicked(pending, stashIfBusy: true, append: true)
                    }
                } else {
                    // 失败先弹窗（与已有面板冲突时延后），
                    // pending 留给弹窗关闭时处理
                    presentFailure(failures.joined(separator: "\n"))
                }
                return
            }
            if let last = newOutputs.last {
                state = .finished(last)
                if runNotify {
                    notifyFinished(outputName: newOutputs.count > 1
                        ? (failures.isEmpty ? "共 \(newOutputs.count) 个存档处理完成" : "共 \(newOutputs.count) 个成功，\(failures.count) 个失败")
                        : last.lastPathComponent, runMode: runMode)
                }
                // 完成自动弹分享（失败项在队列里能看到原因）；
                // 已有面板开着时延后到面板关闭再弹，不能抢呈现被吞掉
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

/// 官方按钮样式：iOS 26 用 .glassProminent（Liquid Glass），
/// 旧系统用 .borderedProminent。主按钮统一绿色 Color.sdEmerald
/// （地图画样式，深浅跟随系统），不随解密/加密模式变色。
struct PrimaryGlassButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        if #available(iOS 26.0, *) {
            Button(action: action) {
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .tint(Color.sdEmerald)
        } else {
            Button(action: action) {
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Color.sdEmerald)
        }
    }
}


/// 入场动画：卡片依次上浮淡入。
private extension View {
    func entrance(_ appeared: Bool, delay: Double,
                  reduceMotion: Bool = false) -> some View {
        self
            .opacity(reduceMotion || appeared ? 1 : 0)
            .offset(y: reduceMotion || appeared ? 0 : 22)
            .animation(
                reduceMotion
                    ? nil
                    : .spring(response: 0.55, dampingFraction: 0.82)
                        .delay(delay),
                value: appeared
            )
    }
}

/// 系统分享面板（完成自动弹出，支持多个结果文件）。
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
