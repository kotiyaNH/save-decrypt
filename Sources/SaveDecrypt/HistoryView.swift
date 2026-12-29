import SwiftUI

/// 记录模块状态：搜索、选中、删记录确认、清理闸门镜像。
/// 删记录统一先确认（防误删连带结果文件），确认后才真删。
@MainActor
final class HistorySession: ObservableObject {
    @Published var searchText = ""
    @Published var selectedRecordID: UUID?
    @Published var pendingDelete: [DecryptRecord] = []
    @Published var showingDeleteConfirm = false
    /// JobGate 镜像：清理确认/清理期间禁用记录删除，免得确认数字
    /// 对应的结果文件在确认期间被删、或与清理执行互相打架
    @Published private(set) var isCleaning = false
    @Published private(set) var isConfirmingCleanup = false

    var deleteDisabled: Bool {
        isCleaning || isConfirmingCleanup
            || JobGate.cleaning || JobGate.confirmingCleanup
    }

    func pageAppeared() {
        isCleaning = JobGate.cleaning
        isConfirmingCleanup = JobGate.confirmingCleanup
    }

    func handleBroadcast(_ name: Notification.Name) {
        switch name {
        case .cleanupConfirmEnded:
            isConfirmingCleanup = false
        case .storageCleaned:
            isCleaning = false
            isConfirmingCleanup = false
        default:
            break
        }
    }

    func requestDelete(_ targets: [DecryptRecord]) {
        guard !deleteDisabled, !targets.isEmpty else { return }
        pendingDelete = targets
        showingDeleteConfirm = true
    }

    func confirmDelete(store: RecordStore) {
        let targets = pendingDelete
        pendingDelete = []
        showingDeleteConfirm = false
        guard !deleteDisabled else { return }
        if let selectedRecordID,
           targets.contains(where: { $0.id == selectedRecordID }) {
            self.selectedRecordID = nil
        }
        store.removeMany(targets)
    }

    func cancelDelete() {
        pendingDelete = []
        showingDeleteConfirm = false
    }

    var deleteConfirmMessage: String {
        if pendingDelete.count == 1, let record = pendingDelete.first {
            return "删除「\(record.outputFileName ?? record.fileName)」这条记录？结果文件也会一并删除（被其他记录引用或正在使用的除外）。"
        }
        return "删除选中的 \(pendingDelete.count) 条记录？结果文件也会一并删除（被其他记录引用或正在使用的除外）。"
    }
}

// MARK: - 手机单栏

struct HistoryView: View {
    @EnvironmentObject private var store: RecordStore
    @ObservedObject private var session: HistorySession
    @Environment(\.editMode) private var editMode
    @Environment(\.sdCompactHeight) private var compactHeight
    /// 记录行 -> 详情 zoom 转场的命名空间（与详情同 id 配对）
    @Namespace private var recordZoom

    init(session: HistorySession) {
        _session = ObservedObject(wrappedValue: session)
    }

    var body: some View {
        NavigationStack {
            HistoryList(
                session: session, showsDetailLinks: true,
                zoomNamespace: recordZoom
            )
                .navigationTitle("记录")
                .navigationBarTitleDisplayMode(compactHeight ? .inline : .automatic)
                .toolbar {
                    if !filteredRecords.isEmpty { EditButton() }
                }
                .modifier(HistoryDeleteConfirm(session: session))
                .onAppear { session.pageAppeared() }
                .onReceive(NotificationCenter.default.publisher(for: .cleanupConfirmEnded)) { _ in
                    session.handleBroadcast(.cleanupConfirmEnded)
                }
                .onReceive(NotificationCenter.default.publisher(for: .storageCleaned)) { _ in
                    session.handleBroadcast(.storageCleaned)
                }
                .onChange(of: filteredRecords.isEmpty) { _, isEmpty in
                    // 编辑模式中删光/搜空后 EditButton 消失，editMode
                    // 还挂着 active，新记录进来会莫名处于编辑状态
                    if isEmpty { editMode?.wrappedValue = .inactive }
                }
        }
    }

    private var filteredRecords: [DecryptRecord] {
        HistoryList.filtered(store.records, query: session.searchText)
    }
}

// MARK: - iPad 中栏：记录列表

struct HistoryListColumn: View {
    @ObservedObject private var session: HistorySession

    init(session: HistorySession) {
        _session = ObservedObject(wrappedValue: session)
    }

    var body: some View {
        HistoryList(session: session, showsDetailLinks: false)
            .navigationTitle("记录")
            .modifier(HistoryDeleteConfirm(session: session))
            .onAppear { session.pageAppeared() }
            .onReceive(NotificationCenter.default.publisher(for: .cleanupConfirmEnded)) { _ in
                session.handleBroadcast(.cleanupConfirmEnded)
            }
            .onReceive(NotificationCenter.default.publisher(for: .storageCleaned)) { _ in
                session.handleBroadcast(.storageCleaned)
            }
    }
}

// MARK: - 列表本体（手机/iPad 共用）

private struct HistoryList: View {
    @Environment(\.sdAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sdCompactHeight) private var compactHeight
    @EnvironmentObject private var store: RecordStore
    @ObservedObject var session: HistorySession
    /// 手机点行进详情页；iPad 点行在右栏显示详情
    let showsDetailLinks: Bool
    /// 手机 zoom 转场命名空间；iPad 右栏详情不走转场传 nil
    var zoomNamespace: Namespace.ID? = nil
    /// 记录行首次入场逐条上浮。旧写法以 count 为 animation
    /// value，首屏行以终值出现、stagger 触发不到
    @State private var rowsAppeared = false

    static func filtered(_ records: [DecryptRecord], query: String) -> [DecryptRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return records }
        return records.filter { record in
            record.fileName.localizedCaseInsensitiveContains(trimmed)
                || (record.outputFileName?.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
    }

    private var filteredRecords: [DecryptRecord] {
        Self.filtered(store.records, query: session.searchText)
    }

    var body: some View {
        Group {
            if store.records.isEmpty {
                ContentUnavailableView {
                    Label("暂无记录", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text("处理过的存档会出现在这里，点进去可以再次保存或分享。")
                        .foregroundStyle(accent.muted)
                }
                .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
            } else if filteredRecords.isEmpty {
                ContentUnavailableView.search(text: session.searchText)
                    .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
            } else {
                List {
                    ForEach(Array(filteredRecords.enumerated()), id: \.element.id) { index, record in
                        row(record)
                            .entrance(
                                rowsAppeared,
                                delay: Double(min(index, 8)) * 0.03,
                                reduceMotion: reduceMotion
                            )
                            .transition(SDMotion.cardTransition(reduceMotion: reduceMotion))
                    }
                    .onDelete { offsets in
                        // 先收集再确认：逐个删会让下标错位，
                        // 确认前不真删（删记录统一确认）
                        let targets = offsets.map { filteredRecords[$0] }
                        session.requestDelete(targets)
                    }
                    .deleteDisabled(session.deleteDisabled)
                }
                .listStyle(.insetGrouped)
                .animation(
                    SDMotion.animation(reduceMotion: reduceMotion),
                    value: filteredRecords.map(\.id)
                )
                .animation(
                    SDMotion.animation(reduceMotion: reduceMotion),
                    value: session.selectedRecordID
                )
            }
        }
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: store.records.isEmpty
        )
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: filteredRecords.isEmpty
        )
        .onAppear {
            if reduceMotion {
                rowsAppeared = true
            } else if !rowsAppeared {
                withAnimation(SDMotion.entrance) { rowsAppeared = true }
            }
        }
        .searchable(text: $session.searchText, prompt: "搜索文件名")
        .scrollContentBackground(.hidden)
        .background(accent.paper.ignoresSafeArea())
        // 横屏紧凑：内容限宽 640 居中（iPad regular 不限）
        .frame(maxWidth: compactHeight ? 640 : .infinity)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func row(_ record: DecryptRecord) -> some View {
        if showsDetailLinks, let zoomNamespace {
            NavigationLink {
                // 减少动态时降级系统默认转场，不做 zoom 缩放
                // （三元两分支转场类型不同，必须分开写）
                if reduceMotion {
                    RecordDetailView(
                        record: record, session: session, zoomTransition: true
                    )
                    .navigationTransition(.automatic)
                } else {
                    RecordDetailView(
                        record: record, session: session, zoomTransition: true
                    )
                    .navigationTransition(
                        .zoom(sourceID: record.id, in: zoomNamespace)
                    )
                }
            } label: {
                rowLabel(record)
            }
            // 源卡挂最外层，与详情 zoom 同 id（record UUID）
            .matchedTransitionSource(id: record.id, in: zoomNamespace)
        } else if showsDetailLinks {
            NavigationLink {
                RecordDetailView(record: record, session: session)
            } label: {
                rowLabel(record)
            }
        } else {
            Button {
                withSDSpring(reduceMotion: reduceMotion) {
                    session.selectedRecordID = record.id
                }
            } label: {
                rowLabel(record)
            }
            .buttonStyle(.plain)
            .listRowBackground(
                session.selectedRecordID == record.id
                    ? accent.selectedFill : accent.card
            )
            .accessibilityAddTraits(
                session.selectedRecordID == record.id ? .isSelected : []
            )
        }
    }

    private func rowLabel(_ record: DecryptRecord) -> some View {
        HStack(spacing: SDTheme.Space.group) {
            Image(systemName: record.succeeded
                ? "checkmark.circle.fill"
                : "exclamationmark.circle.fill")
                .foregroundStyle(record.succeeded ? accent.success : accent.danger)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.outputFileName ?? record.fileName)
                    .foregroundStyle(accent.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("\(record.sizeText) · \(record.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(accent.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            StatusChip(
                text: record.succeeded ? "成功" : "失败",
                color: record.succeeded ? accent.success : accent.danger
            )
        }
        .padding(.vertical, compactHeight ? 2 : SDTheme.Space.hair)
        .accessibilityElement(children: .combine)
    }
}

/// 删记录确认（列表左滑/编辑删除共用，详情页另有同口径确认）。
private struct HistoryDeleteConfirm: ViewModifier {
    @EnvironmentObject private var store: RecordStore
    @ObservedObject var session: HistorySession

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "删除记录？",
                isPresented: $session.showingDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    session.confirmDelete(store: store)
                }
                Button("取消", role: .cancel) {
                    session.cancelDelete()
                }
            } message: {
                Text(session.deleteConfirmMessage)
            }
    }
}

// MARK: - 记录详情

/// 记录详情：转换时间、源文件、结果文件，可再次保存 / 分享。
struct RecordDetailView: View {
    @Environment(\.sdAccent) private var accent
    @EnvironmentObject private var store: RecordStore
    @Environment(\.dismiss) private var dismiss
    let record: DecryptRecord
    @ObservedObject private var session: HistorySession
    /// iPad 右栏没有导航返回，删后只清选中；手机删后回列表
    var dismissAfterDelete = true
    /// 手机 zoom 转场进入时不再叠加入场上浮，免得双动画打架
    var zoomTransition = false

    /// 设置里清理存储后递增，强制重算结果文件是否存在
    @State private var refreshTick = 0
    @State private var showingShare = false
    /// 分享目标在点按时存下来，sheet 挂在 List 层级：
    /// 结果分支被移除时 sheet 与 onChange 不会跟着消失，
    /// JobGate.sharing 不会卡死。
    @State private var shareURL: URL?
    /// 本页是否持有分享闸门计数，保证 begin/end 严格配对
    @State private var shareGateHeld = false
    @State private var showingDeleteConfirm = false
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sdCompactHeight) private var compactHeight
    @Environment(\.scenePhase) private var scenePhase

    init(
        record: DecryptRecord, session: HistorySession,
        dismissAfterDelete: Bool = true, zoomTransition: Bool = false
    ) {
        self.record = record
        _session = ObservedObject(wrappedValue: session)
        self.dismissAfterDelete = dismissAfterDelete
        self.zoomTransition = zoomTransition
    }

    /// 结果文件存在且大小与记录相符才算这条记录的结果：
    /// 同名文件可能已被清理后重建，大小不符说明不是这份。
    private var verifiedOutputURL: URL? {
        guard let url = record.existingOutputURL else { return nil }
        guard let outputSize = record.outputSize else { return url }
        let currentSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?
            .fileSize.map(Int64.init)
        return currentSize == outputSize ? url : nil
    }

    var body: some View {
        let _ = refreshTick
        return List {
            Section {
                HStack(spacing: SDTheme.Space.group) {
                    Image(systemName: record.succeeded
                        ? "lock.open.fill" : "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(record.succeeded ? accent.success : accent.danger)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.succeeded ? "转换成功" : "转换失败")
                            .font(SDTheme.serifHeadline(19))
                            .foregroundStyle(accent.ink)
                        Text(record.outputFileName ?? record.fileName)
                            .font(.subheadline)
                            .foregroundStyle(accent.muted)
                            .lineLimit(2)
                            .truncationMode(.tail)
                    }
                }
                .padding(.vertical, SDTheme.Space.hair)
            }
            .listRowBackground(accent.card)

            Section {
                LabeledContent("转换时间") {
                    Text(record.date.formatted(date: .complete, time: .standard))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(accent.muted)
                }
                LabeledContent("距今") {
                    Text(record.date.formatted(.relative(presentation: .named)))
                        .foregroundStyle(accent.muted)
                }
                LabeledContent("源文件") {
                    Text(record.fileName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(accent.muted)
                }
                LabeledContent("源文件大小") {
                    Text(record.sizeText)
                        .foregroundStyle(accent.muted)
                }
                if let outputSizeText = record.outputSizeText {
                    LabeledContent("结果大小") {
                        Text(outputSizeText)
                            .foregroundStyle(accent.muted)
                    }
                }
            } header: {
                SDSectionHeader(title: "转换信息")
            }
            .listRowBackground(accent.card)

            Section {
                if verifiedOutputURL != nil {
                    Button {
                        // 与删除同口径直查闸门，不能只靠镜像 disabled
                        guard !session.deleteDisabled else { return }
                        // 点按时再确认文件还在且仍是这份
                        if let url = verifiedOutputURL {
                            shareURL = url
                            // 分享闸门同步占住，不能等 onChange 落账
                            if !shareGateHeld {
                                shareGateHeld = true
                                JobGate.beginSharing()
                            }
                            showingShare = true
                        } else {
                            refreshTick += 1
                        }
                    } label: {
                        Label("保存 / 分享结果文件", systemImage: "square.and.arrow.up")
                            .foregroundStyle(accent.text)
                    }
                    .disabled(session.deleteDisabled)
                    Text(record.outputFileName?.lowercased().hasSuffix(".mcworld") == true
                        ? "可以存到「文件」、发给朋友，或直接用 Minecraft 打开导入。"
                        : "可以存到「文件」或发给朋友。.zip 结果不能直接用 Minecraft 打开导入。")
                        .font(.footnote)
                        .foregroundStyle(accent.muted)
                } else if record.succeeded, record.existingOutputURL != nil {
                    Label("结果文件已被同名文件取代", systemImage: "doc.questionmark")
                        .foregroundStyle(accent.muted)
                    Text("同名文件大小与这条记录不符，不是这条记录生成的那份，所以不在这里分享。重新处理一次后就能再次保存。")
                        .font(.footnote)
                        .foregroundStyle(accent.muted)
                } else if record.succeeded {
                    Label("结果文件已不在本机", systemImage: "doc.questionmark")
                        .foregroundStyle(accent.muted)
                    Text("结果文件可能已在设置里被清理，或这条是旧版本留下的记录。重新处理一次后就能在这里再次保存。")
                        .font(.footnote)
                        .foregroundStyle(accent.muted)
                } else {
                    Label("没有生成结果文件", systemImage: "xmark.circle")
                        .foregroundStyle(accent.muted)
                }
            } header: {
                SDSectionHeader(title: "结果文件")
            }
            .listRowBackground(accent.card)

            Section {
                Button(role: .destructive) {
                    guard !session.deleteDisabled else { return }
                    showingDeleteConfirm = true
                } label: {
                    Label("删除这条记录", systemImage: "trash")
                        .foregroundStyle(accent.danger)
                }
                .disabled(session.deleteDisabled)
            }
            .listRowBackground(accent.card)
        }
        .listStyle(.insetGrouped)
        .frame(maxWidth: compactHeight ? 640 : .infinity)
        .frame(maxWidth: .infinity)
        .opacity(reduceMotion || zoomTransition || appeared ? 1 : 0)
        .offset(y: reduceMotion || zoomTransition || appeared ? 0 : 16)
        .animation(
            reduceMotion ? .easeInOut(duration: 0.2) : SDMotion.entrance,
            value: appeared
        )
        .animation(
            SDMotion.animation(reduceMotion: reduceMotion),
            value: verifiedOutputURL != nil
        )
        .scrollContentBackground(.hidden)
        .background(accent.paper.ignoresSafeArea())
        .navigationTitle("记录详情")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "删除记录？",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                guard !session.deleteDisabled else { return }
                if session.selectedRecordID == record.id {
                    session.selectedRecordID = nil
                }
                store.remove(record)
                if dismissAfterDelete { dismiss() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除「\(record.outputFileName ?? record.fileName)」这条记录？结果文件也会一并删除（被其他记录引用或正在使用的除外）。")
        }
        .sheet(isPresented: $showingShare) {
            if let shareURL {
                ShareSheet(items: [shareURL])
                    .ignoresSafeArea()
            }
        }
        .onChange(of: showingShare) { _, showing in
            if showing {
                if !shareGateHeld {
                    shareGateHeld = true
                    JobGate.beginSharing()
                }
            } else {
                if shareGateHeld {
                    shareGateHeld = false
                    JobGate.endSharing()
                }
                NotificationCenter.default.post(
                    name: .shareSheetClosed, object: nil
                )
            }
        }
        .onDisappear {
            // 兜底：视图被移除时 sheet 的 onChange 可能不再回调，
            // 闸门计数与广播必须在这里释放/发出，不能卡死排水
            if showingShare {
                showingShare = false
                if shareGateHeld {
                    shareGateHeld = false
                    JobGate.endSharing()
                }
                NotificationCenter.default.post(
                    name: .shareSheetClosed, object: nil
                )
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .storageCleaned)) { _ in
            session.handleBroadcast(.storageCleaned)
            refreshTick += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .cleanupConfirmEnded)) { _ in
            session.handleBroadcast(.cleanupConfirmEnded)
        }
        .onAppear {
            session.pageAppeared()
            refreshTick += 1
            appeared = true
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                session.pageAppeared()
                refreshTick += 1
            }
        }
    }
}
