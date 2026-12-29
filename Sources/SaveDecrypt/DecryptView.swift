import SwiftUI
import UIKit

// MARK: - 手机单栏

/// 解密页（手机）：单栏模块流，系统 TabView 承载。
/// 状态与逻辑全在 DecryptSession，本文件只管呈现与接线。
struct DecryptView: View {
    @ObservedObject private var session: DecryptSession
    @ObservedObject private var options: OptionsStore
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sdCompactHeight) private var compactHeight
    @State private var appeared = false

    init(session: DecryptSession) {
        _session = ObservedObject(wrappedValue: session)
        _options = ObservedObject(wrappedValue: session.options)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: compactHeight ? SDTheme.Space.tight : SDTheme.Space.card) {
                    DecryptHeader(session: session)
                        .entrance(appeared, delay: 0, reduceMotion: reduceMotion)
                    ModePicker(session: session)
                        .entrance(appeared, delay: 0.04, reduceMotion: reduceMotion)
                    StatusModule(session: session)
                        .entrance(appeared, delay: 0.08, reduceMotion: reduceMotion)
                    ContentModule(session: session)
                        .entrance(appeared, delay: 0.16, reduceMotion: reduceMotion)
                    if session.picked != nil {
                        IntegrityModule(session: session)
                            .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
                    }
                    if session.queue.count > 1 {
                        QueueModule(session: session)
                            .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
                    }
                    if session.picked != nil {
                        OptionsModule(session: session, options: options)
                            .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
                    }
                    FooterNote()
                        .entrance(appeared, delay: 0.32, reduceMotion: reduceMotion)
                }
                .animation(
                    SDMotion.animation(reduceMotion: reduceMotion),
                    value: session.picked != nil
                )
                .animation(
                    SDMotion.animation(reduceMotion: reduceMotion),
                    value: session.queue.count
                )
                .animation(
                    SDMotion.animation(reduceMotion: reduceMotion),
                    value: session.mode
                )
                .frame(maxWidth: compactHeight ? 640 : 760)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, compactHeight ? SDTheme.Space.card : SDTheme.Space.page)
                .padding(.top, compactHeight ? SDTheme.Space.hair : SDTheme.Space.tight)
                .padding(.bottom, compactHeight ? SDTheme.Space.group : SDTheme.Space.page)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(accent.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                ActionBar(session: session)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .modifier(DecryptPresentation(session: session))
            .onAppear {
                session.pageAppeared()
                if reduceMotion {
                    appeared = true
                } else {
                    withAnimation(SDMotion.entrance) {
                        appeared = true
                    }
                }
            }
            .onDisappear { session.pageDisappeared() }
        }
    }
}

// MARK: - iPad 中栏：队列

/// iPad 三栏的中栏：模式、选文件与批量队列（点行选中）。
struct DecryptQueueColumn: View {
    @Environment(\.sdAccent) private var accent
    @ObservedObject private var session: DecryptSession

    init(session: DecryptSession) {
        _session = ObservedObject(wrappedValue: session)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SDTheme.Space.card) {
                ModuleTitle(title: "批量队列", trailing: "\(session.queue.count) 个")
                ModePicker(session: session)
                Button {
                    session.showingImporter = true
                } label: {
                    Label("选择存档文件", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .tint(accent.text)
                .disabled(session.pickDisabled)
                .accessibilityLabel("选择存档文件")

                if session.queue.isEmpty {
                    Text("还没有存档。选一份网易版 .zip / .mcworld，可多选排队处理。")
                        .font(.footnote)
                        .foregroundStyle(accent.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    QueueRows(session: session)
                    if !session.finishedURLs.isEmpty, !session.isRunning {
                        Button {
                            session.exportResults()
                        } label: {
                            Label("导出结果", systemImage: "square.and.arrow.up")
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .disabled(session.exportDisabled)
                    }
                }

                Text(session.shellStatusText)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(accent.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("状态：\(session.shellStatusText)")
            }
            .padding(SDTheme.Space.page)
        }
        .background(accent.paper.ignoresSafeArea())
        .navigationTitle("队列")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - iPad 右栏：详情

/// iPad 三栏的右栏：选中项状态、内容、检测与选项。
struct DecryptDetailColumn: View {
    @ObservedObject private var session: DecryptSession
    @ObservedObject private var options: OptionsStore
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    init(session: DecryptSession) {
        _session = ObservedObject(wrappedValue: session)
        _options = ObservedObject(wrappedValue: session.options)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: SDTheme.Space.card) {
                DecryptHeader(session: session)
                    .entrance(appeared, delay: 0, reduceMotion: reduceMotion)
                StatusModule(session: session)
                    .entrance(appeared, delay: 0.08, reduceMotion: reduceMotion)
                ContentModule(session: session)
                    .entrance(appeared, delay: 0.16, reduceMotion: reduceMotion)
                if session.picked != nil {
                    IntegrityModule(session: session)
                        .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
                }
                if session.picked != nil {
                    OptionsModule(session: session, options: options)
                        .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
                }
                FooterNote()
            }
            .animation(
                SDMotion.animation(reduceMotion: reduceMotion),
                value: session.picked != nil
            )
            .animation(
                SDMotion.animation(reduceMotion: reduceMotion),
                value: session.mode
            )
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, SDTheme.Space.page)
            .padding(.top, SDTheme.Space.tight)
            .padding(.bottom, SDTheme.Space.page)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(accent.paper.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            ActionBar(session: session)
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .modifier(DecryptPresentation(session: session))
        .onAppear {
            session.pageAppeared()
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(SDMotion.entrance) {
                    appeared = true
                }
            }
        }
        .onDisappear { session.pageDisappeared() }
    }
}

// MARK: - 呈现接线（sheet / alert / 广播，只挂一处）

private struct DecryptPresentation: ViewModifier {
    @ObservedObject var session: DecryptSession

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $session.showingImporter) {
                DocumentPicker(
                    onPick: { session.importerPicked($0) },
                    onCancel: { session.importerCancelled() }
                )
                .ignoresSafeArea()
                // 下滑关闭不走 onPick/onCancel，暂存的外部文件会挂住，禁用
                .interactiveDismissDisabled(true)
            }
            .sheet(isPresented: $session.showingKeyShare) {
                ShareSheet(items: [session.keyShareText])
                    .ignoresSafeArea()
            }
            .onChange(of: session.showingKeyShare) { _, showing in
                session.keyShareChanged(showing)
            }
            .sheet(isPresented: $session.showingShare) {
                ShareSheet(items: session.shareURLs)
                    .ignoresSafeArea()
            }
            .onChange(of: session.showingShare) { _, showing in
                session.resultShareChanged(showing)
            }
            .onChange(of: session.showingNotifyDeniedAlert) { _, showing in
                session.notifyDeniedAlertChanged(showing)
            }
            .onReceive(NotificationCenter.default.publisher(for: .shareSheetClosed)) { _ in
                session.handleBroadcast(.shareSheetClosed, object: nil)
            }
            .onReceive(NotificationCenter.default.publisher(for: .modalAlertClosed)) { _ in
                session.handleBroadcast(.modalAlertClosed, object: nil)
            }
            .onReceive(NotificationCenter.default.publisher(for: .cleanupConfirmEnded)) { _ in
                session.handleBroadcast(.cleanupConfirmEnded, object: nil)
            }
            .onReceive(NotificationCenter.default.publisher(for: .openSaveFile)) { note in
                session.handleBroadcast(.openSaveFile, object: note.object)
            }
            .onReceive(NotificationCenter.default.publisher(for: .storageCleaned)) { _ in
                session.handleBroadcast(.storageCleaned, object: nil)
            }
            .alert("处理未完成", isPresented: session.failureBinding) {
                Button("好", role: .cancel) {}
            } message: {
                Text(session.failureMessage)
            }
            .alert("通知权限未开启", isPresented: $session.showingNotifyDeniedAlert) {
                Button("好", role: .cancel) {}
            } message: {
                Text("请在系统「设置」中允许本应用发送通知，再打开此开关。")
            }
            // 面板开着时结果/源副本被删不会触发页面出现对账，
            // 重渲染发现缺失就对账；对账后条件翻假，不会循环
            .task(id: session.needsReconcile) {
                session.reconcileIfNeeded()
            }
    }
}

// MARK: - 头部与模式

private struct DecryptHeader: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sdCompactHeight) private var compactHeight
    @ObservedObject var session: DecryptSession

    var body: some View {
        VStack(alignment: .leading, spacing: compactHeight ? SDTheme.Space.hair : SDTheme.Space.tight) {
            HStack(alignment: .top, spacing: SDTheme.Space.group) {
                VStack(alignment: .leading, spacing: SDTheme.Space.hair) {
                    Text("网易 MINECRAFT")
                        .font(.caption.weight(.semibold))
                        .tracking(4)
                        .foregroundStyle(accent.text)
                    Text(session.mode.rawValue)
                        .font(SDTheme.serifTitle(compactHeight ? 30 : 44))
                        .contentTransition(.opacity)
                        .animation(
                            SDMotion.animation(reduceMotion: reduceMotion),
                            value: session.mode
                        )
                        .foregroundStyle(accent.ink)
                        .accessibilityIdentifier("homeRoot")
                    Text(session.mode == .decrypt
                        ? "选择网易版存档 .zip / .mcworld，全程在本机处理"
                        : "选择国际版存档 .mcworld / .zip，加密其中的 db 数据库文件")
                        .font(.subheadline)
                        .foregroundStyle(accent.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    session.showingImporter = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.title3)
                        .foregroundStyle(accent.text)
                        .frame(width: 48, height: 48)
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.glass)
                .disabled(session.pickDisabled)
                .accessibilityLabel("选择存档文件")
            }
            KeyTeethLine()
                .stroke(
                    accent.line,
                    style: StrokeStyle(lineWidth: 4, lineCap: .butt, lineJoin: .miter)
                )
                .frame(height: compactHeight ? 16 : 28)
                .accessibilityHidden(true)
        }
    }
}

private struct ModePicker: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var session: DecryptSession

    var body: some View {
        Picker("模式", selection: session.modeBinding) {
            ForEach(DecryptSession.Mode.allCases, id: \.self) { item in
                Text(item.rawValue).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion), value: session.mode
        )
        .disabled(session.modePickerDisabled)
        .accessibilityLabel("处理模式")
    }
}

// MARK: - 状态模块

private struct StatusModule: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sdCompactHeight) private var compactHeight
    @ObservedObject var session: DecryptSession

    var body: some View {
        VStack(alignment: .leading, spacing: compactHeight ? SDTheme.Space.tight : SDTheme.Space.group) {
            HStack(alignment: .firstTextBaseline, spacing: SDTheme.Space.group) {
                Text("\(Int(session.progress * 100))%")
                    .font(SDTheme.serifTitle(compactHeight ? 28 : 40))
                    .monospacedDigit()
                    .foregroundStyle(accent.ink)
                    .contentTransition(.numericText())
                    .animation(SDMotion.animation(reduceMotion: reduceMotion), value: session.progress)
                    .accessibilityLabel("进度百分之\(Int(session.progress * 100))")
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.statusTitle)
                        .font(.headline)
                        .foregroundStyle(accent.ink)
                        .lineLimit(2)
                    Text(session.ringCaption)
                        .font(.caption)
                        .foregroundStyle(accent.text)
                }
                Spacer(minLength: 0)
            }
            Text(session.statusDetail)
                .font(.subheadline)
                .foregroundStyle(accent.muted)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .animation(SDMotion.animation(reduceMotion: reduceMotion), value: session.statusDetail)
            if session.isRunning {
                ProgressView(value: session.progress)
                    .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
                    .tint(accent.text)
                    .accessibilityLabel("处理进度")
            }
            Divider().overlay(accent.border)
            HStack(spacing: SDTheme.Space.card) {
                statItem(title: "文件大小", value: session.picked?.sizeText ?? "—")
                statItem(title: "识别结果", value: session.picked?.kind.rawValue ?? "—")
                statItem(title: "处理方式", value: "本地离线")
                Spacer(minLength: 0)
            }
            Text(session.shellStatusText)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(accent.muted)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityLabel("状态：\(session.shellStatusText)")
                .accessibilityIdentifier("statusBar")
        }
        // 进度条出现/消失靠 isRunning 翻转触发 transition，
        // 没这行 animation 就是硬切
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: session.isRunning
        )
        .sdCard()
    }

    private func statItem(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(accent.muted)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(accent.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 存档内容模块

private struct ContentModule: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var session: DecryptSession
    @State private var keyCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: SDTheme.Space.tight) {
            ModuleTitle(title: "存档内容", trailing: session.picked?.name)
            if session.picked == nil {
                pickArea
                    .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
            } else {
                contentRows
                    .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
            }
        }
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: session.picked != nil
        )
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: session.scan?.keyText
        )
        .sdCard()
    }

    private var pickArea: some View {
        Button {
            session.showingImporter = true
        } label: {
            VStack(spacing: SDTheme.Space.tight) {
                LockArcMark()
                    .stroke(
                        accent.line,
                        style: StrokeStyle(lineWidth: 4, lineCap: .butt, lineJoin: .miter)
                    )
                    .frame(width: 52, height: 52)
                    .accessibilityHidden(true)
                Text("选择存档文件")
                    .font(SDTheme.serifHeadline(20))
                    .foregroundStyle(accent.ink)
                Text(session.mode == .decrypt
                    ? "从「文件」选择网易版世界存档（可多选）"
                    : "从「文件」选择国际版世界存档（可多选）")
                    .font(.caption)
                    .foregroundStyle(accent.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SDTheme.Space.page)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(
                        accent.text.opacity(0.7),
                        style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(session.pickDisabled)
        .accessibilityLabel("选择存档文件，可多选")
    }

    @ViewBuilder
    private var contentRows: some View {
        if let worldName = session.scan?.worldName {
            InfoRow(
                icon: "globe.asia.australia",
                title: "世界名",
                detail: worldName,
                chip: session.picked?.sizeText ?? "—"
            )
            Divider().overlay(accent.border)
        }
        InfoRow(
            icon: "doc",
            title: "level.dat",
            detail: "世界数据 · LevelDB 入口",
            chip: session.scan == nil ? "未识别" : "已识别",
            chipColor: session.scan == nil ? accent.warning : accent.success
        )
        Divider().overlay(accent.border)
        InfoRow(
            icon: "externaldrive",
            title: "db 文件夹",
            detail: session.dbDetail,
            chip: session.dbChip,
            chipColor: dbChipColor
        )
        Divider().overlay(accent.border)
        InfoRow(
            icon: "shippingbox",
            title: session.exportRowTitle,
            detail: session.exportRowDetail,
            chip: session.exportChip,
            chipColor: session.finishedURLs.isEmpty
                ? accent.muted : accent.success
        )
        if let scan = session.scan {
            Divider().overlay(accent.border)
            InfoRow(
                icon: "magnifyingglass",
                title: "加密扫描",
                detail: "加密 \(scan.encrypted) · 旧版加密 \(scan.oldEncrypted) · 明文 \(scan.plain)",
                chip: scan.oldEncrypted > 0 ? "含旧版加密" : "扫描完成",
                chipColor: scan.oldEncrypted > 0 ? accent.warning : accent.success
            )
            if let keyText = scan.keyText {
                Divider().overlay(accent.border)
                keyRow(keyText)
            }
        }
        Divider().overlay(accent.border)
        Button(role: .destructive) {
            session.removeAllItems()
        } label: {
            Label(
                session.queue.count > 1 ? "移除全部文件" : "移除文件",
                systemImage: "trash"
            )
            .font(.subheadline)
            .foregroundStyle(accent.danger)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(session.removeDisabled)
    }

    private var dbChipColor: Color {
        switch session.selectedItem?.status {
        case .done: return accent.success
        case .running: return accent.text
        case .failed: return accent.danger
        case .blocked: return accent.warning
        case .waiting:
            if let item = session.selectedItem,
               session.blockedReason(for: item) != nil {
                return accent.warning
            }
            return accent.muted
        case nil: return accent.muted
        }
    }

    private func keyRow(_ keyText: String) -> some View {
        HStack(spacing: SDTheme.Space.group) {
            Image(systemName: "key")
                .foregroundStyle(accent.text)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("存档密钥")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent.ink)
                Text(keyText)
                    .font(.caption.monospaced())
                    .foregroundStyle(accent.muted)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            Button {
                UIPasteboard.general.string = keyText
                withSDSpring(reduceMotion: reduceMotion) { keyCopied = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    Task { @MainActor in
                        withSDSpring(reduceMotion: reduceMotion) {
                            keyCopied = false
                        }
                    }
                }
            } label: {
                Image(systemName: keyCopied ? "checkmark" : "doc.on.doc")
                    .contentTransition(.symbolEffect(.replace))
                    .animation(
                        SDMotion.animation(reduceMotion: reduceMotion),
                        value: keyCopied
                    )
                    .foregroundStyle(accent.text)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(session.removeDisabled)
            .accessibilityLabel(keyCopied ? "密钥已复制" : "复制密钥")
            Button {
                session.shareKey(keyText)
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .foregroundStyle(accent.text)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(session.removeDisabled)
            .accessibilityLabel("分享密钥")
        }
        .padding(.vertical, SDTheme.Space.hair)
    }
}

// MARK: - 损坏检测模块

private struct IntegrityModule: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var session: DecryptSession
    /// 检测条目入场：报告从无到有时逐条上浮。旧写法以
    /// items.count 为 animation value，条目以终值首次出现、
    /// 无变化可动画，stagger 永远触发不到
    @State private var itemsAppeared = false

    private func conclusionColor(
        _ report: DecryptEngine.IntegrityReport
    ) -> Color {
        switch report.conclusion {
        case .intactEncrypted, .plain:
            return report.hasWarning ? accent.warning : accent.success
        case .truncated, .corrupted, .notArchive:
            return accent.danger
        case .oldEncryption, .unsupported:
            return accent.warning
        }
    }

    private func statusStyle(
        _ status: DecryptEngine.IntegrityReport.ItemStatus
    ) -> (icon: String, color: Color, text: String) {
        switch status {
        case .passed:
            return ("checkmark.circle.fill", accent.success, "通过")
        case .failed:
            return ("xmark.circle.fill", accent.danger, "失败")
        case .warning:
            return ("exclamationmark.triangle.fill", accent.warning, "警告")
        }
    }

    var body: some View {
        let report = session.selectedItem?.integrity
        return VStack(alignment: .leading, spacing: SDTheme.Space.group) {
            HStack(spacing: SDTheme.Space.tight) {
                ModuleTitle(title: "存档损坏检测")
                if session.isCheckingIntegrity {
                    ProgressView()
                        .accessibilityLabel("检测中")
                } else if let report {
                    StatusChip(
                        text: report.conclusion.title,
                        color: conclusionColor(report)
                    )
                } else {
                    StatusChip(text: "未检测", color: accent.muted)
                }
            }

            if let report {
                VStack(alignment: .leading, spacing: SDTheme.Space.hair) {
                    Text(report.conclusion.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(conclusionColor(report))
                    Text(report.suggestion)
                        .font(.footnote)
                        .foregroundStyle(accent.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(accent.border)
                ForEach(Array(report.items.enumerated()), id: \.element.id) { index, item in
                    integrityItemRow(item)
                        .entrance(
                            itemsAppeared,
                            delay: Double(index) * 0.04,
                            reduceMotion: reduceMotion
                        )
                }
                if session.queue.count > 1 {
                    Divider().overlay(accent.border)
                    Text("队列检测汇总（点行看该文件详情）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent.muted)
                    ForEach(session.queue) { item in
                        Button {
                            withSDSpring(reduceMotion: reduceMotion) {
                                session.select(item)
                            }
                        } label: {
                            HStack(spacing: SDTheme.Space.tight) {
                                Text(item.file.name)
                                    .font(.caption)
                                    .foregroundStyle(accent.ink)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 0)
                                if let itemReport = item.integrity {
                                    Text(itemReport.conclusion.title)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                        .foregroundStyle(conclusionColor(itemReport))
                                } else {
                                    Text("未检测")
                                        .font(.caption)
                                        .foregroundStyle(accent.muted)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(
                            session.selectedItem?.id == item.id ? .isSelected : []
                        )
                    }
                }
            } else {
                Text(session.options.autoIntegrityCheck
                    ? "尚未检测。检测只读文件结构与关键条目，不修改原文件。"
                    : "自动检测已关闭（可在设置里打开）。手动检测只读文件结构与关键条目，不修改原文件。")
                    .font(.footnote)
                    .foregroundStyle(accent.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: SDTheme.Space.tight) {
                Text("只读检测，不修改原文件")
                    .font(.caption)
                    .foregroundStyle(accent.muted)
                Spacer(minLength: 0)
                Button {
                    session.runIntegrityCheck()
                } label: {
                    Label(
                        session.isCheckingIntegrity
                            ? "检测中…"
                            : (report == nil ? "检测存档损坏" : "重新检测"),
                        systemImage: "stethoscope"
                    )
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .disabled(session.integrityCheckDisabled)
            }
        }
        .sdCard()
        .onAppear {
            if report != nil { itemsAppeared = true }
        }
        .onChange(of: report != nil) { _, hasReport in
            // 报告到达才逐条入场；报告消失（换到未检项）复位，
            // 下一份报告到达时重新 stagger
            if hasReport {
                if reduceMotion {
                    itemsAppeared = true
                } else {
                    withAnimation(SDMotion.entrance) { itemsAppeared = true }
                }
            } else {
                itemsAppeared = false
            }
        }
    }

    private func integrityItemRow(
        _ item: DecryptEngine.IntegrityReport.Item
    ) -> some View {
        let style = statusStyle(item.status)
        return HStack(alignment: .top, spacing: SDTheme.Space.group) {
            Image(systemName: style.icon)
                .foregroundStyle(style.color)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: SDTheme.Space.tight) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent.ink)
                        .lineLimit(1)
                    Text(style.text)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(style.color)
                }
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(accent.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, SDTheme.Space.hair)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title)：\(style.text)。\(item.detail)")
    }
}

// MARK: - 队列模块

private struct QueueModule: View {
    @ObservedObject var session: DecryptSession

    var body: some View {
        VStack(alignment: .leading, spacing: SDTheme.Space.group) {
            HStack(spacing: SDTheme.Space.tight) {
                ModuleTitle(title: "批量队列", trailing: "\(session.queue.count) 个")
                if !session.finishedURLs.isEmpty, !session.isRunning {
                    Button {
                        session.exportResults()
                    } label: {
                        Label("导出结果", systemImage: "square.and.arrow.up")
                            .font(.subheadline)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(session.exportDisabled)
                }
            }
            QueueRows(session: session)
        }
        .sdCard()
    }
}

/// 队列行：整行点按选中（详情随选中项），右侧移除。
private struct QueueRows: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var session: DecryptSession

    var body: some View {
        VStack(spacing: SDTheme.Space.tight) {
            ForEach(Array(session.queue.enumerated()), id: \.element.id) { index, item in
                queueRow(item)
                    .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
                    .animation(
                        SDMotion.animation(reduceMotion: reduceMotion)
                            .delay(reduceMotion ? 0 : Double(index) * 0.04),
                        value: session.queue.count
                    )
            }
        }
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: session.selectedItem?.id
        )
    }

    private func queueRow(_ item: DecryptSession.QueueItem) -> some View {
        let selected = session.selectedItem?.id == item.id
        return HStack(spacing: SDTheme.Space.group) {
            Image(systemName: queueIcon(for: item))
                .foregroundStyle(queueColor(for: item))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.scan?.worldName ?? item.file.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(session.queueStatusText(for: item))
                    .font(.caption)
                    .foregroundStyle(accent.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            Text(item.file.sizeText)
                .font(.caption)
                .foregroundStyle(accent.muted)
            if !session.isRunning {
                Button(role: .destructive) {
                    session.removeItem(item)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent.muted)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(session.removeDisabled)
                .accessibilityLabel("移除 \(item.file.name)")
            }
        }
        .padding(.horizontal, SDTheme.Space.group)
        .padding(.vertical, SDTheme.Space.tight)
        .background(
            selected ? accent.selectedFill : accent.card,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    selected ? accent.text : accent.border,
                    lineWidth: selected ? 1.5 : 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { withSDSpring(reduceMotion: reduceMotion) { session.select(item) } }
        // 整行点选必须对 VoiceOver 可达：手势本身不进无障碍树，
        // 补 button trait + accessibilityAction，VO 双击即选中；
        // 行内移除按钮仍是独立元素可达
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            withSDSpring(reduceMotion: reduceMotion) { session.select(item) }
        }
        .accessibilityHint("点按选中，详情显示这个文件")
    }

    private func queueIcon(for item: DecryptSession.QueueItem) -> String {
        switch item.status {
        case .waiting: return "clock"
        case .running: return "arrow.triangle.2.circlepath"
        case .done: return "checkmark.circle.fill"
        case .failed, .blocked: return "exclamationmark.circle.fill"
        }
    }

    private func queueColor(for item: DecryptSession.QueueItem) -> Color {
        switch item.status {
        case .done: return accent.success
        case .failed: return accent.danger
        case .blocked: return accent.warning
        case .running: return accent.text
        case .waiting: return accent.muted
        }
    }
}

// MARK: - 选项模块

private struct OptionsModule: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var session: DecryptSession
    @ObservedObject var options: OptionsStore
    @FocusState private var keyFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: SDTheme.Space.tight) {
            ModuleTitle(title: "选项")
            if session.mode == .encrypt {
                HStack(spacing: SDTheme.Space.group) {
                    Label("加密密钥", systemImage: "key")
                        .foregroundStyle(accent.ink)
                    Spacer(minLength: 0)
                    TextField(
                        "加密密钥",
                        text: $session.customKey,
                        prompt: Text("留空用默认密钥")
                            .foregroundStyle(accent.muted)
                    )
                        .focused($keyFieldFocused)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .frame(maxWidth: 180)
                        .disabled(session.optionsDisabled)
                        .accessibilityLabel("加密密钥，留空用默认密钥")
                }
                .frame(minHeight: 44)
                Text("密钥留空用默认密钥；填写需为 8 字节字符（如 8 个英文字符），或扫描出的 16 位十六进制。加密只处理 db 数据库文件，不生成网易 config，导入网易版前请先备份原存档。")
                    .font(.footnote)
                    .foregroundStyle(accent.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if session.customKeyInvalid {
                    Text("当前密钥不合法：需为 8 字节字符（如 8 个英文字符）或 16 位十六进制，改对或清空后才能开始加密。")
                        .font(.footnote)
                        .foregroundStyle(accent.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(accent.border)
            }
            // .mcworld 开关只是解密的导出默认；加密固定导出 .zip，
            // 加密模式下隐藏，免得以为加密也能导出 .mcworld
            if session.mode == .decrypt {
                Toggle(isOn: $options.exportMcWorld) {
                    Label("导出为 .mcworld", systemImage: "shippingbox")
                        .foregroundStyle(accent.ink)
                }
                .frame(minHeight: 44)
                .disabled(session.optionsDisabled)
                Divider().overlay(accent.border)
            }
            Toggle(isOn: session.notifyBinding) {
                Label("完成后通知我", systemImage: "bell")
                    .foregroundStyle(accent.ink)
            }
            .frame(minHeight: 44)
            .disabled(session.optionsDisabled)
            Text("大存档处理时间长时，切到后台或锁屏会被系统暂停，通知要等回到应用处理完才发；处理时请尽量留在应用内。")
                .font(.footnote)
                .foregroundStyle(accent.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion), value: session.mode
        )
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: session.customKeyInvalid
        )
        .tint(accent.text)
        .sdCard()
        // 禁用只挂控件本身（见各 Toggle/TextField），
        // 整卡 .disabled 会把说明文字一并变淡掉对比
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { keyFieldFocused = false }
            }
        }
    }
}

// MARK: - 底部主操作与页脚

private struct ActionBar: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sdCompactHeight) private var compactHeight
    @ObservedObject var session: DecryptSession

    var body: some View {
        PrimaryActionButton(
            title: session.mainActionTitle,
            systemImage: session.mainActionIsExport
                ? "square.and.arrow.up" : nil
        ) {
            session.mainAction()
        }
        .disabled(
            session.isRunning
                ? false
                : (session.mainActionIsExport
                    ? session.exportDisabled
                    : session.startDisabled)
        )
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: session.mainActionTitle
        )
        .frame(maxWidth: compactHeight ? 640 : 760)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, compactHeight ? SDTheme.Space.card : SDTheme.Space.page)
        .padding(.top, compactHeight ? SDTheme.Space.tight : SDTheme.Space.group)
        .padding(.bottom, SDTheme.Space.tight)
        .background {
            LinearGradient(
                colors: [accent.paper.opacity(0), accent.paper],
                startPoint: .top,
                endPoint: .center
            )
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }
}

private struct FooterNote: View {
    @Environment(\.sdAccent) private var accent

    var body: some View {
        HStack(spacing: SDTheme.Space.card) {
            Label("本地离线处理", systemImage: "shield")
            Label("不上传服务器", systemImage: "lock")
        }
        .font(.caption)
        .foregroundStyle(accent.muted)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
