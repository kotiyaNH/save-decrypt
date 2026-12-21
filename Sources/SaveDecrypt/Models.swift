import Foundation

/// 冷启动时从外部打开的文件先存这里，DecryptView 出现时取走，避免通知丢失。
/// 只在主线程访问（与 JobGate 一致，靠编译器保证）。
@MainActor
enum PendingOpenFile {
    /// 忙碌期间连续外部打开多个存档时排队等候，单槽会把前一个静默覆盖丢掉。
    static var urls: [URL] = []
    static var url: URL? { urls.first }
    static func enqueue(_ new: [URL]) {
        for u in new where !urls.contains(u) { urls.append(u) }
    }
    static func takeAll() -> [URL] {
        let all = urls
        urls = []
        return all
    }
    static func remove(_ u: URL) { urls.removeAll { $0 == u } }
}

/// 跨页面共享的忙碌状态：处理/选文件/清理互斥，避免设置里清理删掉正在用的文件。
/// 只在主线程访问。
@MainActor
enum JobGate {
    static var running = false
    static var picking = false
    static var cleaning = false
    /// 任一自有分享面板开着（解密页/记录详情），外部打开先暂存。
    /// 引用计数：多个面板先后开关时，关掉一个不能把另一个的闸门放掉，
    /// 也不能靠单 Bool 互相覆盖把闸门卡死在开/关任一状态。
    private(set) static var sharingCount = 0
    static var sharing: Bool { sharingCount > 0 }
    static func beginSharing() { sharingCount += 1 }
    static func endSharing() { sharingCount = max(0, sharingCount - 1) }
    /// 清理确认框开着：确认期间不许新任务产生文件，免得确认数字过期
    static var confirmingCleanup = false
    /// 任一设置页弹窗（通知被拒/清理结果）正呈现：解密页的自动分享/
    /// 失败弹窗不能抢呈现先延后，否则分享闸会被隐形占用（面板没弹
    /// 出来却已 beginSharing，外部文件一直挂着）。引用计数与 sharing
    /// 同理，两个弹窗先后开关不能互相放掉对方的闸。
    private(set) static var modalAlertCount = 0
    static var modalAlert: Bool { modalAlertCount > 0 }
    static func beginModalAlert() { modalAlertCount += 1 }
    static func endModalAlert() { modalAlertCount = max(0, modalAlertCount - 1) }
}

/// 文件名去重键：APFS 大小写与 Unicode 规范化都不敏感，
/// 只差大小写或 NFC/NFD 写法的名字指向同一文件，去重必须同键。
/// 不能用 folding(.caseInsensitive)：那是全量折叠（ß→ss、ﬀ→ff），
/// 会把 zip/APFS 里能共存的两个文件误判同名、静默丢掉一个；
/// lowercased 与引擎各处大小写比对的口径一致。
/// 顺序必须是先 lowercased 再 NFC：lowercased 本身会产生可组合
/// 序列（如 Ϊ+́ → ϊ+́），先 NFC 后 lower 会让它与预组合的 ΐ
/// 不同键，明明是 APFS 上的同一文件却判成两个。
func normalizedFileNameKey(_ name: String) -> String {
    name.lowercased().precomposedStringWithCanonicalMapping
}

extension Notification.Name {
    /// 从「文件」/分享菜单打开存档时发出，object 为文件 URL。
    static let openSaveFile = Notification.Name("openSaveFile")
    /// 设置里清理存储后发出，解密页据此清空队列（副本已被删）。
    static let storageCleaned = Notification.Name("storageCleaned")
    /// 记录详情的分享面板关闭，解密页据此排水暂存的外部文件。
    static let shareSheetClosed = Notification.Name("shareSheetClosed")
    /// 清理确认取消/未执行，解密页据此排水暂存的外部文件。
    static let cleanupConfirmEnded = Notification.Name("cleanupConfirmEnded")
    /// 设置页弹窗关闭，解密页据此补呈现延后的自动分享/失败弹窗并排水。
    static let modalAlertClosed = Notification.Name("modalAlertClosed")
}

struct PickedFile: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let name: String
    let size: Int64
    let kind: FileKind

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

enum FileKind: String {
    case zip = "ZIP 容器"
    case gzip = "GZIP 压缩"
    case unknown = "未知格式"

    var symbol: String {
        switch self {
        case .zip: return "doc.zipper"
        case .gzip: return "archivebox"
        case .unknown: return "doc.questionmark"
        }
    }
}

enum JobState: Equatable {
    case idle
    case running(step: String, progress: Double)
    case finished(URL)
    case failed(String)
}

struct DecryptRecord: Identifiable, Codable {
    let id: UUID
    let fileName: String
    let size: Int64
    let date: Date
    let succeeded: Bool
    /// 结果文件名（存在 Documents/解密结果 下），旧记录为 nil。
    var outputFileName: String? = nil
    var outputSize: Int64? = nil

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var outputSizeText: String? {
        outputSize.map {
            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
        }
    }

    /// 结果文件在本机的地址（不保证还存在）。
    var outputURL: URL? {
        // 只接受纯文件名：空名会指向结果目录本身，带斜杠会越出结果目录，
        // 删除记录时不能因此误删目录或目录外的文件。
        guard let name = outputFileName, !name.isEmpty, !name.contains("/"),
              name != ".", name != ".." else {
            return nil
        }
        return DecryptEngine.outputDirectory.appendingPathComponent(name)
    }

    var existingOutputURL: URL? {
        // 只认普通文件：同名目录/符号链接不是结果文件，
        // 不能挂分享入口、更不能在删记录时被当结果删掉。
        guard let url = outputURL,
              let values = try? url.resourceValues(
                  forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
              ),
              values.isSymbolicLink != true,
              values.isRegularFile == true else { return nil }
        return url
    }
}

@MainActor
final class RecordStore: ObservableObject {
    @Published var records: [DecryptRecord] = [] {
        didSet { save() }
    }

    private let key = "decrypt.records"

    init() {
        guard let data = UserDefaults.standard.data(forKey: key) else { return }
        if let decoded = try? JSONDecoder().decode([DecryptRecord].self, from: data) {
            records = Self.dedupedByID(decoded)
            return
        }
        // 一条坏记录不能拖垮全部历史：逐条抢救能解码的，
        // 原始数据备份一份，下次 save 覆盖前不至于彻底消失
        UserDefaults.standard.set(data, forKey: key + ".corrupt-backup")
        if let raw = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            records = Self.dedupedByID(raw.compactMap { item in
                guard let itemData = try? JSONSerialization.data(withJSONObject: item)
                else { return nil }
                return try? JSONDecoder().decode(DecryptRecord.self, from: itemData)
            })
        }
    }

    /// 重复 id 会让列表身份冲突、删一条连带另一条的结果文件成孤儿，
    /// 载入时按 id 去重（保留靠前的新记录）。
    private static func dedupedByID(_ input: [DecryptRecord]) -> [DecryptRecord] {
        var seen: Set<UUID> = []
        return input.filter { seen.insert($0.id).inserted }
    }

    func add(_ record: DecryptRecord) {
        // 去重不变量不能只靠载入时：同 id 再加一条会让列表身份
        // 再次冲突、删一条连带另一条。一次赋值只触发一次保存。
        let merged = [record] + records.filter { $0.id != record.id }
        records = Array(merged.prefix(500))
        // 被 500 上限淘汰的记录，结果文件若无其他记录引用一并
        // 删除，不留孤儿占空间
        for evicted in merged.dropFirst(500) {
            deleteEvictedOutputFile(of: evicted)
        }
    }

    /// 淘汰专用删除：共享/pending/普通文件/大小核对与删记录
    /// 同口径，但不整段保留 running/picking——结果文件命名撞名
    /// 会换名，正在写的新结果不会与被淘汰的同名同路径；外部
    /// 打开排队中的源文件靠 pending 检查保护。
    private func deleteEvictedOutputFile(of record: DecryptRecord) {
        guard let name = record.outputFileName,
              let url = record.outputURL else { return }
        let shared = records.contains { other in
            guard let otherName = other.outputFileName else { return false }
            return normalizedFileNameKey(otherName)
                == normalizedFileNameKey(name)
        }
        let outputPath = normalizedFileNameKey(
            url.resolvingSymlinksInPath().standardizedFileURL.path
        )
        let pendingProtected = PendingOpenFile.urls.contains { pending in
            let pendingPath = normalizedFileNameKey(
                pending.resolvingSymlinksInPath().standardizedFileURL.path
            )
            return pendingPath == outputPath
                || pendingPath.hasPrefix(outputPath + "/")
        }
        guard !shared, !pendingProtected else { return }
        let values = try? url.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )
        let sizeMatches = record.outputSize == nil
            || values?.fileSize.map(Int64.init) == record.outputSize
        if values?.isSymbolicLink != true,
           values?.isRegularFile == true,
           sizeMatches {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func remove(at offsets: IndexSet) {
        let targets = offsets.map { records[$0] }
        records.remove(atOffsets: offsets)
        for record in targets { deleteOutputFile(of: record) }
    }

    func remove(_ record: DecryptRecord) {
        // 快照记录可能已被删过：不在 store 里就不能再删同名文件，
        // 那可能是后来同名重建的新结果。删文件也要用现行记录的
        // outputFileName，快照的旧文件名可能已被同 id 新记录改掉，
        // 照快照删会删错文件、把现行结果留成孤儿。
        guard let current = records.first(where: { $0.id == record.id })
        else { return }
        records.removeAll { $0.id == record.id }
        deleteOutputFile(of: current)
    }

    /// 批量删：一次改数组只触发一次全量编码保存，不逐条 O(N^2)
    func removeMany(_ targets: [DecryptRecord]) {
        let ids = Set(targets.map { $0.id })
        let existing = records.filter { ids.contains($0.id) }
        guard !existing.isEmpty else { return }
        records.removeAll { ids.contains($0.id) }
        for record in existing { deleteOutputFile(of: record) }
    }

    private func deleteOutputFile(of record: DecryptRecord) {
        guard let name = record.outputFileName, let url = record.outputURL else { return }
        // 另一条记录还引用同一结果文件时不能删
        // APFS 大小写与 Unicode 规范化都不敏感，用统一去重键判同名
        let shared = records.contains { other in
            guard other.id != record.id,
                  let otherName = other.outputFileName else { return false }
            return normalizedFileNameKey(otherName) == normalizedFileNameKey(name)
        }
        // 正在等着入队的外部文件不能删：原地打开的结果文件排队
        // 期间（处理/选文件忙碌时）删这条记录，会把还没复制的
        // 源文件删掉，排队导入只能变成无法识别。清理存储对
        // pending 有同样的保护，删记录不能绕过。路径比对走与
        // 清理同一口径（解析符号链接 + lowercased/NFC）。
        let outputPath = normalizedFileNameKey(
            url.resolvingSymlinksInPath().standardizedFileURL.path
        )
        let pendingProtected = PendingOpenFile.urls.contains { pending in
            let pendingPath = normalizedFileNameKey(
                pending.resolvingSymlinksInPath().standardizedFileURL.path
            )
            return pendingPath == outputPath
                || pendingPath.hasPrefix(outputPath + "/")
        }
        // 正在导入复制的源文件同样不能删：原地打开结果文件时
        // pending 已被取走、复制在后台进行，pending 保护查不到，
        // 此时删记录会把源文件删在复制中途，导入只能变成无法
        // 识别。源文件清单不在本层，只能按 picking 闸门整段保留
        // （与 pending 保留同口径，文件之后可在存储清理里删掉）；
        // 清理存储对 picking 有同样的闸门，删记录不能绕过。
        // running 同理：重解密同一存档时新结果与旧记录同名同
        // 大小（大小核对拦不住），运行中删旧记录会把正在写/刚
        // 写完、记录还没落账的新结果删掉，任务随后报成功但
        // 文件已没；原地打开结果文件作源文件时也会删到源文件。
        // 清理存储对 running 有闸门，删记录不能绕过，整段保留。
        if !shared, !pendingProtected, !JobGate.picking, !JobGate.running {
            // 只删普通文件：同名目录/符号链接不是本记录的结果，绝不碰
            // （符号链接的 isRegularFile 会跟随目标，必须单独查）。
            // 大小与记录不符的同名文件是清理后重建的另一份
            // （新记录还没落账时共享检查也拦不住），不能顺带删掉；
            // 与记录详情分享入口同一口径。
            let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
            let sizeMatches = record.outputSize == nil
                || values?.fileSize.map(Int64.init) == record.outputSize
            if values?.isSymbolicLink != true,
               values?.isRegularFile == true,
               sizeMatches {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
