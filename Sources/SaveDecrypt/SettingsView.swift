import SwiftUI
import UserNotifications

struct SettingsView: View {
    @AppStorage("option.exportMcWorld") private var exportMcWorld = true
    @AppStorage("option.notifyWhenDone") private var notifyWhenDone = false
    /// 选文件后自动检测存档是否损坏（默认开，解密页共用同一开关）
    @AppStorage("option.autoIntegrityCheck")
    private var autoIntegrityCheck = true
    @State private var outputSizeText = "计算中…"
    @State private var stagingSizeText = "计算中…"
    @State private var showingCleanupConfirm = false
    @State private var cleanupMessage: String? = nil
    @State private var refreshGeneration = 0
    @State private var isCleaning = false
    @State private var isRefreshingCleanup = false
    @State private var cleanupAccepted = false
    /// 清理确认轮次令牌：切走页面作废旧轮次，旧刷新任务回来时
    /// 不能冒充新一轮弹框/改状态（新一轮闸门也为真，光看闸门分不清）
    @State private var cleanupConfirmGeneration = 0
    @State private var showingNotifyDeniedAlert = false
    /// 本页是否可见：不可见时设的 alert 不会真呈现，不能计入
    /// JobGate.modalAlert 隐形占用，回来时 onAppear 清掉过期弹窗
    @State private var isVisible = false
    /// 两个 alert 各自是否持有 modalAlert 计数，保证 begin/end 配对
    @State private var notifyModalHeld = false
    @State private var cleanupModalHeld = false
    /// 通知被拒/清理结果回调时已有面板开着，先延后到面板关闭再弹
    @State private var pendingNotifyDeniedAlert = false
    @State private var pendingCleanupMessage: String? = nil
    /// 通知开关代次令牌：每次拨动作废旧申请/同步回调
    @State private var notifyGeneration = 0
    /// 刷新占用时冻结的清理候选集：确认数字与执行删除必须是同一
    /// 批文件，执行时才快照会把确认后新落进来的文件一并删掉。
    /// 只冻路径不够：确认期间在「文件」里把同名文件删掉重拷一份
    /// 进来，路径没变、已不是确认数字里那份，照路径删会误删
    /// 新文件（Inbox 有新鲜窗口兜底，结果/待处理没有）。连同
    /// 占用与修改/创建时间一起冻结，执行时对不上就保留。
    /// nil = 该目录枚举失败（占用无法统计），执行时点名报告。
    private struct CleanupCandidate {
        let url: URL
        let size: Int64?
        let modified: Date?
        let created: Date?
    }
    @State private var frozenOutputCandidates: [CleanupCandidate]? = nil
    @State private var frozenStagingCandidates: [CleanupCandidate]? = nil
    @State private var frozenInboxCandidates: [CleanupCandidate]? = nil
    @State private var hasFrozenCleanupSnapshot = false
    @Environment(\.scenePhase) private var scenePhase

    private let emerald: Color = Color.sdEmerald

    /// 清理结果弹窗的呈现绑定，抽出来避免 body 链式表达式类型检查超时
    private var cleanupResultBinding: Binding<Bool> {
        Binding(
            get: { cleanupMessage != nil },
            set: { if !$0 { cleanupMessage = nil } }
        )
    }

    /// 版本号读 Bundle，避免发版时改了工程版本、这里还显示旧号。
    private var versionText: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "未知"
    }

    /// 从分享菜单/AirDrop「拷贝到本应用」时系统把副本放这里，
    /// 不清理会一直累积（原地打开的文件不在这里）。
    private static var inboxDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(.ultraThinMaterial)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(emerald.opacity(0.45), lineWidth: 1)
                                )
                            Image(systemName: "cube.fill")
                                .font(.system(size: 26))
                                .foregroundStyle(emerald)
                                .shadow(color: emerald.opacity(0.7), radius: 8)
                        }
                        .frame(width: 56, height: 56)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("存档解密")
                                .font(.headline)
                            Text("网易 Minecraft 存档解密工具")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Text("版本 \(versionText) · 全部在本机处理")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section("默认选项") {
                    Toggle(isOn: $exportMcWorld) {
                        Label("导出为 .mcworld", systemImage: "shippingbox")
                    }
                    Toggle(isOn: notifyBinding) {
                        Label("完成后通知我", systemImage: "bell.badge")
                    }
                    Toggle(isOn: $autoIntegrityCheck) {
                        Label("选文件后自动检测损坏",
                              systemImage: "checkmark.shield")
                    }
                    Text("选文件后只读检查存档是否损坏（文件头、中央目录、关键条目 CRC、level.dat、db/CURRENT 与 MANIFEST、加密魔数、世界根），不修改原文件，结果显示在解密页；关闭后仍可在解密页手动检测。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("存储管理") {
                    LabeledContent("解密结果占用", value: outputSizeText)
                    LabeledContent("待处理占用", value: stagingSizeText)
                    Button(role: .destructive) {
                        // 处理/选文件进行中直接拦：任务在确认期间完成会
                        // 产生确认数字之外的结果文件，被一并删掉不合理
                        guard !JobGate.running, !JobGate.picking, !JobGate.cleaning,
                              !JobGate.confirmingCleanup, !JobGate.sharing else {
                            setCleanupMessage("正在处理或选择存档，等完成后再清理。")
                            return
                        }
                        // 先刷新占用再弹确认；确认期间上闸，外部文件只暂存、
                        // 新任务不能启动，确认数字对应的文件集合不会变。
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
                            // 本轮已作废（切走页面）或已有新一轮：
                            // 状态与闸门归新一轮/作废方管，这里什么都不碰
                            guard attempt == cleanupConfirmGeneration else {
                                return
                            }
                            isRefreshingCleanup = false
                            if adopted, JobGate.confirmingCleanup {
                                showingCleanupConfirm = true
                            } else if adopted {
                                // 刷新期间切走页面、闸门已被 onDisappear
                                // 放掉：不能再弹无闸门的过期确认框
                                setCleanupMessage("已取消清理，请重新点清理。")
                            } else {
                                JobGate.confirmingCleanup = false
                                // 先设弹窗（同步占 modalAlert）再广播：
                                // 广播的接收方据此延后呈现/切 tab，
                                // 反过来会先切走把弹窗顶掉、信息丢失
                                setCleanupMessage("占用统计一直被刷新打断，请再点一次清理。")
                                NotificationCenter.default.post(
                                    name: .cleanupConfirmEnded, object: nil
                                )
                            }
                        }
                    } label: {
                        Label(isCleaning ? "清理中…" : "清理全部结果文件",
                              systemImage: "trash")
                    }
                    .disabled(isCleaning || isRefreshingCleanup)
                // 确认框锚在清理按钮上，iPad 上弹出位置跟随按钮
                    .confirmationDialog(
                    "清理全部结果文件？",
                    isPresented: $showingCleanupConfirm,
                    titleVisibility: .visible
                ) {
                    Button("清理", role: .destructive) {
                        cleanupAccepted = true
                        Task { await cleanupStorage() }
                    }
                    Button("取消", role: .cancel) {
                        JobGate.confirmingCleanup = false
                        NotificationCenter.default.post(
                            name: .cleanupConfirmEnded, object: nil
                        )
                    }
                } message: {
                    Text(cleanupConfirmMessage)
                }
                    Text("清理只删 App 里的结果文件、待处理副本和外部打开时留下的副本，不碰「文件」里的原始存档；历史记录会保留，但结果文件将无法再分享。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("检查更新") {
                    LabeledContent("当前版本", value: versionText)
                    Text("仓库已公开，点下面链接看最新正式版；这里不做假的自动检查。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    linkRow(
                        title: "查看最新正式版",
                        subtitle: "GitHub Releases",
                        systemImage: "arrow.down.circle",
                        url: "https://github.com/kotiyaNH/save-decrypt/releases"
                    )
                }

                Section("友情链接") {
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
                }

                Section("关于") {
                    Text("安卓版「网易存档解密」作者：重炮林杰，同样参考了 Jerbvsjhs 的工具。感谢两位上游作者。本应用与网易及 Mojang 无关，存档文件不会上传到任何服务器。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
            .scrollContentBackground(.hidden)
            .background(pageBackground)
            .navigationTitle("设置")
            .onAppear {
                isVisible = true
                // 已呈现过的过期弹窗不清会在回来时重弹（切走时 alert
                // 状态仍为真、或不可见期间回调设了值却没真呈现），
                // 清掉并同步释放计数（onChange 随后见未持有不重复放）。
                // 延后中从未呈现的提示不能一并作废：外部文件延后切
                // tab 会抢在补弹的 yield 前把本页切走，清掉就永远
                // 丢了；保留下来，回来时在这里补弹。
                cleanupMessage = nil
                showingNotifyDeniedAlert = false
                releaseModalAlerts()
                isCleaning = JobGate.cleaning
                syncNotifyToggleWithPermission()
                presentPendingPresentations()
                Task { await refreshStorageSizes() }
            }
            .onDisappear {
                isVisible = false
                // 弹窗被外部打开切 tab 顶掉后状态仍为真，回来会重弹
                // 过期弹窗；延后中未呈现的提示保留，回来补弹（见上）
                cleanupMessage = nil
                showingNotifyDeniedAlert = false
                // onChange 在视图移除时可能不回调，计数在这里兜底释放
                // 并广播，解密页延后的呈现/排水不能一直挂着
                releaseModalAlerts()
                // 刷新中或确认框开着就切走（含外部打开切 tab）：
                // 作废本轮并放闸门，不能长期占着挡外部文件，也不能
                // 让旧刷新任务回来冒充下一轮弹过期确认框。
                // 已点「清理」在执行中则不碰，cleanupStorage 收尾放闸。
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
                    // 先放闸再关框，onChange 见闸门已放不会重复广播
                    showingCleanupConfirm = false
                }
            }
            .onChange(of: scenePhase) { _, phase in
                // 从「文件」App 删了结果再回来，占用数字要刷新
                if phase == .active {
                    syncNotifyToggleWithPermission()
                    Task { await refreshStorageSizes() }
                }
            }
            .alert("清理结果", isPresented: cleanupResultBinding) {
                Button("好", role: .cancel) { cleanupMessage = nil }
            } message: {
                Text(cleanupMessage ?? "")
            }
            .onChange(of: showingCleanupConfirm) { _, showing in
                // 点对话框外关闭不走取消按钮，闸门必须在这里放掉，
                // 否则 confirmingCleanup 永久为真、外部文件一直挂着
                if !showing, !cleanupAccepted, JobGate.confirmingCleanup {
                    JobGate.confirmingCleanup = false
                    NotificationCenter.default.post(
                        name: .cleanupConfirmEnded, object: nil
                    )
                }
                if !showing { presentPendingPresentations() }
            }
            .onChange(of: showingNotifyDeniedAlert) { _, showing in
                // 纳入 JobGate.modalAlert：解密页自动分享/失败弹窗
                // 据此延后，不抢呈现、不隐形占用分享闸。不可见时
                // 设的值没真呈现，不计数（onAppear 会清掉）。
                if showing {
                    if isVisible, !notifyModalHeld {
                        notifyModalHeld = true
                        JobGate.beginModalAlert()
                    }
                } else if notifyModalHeld {
                    notifyModalHeld = false
                    JobGate.endModalAlert()
                    NotificationCenter.default.post(
                        name: .modalAlertClosed, object: nil
                    )
                    presentPendingPresentations()
                }
            }
            .onChange(of: cleanupMessage) { _, message in
                if message != nil {
                    if isVisible, !cleanupModalHeld {
                        cleanupModalHeld = true
                        JobGate.beginModalAlert()
                    }
                } else if cleanupModalHeld {
                    cleanupModalHeld = false
                    JobGate.endModalAlert()
                    NotificationCenter.default.post(
                        name: .modalAlertClosed, object: nil
                    )
                    presentPendingPresentations()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .shareSheetClosed)) { _ in
                presentPendingPresentations()
            }
            .onReceive(NotificationCenter.default.publisher(for: .cleanupConfirmEnded)) { _ in
                presentPendingPresentations()
            }
            .onReceive(NotificationCenter.default.publisher(for: .storageCleaned)) { _ in
                // 确认清理并执行完不走 cleanupConfirmEnded：确认期间
                // 延后的通知被拒提示只能靠这个广播补弹，否则一直挂着
                presentPendingPresentations()
            }
        }
        // 通知被拒弹窗锚在 NavigationStack 层，不能锚在开关行上：
        // 延后补弹时 Form 滚动位置可能在底部、开关行已被懒加载
        // 回收，alert 不会真呈现，modalAlert 计数却已占住，
        // 外部文件切 tab/自动分享被隐形挡住。清理结果弹窗与
        // 确认框锚在 Form 层、与本弹窗分开，避免同锚多呈现冲突。
        .alert("通知权限未开启", isPresented: $showingNotifyDeniedAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请在系统「设置」中允许本应用发送通知，再打开此开关。")
        }
    }

    private var cleanupConfirmMessage: String {
        var text = "将删除解密结果（\(outputSizeText)）、待处理副本和外部打开副本（Inbox）（共 \(stagingSizeText)），原始存档不受影响。"
        if outputSizeText.hasPrefix("无法统计")
            || stagingSizeText.hasPrefix("无法统计") {
            // 占用无法统计但清单枚举成功时能删净且静默成功，
            // 不能承诺一律点名报告；只有目录枚举失败（清单为
            // nil）才会在结果里点名，文案须与实际一致。
            text += "有目录无法枚举或占用无法统计，清理范围可能不完整；未能清理的目录执行后会点名报告。"
        }
        return text
    }

    /// 释放本页两个 alert 持有的 modalAlert 计数并广播关闭，
    /// 解密页据此补呈现延后的自动分享/失败弹窗并排水。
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
            NotificationCenter.default.post(
                name: .modalAlertClosed, object: nil
            )
        }
    }

    /// 直接呈现清理结果弹窗：modalAlert 计数同步占住，不能等
    /// onChange 回调——紧随其后的广播接收方（解密页延后呈现、
    /// ContentView 延后切 tab）当场就要靠这个计数判断，
    /// 等 onChange 会被先切走把弹窗顶掉。onChange 见已持有不重复计。
    private func showCleanupMessageNow(_ message: String) {
        // 直接呈现的是最新结果，延后中的旧结果已被它超越：
        // 不清掉的话，本弹窗关掉后 onChange 补弹会把过期结果
        // 再弹一遍（延后提示在回页 yield 期间被新一轮清理超越时）
        pendingCleanupMessage = nil
        if !cleanupModalHeld {
            cleanupModalHeld = true
            JobGate.beginModalAlert()
        }
        cleanupMessage = message
    }

    /// 直接呈现通知被拒弹窗，计数同步占住，理由同上；
    /// 延后中的旧提示同理作废，不能关掉后再补弹一遍。
    private func showNotifyDeniedAlertNow() {
        pendingNotifyDeniedAlert = false
        if !notifyModalHeld {
            notifyModalHeld = true
            JobGate.beginModalAlert()
        }
        showingNotifyDeniedAlert = true
    }

    /// 延后的清理结果/通知被拒提示在面板都关了之后补弹
    /// （清理结果优先，关掉时 onChange 会再调一次补通知提示）。
    /// 先让出一轮：触发本次补弹的广播可能已让解密页置起自动
    /// 分享，其 sharing 计数要等它的 onChange 才落账，当场判断
    /// 会误以为没面板、两个呈现抢在一起；让一轮后重查全部条件，
    /// 分享真开起来就继续延后，等 shareSheetClosed 再补。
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
            // 延后期间已在别处把开关成功打开，过期提示不再弹
            guard !notifyWhenDone else { return }
            // 只查开关不够：延后期间可能已在系统设置里开通权限、
            // 或在解密页打开又关掉开关，开关为关但权限已开通时
            // 再弹「权限未开启」就是误报。查真实权限状态再决定；
            // 查询期间本页开关被拨动（代次变化）则整轮作废，
            // 新一轮拨动自己决定提示。查询期间面板/页面状态
            // 变了就重新延后，等对应关闭广播/回页再补。
            let generation = notifyGeneration
            Task {
                let settings = await UNUserNotificationCenter.current()
                    .notificationSettings()
                guard generation == notifyGeneration,
                      !notifyWhenDone else { return }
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

    /// 清理结果弹窗不能抢已有面板（分享/通知被拒）的呈现，
    /// 冲突时延后；不可见时同样延后（点「清理」后抢在任务执行
    /// 前切走页面，结果不能就此丢掉），回页时 onAppear 补弹。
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

    private var pageBackground: some View {
        Color.sdBackground
        .ignoresSafeArea()
    }

    /// 只在用户拨动本页开关时申请权限：两页共用同一个 AppStorage，
    /// 用 onChange 会让另一页也触发，重复申请、被拒提示弹两次。
    private var notifyBinding: Binding<Bool> {
        Binding(
            get: { notifyWhenDone },
            set: { enabled in
                // 每次拨动作废上一轮申请/同步回调与延后提示
                notifyGeneration += 1
                pendingNotifyDeniedAlert = false
                notifyWhenDone = enabled
                if enabled { requestNotifyPermission(generation: notifyGeneration) }
            }
        )
    }

    /// 打开通知开关时申请权限；被拒（或申请出错）拨回开关并提示。
    /// 代次对不上（已关掉/重新拨动）或页面已切走就作废；
    /// 已有面板开着时延后提示，不抢呈现。不能再要求开关仍为开：
    /// 系统权限弹窗关掉时 scenePhase 回 active 触发的同步可能
    /// 抢先读到 denied 把开关拨回，回调再查开关就会把被拒提示
    /// 吞掉；拨动开关必递增代次，只查代次已足够作废旧回调。
    private func requestNotifyPermission(generation: Int) {
        Task {
            let granted = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])) ?? false
            guard generation == notifyGeneration else { return }
            if !granted {
                notifyWhenDone = false
                // 回调落地前已切走页面：延后到回页补弹（与解密页
                // 同口径），不能直接丢掉；期间开关被成功打开的，
                // presentPendingPresentationsNow 会按过期提示丢弃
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

    /// 权限后来在系统设置里被关掉时，开关不能还开着装作能通知。
    private func syncNotifyToggleWithPermission() {
        guard notifyWhenDone else { return }
        let generation = notifyGeneration
        Task {
            let settings = await UNUserNotificationCenter.current()
                .notificationSettings()
            guard generation == notifyGeneration else { return }
            if settings.authorizationStatus == .denied
                || settings.authorizationStatus == .notDetermined {
                // 从未授权（恢复备份/权限重置）时开关开着也发不出通知
                if notifyWhenDone { notifyWhenDone = false }
            }
        }
    }

    /// 返回本次统计是否被采用（没被更新的刷新淘汰）。
    /// 占用数字与清理候选集同一次枚举一起冻结：确认框看到的
    /// 数字就是执行时要删的那批文件，确认后新落进来的不在候选
    /// 集里、不会被顺带删掉。确认框开着时不刷新，免得数字和
    /// 候选集在用户眼皮底下换掉。
    @discardableResult
    private func refreshStorageSizes() async -> Bool {
        guard !showingCleanupConfirm else { return false }
        refreshGeneration += 1
        let generation = refreshGeneration
        let snapshots = await Task.detached(priority: .utility) {
            // 待处理占用含外部打开时系统留在 Inbox 的副本
            (output: Self.directorySnapshot(DecryptEngine.outputDirectory),
             staging: Self.directorySnapshot(DecryptEngine.stagingDirectory),
             inbox: Self.directorySnapshot(Self.inboxDirectory))
        }.value
        // 只接受最新一次刷新结果，避免旧统计覆盖清理后的数字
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
        // 处理/选文件进行中不能删：会把正在写的临时文件和待处理副本一起删掉。
        // 清理期间 JobGate.cleaning 拦住新的处理/选文件，关掉竞态窗口。
        guard !JobGate.running, !JobGate.picking, !JobGate.cleaning,
              !JobGate.sharing else {
            cleanupAccepted = false
            JobGate.confirmingCleanup = false
            // 先设弹窗再广播，理由同刷新失败路径
            setCleanupMessage(JobGate.cleaning
                ? "正在清理，等完成后再试。"
                : "正在处理、选择或分享存档，等完成后再清理。")
            NotificationCenter.default.post(name: .cleanupConfirmEnded, object: nil)
            await refreshStorageSizes()
            return
        }
        // 没有冻结候选集就不能执行：执行时现快照删的集合与确认
        // 数字对不上。重新统计后让用户再确认一次。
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
        // 正在等着入队的外部文件不能删（可能在 Inbox，也可能原地打开自有目录）。
        // 路径比对走与文件名去重同一口径（lowercased+NFC）：APFS
        // 大小写/规范化不敏感，pending 的 URL 写法与目录枚举的
        // 实际名字只差大小写或 NFC/NFD 时，裸字符串比对会漏掉
        // 保护、把等着入队的文件删掉。
        func pendingPaths() -> Set<String> {
            Set(PendingOpenFile.urls.map {
                normalizedFileNameKey(
                    $0.resolvingSymlinksInPath().standardizedFileURL.path
                )
            })
        }
        // 只删刷新时冻结的候选集，与确认数字同一批；确认/清理
        // 期间新落进来的文件不在清单里，一律保留。
        // 目录级枚举失败单独点名，不能混进「N 项未能删除」掩盖
        // 整个目录没清掉的事实。
        var itemFailures = 0
        var failedDirectories: [String] = []
        var retained = 0
        let groups: [(name: String, items: [CleanupCandidate]?, isInbox: Bool)] = [
            ("解密结果", frozenOutputCandidates, false),
            ("待处理", frozenStagingCandidates, false),
            ("外部打开副本（Inbox）", frozenInboxCandidates, true)
        ]
        for group in groups {
            guard let items = group.items else {
                failedDirectories.append(group.name)
                continue
            }
            for candidate in items {
                let item = candidate.url
                // 每删一项前在主线程重读 pending：清理期间新到的
                // 外部文件不在旧快照里，只用快照会把刚打开的删掉。
                // 检查与删除同在主线程同步完成，不跨 detached 窗口。
                let path = normalizedFileNameKey(
                    item.resolvingSymlinksInPath()
                        .standardizedFileURL.path
                )
                let pendingNow = pendingPaths()
                if pendingNow.contains(path)
                    || pendingNow.contains(where: { $0.hasPrefix(path + "/") }) {
                    retained += 1
                    continue
                }
                if group.isInbox {
                    let values = try? item.resourceValues(
                        forKeys: [.contentModificationDateKey,
                                  .creationDateKey]
                    )
                    // 刚落进来（清理开始前 60 秒内、且不是未来时间）
                    // 先保留；未来 mtime 是拷贝保留的旧存档，不能
                    // 永远删不掉。只看 mtime 不够：拷贝保留旧 mtime
                    // 的存档刚落进 Inbox、onOpenURL 还没投递时
                    // mtime 看着很旧，会被当旧副本删掉；创建时间是
                    // 落进来的时刻，任一新鲜都保留。新鲜窗口锚定
                    // 清理开始时刻、不能随执行耗时滑动：删大批文件
                    // 超过 60 秒时，开始时还新鲜的候选轮到它时
                    // 不能已经「过期」被删。
                    let stamps = [values?.contentModificationDate,
                                  values?.creationDate]
                    if stamps.contains(where: { stamp in
                        guard let stamp else { return false }
                        return stamp <= Date()
                            && stamp >= cleanupStartedAt
                                .addingTimeInterval(-60)
                    }) {
                        retained += 1
                        continue
                    }
                }
                // 同名替换核对：冻结后文件被删掉重拷/改动过，
                // 占用或时间戳对不上就不是确认数字里那份，保留。
                // 任一侧读不到（冻结时枚举失败、或文件已被别处
                // 删掉）不凭空判变化，照旧走删除/已删不算失败。
                let currentValues = try? item.resourceValues(
                    forKeys: [.contentModificationDateKey, .creationDateKey]
                )
                let currentSize = Self.itemSize(item)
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
        JobGate.cleaning = false
        JobGate.confirmingCleanup = false
        cleanupAccepted = false
        isCleaning = false
        // 先设结果弹窗（同步占 modalAlert）再广播 storageCleaned：
        // 延后切 tab 的外部打开据此等弹窗关掉再切，解密页也据此
        // 延后排水；反过来广播先到会切走设置页、结果信息丢失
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
            // 本轮全清干净且静默成功：延后中未呈现的旧清理结果
            // 已被本轮超越（旧的保留/失败项本轮已删净，否则本轮
            // 也会有保留/失败走上面的分支），不清掉的话紧随的
            // storageCleaned 补弹会把过期结果再弹一遍。
            pendingCleanupMessage = nil
        }
        NotificationCenter.default.post(name: .storageCleaned, object: nil)
        await refreshStorageSizes()
    }

    /// 目录快照：顶层候选清单 + 这批候选的递归占用，同一次枚举
    /// 产出，确认数字与执行候选集不会脱钩。目录不存在记空/0；
    /// 存在但枚举失败 items/size 为 nil，界面明示无法统计、
    /// 执行时点名，不装 0 也不装空。
    private static func directorySnapshot(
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

    /// 单项递归占用；任一层枚举/读属性失败返回 nil。
    /// 符号链接只算链接本身、不跟随目标，避免把目录外文件算进来。
    private static func itemSize(_ item: URL) -> Int64? {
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

    private func linkRow(title: String, subtitle: String, systemImage: String, url: String) -> some View {
        Link(destination: URL(string: url) ?? URL(string: "https://kotiya.kz.ci")!) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .foregroundStyle(emerald)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
