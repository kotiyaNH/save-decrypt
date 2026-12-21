import Foundation

/// 网易存档解密引擎。
///
/// 网易版在标准基岩版 LevelDB 文件（db/CURRENT、MANIFEST-*、*.ldb 等）
/// 前加了 4 字节魔数头 0x801D3001，正文用 8 字节密钥循环 XOR。
/// 默认密钥为 ASCII "88329851"；若默认密钥解不出 CURRENT，
/// 用已知明文 "MANIFEST" 反推该存档的自定义密钥。
/// 解密后去掉外层文件夹与网易的 config，重新打包为 .mcworld。
///
/// 大存档内存优化：只读中央目录元数据，逐文件提取/处理/写出，
/// 峰值内存约为最大单个文件，解密/加密的字节结果与旧版一致。
enum DecryptEngine {

    static let magic: [UInt8] = [0x80, 0x1D, 0x30, 0x01]
    /// 旧版加密头（AES CFB8，上游工具同样无法解密），检测到要明确报错。
    static let oldMagic: [UInt8] = [0x90, 0x1D, 0x30, 0x01]

    /// 结果文件持久保存目录，记录里可以再次保存 / 分享。
    static var outputDirectory: URL {
        let documents = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask
        )[0]
        return documents.appendingPathComponent("解密结果", isDirectory: true)
    }

    /// 待处理目录（选中的存档副本放这里）。
    static var stagingDirectory: URL {
        let documents = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask
        )[0]
        return documents.appendingPathComponent("待处理", isDirectory: true)
    }

    static let defaultKey: [UInt8] = Array("88329851".utf8)

    /// db/CURRENT 正常只有几十字节（指向 MANIFEST 的一行文本）。
    /// 超过 64KB 必然异常：完整提取反推密钥前先拦，超限明确报错，
    /// 不能让伪造的巨大 CURRENT 把内存吃掉或被当正常文件处理。
    static let maxCurrentSize = 64 * 1024

    enum EngineError: LocalizedError {
        case notWorldSave
        case unknownKey
        case oldEncryption
        case invalidKey
        case alreadyDecrypted
        case alreadyEncrypted
        case noEncryptableFiles
        case multipleWorlds
        case insufficientSpace
        case currentTooLarge
        case invalidCurrent
        case ancestorConflict

        var errorDescription: String? {
            switch self {
            case .notWorldSave:
                return "压缩包里没有找到 level.dat，这不是一个完整的世界存档。"
            case .unknownKey:
                return "无法识别这个存档的加密密钥，可能不是网易版存档，或格式已更新。"
            case .oldEncryption:
                return "检测到旧版加密（AES），这种存档目前无法解密。"
            case .invalidKey:
                return "密钥需要是 8 个字节（英文字符）或扫描出的 16 位十六进制，留空使用默认密钥。"
            case .alreadyDecrypted:
                return "这个存档已经是解密状态了，不需要再次解密。"
            case .alreadyEncrypted:
                return "这个存档已经是加密状态了，不需要再次加密。"
            case .noEncryptableFiles:
                return "这个存档里没有可加密的 db 数据库文件，无法加密。"
            case .multipleWorlds:
                return "压缩包里有多个同层级的世界存档，无法确定要处理哪一个，请拆开后逐个选择。"
            case .insufficientSpace:
                return "本机可用空间不足，无法写出结果文件，请先清理空间。"
            case .currentTooLarge:
                return "db/CURRENT 文件异常过大（超过 64KB），存档可能已损坏，无法可靠处理。"
            case .invalidCurrent:
                return "db/CURRENT 指向的 MANIFEST 不存在或内容不合法，存档可能已损坏，无法可靠处理。"
            case .ancestorConflict:
                return "压缩包里有文件与同名文件夹冲突的条目，无法可靠处理，请重新打包后再试。"
            }
        }
    }

    static func inspect(url: URL) throws -> PickedFile {
        let values = try url.resourceValues(
            forKeys: [.fileSizeKey, .nameKey, .isRegularFileKey, .isDirectoryKey]
        )
        // 只认普通文件：目录/符号链接不是存档，明确拒绝
        guard values.isRegularFile == true, values.isDirectory != true else {
            throw EngineError.notWorldSave
        }
        let size = Int64(values.fileSize ?? 0)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: 4) ?? Data()

        let kind: FileKind
        if head.starts(with: [0x50, 0x4B]) {
            kind = .zip
        } else if head.starts(with: [0x1F, 0x8B]) {
            kind = .gzip
        } else {
            kind = .unknown
        }

        return PickedFile(
            url: url,
            name: values.name ?? url.lastPathComponent,
            size: size,
            kind: kind
        )
    }

    // MARK: - 世界根目录定位

    /// 找到 level.dat 所在层，返回外层前缀（去掉后即世界根目录）。
    private static func worldPrefix(in metas: [ZipArchive.Meta]) throws -> String {
        // 按路径深度取最浅的 level.dat 为世界根，避免嵌套备份/子世界抢先匹配；
        // 同深度多个世界不能静默丢掉其余的，明确报错让用户拆开
        var best: String? = nil
        var bestDepth = Int.max
        var ambiguous = false
        var allPrefixes: [String] = []
        for meta in metas where meta.name.lowercased() == "level.dat"
            || meta.name.lowercased().hasSuffix("/level.dat") {
            let prefix = String(meta.name.dropLast("level.dat".count))
            allPrefixes.append(prefix)
            let depth = prefix.filter { $0 == "/" }.count
            if depth < bestDepth {
                best = prefix
                bestDepth = depth
                ambiguous = false
            } else if depth == bestDepth,
                      prefix.lowercased() != best?.lowercased() {
                // 只差大小写的前缀是同一个世界（worldMetas 按成分
                // 大小写不敏感匹配、level.dat 去重保留最后一条），
                // 不能误报多个世界
                ambiguous = true
            }
        }
        guard let best else { throw EngineError.notWorldSave }
        if ambiguous { throw EngineError.multipleWorlds }
        // 不同深度的第二个世界也不能静默丢弃（嵌套在所选世界内的备份除外）
        for other in allPrefixes where other != best {
            // 根目录世界（best 为空）时一级子文件夹世界不是嵌套备份：
            // 它会被整体带进结果且其 db 不解密，必须报错拆开
            if best.isEmpty {
                if other.filter({ $0 == "/" }).count <= 1 {
                    throw EngineError.multipleWorlds
                }
            } else if !other.lowercased().hasPrefix(best.lowercased()) {
                throw EngineError.multipleWorlds
            }
        }
        return best
    }

    /// 世界内的条目：(相对路径, 元数据)，保持中央目录顺序。
    private static func worldMetas(
        in metas: [ZipArchive.Meta],
        prefix: String,
        dropConfig: Bool
    ) throws -> [(relative: String, meta: ZipArchive.Meta)] {
        var result: [(relative: String, meta: ZipArchive.Meta)] = []
        // 按路径成分比对前缀：lowercased 可能改变字符数（如 İ），
        // 用字符串长度截取相对路径会截错位
        let prefixParts = prefix.split(separator: "/").map { $0.lowercased() }
        for meta in metas {
            let nameParts = meta.name.split(separator: "/").map(String.init)
            let prefixMatches = zip(nameParts, prefixParts).allSatisfy { pair in
                pair.0.lowercased() == pair.1
            }
            guard nameParts.count > prefixParts.count, prefixMatches else { continue }
            var relative = nameParts.dropFirst(prefixParts.count)
                .joined(separator: "/")
            if dropConfig && relative.lowercased() == "config" { continue }
            // 大小写规范化：DB/、db/Current、LEVEL.DAT 等写法统一成标准名，
            // 否则加密文件会漏检原样进结果包（静默损坏）
            var parts = relative.split(separator: "/").map(String.init)
            if parts.first?.lowercased() == "db" { parts[0] = "db" }
            if parts.count == 2, parts[0] == "db" {
                let lower = parts[1].lowercased()
                if lower == "current" {
                    parts[1] = "CURRENT"
                } else if lower == "lock" {
                    parts[1] = "LOCK"
                } else if lower.hasPrefix("manifest-") {
                    // CURRENT 里写的是大写 MANIFEST-，文件名小写时
                    // 大小写敏感的导入端找不到 MANIFEST，世界打不开
                    parts[1] = "MANIFEST-" + String(parts[1].dropFirst(9))
                } else if lower.hasSuffix(".ldb") || lower.hasSuffix(".sst")
                    || lower.hasSuffix(".log") {
                    // LevelDB 按小写扩展名认文件，大写扩展名会被忽略
                    parts[1] = String(parts[1].dropLast(4))
                        + lower.suffix(4)
                }
            }
            if parts.count == 1, parts[0].lowercased() == "level.dat" {
                parts[0] = "level.dat"
            }
            if parts.count == 1, parts[0].lowercased() == "level.dat_old" {
                parts[0] = "level.dat_old"
            }
            if parts.count == 1, parts[0].lowercased() == "levelname.txt" {
                parts[0] = "levelname.txt"
            }
            relative = parts.joined(separator: "/")
            result.append((relative: relative, meta: meta))
        }
        // 同一相对路径重复出现（合并打包、规范化后撞名等）时只保留最后一条，
        // 与常规解压覆盖顺序一致；否则写出的包里有重名条目，导入端选哪条
        // 不可控，可能选到旧的明文/密文副本把世界弄坏。
        // APFS 大小写与 Unicode 规范化都不敏感，只差大小写或 NFC/NFD
        // 写法的路径导入时会互相覆盖，按统一去重键去重
        let keyed = result.map {
            (key: normalizedFileNameKey($0.relative), item: $0)
        }
        var lastIndex: [String: Int] = [:]
        for (index, entry) in keyed.enumerated() {
            lastIndex[entry.key] = index
        }
        let deduped = keyed.enumerated()
            .filter { lastIndex[$0.element.key] == $0.offset }
            .map { $0.element }
        // 文件/目录祖先冲突（文件 db 与 db/CURRENT 并存）写出的包无法
        // 正常解压，导入端可能丢 CURRENT；冲突时丢弃祖先文件条目，
        // 保留更深的真实文件。
        // 按路径成分字典序排序后用栈扫一遍找祖先：祖先的成分是后代的
        // 前缀，排序后祖先紧挨其后代子树。不能把每条路径的全部祖先
        // 字符串塞进集合——单条几万成分的深路径（文件名上限内可构造）
        // 会让集合存下 O(深度^2) 字节，扫描时内存爆掉。
        var ancestorKeys: Set<String> = []
        var stack: [(key: String, parts: [Substring])] = []
        let sorted = deduped
            .map { (key: $0.key, parts: $0.key.split(separator: "/")) }
            .sorted { $0.parts.lexicographicallyPrecedes($1.parts) }
        for entry in sorted {
            while let top = stack.last,
                  !(entry.parts.count > top.parts.count
                    && entry.parts.starts(with: top.parts)) {
                stack.removeLast()
            }
            if let top = stack.last {
                ancestorKeys.insert(top.key)
            }
            stack.append(entry)
        }
        // 非空祖先文件被丢弃会静默丢数据（MANIFEST/.ldb 等），明确报错；
        // 只有空的祖先条目才允许丢弃
        for entry in deduped where ancestorKeys.contains(entry.key) {
            if entry.item.meta.uncompressedSize > 0 {
                throw EngineError.ancestorConflict
            }
        }
        let filtered = deduped
            .filter { !ancestorKeys.contains($0.key) }
            .map { $0.item }
        // level.dat 本身被祖先冲突丢弃（level.dat 与 level.dat/x 并存）
        // 时产出的包没有世界数据，明确报错而不是报成功给个坏包
        guard filtered.contains(where: { $0.relative == "level.dat" }) else {
            throw EngineError.notWorldSave
        }
        return filtered
    }

    private static func worldName(
        in world: [(relative: String, meta: ZipArchive.Meta)],
        sourceURL: URL
    ) -> String? {
        for item in world where item.relative == "levelname.txt" {
            guard item.meta.uncompressedSize <= 65536,
                  let data = try? ZipArchive.extract(item.meta, from: sourceURL),
                  let text = String(data: data, encoding: .utf8) else {
                return nil
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    private static func makeOutputURL(baseName: String, suffix: String, ext: String) throws -> URL {
        try FileManager.default.createDirectory(
            at: outputDirectory, withIntermediateDirectories: true
        )
        var output = outputDirectory
            .appendingPathComponent("\(baseName)_\(suffix).\(ext)")
        if FileManager.default.fileExists(atPath: output.path) {
            let stamp = UUID().uuidString.prefix(8)
            output = outputDirectory
                .appendingPathComponent("\(baseName)_\(suffix)_\(stamp).\(ext)")
        }
        return output
    }

    /// 改名到结果目录；同名被并发创建时换名重试，别整遍白跑。
    private static func moveToOutput(
        temp: URL, baseName: String, suffix: String, ext: String
    ) throws -> URL {
        var output = try makeOutputURL(baseName: baseName, suffix: suffix, ext: ext)
        for _ in 0..<5 {
            do {
                try FileManager.default.moveItem(at: temp, to: output)
                return output
            } catch {
                guard FileManager.default.fileExists(atPath: output.path) else {
                    throw error
                }
                output = outputDirectory.appendingPathComponent(
                    "\(baseName)_\(suffix)_\(UUID().uuidString.prefix(8)).\(ext)"
                )
            }
        }
        throw EngineError.insufficientSpace
    }

    /// 写出前按 stored 写出的精确总量预检：正文（outputSize 给出每条目
    /// 写出字节数，含魔数头增减）+ 每条目本地头 30 + 中央目录 46 +
    /// 两份文件名 + EOCD 22。总量达到 ZIP32 哨兵 0xFFFFFFFF 直接
    /// tooLarge，不能写到一半才在 Writer 里失败；同时预检可用空间。
    private static func checkOutputFits(
        for world: [(relative: String, meta: ZipArchive.Meta)],
        outputSize: (String, ZipArchive.Meta) -> Int64
    ) throws {
        try FileManager.default.createDirectory(
            at: outputDirectory, withIntermediateDirectories: true
        )
        guard world.count <= 0xFFFE else { throw ZipArchive.ZipError.tooLarge }
        var total: Int64 = 22
        for item in world {
            total += outputSize(item.relative, item.meta) + 76
                + Int64(item.relative.utf8.count) * 2
            guard total < 0xFFFF_FFFF else {
                throw ZipArchive.ZipError.tooLarge
            }
        }
        let values = try? outputDirectory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        )
        if let available = values?.volumeAvailableCapacityForImportantUsage,
           available < total + 16 * 1024 * 1024 {
            throw EngineError.insufficientSpace
        }
    }

    /// 任务开始时清扫结果目录里过期的 .tmp-*（崩溃/被杀留下的半成品）。
    /// 只删超过 24 小时的，避免误删并发任务正在写的临时文件。
    private static func sweepStaleTempOutputs() {
        try? FileManager.default.createDirectory(
            at: outputDirectory, withIntermediateDirectories: true
        )
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: outputDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-24 * 60 * 60)
        for entry in entries
        where entry.lastPathComponent.hasPrefix(".tmp-") {
            // 只删自家临时命名 .tmp-<UUID>：结果目录在 Documents
            // 下用户可见，用户自己放的 .tmp-* 文件不能误删
            guard UUID(
                uuidString: String(entry.lastPathComponent.dropFirst(5))
            ) != nil else { continue }
            let values = try? entry.resourceValues(
                forKeys: [.contentModificationDateKey, .isRegularFileKey]
            )
            // 只删普通文件：同名的目录 removeItem 会递归删掉里面
            // 全部内容，临时输出从来只是普通文件，不能误伤
            guard values?.isRegularFile == true,
                  let modified = values?.contentModificationDate,
                  modified < cutoff else { continue }
            try? FileManager.default.removeItem(at: entry)
        }
    }

    // MARK: - 解密（逐文件）

    static func decrypt(
        file: PickedFile,
        exportAsMcWorld: Bool,
        progress: @escaping @MainActor (String, Double) -> Void
    ) async throws -> URL {
        sweepStaleTempOutputs()
        await progress("正在读取存档…", 0.15)
        let metas = try ZipArchive.metadata(url: file.url)
        let prefix = try worldPrefix(in: metas)
        let world = try worldMetas(in: metas, prefix: prefix, dropConfig: true)

        // 第一遍：逐文件检查旧版加密、统计加密数、取 CURRENT 反推密钥。
        // 每次只提取一个文件，用完即释放。
        await progress("正在识别加密密钥…", 0.4)
        var encryptedCount = 0
        var encryptedNames: Set<String> = []
        var hasNonEmptyEncryptedPayload = false
        var currentData: Data? = nil
        for item in world {
            // 只认 db/ 直接子文件已知 LevelDB 名的魔数（.log 明文除外）：
            // db 外、嵌套、未知文件的明文前 4 字节恰好撞魔数不能被 XOR 损坏
            guard isMagicCheckedDbFile(item.relative) else { continue }
            let isCurrent = item.relative == "db/CURRENT"
            if isCurrent, item.meta.uncompressedSize > maxCurrentSize {
                throw EngineError.currentTooLarge
            }
            let data = try ZipArchive.extract(
                item.meta, from: file.url, maxBytes: isCurrent ? nil : magic.count
            )
            if data.count >= oldMagic.count,
               Array(data.prefix(oldMagic.count)) == oldMagic {
                throw EngineError.oldEncryption
            }
            if isEncrypted(data) {
                encryptedCount += 1
                encryptedNames.insert(item.relative)
                if item.meta.uncompressedSize > magic.count {
                    hasNonEmptyEncryptedPayload = true
                }
                if isCurrent {
                    currentData = data
                }
            }
        }
        if encryptedCount == 0 {
            throw EngineError.alreadyDecrypted
        }
        // 加密文件全是空正文（只有魔数头）时不需要真密钥，任意密钥往返都闭合，
        // 不能因 CURRENT 为空就报未知密钥（全空正文往返取舍保留，
        // 此情形不做下面的 CURRENT/MANIFEST 全文校验）
        let key = hasNonEmptyEncryptedPayload
            ? try resolveKey(currentData: currentData)
            : defaultKey
        if hasNonEmptyEncryptedPayload {
            // 解密后校验 CURRENT 全文、所指 MANIFEST 存在且解密后非空、
            // level.dat 非空；只验 MANIFEST- 前缀会让指向不存在/空
            // MANIFEST 的坏包报成功，导入端打不开
            guard let currentData else { throw EngineError.unknownKey }
            let plainCurrent = xor(
                currentData.dropFirst(magic.count), key: key
            )
            guard let manifestName = validatedManifestName(
                fromCurrent: plainCurrent
            ) else {
                throw EngineError.invalidCurrent
            }
            try validateWorldStructure(
                manifestName: manifestName, in: world
            ) { relative, meta in
                meta.uncompressedSize
                    - (encryptedNames.contains(relative) ? magic.count : 0)
            }
        } else {
            // 全空正文也要求 level.dat 非空，否则不是完整世界
            guard let levelDat = world.first(where: {
                $0.relative == "level.dat"
            }), levelDat.meta.uncompressedSize > 0 else {
                throw EngineError.notWorldSave
            }
        }

        let name = worldName(in: world, sourceURL: file.url)
        let baseName = sanitize(name)
            ?? sanitize(file.url.deletingPathExtension().lastPathComponent)
            ?? "存档"
        let ext = exportAsMcWorld ? "mcworld" : "zip"
        try checkOutputFits(for: world) { relative, meta in
            Int64(meta.uncompressedSize)
                - (encryptedNames.contains(relative) ? Int64(magic.count) : 0)
        }

        // 第二遍：逐文件解密并增量写出，先写临时文件，成功后改名。
        await progress("正在解密数据库…", 0.65)
        let tempOutput = outputDirectory
            .appendingPathComponent(".tmp-\(UUID().uuidString)")
        do {
            let writer = try ZipArchive.Writer(url: tempOutput)
            do {
                let total = max(world.count, 1)
                for (index, item) in world.enumerated() {
                    var data = try ZipArchive.extract(item.meta, from: file.url)
                    if encryptedNames.contains(item.relative),
                       isEncrypted(data) {
                        data.removeFirst(magic.count)
                        xorInPlace(&data, key: key)
                    }
                    try writer.add(name: item.relative, data: data)
                    if index % 20 == 0 {
                        let fraction = 0.65 + 0.3 * Double(index) / Double(total)
                        await progress("正在解密数据库…", fraction)
                    }
                }
                try writer.finish()
            } catch {
                writer.cancel()
                throw error
            }
            await progress("正在打包导出文件…", 0.95)
            return try moveToOutput(
                temp: tempOutput, baseName: baseName, suffix: "解密", ext: ext
            )
        } catch {
            try? FileManager.default.removeItem(at: tempOutput)
            throw error
        }
    }

    // MARK: - 扫描 / 密钥 / 加密（与上游 NeteaseMcDencrypter 功能对齐）

    struct ScanResult: Equatable {
        var encrypted = 0
        var oldEncrypted = 0
        var plain = 0
        /// 从 CURRENT 反推出的密钥（可打印时为文本，否则为十六进制）。
        var keyText: String? = nil
        /// 世界名（levelname.txt），没有则为 nil。
        var worldName: String? = nil
    }

    /// 扫描存档内文件加密情况，并尝试提取密钥与世界名。逐文件提取，不整包加载。
    static func scan(url: URL) throws -> ScanResult {
        let metas = try ZipArchive.metadata(url: url)
        let prefix = try worldPrefix(in: metas)
        let world = try worldMetas(in: metas, prefix: prefix, dropConfig: false)
        var result = ScanResult()
        var currentData: Data? = nil
        var manifestNames: [String] = []
        var manifestEffectiveSizes: [String: Int] = [:]
        var levelDatSize = 0
        for item in world {
            // 扫描计数与解密同范围：只认 db/ 直接子文件已知 LevelDB 名
            // 的魔数（.log 明文除外），其余一律按明文计
            let magicChecked = isMagicCheckedDbFile(item.relative)
            let isCurrent = item.relative == "db/CURRENT"
            if item.relative == "level.dat" {
                levelDatSize = item.meta.uncompressedSize
            }
            // CURRENT 超 64KB 异常：扫描只取魔数头计数、不完整提取，
            // 也不拿它反推密钥；真正处理时 decrypt/encrypt 会明确报错
            let currentUsable = isCurrent
                && item.meta.uncompressedSize <= maxCurrentSize
            let isLevelName = item.relative == "levelname.txt"
            // 只提取真正要用数据的条目（判魔数/CURRENT/世界名）：
            // 其余条目只计数，无谓提取会为一个大文件白白解压整份，
            // 损坏的非 db 文件也不该拦住密钥扫描（处理时再报错）
            let levelNameUsable = isLevelName
                && item.meta.uncompressedSize <= 65536
            let data: Data
            if magicChecked {
                // 只需魔数的文件只取头部；CURRENT 才完整提取（限尺寸）
                data = try ZipArchive.extract(
                    item.meta, from: url,
                    maxBytes: currentUsable ? nil : magic.count
                )
            } else if levelNameUsable {
                // 世界名只是展示信息：levelname 损坏/压缩方式不支持
                // 不能拦住密钥扫描（与其它非 db 文件同待遇），
                // 真正处理时完整提取会明确报错
                data = (try? ZipArchive.extract(item.meta, from: url))
                    ?? Data()
            } else {
                data = Data()
            }
            if magicChecked, isEncrypted(data) {
                result.encrypted += 1
                if currentUsable {
                    currentData = data
                }
            } else if magicChecked, data.count >= oldMagic.count,
                      Array(data.prefix(oldMagic.count)) == oldMagic {
                result.oldEncrypted += 1
            } else {
                result.plain += 1
            }
            if let directName = dbDirectName(item.relative),
               isManifestName(directName) {
                manifestNames.append(directName)
                manifestEffectiveSizes[directName] =
                    item.meta.uncompressedSize
                    - (isEncrypted(data) ? magic.count : 0)
            }
            if item.relative == "levelname.txt",
               item.meta.uncompressedSize <= 65536 {
                if let text = String(data: data, encoding: .utf8) {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    result.worldName = trimmed.isEmpty ? nil : trimmed
                }
            }
        }
        // 报告密钥与解密同标准：CURRENT 全文合法、所指 MANIFEST 存在
        // 且解密后非空、level.dat 非空，缺一不报告假密钥
        if let currentData, levelDatSize > 0 {
            // 用 MANIFEST 文件名反推完整密钥；多个 MANIFEST 时逐个试，
            // CURRENT 指向的那个才能通过循环重复校验。正文必须恰好是
            // 文件名加换行，多出的尾巴字节不能被忽略
            for manifestName in manifestNames
            where (manifestEffectiveSizes[manifestName] ?? 0) > 0 {
                let plain = Array((manifestName + "\n").utf8)
                let payload = Array(currentData.dropFirst(magic.count))
                if payload.count == plain.count, plain.count >= 8 {
                    let derived = zip(payload, plain).map { $0 ^ $1 }
                    let key = Array(derived[0..<8])
                    // 密钥是 8 字节循环的，超出部分必须与前 8 字节重复一致才可信
                    let repeats = derived.enumerated().allSatisfy { index, byte in
                        byte == key[index % 8]
                    }
                    if repeats {
                        result.keyText = keyDescription(key)
                        break
                    }
                }
            }
            // CURRENT 无尾换行等情形用已知明文反推兜底，同样做全文校验：
            // 解密结果恰好 MANIFEST-<数字> 加可选单换行、所指 MANIFEST
            // 存在且非空，才报告密钥（只验前缀会报告假密钥）
            if result.keyText == nil {
                let payload = Array(currentData.dropFirst(magic.count))
                if payload.count >= 10 {
                    let known = Array("MANIFEST".utf8)
                    let key = zip(payload.prefix(8), known).map { $0 ^ $1 }
                    let plainCurrent = xor(Data(payload), key: key)
                    if let manifestName = validatedManifestName(
                        fromCurrent: plainCurrent
                    ), (manifestEffectiveSizes[manifestName] ?? 0) > 0 {
                        result.keyText = keyDescription(key)
                    }
                }
            }
        }
        return result
    }

    static func keyDescription(_ key: [UInt8]) -> String {
        if key.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) {
            return String(bytes: key, encoding: .ascii) ?? ""
        }
        return key.map { String(format: "%02X", $0) }.joined()
    }

    // MARK: - 存档损坏检测（只读，不修改原文件）

    /// 逐项检测报告：解密页结果卡片直接渲染，结论分类驱动建议文案。
    struct IntegrityReport: Equatable {
        enum ItemStatus: Equatable {
            case passed
            case failed
            case warning
        }

        struct Item: Identifiable, Equatable {
            let id: String
            let title: String
            let status: ItemStatus
            let detail: String
        }

        enum Conclusion: Equatable {
            /// 结构完好且含网易加密，可解密。
            case intactEncrypted
            /// 结构完好且已是明文，无需解密。
            case plain
            /// 文件不完整：缺 EOCD / 中央目录或条目数据超出文件末尾。
            case truncated
            /// 不是 ZIP 存档包，或包里没有世界存档结构。
            case notArchive
            /// 包能打开但内容真损坏（CRC/结构/密钥对不上）。
            case corrupted
            /// 旧版 AES 加密，结构未必坏但无法解密。
            case oldEncryption
            /// 格式本身不支持（带密码/分卷/多世界/过大/压缩方式等），
            /// 需先处理再选，不是「损坏」。
            case unsupported

            var title: String {
                switch self {
                case .intactEncrypted: return "完好，可解密"
                case .plain: return "已是明文"
                case .truncated: return "文件不完整（截断）"
                case .notArchive: return "不是存档包"
                case .corrupted: return "真损坏"
                case .oldEncryption: return "旧版加密，无法解密"
                case .unsupported: return "格式不支持，需先处理"
                }
            }
        }

        let items: [Item]
        let conclusion: Conclusion
        /// 建议下一步（已含「只读检测、未修改原文件」说明）。
        let suggestion: String
        /// 中央目录文件条目数；没读到中央目录时为 nil。
        let entryCount: Int?
        /// 全部条目解压总大小；没读到中央目录时为 nil。
        let totalUncompressedSize: Int64?

        var hasWarning: Bool {
            items.contains { $0.status == .warning }
        }
    }

    private static func integrityItem(
        _ id: String, _ title: String,
        _ status: IntegrityReport.ItemStatus, _ detail: String
    ) -> IntegrityReport.Item {
        IntegrityReport.Item(
            id: id, title: title, status: status, detail: detail
        )
    }

    /// 只读检查存档是否损坏：逐项给结论，永不抛错、永不写文件。
    /// 复用 metadata/worldPrefix/worldMetas 与魔数、密钥判定，
    /// 口径与真正解密/加密一致；检测只是提前把问题说清楚，
    /// 不拦截处理（用户仍可点开始，引擎会再验一遍）。
    static func checkIntegrity(url: URL) -> IntegrityReport {
        typealias Item = IntegrityReport.Item
        let skipped = "未检测（前置检查未通过）"
        func report(
            pk: Item, eocd: Item, crc: Item, level: Item,
            current: Item, magicItem: Item, root: Item,
            conclusion: IntegrityReport.Conclusion,
            suggestion: String,
            entryCount: Int? = nil,
            totalUncompressedSize: Int64? = nil
        ) -> IntegrityReport {
            IntegrityReport(
                items: [pk, eocd, crc, level, current, magicItem, root],
                conclusion: conclusion,
                suggestion: suggestion,
                entryCount: entryCount,
                totalUncompressedSize: totalUncompressedSize
            )
        }
        func skippedItems(
            pk: Item, eocd: Item,
            conclusion: IntegrityReport.Conclusion,
            suggestion: String
        ) -> IntegrityReport {
            report(
                pk: pk, eocd: eocd,
                crc: integrityItem("crc", "条目 CRC / 大小", .warning, skipped),
                level: integrityItem("level", "level.dat", .warning, skipped),
                current: integrityItem(
                    "current", "db/CURRENT 与 MANIFEST", .warning, skipped
                ),
                magicItem: integrityItem(
                    "magic", "加密魔数", .warning, skipped
                ),
                root: integrityItem("root", "世界根定位", .warning, skipped),
                conclusion: conclusion, suggestion: suggestion
            )
        }
        let readOnlyNote = "检测只读，未修改原文件。"

        // 0) 普通文件 + 探针（文件头 / EOCD）
        let values = try? url.resourceValues(
            forKeys: [.isRegularFileKey, .isDirectoryKey]
        )
        guard values?.isRegularFile == true,
              values?.isDirectory != true else {
            return skippedItems(
                pk: integrityItem(
                    "pk", "文件头 PK", .failed, "选的不是普通文件"
                ),
                eocd: integrityItem(
                    "eocd", "EOCD 中央目录", .warning, skipped
                ),
                conclusion: .notArchive,
                suggestion: "请选择存档文件本身（.zip / .mcworld），"
                    + "不要选文件夹。" + readOnlyNote
            )
        }
        guard let probe = ZipArchive.probe(url: url) else {
            return skippedItems(
                pk: integrityItem(
                    "pk", "文件头 PK", .failed, "无法读取这个文件"
                ),
                eocd: integrityItem(
                    "eocd", "EOCD 中央目录", .warning, skipped
                ),
                conclusion: .corrupted,
                suggestion: "文件可能已被移动或删除，请重新选择存档。"
                    + readOnlyNote
            )
        }

        // 1) 文件头 PK
        let head = [UInt8](probe.head)
        let pkItem: Item
        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            pkItem = integrityItem(
                "pk", "文件头 PK", .passed, "PK 本地文件头签名正常"
            )
        } else if head.starts(with: [0x50, 0x4B, 0x05, 0x06]) {
            pkItem = integrityItem(
                "pk", "文件头 PK", .warning, "PK 空包签名，包里没有文件"
            )
        } else if head.starts(with: [0x50, 0x4B, 0x07, 0x08]) {
            pkItem = integrityItem(
                "pk", "文件头 PK", .warning, "PK 分卷签名，可能是分卷包"
            )
        } else if head.starts(with: [0x50, 0x4B]) {
            pkItem = integrityItem(
                "pk", "文件头 PK", .warning, "以 PK 开头但签名异常"
            )
        } else if head.starts(with: [0x1F, 0x8B]) {
            return skippedItems(
                pk: integrityItem(
                    "pk", "文件头 PK", .failed,
                    "文件头是 GZIP，不是 ZIP / .mcworld 包"
                ),
                eocd: integrityItem(
                    "eocd", "EOCD 中央目录", .warning, skipped
                ),
                conclusion: .notArchive,
                suggestion: "先解压这个 GZIP，选里面的 .zip / "
                    + ".mcworld 存档包。" + readOnlyNote
            )
        } else {
            let empty = probe.fileSize == 0
            return skippedItems(
                pk: integrityItem(
                    "pk", "文件头 PK", .failed,
                    empty ? "文件是 0 字节，内容为空"
                        : "文件头不是 PK（ZIP）签名"
                ),
                eocd: integrityItem(
                    "eocd", "EOCD 中央目录", .warning, skipped
                ),
                conclusion: empty ? .truncated : .notArchive,
                suggestion: empty
                    ? "文件像是没下载/复制完整（0 字节），请重新获取"
                        + "一份完整存档。" + readOnlyNote
                    : "这不是 ZIP / .mcworld 存档包，请确认选的是"
                        + "世界存档文件。" + readOnlyNote
            )
        }

        // 2) EOCD 中央目录完整
        guard let eocdOffset = probe.eocdOffset,
              let centralOffset = probe.centralOffset,
              let centralSize = probe.centralSize else {
            return skippedItems(
                pk: pkItem,
                eocd: integrityItem(
                    "eocd", "EOCD 中央目录", .failed,
                    "文件尾找不到中央目录（EOCD）"
                ),
                conclusion: .truncated,
                suggestion: "文件多半没下载/复制完整（尾部缺失），"
                    + "请重新获取一份完整存档，不要只改扩展名。"
                    + readOnlyNote
            )
        }
        if probe.isMultiDisk {
            return skippedItems(
                pk: pkItem,
                eocd: integrityItem(
                    "eocd", "EOCD 中央目录", .warning,
                    "中央目录在，但这是多磁盘分卷包"
                ),
                conclusion: .unsupported,
                suggestion: "请先合并分卷或重新打包成单个 .zip / "
                    + ".mcworld 再选。" + readOnlyNote
            )
        }
        if probe.isZip64Sentinel {
            return skippedItems(
                pk: pkItem,
                eocd: integrityItem(
                    "eocd", "EOCD 中央目录", .warning,
                    "条目数/尺寸达到 ZIP64 哨兵值，存档过大"
                ),
                conclusion: .unsupported,
                suggestion: "存档超过本工具支持的上限，请拆分或"
                    + "重新打包后再选。" + readOnlyNote
            )
        }
        if centralOffset + centralSize > eocdOffset {
            let beyondFile = Int64(centralOffset + centralSize)
                > probe.fileSize
            return skippedItems(
                pk: pkItem,
                eocd: integrityItem(
                    "eocd", "EOCD 中央目录", .failed,
                    beyondFile
                        ? "中央目录范围超出文件末尾"
                        : "中央目录范围与 EOCD 重叠，目录已损坏"
                ),
                conclusion: beyondFile ? .truncated : .corrupted,
                suggestion: beyondFile
                    ? "文件像是被截断了，请重新下载/复制一份完整存档。"
                        + readOnlyNote
                    : "中央目录已损坏，建议从游戏里重新导出存档，"
                        + "或换一份备份。" + readOnlyNote
            )
        }
        let metas: [ZipArchive.Meta]
        do {
            metas = try ZipArchive.metadata(url: url)
        } catch let error as ZipArchive.ZipError {
            let status: IntegrityReport.ItemStatus
            let conclusion: IntegrityReport.Conclusion
            let suggestion: String
            switch error {
            case .notZip:
                status = .failed
                conclusion = .corrupted
                suggestion = "中央目录条目对不上、已损坏，建议从游戏里"
                    + "重新导出存档，或换一份备份。" + readOnlyNote
            case .inflateFailed:
                status = .failed
                conclusion = .corrupted
                suggestion = "条目尺寸/偏移异常，包已损坏，建议重新"
                    + "导出存档或换一份备份。" + readOnlyNote
            case .tooLarge:
                status = .warning
                conclusion = .unsupported
                suggestion = "存档超过本工具支持的上限（4GB / 单文件"
                    + " 1GB / 文件数过多），请拆分后重试。" + readOnlyNote
            case .encryptedArchive:
                status = .warning
                conclusion = .unsupported
                suggestion = "压缩包本身带密码，请先解压或去掉密码"
                    + "重新打包再选。" + readOnlyNote
            case .unsupportedArchive:
                status = .warning
                conclusion = .unsupported
                suggestion = "请先合并分卷或重新打包成单个存档包再选。"
                    + readOnlyNote
            case .nonUTF8Name, .invalidEntryName, .unsupportedEntry:
                status = .warning
                conclusion = .unsupported
                suggestion = "包里有无法可靠读取的条目名/类型，请用"
                    + " UTF-8 文件名重新打包存档再选。" + readOnlyNote
            case .unsupportedCompression, .cannotCreateOutput:
                status = .warning
                conclusion = .unsupported
                suggestion = "包的压缩方式不受支持，请重新打包为"
                    + "普通 ZIP 再选。" + readOnlyNote
            }
            return skippedItems(
                pk: pkItem,
                eocd: integrityItem(
                    "eocd", "EOCD 中央目录", status,
                    error.localizedDescription
                ),
                conclusion: conclusion, suggestion: suggestion
            )
        } catch {
            return skippedItems(
                pk: pkItem,
                eocd: integrityItem(
                    "eocd", "EOCD 中央目录", .failed,
                    "读取中央目录失败：\(error.localizedDescription)"
                ),
                conclusion: .corrupted,
                suggestion: "请重新选择存档；仍失败请从游戏里重新"
                    + "导出。" + readOnlyNote
            )
        }
        let totalUncompressed = metas.reduce(Int64(0)) {
            $0 + Int64($1.uncompressedSize)
        }
        let totalCompressed = metas.reduce(Int64(0)) {
            $0 + Int64($1.compressedSize)
        }
        let eocdItem = integrityItem(
            "eocd", "EOCD 中央目录", .passed,
            "中央目录完整：声明 \(probe.declaredEntryCount ?? metas.count) 条，"
                + "文件条目 \(metas.count) 个"
        )
        let statsText = "共 \(metas.count) 个条目，解压总大小 "
            + ByteCountFormatter.string(
                fromByteCount: totalUncompressed, countStyle: .file
            )
            + "，压缩总大小 "
            + ByteCountFormatter.string(
                fromByteCount: totalCompressed, countStyle: .file
            )

        // 3) 条目本地头/范围（全部条目，便宜覆盖；CRC 见关键条目）
        let localCheck = ZipArchive.checkLocalHeaders(
            in: metas, url: url, fileSize: probe.fileSize
        )
        func crcItem(
            keyChecked: Int, keyCorrupt: [String],
            keyUnsupported: [String], magicFailure: String?
        ) -> Item {
            if let name = localCheck.truncatedEntryName {
                return integrityItem(
                    "crc", "条目 CRC / 大小", .failed,
                    "条目「\(name)」数据超出文件末尾，文件被截断；"
                        + statsText
                )
            }
            if !keyCorrupt.isEmpty {
                return integrityItem(
                    "crc", "条目 CRC / 大小", .failed,
                    "关键条目校验失败（CRC/大小对不上）："
                        + keyCorrupt.joined(separator: "、")
                        + "；" + statsText
                )
            }
            if let name = localCheck.mismatchedEntryName {
                return integrityItem(
                    "crc", "条目 CRC / 大小", .failed,
                    "条目「\(name)」本地头与中央目录对不上；" + statsText
                )
            }
            if let name = magicFailure {
                return integrityItem(
                    "crc", "条目 CRC / 大小", .failed,
                    "条目「\(name)」读不出头部，数据已损坏；" + statsText
                )
            }
            if !keyUnsupported.isEmpty {
                return integrityItem(
                    "crc", "条目 CRC / 大小", .warning,
                    "条目压缩方式不支持，未能校验 CRC："
                        + keyUnsupported.joined(separator: "、")
                        + "；" + statsText
                )
            }
            return integrityItem(
                "crc", "条目 CRC / 大小", .passed,
                keyChecked > 0
                    ? "关键条目 \(keyChecked) 个已读出校验 CRC/大小，"
                        + "其余条目已核对本地头与数据范围；" + statsText
                    : "全部条目已核对本地头与数据范围；" + statsText
            )
        }
        let localTruncated = localCheck.truncatedEntryName != nil
        let localMismatched = localCheck.mismatchedEntryName != nil

        // 4) 世界根定位
        let prefix: String
        do {
            prefix = try worldPrefix(in: metas)
        } catch EngineError.multipleWorlds {
            return report(
                pk: pkItem, eocd: eocdItem,
                crc: crcItem(
                    keyChecked: 0, keyCorrupt: [],
                    keyUnsupported: [], magicFailure: nil
                ),
                level: integrityItem(
                    "level", "level.dat", .warning,
                    "找到多个同层级 level.dat"
                ),
                current: integrityItem(
                    "current", "db/CURRENT 与 MANIFEST", .warning, skipped
                ),
                magicItem: integrityItem(
                    "magic", "加密魔数", .warning, skipped
                ),
                root: integrityItem(
                    "root", "世界根定位", .failed,
                    "包里有多个世界，无法确定处理哪一个"
                ),
                conclusion: localTruncated ? .truncated : .unsupported,
                suggestion: localTruncated
                    ? "文件像是被截断了，请重新获取一份完整存档。"
                        + readOnlyNote
                    : "请把多个世界拆开，逐个选择处理。" + readOnlyNote,
                entryCount: metas.count,
                totalUncompressedSize: totalUncompressed
            )
        } catch {
            return report(
                pk: pkItem, eocd: eocdItem,
                crc: crcItem(
                    keyChecked: 0, keyCorrupt: [],
                    keyUnsupported: [], magicFailure: nil
                ),
                level: integrityItem(
                    "level", "level.dat", .failed, "包里没有 level.dat"
                ),
                current: integrityItem(
                    "current", "db/CURRENT 与 MANIFEST", .warning, skipped
                ),
                magicItem: integrityItem(
                    "magic", "加密魔数", .warning, skipped
                ),
                root: integrityItem(
                    "root", "世界根定位", .failed,
                    "找不到 level.dat 所在的世界根"
                ),
                conclusion: localTruncated ? .truncated : .notArchive,
                suggestion: localTruncated
                    ? "文件像是被截断了，请重新获取一份完整存档。"
                        + readOnlyNote
                    : "这不是完整的世界存档包（可能是资源包/行为包），"
                        + "请确认选的是世界存档。" + readOnlyNote,
                entryCount: metas.count,
                totalUncompressedSize: totalUncompressed
            )
        }
        let world: [(relative: String, meta: ZipArchive.Meta)]
        do {
            world = try worldMetas(in: metas, prefix: prefix, dropConfig: false)
        } catch {
            return report(
                pk: pkItem, eocd: eocdItem,
                crc: crcItem(
                    keyChecked: 0, keyCorrupt: [],
                    keyUnsupported: [], magicFailure: nil
                ),
                level: integrityItem(
                    "level", "level.dat", .warning,
                    "世界条目冲突，未能完整校验"
                ),
                current: integrityItem(
                    "current", "db/CURRENT 与 MANIFEST", .warning, skipped
                ),
                magicItem: integrityItem(
                    "magic", "加密魔数", .warning, skipped
                ),
                root: integrityItem(
                    "root", "世界根定位", .warning,
                    prefix.isEmpty
                        ? "世界根在包根目录，但有文件/文件夹同名冲突条目"
                        : "世界根在「\(prefix)」下，但有文件/文件夹"
                            + "同名冲突条目"
                ),
                conclusion: localTruncated ? .truncated : .corrupted,
                suggestion: localTruncated
                    ? "文件像是被截断了，请重新获取一份完整存档。"
                        + readOnlyNote
                    : "包里有冲突条目，请重新打包存档后再选。"
                        + readOnlyNote,
                entryCount: metas.count,
                totalUncompressedSize: totalUncompressed
            )
        }
        let rootItem = integrityItem(
            "root", "世界根定位", .passed,
            prefix.isEmpty
                ? "世界根在包根目录"
                : "世界根在「\(prefix)」下"
        )

        // 5) 关键条目全文读出校验 CRC/大小（extract 内含 CRC 校验）
        var keyChecked = 0
        var keyCorrupt: [String] = []
        var keyUnsupported: [String] = []
        var currentData: Data? = nil
        for item in world {
            let direct = dbDirectName(item.relative)
            let isKey = item.relative == "level.dat"
                || item.relative == "levelname.txt"
                || item.relative == "db/LOCK"
                || (direct.map { isManifestName($0) } ?? false)
                || (item.relative == "db/CURRENT"
                    && item.meta.uncompressedSize <= maxCurrentSize)
            guard isKey else { continue }
            keyChecked += 1
            do {
                let data = try ZipArchive.extract(item.meta, from: url)
                if item.relative == "db/CURRENT" {
                    currentData = data
                }
            } catch ZipArchive.ZipError.unsupportedCompression(_) {
                keyUnsupported.append(item.relative)
            } catch {
                keyCorrupt.append(item.relative)
            }
        }

        // 6) 加密魔数识别（与扫描/解密同范围：db 直接子文件已知
        // LevelDB 名，.log 明文除外）
        var encryptedCount = 0
        var oldCount = 0
        var plainCount = 0
        var plainNonEmptyCount = 0
        var hasNonEmptyEncryptedPayload = false
        var magicFailure: String? = nil
        var manifestEncrypted: [String: Bool] = [:]
        var manifestSizes: [String: Int] = [:]
        var currentState = "missing" // missing/encrypted/old/plain
        for item in world {
            if let direct = dbDirectName(item.relative),
               isManifestName(direct) {
                manifestSizes[direct] = item.meta.uncompressedSize
            }
            guard isMagicCheckedDbFile(item.relative) else { continue }
            let headData: Data
            if item.relative == "db/CURRENT", let currentData {
                headData = currentData
            } else {
                do {
                    headData = try ZipArchive.extract(
                        item.meta, from: url, maxBytes: magic.count
                    )
                } catch ZipArchive.ZipError.unsupportedCompression(_) {
                    if !keyUnsupported.contains(item.relative) {
                        keyUnsupported.append(item.relative)
                    }
                    continue
                } catch {
                    if magicFailure == nil {
                        magicFailure = item.relative
                    }
                    continue
                }
            }
            let isOld = headData.count >= oldMagic.count
                && Array(headData.prefix(oldMagic.count)) == oldMagic
            let isEnc = isEncrypted(headData)
            if isEnc {
                encryptedCount += 1
                if item.meta.uncompressedSize > magic.count {
                    hasNonEmptyEncryptedPayload = true
                }
            } else if isOld {
                oldCount += 1
            } else {
                plainCount += 1
                if item.meta.uncompressedSize > 0 {
                    plainNonEmptyCount += 1
                }
            }
            if item.relative == "db/CURRENT" {
                currentState = isEnc ? "encrypted"
                    : (isOld ? "old" : "plain")
            }
            if let direct = dbDirectName(item.relative),
               isManifestName(direct) {
                manifestEncrypted[direct] = isEnc
            }
        }
        let magicCounts = "网易加密 \(encryptedCount) · 旧版加密 "
            + "\(oldCount) · 明文 \(plainCount)"
        let magicItem: Item
        if encryptedCount + oldCount + plainCount == 0 {
            magicItem = integrityItem(
                "magic", "加密魔数", .warning,
                "db 里没有可识别的数据库文件"
            )
        } else if oldCount > 0 {
            magicItem = integrityItem(
                "magic", "加密魔数", .warning,
                "含旧版 AES 加密魔数（0x901D3001）；" + magicCounts
            )
        } else if encryptedCount > 0, plainNonEmptyCount > 0 {
            magicItem = integrityItem(
                "magic", "加密魔数", .warning,
                "网易加密魔数（0x801D3001）与明文 db 文件混杂；"
                    + magicCounts
            )
        } else if encryptedCount > 0 {
            magicItem = integrityItem(
                "magic", "加密魔数", .passed,
                "网易加密魔数（0x801D3001）；" + magicCounts
            )
        } else {
            magicItem = integrityItem(
                "magic", "加密魔数", .passed,
                "无加密魔数，db 为明文；" + magicCounts
            )
        }

        // 7) level.dat 存在可读
        let levelDat = world.first { $0.relative == "level.dat" }
        let levelItem: Item
        var levelProblem: String? = nil
        if let levelDat {
            let sizeText = ByteCountFormatter.string(
                fromByteCount: Int64(levelDat.meta.uncompressedSize),
                countStyle: .file
            )
            if levelDat.meta.uncompressedSize == 0 {
                levelProblem = "level.dat 是空文件"
                levelItem = integrityItem(
                    "level", "level.dat", .failed, levelProblem!
                )
            } else if keyCorrupt.contains("level.dat") {
                levelProblem = "level.dat 读出校验失败（CRC/大小对不上）"
                levelItem = integrityItem(
                    "level", "level.dat", .failed, levelProblem!
                )
            } else if keyUnsupported.contains("level.dat") {
                levelItem = integrityItem(
                    "level", "level.dat", .warning,
                    "level.dat 存在（\(sizeText)），但压缩方式不支持，"
                        + "未能读出校验"
                )
            } else {
                levelItem = integrityItem(
                    "level", "level.dat", .passed,
                    "level.dat 存在且可读（\(sizeText)）"
                )
            }
        } else {
            levelProblem = "世界里缺少 level.dat"
            levelItem = integrityItem(
                "level", "level.dat", .failed, levelProblem!
            )
        }

        // 8) db/CURRENT 与 MANIFEST 存在且指向对得上
        let currentEntry = world.first { $0.relative == "db/CURRENT" }
        var currentProblems: [String] = []
        var pointedManifest: String? = nil
        if let currentEntry {
            if currentEntry.meta.uncompressedSize == 0 {
                currentProblems.append("db/CURRENT 是空文件")
            } else if currentEntry.meta.uncompressedSize > maxCurrentSize {
                currentProblems.append("db/CURRENT 异常过大（超过 64KB）")
            }
        } else {
            currentProblems.append("缺少 db/CURRENT")
        }
        if manifestSizes.isEmpty {
            currentProblems.append("缺少 db/MANIFEST-*")
        }
        // CURRENT/MANIFEST 全文读出校验失败（CRC 等）同样算这一项
        // 失败，不能因为文件「在」就报通过
        if keyCorrupt.contains("db/CURRENT") {
            currentProblems.append("db/CURRENT 读出校验失败（CRC/大小对不上）")
        }
        for name in keyCorrupt where name.hasPrefix("db/MANIFEST-") {
            currentProblems.append("\(name) 读出校验失败（CRC/大小对不上）")
        }
        // CURRENT 内容校验与解密同标准：明文直接验，加密先解密钥；
        // 全空正文加密（只有魔数头）不需要真密钥，与解密取舍一致。
        // 空/超大 CURRENT 已在上面报过，不再叠加内容不合法的重复问题
        if let currentEntry,
           currentEntry.meta.uncompressedSize > 0,
           currentEntry.meta.uncompressedSize <= maxCurrentSize {
            if currentState == "plain", let currentData {
                pointedManifest = validatedManifestName(
                    fromCurrent: currentData
                )
                if pointedManifest == nil {
                    currentProblems.append(
                        "db/CURRENT 内容不合法（不是指向 MANIFEST 的一行）"
                    )
                }
            } else if currentState == "encrypted", let currentData,
                      hasNonEmptyEncryptedPayload {
                do {
                    let key = try resolveKey(currentData: currentData)
                    let plainCurrent = xor(
                        currentData.dropFirst(magic.count), key: key
                    )
                    pointedManifest = validatedManifestName(
                        fromCurrent: plainCurrent
                    )
                    if pointedManifest == nil {
                        currentProblems.append(
                            "db/CURRENT 解密后内容不合法"
                        )
                    }
                } catch {
                    currentProblems.append(
                        "无法识别加密密钥（CURRENT 解不出 MANIFEST）"
                    )
                }
            }
        }
        // MANIFEST 全缺时上面已报，不再叠加「指向的不存在」
        if let pointedManifest, !manifestSizes.isEmpty {
            if let size = manifestSizes[pointedManifest] {
                let effective = size
                    - ((manifestEncrypted[pointedManifest] ?? false)
                        ? magic.count : 0)
                if effective <= 0 {
                    currentProblems.append(
                        "CURRENT 指向的 \(pointedManifest) 是空的"
                    )
                }
            } else {
                currentProblems.append(
                    "CURRENT 指向的 \(pointedManifest) 不存在"
                )
            }
        }
        let currentItem: Item
        if !currentProblems.isEmpty {
            currentItem = integrityItem(
                "current", "db/CURRENT 与 MANIFEST", .failed,
                currentProblems.joined(separator: "；")
            )
        } else if currentState == "old" {
            currentItem = integrityItem(
                "current", "db/CURRENT 与 MANIFEST", .warning,
                "CURRENT 与 MANIFEST 都在，但 CURRENT 是旧版加密，"
                    + "无法校验指向"
            )
        } else if let pointedManifest {
            currentItem = integrityItem(
                "current", "db/CURRENT 与 MANIFEST", .passed,
                "CURRENT 指向 \(pointedManifest)，MANIFEST 共 "
                    + "\(manifestSizes.count) 个"
            )
        } else if currentEntry != nil, currentData == nil {
            // 压缩方式不支持等原因读不出 CURRENT 全文：文件在，
            // 但内容没验过，不能报通过
            currentItem = integrityItem(
                "current", "db/CURRENT 与 MANIFEST", .warning,
                "CURRENT 与 MANIFEST 都在，但 CURRENT 未能读出校验内容"
            )
        } else {
            currentItem = integrityItem(
                "current", "db/CURRENT 与 MANIFEST", .passed,
                "CURRENT 与 MANIFEST 都在（共 \(manifestSizes.count) 个）"
            )
        }

        // 9) 结论判定：截断 > 真损坏 > 旧版加密 > 不支持 > 完好/明文
        let crc = crcItem(
            keyChecked: keyChecked, keyCorrupt: keyCorrupt,
            keyUnsupported: keyUnsupported, magicFailure: magicFailure
        )
        let conclusion: IntegrityReport.Conclusion
        let suggestion: String
        if localTruncated {
            conclusion = .truncated
            suggestion = "文件像是没下载/复制完整（条目数据缺失），"
                + "请重新获取一份完整存档，不要只改扩展名。"
                + readOnlyNote
        } else if !keyCorrupt.isEmpty || localMismatched
            || magicFailure != nil || levelProblem != nil
            || !currentProblems.isEmpty {
            conclusion = .corrupted
            let firstProblem = currentProblems.first ?? levelProblem
                ?? keyCorrupt.first.map { "关键条目「\($0)」校验失败" }
                ?? magicFailure.map { "条目「\($0)」读不出头部" }
                ?? "本地头与中央目录对不上"
            suggestion = "\(firstProblem)。建议从游戏里重新导出存档，"
                + "或换一份备份；继续处理大概率失败。" + readOnlyNote
        } else if oldCount > 0 {
            conclusion = .oldEncryption
            suggestion = "这是旧版 AES 加密，本工具无法解密；请用游戏"
                + "重新导出新版存档。" + readOnlyNote
        } else if !keyUnsupported.isEmpty {
            conclusion = .unsupported
            suggestion = "条目压缩方式不受支持，请重新打包为普通"
                + " ZIP（stored/deflate）再选。" + readOnlyNote
        } else if encryptedCount > 0 {
            conclusion = .intactEncrypted
            suggestion = (plainNonEmptyCount > 0
                ? "db 里加密与明文混杂，解密只处理加密文件；"
                : "")
                + "可以点开始解密，导入国际版前先备份原存档。"
                + readOnlyNote
        } else {
            conclusion = .plain
            suggestion = "无需解密，可直接导入国际版；要转回网易格式"
                + "请切到加密模式。" + readOnlyNote
        }
        return report(
            pk: pkItem, eocd: eocdItem, crc: crc, level: levelItem,
            current: currentItem, magicItem: magicItem, root: rootItem,
            conclusion: conclusion, suggestion: suggestion,
            entryCount: metas.count,
            totalUncompressedSize: totalUncompressed
        )
    }

    /// 把国际版存档加密回网易格式：db 里的 CURRENT / MANIFEST / *.ldb 加魔数头并 XOR。
    /// （样本验证：.log 在网易存档里是明文，所以不加密 .log，往返与原文件逐字节一致。）
    static func encrypt(
        file: PickedFile,
        keyText: String,
        progress: @escaping @MainActor (String, Double) -> Void
    ) async throws -> URL {
        let key = try parseKey(keyText)
        sweepStaleTempOutputs()

        await progress("正在读取存档…", 0.15)
        let metas = try ZipArchive.metadata(url: file.url)
        let prefix = try worldPrefix(in: metas)
        let world = try worldMetas(in: metas, prefix: prefix, dropConfig: false)

        // 第一遍：任一文件已加密/旧版加密都拦截（混合状态再加密会把存档弄废），
        // 同时确认有可加密文件。逐文件检查。
        var encryptableCount = 0
        var currentPlain: Data? = nil
        for item in world {
            if shouldEncrypt(item.relative) {
                encryptableCount += 1
            }
            // 已加密/旧版拦截只限 db/ 直接子文件已知 LevelDB 名
            // （.log 明文除外），嵌套/未知文件带魔数头不拦截、原样保留
            guard isMagicCheckedDbFile(item.relative) else { continue }
            let isCurrent = item.relative == "db/CURRENT"
            if isCurrent, item.meta.uncompressedSize > maxCurrentSize {
                throw EngineError.currentTooLarge
            }
            // 明文恰在单文件上限附近时加魔数头会越过上限，产出的包
            // 自家解密/扫描会被 metadata 拒为 tooLarge；加密前先拦，
            // 不能报成功给一个自己读不回的包
            if shouldEncrypt(item.relative),
               item.meta.uncompressedSize
                   > ZipArchive.maxUncompressedEntrySize - magic.count {
                throw ZipArchive.ZipError.tooLarge
            }
            let data = try ZipArchive.extract(
                item.meta, from: file.url,
                maxBytes: isCurrent ? nil : magic.count
            )
            if data.count >= oldMagic.count,
               Array(data.prefix(oldMagic.count)) == oldMagic {
                throw EngineError.oldEncryption
            }
            if isEncrypted(data) {
                throw EngineError.alreadyEncrypted
            }
            if isCurrent { currentPlain = data }
        }
        if encryptableCount == 0 {
            throw EngineError.noEncryptableFiles
        }
        // 没有合法 CURRENT（缺失/为空/全文不是 MANIFEST-<数字> 加可选
        // 单换行）就加密，产出的包自家解密会报未知密钥或反推出假密钥
        // 静默损坏，先拦。全串手工校验，不用正则 $（额外行终止符可绕过）
        guard let currentPlain,
              let manifestName = validatedManifestName(
                  fromCurrent: currentPlain
              ) else {
            throw EngineError.invalidCurrent
        }
        // 所指 MANIFEST 必须存在且非空、level.dat 非空
        try validateWorldStructure(
            manifestName: manifestName, in: world
        ) { _, meta in meta.uncompressedSize }

        let name = worldName(in: world, sourceURL: file.url)
        let baseName = sanitize(name)
            ?? sanitize(file.url.deletingPathExtension().lastPathComponent)
            ?? "存档"
        try checkOutputFits(for: world) { relative, meta in
            Int64(meta.uncompressedSize)
                + (shouldEncrypt(relative) ? Int64(magic.count) : 0)
        }

        await progress("正在加密数据库…", 0.55)
        let tempOutput = outputDirectory
            .appendingPathComponent(".tmp-\(UUID().uuidString)")
        do {
            let writer = try ZipArchive.Writer(url: tempOutput)
            do {
                let total = max(world.count, 1)
                for (index, item) in world.enumerated() {
                    var data = try ZipArchive.extract(item.meta, from: file.url)
                    if shouldEncrypt(item.relative), !isEncrypted(data) {
                        // 空文件也加魔数头，解密/加密往返才闭合；
                        // 头与正文分开写，避免拼接拷贝
                        xorInPlace(&data, key: key)
                        try writer.add(
                            name: item.relative, data: data, prefix: Data(magic)
                        )
                    } else {
                        try writer.add(name: item.relative, data: data)
                    }
                    if index % 20 == 0 {
                        let fraction = 0.55 + 0.4 * Double(index) / Double(total)
                        await progress("正在加密数据库…", fraction)
                    }
                }
                try writer.finish()
            } catch {
                writer.cancel()
                throw error
            }
            await progress("正在打包导出文件…", 0.95)
            return try moveToOutput(
                temp: tempOutput, baseName: baseName, suffix: "加密", ext: "zip"
            )
        } catch {
            try? FileManager.default.removeItem(at: tempOutput)
            throw error
        }
    }

    /// db/ 直接子文件的文件名；嵌套路径（db/sub/CURRENT 等）返回 nil。
    /// 解密 XOR、加密、扫描、已加密拦截都只处理直接子文件，
    /// 嵌套/未知文件原样保留，不能被魔数误判损坏。
    private static func dbDirectName(_ relativePath: String) -> String? {
        let parts = relativePath.split(separator: "/")
        guard parts.count == 2, parts[0] == "db" else { return nil }
        return String(parts[1])
    }

    /// MANIFEST-<数字> 才算 LevelDB 的 MANIFEST 名。
    private static func isManifestName(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard lower.hasPrefix("manifest-") else { return false }
        let digits = lower.dropFirst("manifest-".count)
        return !digits.isEmpty && digits.unicodeScalars.allSatisfy {
            $0.value >= 0x30 && $0.value <= 0x39
        }
    }

    /// 已知 LevelDB 文件名中需要判魔数/解密 XOR 的一类：
    /// CURRENT / MANIFEST-* / LOCK / *.ldb / *.sst。
    /// *.log 在网易存档里是明文（样本验证），不加密、不解密、不判魔数，
    /// 明文 log 前 4 字节恰好撞魔数也不能被 XOR 损坏或误报已加密。
    private static func isMagicCheckedDbFile(_ relativePath: String) -> Bool {
        guard let name = dbDirectName(relativePath) else { return false }
        let lower = name.lowercased()
        return lower == "current"
            || lower == "lock"
            || isManifestName(name)
            || (lower.hasSuffix(".ldb") && lower.count > 4)
            || (lower.hasSuffix(".sst") && lower.count > 4)
    }

    private static func shouldEncrypt(_ relativePath: String) -> Bool {
        guard let name = dbDirectName(relativePath) else { return false }
        let lower = name.lowercased()
        return lower == "current"
            || isManifestName(name)
            || (lower.hasSuffix(".ldb") && lower.count > 4)
            || (lower.hasSuffix(".sst") && lower.count > 4)
    }

    /// CURRENT 全文校验：恰好是 MANIFEST-<数字> 加可选的单个换行
    /// （\n 或 \r\n），全串锚定。不能用正则 $ 结尾——额外行终止符
    /// （\r、U+2028 等）能绕过 $ 让带垃圾尾巴的 CURRENT 蒙混过关。
    /// 合法时返回所指 MANIFEST 文件名，否则 nil。
    private static func validatedManifestName(
        fromCurrent data: Data
    ) -> String? {
        guard let text = String(bytes: data, encoding: .utf8) else {
            return nil
        }
        var body = text
        if body.hasSuffix("\r\n") {
            // "\r\n" 在 Swift 里是单个 Character（字形簇），
            // removeLast(2) 会连带删掉 MANIFEST 编号的最后一位
            body.removeLast()
        } else if body.hasSuffix("\n") {
            body.removeLast()
        }
        guard isManifestName(body), body.hasPrefix("MANIFEST-") else {
            return nil
        }
        return body
    }

    /// 校验 CURRENT 指向的 MANIFEST 在世界里存在且有效正文非空，
    /// 且 level.dat 非空。effectiveSize 给出条目处理后（解密去魔数头
    /// / 加密原样）的正文大小。任一不满足抛 invalidCurrent /
    /// notWorldSave，不能产出打不开的「成功」结果。
    private static func validateWorldStructure(
        manifestName: String,
        in world: [(relative: String, meta: ZipArchive.Meta)],
        effectiveSize: (String, ZipArchive.Meta) -> Int
    ) throws {
        let manifestKey = normalizedFileNameKey("db/" + manifestName)
        guard let manifest = world.first(where: {
            normalizedFileNameKey($0.relative) == manifestKey
        }), effectiveSize(manifest.relative, manifest.meta) > 0 else {
            throw EngineError.invalidCurrent
        }
        guard let levelDat = world.first(where: {
            $0.relative == "level.dat"
        }), levelDat.meta.uncompressedSize > 0 else {
            throw EngineError.notWorldSave
        }
    }

    /// 密钥解析：恰好 8 字节原样用（首尾空格也是密钥的一部分，不能 trim）；
    /// 扫描显示的 16 位十六进制可直接粘回；其余先 trim 再判。
    static func parseKey(_ keyText: String) throws -> [UInt8] {
        if keyText.utf8.count == 8 {
            return Array(keyText.utf8)
        }
        let trimmed = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return defaultKey
        }
        if trimmed.utf8.count == 8 {
            return Array(trimmed.utf8)
        }
        if trimmed.count == 16,
           trimmed.allSatisfy({ $0.isHexDigit }) {
            var bytes: [UInt8] = []
            var index = trimmed.startIndex
            while index < trimmed.endIndex {
                let next = trimmed.index(index, offsetBy: 2)
                guard let byte = UInt8(trimmed[index..<next], radix: 16) else {
                    throw EngineError.invalidKey
                }
                bytes.append(byte)
                index = next
            }
            return bytes
        }
        throw EngineError.invalidKey
    }

    static func isValidKeyText(_ keyText: String) -> Bool {
        (try? parseKey(keyText)) != nil
    }

    // MARK: - Key

    private static func isEncrypted(_ data: Data) -> Bool {
        data.count >= magic.count && Array(data.prefix(magic.count)) == magic
    }

    /// 直接改调用方的数据，不再拷贝一份（大 ldb 峰值就是一份文件大小）。
    private static func xorInPlace(_ data: inout Data, key: [UInt8]) {
        guard !key.isEmpty, !data.isEmpty else { return }
        data.withUnsafeMutableBytes { buffer in
            guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return }
            for index in 0..<buffer.count {
                base[index] ^= key[index % key.count]
            }
        }
    }

    private static func xor(_ data: Data, key: [UInt8]) -> Data {
        var result = Data(data)
        xorInPlace(&result, key: key)
        return result
    }

    private static func resolveKey(currentData: Data?) throws -> [UInt8] {
        // 有加密文件却拿不到加密的 CURRENT 时不能盲用默认密钥，
        // 自定义密钥存档会被 XOR 成垃圾还报成功
        guard let currentData, isEncrypted(currentData) else {
            throw EngineError.unknownKey
        }
        let payload = currentData.dropFirst(magic.count)
        let plain = xor(payload, key: defaultKey)
        if plain.starts(with: Array("MANIFEST-".utf8)) {
            return defaultKey
        }
        // 自定义密钥：CURRENT 明文必以 "MANIFEST" 开头，反推 8 字节密钥
        // 正文恰好 8 字节时反推校验恒真，任何内容都会得到假密钥并把
        // db 文件 XOR 成垃圾还报成功；至少 9 字节才可反推
        guard payload.count >= 9 else { throw EngineError.unknownKey }
        let known = Array("MANIFEST".utf8)
        let derived = zip(payload.prefix(8), known).map { $0 ^ $1 }
        let check = xor(payload, key: derived)
        guard check.starts(with: Array("MANIFEST-".utf8)) else {
            throw EngineError.unknownKey
        }
        return derived
    }

    private static func sanitize(_ name: String?) -> String? {
        guard let name, !name.isEmpty else { return nil }
        var invalid = CharacterSet(charactersIn: "/\\:*?\"<>|")
        invalid.formUnion(.controlCharacters)
        // 双向控制等 Cf 格式字符可伪造显示名/扩展名，剥离（保留 ZWJ/ZWNJ）
        let cf = CharacterSet(charactersIn:
            "\u{200B}\u{200E}\u{200F}"
            + "\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}"
            + "\u{2066}\u{2067}\u{2068}\u{2069}\u{FEFF}")
        invalid.formUnion(cf)
        var cleaned = name.components(separatedBy: invalid).joined(separator: "_")
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        // 按 UTF-8 字节截断并给后缀/UUID/扩展名留预算，文件名上限 255 字节
        while cleaned.utf8.count > 180 {
            cleaned.removeLast()
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return cleaned.isEmpty ? nil : cleaned
    }
}
