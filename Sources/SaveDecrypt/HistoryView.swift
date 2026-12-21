import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var store: RecordStore
    @Environment(\.editMode) private var editMode
    @State private var searchText = ""
    /// JobGate 镜像：清理确认/清理期间禁用记录删除，免得确认数字
    /// 对应的结果文件在确认期间被删、或与清理执行互相打架
    @State private var isCleaning = false
    @State private var isConfirmingCleanup = false

    private var filteredRecords: [DecryptRecord] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { return store.records }
        return store.records.filter { record in
            record.fileName.localizedCaseInsensitiveContains(query)
                || (record.outputFileName?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.records.isEmpty {
                    ContentUnavailableView(
                        "暂无记录",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("解密过的存档会出现在这里，点进去可以再次保存或分享。")
                    )
                } else if filteredRecords.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    List {
                        ForEach(filteredRecords) { record in
                            NavigationLink {
                                RecordDetailView(record: record)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: record.succeeded
                                          ? "checkmark.circle.fill"
                                          : "exclamationmark.circle.fill")
                                        .foregroundStyle(record.succeeded
                                            ? Color(red: 0.16, green: 0.95, blue: 0.62)
                                            : .orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(record.outputFileName ?? record.fileName)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Text("\(record.sizeText) · \(record.date.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }
                            }
                        }
                        .onDelete { offsets in
                            // 清理确认/清理期间禁用删除（deleteDisabled
                            // 之外再兜底，编辑模式批量删也走这里）
                            guard !isCleaning, !isConfirmingCleanup,
                                  !JobGate.cleaning,
                                  !JobGate.confirmingCleanup else { return }
                            // 先收集再删：逐个删会让 filteredRecords 下标错位
                            let targets = offsets.map { filteredRecords[$0] }
                            store.removeMany(targets)
                        }
                        .deleteDisabled(isCleaning || isConfirmingCleanup)
                    }
                }
            }
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
            .searchable(text: $searchText, prompt: "搜索文件名")
            .scrollContentBackground(.hidden)
            .background(
                Color.black
                .ignoresSafeArea()
            )
            .navigationTitle("记录")
            // 搜索无结果时不显示编辑按钮（列表为空，点了没反应）
            .toolbar { if !filteredRecords.isEmpty { EditButton() } }
            .onAppear {
                isCleaning = JobGate.cleaning
                isConfirmingCleanup = JobGate.confirmingCleanup
            }
            .onReceive(NotificationCenter.default.publisher(for: .cleanupConfirmEnded)) { _ in
                isConfirmingCleanup = false
            }
            .onReceive(NotificationCenter.default.publisher(for: .storageCleaned)) { _ in
                isCleaning = false
                isConfirmingCleanup = false
            }
            .onChange(of: filteredRecords.isEmpty) { _, isEmpty in
                // 编辑模式中删光/搜空后 EditButton 消失，editMode
                // 还挂着 active，新记录进来会莫名处于编辑状态
                if isEmpty { editMode?.wrappedValue = .inactive }
            }
        }
    }
}

/// 记录详情：转换时间、源文件、结果文件，可再次保存 / 分享。
struct RecordDetailView: View {
    @EnvironmentObject private var store: RecordStore
    @Environment(\.dismiss) private var dismiss
    let record: DecryptRecord

    /// 设置里清理存储后递增，强制重算结果文件是否存在，
    /// 避免详情页还挂着已被删掉文件的分享入口。
    @State private var refreshTick = 0
    @State private var showingShare = false
    /// 分享目标在点按时存下来，sheet 挂在 List 层级：
    /// 结果文件分支被移除（清理/外部删除）时 sheet 与 onChange 不会
    /// 跟着分支一起消失，JobGate.sharing 不会卡死。
    @State private var shareURL: URL? = nil
    /// 本页是否持有分享闸门计数，保证 begin/end 严格配对、不重复释放
    @State private var shareGateHeld = false
    /// JobGate 的可观察镜像：清理/清理确认期间禁用分享入口
    @State private var isCleaning = false
    @State private var isConfirmingCleanup = false
    @Environment(\.scenePhase) private var scenePhase

    private let emerald = Color(red: 0.16, green: 0.95, blue: 0.62)

    /// 结果文件存在且大小与记录相符才算这条记录的结果：
    /// 同名文件可能已被清理后重建，大小不符说明不是这份，
    /// 不能挂分享入口（只在点按时查会留下一个点了没反应的按钮）。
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
                HStack(spacing: 12) {
                    Image(systemName: record.succeeded
                          ? "lock.open.fill" : "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(record.succeeded ? emerald : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.succeeded ? "转换成功" : "转换失败")
                            .font(.headline)
                        Text(record.outputFileName ?? record.fileName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.tail)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("转换信息") {
                LabeledContent("转换时间") {
                    Text(record.date.formatted(date: .complete, time: .standard))
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent(
                    "距今",
                    value: record.date.formatted(.relative(presentation: .named))
                )
                LabeledContent("源文件") {
                    Text(record.fileName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                LabeledContent("源文件大小", value: record.sizeText)
                if let outputSizeText = record.outputSizeText {
                    LabeledContent("结果大小", value: outputSizeText)
                }
            }

            Section("结果文件") {
                if verifiedOutputURL != nil {
                    Button {
                        // 与删除按钮同口径直查闸门，不能只靠镜像的
                        // disabled：镜像靠 onAppear/广播同步，过期时
                        // 分享面板会开进清理确认期间
                        guard !isCleaning, !isConfirmingCleanup,
                              !JobGate.cleaning,
                              !JobGate.confirmingCleanup else { return }
                        // 点按时再确认一次文件还在且仍是这份，
                        // 别分享已被删或已被同名重建的结果
                        if let url = verifiedOutputURL {
                            shareURL = url
                            // 分享闸门同步占住，不能等 onChange 落账：
                            // 点按与 onChange 之间外部文件到达会误判
                            // 没面板、切 tab 把分享顶掉。onChange 见
                            // 已持有不重复计数。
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
                            .foregroundStyle(emerald)
                    }
                    .disabled(isCleaning || isConfirmingCleanup)
                    Text("可以存到「文件」、发给朋友，或直接用 Minecraft 打开导入。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if record.succeeded, record.existingOutputURL != nil {
                    // 同名文件还在但大小与记录不符：是后来重建的
                    // 另一份，不能当这条记录的结果分享，删这条
                    // 记录也不会删它
                    Label("结果文件已被同名文件取代", systemImage: "doc.questionmark")
                        .foregroundStyle(.secondary)
                    Text("同名文件大小与这条记录不符，不是这条记录生成的那份，所以不在这里分享。重新解密一次后就能再次保存。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if record.succeeded {
                    Label("结果文件已不在本机", systemImage: "doc.questionmark")
                        .foregroundStyle(.secondary)
                    Text("结果文件可能已在设置里被清理，或这条是旧版本留下的记录。重新解密一次后就能在这里再次保存。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Label("没有生成结果文件", systemImage: "xmark.circle")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Button(role: .destructive) {
                    // 清理确认/清理期间禁用：确认数字对应的结果
                    // 文件不能在确认期间被记录删除带走
                    guard !isCleaning, !isConfirmingCleanup,
                          !JobGate.cleaning,
                          !JobGate.confirmingCleanup else { return }
                    store.remove(record)
                    dismiss()
                } label: {
                    Label("删除这条记录", systemImage: "trash")
                }
                .disabled(isCleaning || isConfirmingCleanup)
            }
        }
        .frame(maxWidth: 980)
        .frame(maxWidth: .infinity)
        .navigationTitle("记录详情")
        .navigationBarTitleDisplayMode(.inline)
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
            // 闸门计数必须在这里释放，不能卡死外部文件入队。
            // 广播也必须在这里发：onChange 不回调时只放闸门不广播，
            // 暂存的外部文件没人排水，会一直挂着。onChange 若也
            // 回调会重复广播，排水/补呈现都是幂等的，无害。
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
            isCleaning = false
            isConfirmingCleanup = false
            refreshTick += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .cleanupConfirmEnded)) { _ in
            isConfirmingCleanup = false
        }
        .onAppear {
            isCleaning = JobGate.cleaning
            isConfirmingCleanup = JobGate.confirmingCleanup
            refreshTick += 1
        }
        .onChange(of: scenePhase) { _, phase in
            // 从「文件」App 删了结果再回来，分享入口不能还挂着
            if phase == .active {
                isCleaning = JobGate.cleaning
                isConfirmingCleanup = JobGate.confirmingCleanup
                refreshTick += 1
            }
        }
    }
}
