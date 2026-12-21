import Foundation
import Compression

/// 极简 ZIP 读写（系统框架，无第三方依赖）。
/// 读取支持 stored / deflate；写出使用 stored，兼容 .mcworld。
///
/// 大存档内存优化：先只读中央目录元数据，再逐条目提取、逐条目写出，
/// 峰值内存约为最大单个文件，而不是整个存档。
enum ZipArchive {

    /// 单条目解压尺寸上限（防 zip bomb 分配）。引擎加密加魔数头前
    /// 也按此上限预检，保证自家产出的包能被自家读回。
    static let maxUncompressedEntrySize = 1024 * 1024 * 1024

    /// 中央目录里的一条记录（不含文件内容）。
    struct Meta {
        let name: String
        /// 中央目录里的原始文件名（未规范化），提取时与本地头逐字节比对。
        let rawName: String
        let flags: UInt16
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localOffset: Int
        let crc: UInt32
    }

    enum ZipError: LocalizedError {
        case notZip
        case tooLarge
        case unsupportedCompression(UInt16)
        case inflateFailed
        case encryptedArchive
        case nonUTF8Name
        case invalidEntryName
        case unsupportedEntry
        case unsupportedArchive
        case cannotCreateOutput

        var errorDescription: String? {
            switch self {
            case .notZip: return "这个文件不是 ZIP / .mcworld 压缩包。"
            case .tooLarge: return "存档太大了（超过 4GB、单文件超过 1GB 或文件数过多），暂时不支持。"
            case .unsupportedCompression(let method):
                return "压缩包使用了不支持的压缩方式（\(method)）。"
            case .inflateFailed: return "压缩包解压失败，文件可能已损坏。"
            case .encryptedArchive: return "这个压缩包本身带密码，无法读取，请先解压再选择存档。"
            case .nonUTF8Name: return "压缩包里有非 UTF-8 编码的文件名，无法可靠读取，请重新打包存档。"
            case .invalidEntryName: return "压缩包里有无效的文件名，无法可靠打包，请重新打包存档。"
            case .unsupportedEntry: return "压缩包里有不支持的条目类型（如符号链接），无法可靠读取，请重新打包存档。"
            case .unsupportedArchive: return "这个压缩包是多磁盘分卷包，无法读取，请先合并或重新打包存档。"
            case .cannotCreateOutput: return "无法创建结果文件，请检查本机可用空间后重试。"
            }
        }
    }

    // MARK: - Metadata（只读中央目录，不加载文件内容）

    static func metadata(url: URL) throws -> [Meta] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let fileSize = try handle.seekToEnd()
        guard fileSize >= 22 else { throw ZipError.notZip }

        // 只读文件尾部找 EOCD（注释最长 64KB）
        let tailLength = Int(min(fileSize, 65_557))
        try handle.seek(toOffset: fileSize - UInt64(tailLength))
        guard let tail = try handle.read(upToCount: tailLength),
              tail.count == tailLength else {
            throw ZipError.notZip
        }
        let tailStart = Int(fileSize) - tailLength
        var eocdInTail: Int? = nil
        var index = tail.count - 22
        while index >= 0 {
            if readUInt32(tail, at: index) == 0x0605_4B50 {
                // 校验注释长度与剩余字节一致，避免注释里伪造的签名被误认
                let commentLength = Int(readUInt16(tail, at: index + 20))
                if index + 22 + commentLength == tail.count {
                    eocdInTail = index
                    break
                }
            }
            index -= 1
        }
        guard let eocdIndex = eocdInTail else { throw ZipError.notZip }
        _ = tailStart

        // 多磁盘包不支持，明确拒绝而不是按单盘误读
        guard readUInt16(tail, at: eocdIndex + 4) == 0,
              readUInt16(tail, at: eocdIndex + 6) == 0,
              readUInt16(tail, at: eocdIndex + 8) == readUInt16(tail, at: eocdIndex + 10)
        else { throw ZipError.unsupportedArchive }
        let count = Int(readUInt16(tail, at: eocdIndex + 10))
        let centralSize = Int(readUInt32(tail, at: eocdIndex + 12))
        let centralOffset = Int(readUInt32(tail, at: eocdIndex + 16))
        if count == 0xFFFF || centralSize == 0xFFFF_FFFF || centralOffset == 0xFFFF_FFFF {
            throw ZipError.tooLarge
        }
        // 中央目录必须落在 EOCD 之前且尺寸合理，伪造的超大 centralSize
        // 不能让 metadata 一次性分配几百 MB
        let eocdOffset = tailStart + eocdIndex
        guard centralOffset >= 0,
              centralOffset + centralSize <= eocdOffset else {
            throw ZipError.notZip
        }
        // 中央目录超限是「太大」不是「不是 ZIP」；空包（count 为 0）
        // 是合法 ZIP，返回空列表由引擎报「没有 level.dat」
        guard centralSize <= 64 * 1024 * 1024 else {
            throw ZipError.tooLarge
        }

        try handle.seek(toOffset: UInt64(centralOffset))
        guard let central = try handle.read(upToCount: centralSize),
              central.count == centralSize else {
            throw ZipError.notZip
        }

        var metas: [Meta] = []
        metas.reserveCapacity(count)
        // 长路径内存预算：路径字符串会在规范化、去重键、相对路径等阶段
        // 被多次拷贝，总字节/总成分/深度不设限时，几万条长路径能把
        // 内存放大到 GB 级。真实存档远低于这些上限，超限明确报错。
        var totalNameBytes = 0
        var totalComponents = 0
        var offset = 0
        for _ in 0..<count {
            guard offset + 46 <= central.count,
                  readUInt32(central, at: offset) == 0x0201_4B50 else {
                throw ZipError.notZip
            }
            let flags = readUInt16(central, at: offset + 8)
            // bit0 传统加密、bit6 强加密、bit13 掩码本地头都无法可靠读取
            if flags & 0x2041 != 0 { throw ZipError.encryptedArchive }
            let method = readUInt16(central, at: offset + 10)
            let compressedSize = Int(readUInt32(central, at: offset + 20))
            let uncompressedSize = Int(readUInt32(central, at: offset + 24))
            let nameLength = Int(readUInt16(central, at: offset + 28))
            let extraLength = Int(readUInt16(central, at: offset + 30))
            let commentLength = Int(readUInt16(central, at: offset + 32))
            let localOffset = Int(readUInt32(central, at: offset + 42))
            // 条目起始磁盘号非零是多磁盘包，单盘读取会读错位置，明确拒绝
            guard readUInt16(central, at: offset + 34) == 0 else {
                throw ZipError.unsupportedArchive
            }
            guard offset + 46 + nameLength + extraLength + commentLength <= central.count else { throw ZipError.notZip }
            // 路径预算在分配文件名 String 之前按中央目录原始字节计数
            totalNameBytes += nameLength
            guard totalNameBytes <= 8 * 1024 * 1024 else {
                throw ZipError.tooLarge
            }
            var separators = 0
            for position in (offset + 46)..<(offset + 46 + nameLength) {
                let byte = central[position]
                if byte == 0x2F || byte == 0x5C { separators += 1 }
            }
            guard separators + 1 <= 64 else { throw ZipError.invalidEntryName }
            totalComponents += separators + 1
            guard totalComponents <= 262_144 else { throw ZipError.tooLarge }
            if compressedSize == 0xFFFF_FFFF || uncompressedSize == 0xFFFF_FFFF
                || localOffset == 0xFFFF_FFFF {
                throw ZipError.tooLarge
            }
            // 伪造的超大尺寸不能让提取阶段去申请几 GB 内存
            if compressedSize > Int(fileSize) || localOffset >= Int(fileSize) {
                throw ZipError.inflateFailed
            }
            // 单文件解压尺寸设绝对上限，zip bomb 不能靠申请几 GB 内存杀进程
            if uncompressedSize > maxUncompressedEntrySize {
                throw ZipError.tooLarge
            }
            // 压缩尺寸远大于解压尺寸必然伪造（stored 必须相等，deflate
            // 最差也只膨胀约 0.03%+每块5字节），分配前先拦，防 3GB 读入
            if method == 0 && compressedSize != uncompressedSize {
                throw ZipError.inflateFailed
            }
            // 只管 deflate：不支持的方式 extract 读正文前就拒绝，
            // 在这里拦会把错误误报成解压失败，世界外条目也不该拦整包
            if method == 8
                && compressedSize > uncompressedSize + uncompressedSize / 20 + 1024 * 1024 {
                throw ZipError.inflateFailed
            }
            let crc = readUInt32(central, at: offset + 16)
            let nameData = central.subdata(
                in: (offset + 46)..<(offset + 46 + nameLength)
            )
            guard let rawName = String(data: nameData, encoding: .utf8) else {
                // 非 UTF-8 文件名无法可靠还原，明确报错而不是静默丢文件
                throw ZipError.nonUTF8Name
            }
            // Windows 工具打包可能用反斜杠分隔；不同工具还会写出 ./、//、a/../b
            // 这类非规范路径。统一规范化后再识别世界结构，否则 level.dat 与
            // db/CURRENT 路径写法不一致时，文件会被静默丢弃或漏检 CURRENT、
            // 误用默认密钥。目录条目（以 /、/.、/.. 结尾）仍跳过。
            // 文件名含控制字符或单成分超 255 字节，导入端可能截断/拒绝。
            // 成分长度必须在反斜杠规范化之后再验：按原始串只切 "/"，
            // db\CURRENT 这类名字会被当成一个成分误判超长或漏检。
            let slashName = rawName.replacingOccurrences(of: "\\", with: "/")
            if rawName.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
                // 分隔符与组合记号等并成一个字形簇（如 "level.dat/" 后跟 U+0301 组合记号）时，Swift 按 Character 切路径切不开，
                // 祖先冲突/世界结构识别与字节级解压看到的路径不一致，
                // 冲突条目能绕过检测写进结果包，明确拒绝
                || rawName.contains(where: { character in
                    character.unicodeScalars.contains(where: {
                        $0.value == 0x2F || $0.value == 0x5C
                    }) && character != "/" && character != "\\"
                })
                || slashName.split(separator: "/").contains(where: {
                    $0.utf8.count > 255
                        || ($0.hasSuffix(" ") || $0.hasSuffix("."))
                            && $0 != "." && $0 != ".."
                        || ($0.count == 2 && $0.hasSuffix(":"))
                }) {
                throw ZipError.invalidEntryName
            }
            // 目录条目不只看尾斜杠：external attrs 的 DOS 目录位 / Unix 类型位
            let externalAttrs = readUInt32(central, at: offset + 38)
            // external attrs 高位只在 Unix creator(3) 时是 Unix 权限/类型，
            // 其他打包工具写出的高位不能拿来判符号链接误报
            let creatorSystem = central[offset + 5]
            let unixType = creatorSystem == 3
                ? (externalAttrs >> 16) & 0o170000 : 0
            if unixType == 0o120000 { throw ZipError.unsupportedEntry }
            let attrDirectory = externalAttrs & 0x10 != 0 || unixType == 0o040000
            let isDirectory = slashName.hasSuffix("/")
                || slashName.hasSuffix("/.")
                || slashName.hasSuffix("/..")
                || slashName == "." || slashName == ".."
            // ".." 逃出根目录直接拒绝（与安卓 normalizePath 对齐），
            // 不能静默截断到根把越界条目当正常文件
            guard let name = normalizedPath(rawName) else {
                throw ZipError.invalidEntryName
            }
            offset += 46 + nameLength + extraLength + commentLength
            // 目录形条目（尾斜杠/./.. 或规范化后为空）带正文时不能静默丢弃，
            // 那是一份会被吞掉的文件内容，明确报错让用户重新打包
            if isDirectory || name.isEmpty {
                if uncompressedSize > 0 { throw ZipError.unsupportedEntry }
                continue
            }
            // 目录属性位可能被打包工具误标在文件上（含空文件如 db/LOCK），
            // 名字不是目录形的条目一律按文件保留，不能静默丢弃
            _ = attrDirectory // 误标目录位按文件保留，见上
            metas.append(Meta(
                name: name,
                rawName: rawName,
                flags: flags,
                method: method,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localOffset: localOffset,
                crc: crc
            ))
        }
        // 中央目录必须被条目恰好填满，多出的字节说明条目数被篡改/截断，
        // 不能静默漏文件产出「成功」结果
        guard offset == central.count else { throw ZipError.notZip }
        // 只有目录条目的包同样是合法 ZIP（metas 为空），
        // 由引擎按「没有 level.dat」报错，不能误报不是 ZIP
        return metas
    }

    // MARK: - 完整性检测探针（只读，不抛错）

    /// 损坏检测用的只读探针结果：metadata() 抛错时也能区分
    /// 「没有 EOCD（多半截断）」与「中央目录本身对不上（真损坏）」。
    struct Probe {
        let fileSize: Int64
        /// 文件头最多 4 字节（判 PK 签名用）。
        let head: Data
        /// EOCD 在文件中的偏移；找不到为 nil。
        let eocdOffset: Int?
        /// EOCD 声明的条目数 / 中央目录偏移 / 中央目录大小。
        let declaredEntryCount: Int?
        let centralOffset: Int?
        let centralSize: Int?
        let isMultiDisk: Bool
        /// 条目数/中央目录字段是 ZIP64 哨兵值（本应用不支持）。
        let isZip64Sentinel: Bool
    }

    /// 只读文件头与尾部 EOCD，不读条目正文、不修改文件。
    /// 打不开/读不到返回 nil，由调用方按无法读取报告。
    static func probe(url: URL) -> Probe? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        guard let fileSize = try? handle.seekToEnd() else { return nil }
        var head = Data()
        if fileSize > 0 {
            try? handle.seek(toOffset: 0)
            head = (try? handle.read(upToCount: 4)) ?? Data()
        }
        var eocdOffset: Int? = nil
        var declaredEntryCount: Int? = nil
        var centralOffset: Int? = nil
        var centralSize: Int? = nil
        var isMultiDisk = false
        var isZip64Sentinel = false
        if fileSize >= 22 {
            // 与 metadata 同口径：只读尾部、注释长度必须对得上，
            // 注释里伪造的 EOCD 签名不能被误认
            let tailLength = Int(min(fileSize, 65_557))
            try? handle.seek(toOffset: fileSize - UInt64(tailLength))
            if let tail = try? handle.read(upToCount: tailLength),
               tail.count == tailLength {
                var index = tail.count - 22
                while index >= 0 {
                    if readUInt32(tail, at: index) == 0x0605_4B50 {
                        let commentLength = Int(
                            readUInt16(tail, at: index + 20)
                        )
                        if index + 22 + commentLength == tail.count {
                            eocdOffset = Int(fileSize) - tailLength + index
                            declaredEntryCount = Int(
                                readUInt16(tail, at: index + 10)
                            )
                            centralSize = Int(
                                readUInt32(tail, at: index + 12)
                            )
                            centralOffset = Int(
                                readUInt32(tail, at: index + 16)
                            )
                            isMultiDisk =
                                readUInt16(tail, at: index + 4) != 0
                                || readUInt16(tail, at: index + 6) != 0
                                || readUInt16(tail, at: index + 8)
                                    != readUInt16(tail, at: index + 10)
                            isZip64Sentinel =
                                declaredEntryCount == 0xFFFF
                                || centralSize == 0xFFFF_FFFF
                                || centralOffset == 0xFFFF_FFFF
                            break
                        }
                    }
                    index -= 1
                }
            }
        }
        return Probe(
            fileSize: Int64(fileSize),
            head: head,
            eocdOffset: eocdOffset,
            declaredEntryCount: declaredEntryCount,
            centralOffset: centralOffset,
            centralSize: centralSize,
            isMultiDisk: isMultiDisk,
            isZip64Sentinel: isZip64Sentinel
        )
    }

    /// 全部条目的本地头核对结果（只读头与范围，不读正文）。
    struct LocalHeaderCheck {
        /// 本地头签名/flags/method/文件名与中央目录对不上的首个条目名。
        var mismatchedEntryName: String? = nil
        /// 本地头或正文范围超出文件末尾的首个条目名（截断迹象）。
        var truncatedEntryName: String? = nil
        var checkedCount = 0
    }

    /// 逐条目核对本地头与正文范围是否落在文件内：便宜地覆盖全部
    /// 条目（关键条目的 CRC 另由 extract 全文校验）。只读不修改。
    static func checkLocalHeaders(
        in metas: [Meta], url: URL, fileSize: Int64
    ) -> LocalHeaderCheck {
        var result = LocalHeaderCheck()
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            result.mismatchedEntryName = metas.first?.name
            return result
        }
        defer { try? handle.close() }
        for meta in metas {
            result.checkedCount += 1
            // 本地头本身都放不下：文件在条目处被截断
            guard Int64(meta.localOffset) + 30 <= fileSize else {
                if result.truncatedEntryName == nil {
                    result.truncatedEntryName = meta.name
                }
                continue
            }
            do {
                try handle.seek(toOffset: UInt64(meta.localOffset))
                guard let header = try handle.read(upToCount: 30),
                      header.count == 30 else {
                    if result.truncatedEntryName == nil {
                        result.truncatedEntryName = meta.name
                    }
                    continue
                }
                guard readUInt32(header, at: 0) == 0x0403_4B50,
                      readUInt16(header, at: 6) == meta.flags,
                      readUInt16(header, at: 8) == meta.method else {
                    if result.mismatchedEntryName == nil {
                        result.mismatchedEntryName = meta.name
                    }
                    continue
                }
                let nameLength = Int(readUInt16(header, at: 26))
                let extraLength = Int(readUInt16(header, at: 28))
                guard let localName = try handle.read(
                    upToCount: nameLength
                ), localName.count == nameLength else {
                    if result.truncatedEntryName == nil {
                        result.truncatedEntryName = meta.name
                    }
                    continue
                }
                guard localName == Data(meta.rawName.utf8) else {
                    if result.mismatchedEntryName == nil {
                        result.mismatchedEntryName = meta.name
                    }
                    continue
                }
                let dataStart = Int64(meta.localOffset) + 30
                    + Int64(nameLength) + Int64(extraLength)
                if dataStart + Int64(meta.compressedSize) > fileSize,
                   result.truncatedEntryName == nil {
                    result.truncatedEntryName = meta.name
                }
            } catch {
                if result.mismatchedEntryName == nil {
                    result.mismatchedEntryName = meta.name
                }
            }
        }
        return result
    }

    /// 逐条目提取单个文件内容（用完即释放）。
    /// maxBytes 非 nil 时只取前若干字节（判魔数用，不验 CRC）：
    /// stored 条目只读头部，deflate 流式解码到所需字节即停，
    /// 不为判 4 字节魔数把整个大文件解压进内存。
    static func extract(_ meta: Meta, from url: URL, maxBytes: Int? = nil) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(meta.localOffset))
        guard let localHeader = try handle.read(upToCount: 30),
              localHeader.count == 30,
              readUInt32(localHeader, at: 0) == 0x0403_4B50 else {
            throw ZipError.inflateFailed
        }
        // 本地头与中央目录不一致（method/flags/文件名）说明包被篡改或
        // 损坏：按中央目录的尺寸去读本地正文会读到别的文件，明确报错。
        // 本地 CRC/尺寸在 bit3 数据描述符下可以为零，不在此比对。
        guard readUInt16(localHeader, at: 6) == meta.flags,
              readUInt16(localHeader, at: 8) == meta.method else {
            throw ZipError.inflateFailed
        }
        let localNameLength = Int(readUInt16(localHeader, at: 26))
        let localExtraLength = Int(readUInt16(localHeader, at: 28))
        guard let localName = try handle.read(upToCount: localNameLength),
              localName.count == localNameLength,
              localName == Data(meta.rawName.utf8) else {
            throw ZipError.inflateFailed
        }
        // 不支持的压缩方式在读正文之前就拒绝：否则判魔数时也会把
        // 整个压缩正文（可达近 1GB）先读进内存再报错，峰值失控
        guard meta.method == 0 || meta.method == 8 else {
            throw ZipError.unsupportedCompression(meta.method)
        }
        let start = meta.localOffset + 30 + localNameLength + localExtraLength
        try handle.seek(toOffset: UInt64(start))
        let compressed: Data
        if let maxBytes, meta.method == 0, meta.compressedSize > maxBytes {
            guard let data = try handle.read(upToCount: maxBytes),
                  data.count == maxBytes else {
                throw ZipError.inflateFailed
            }
            return data
        }
        if let maxBytes, meta.method == 8,
           meta.uncompressedSize > maxBytes {
            // 只需头部：流式解码，凑够 maxBytes 即停。流尾损坏/CRC
            // 不在此验（与 stored 截断一致），完整提取时再验。
            if maxBytes == 0 { return Data() }
            return try inflateHead(
                handle: handle,
                compressedSize: meta.compressedSize,
                count: maxBytes
            )
        }
        if meta.compressedSize == 0 {
            compressed = Data()
        } else {
            guard let data = try handle.read(upToCount: meta.compressedSize),
                  data.count == meta.compressedSize else {
                throw ZipError.inflateFailed
            }
            compressed = data
        }
        let result: Data
        switch meta.method {
        case 0:
            guard compressed.count == meta.uncompressedSize else {
                throw ZipError.inflateFailed
            }
            result = compressed
        case 8:
            result = try inflate(compressed, expectedSize: meta.uncompressedSize)
        default:
            throw ZipError.unsupportedCompression(meta.method)
        }
        if let maxBytes, result.count > maxBytes {
            return Data(result.prefix(maxBytes))
        }
        // 中央目录 CRC 校验：损坏数据不能静默解密成「成功」结果
        // （maxBytes 截断时跳过；完整返回时必须验）
        guard ZipArchive.crc32(result) == meta.crc else {
            throw ZipError.inflateFailed
        }
        return result
    }

    private static func inflate(_ data: Data, expectedSize: Int) throws -> Data {
        if expectedSize == 0 {
            // 空文件的 deflate 流本身有几个字节，不能因压缩数据非空就报错；
            // 但要验证流里真没有正文，否则伪造尺寸能骗过魔数检查。
            // 压缩尺寸为零时没有字节能藏正文，按空文件接受（部分打包
            // 工具会这样写空条目）。
            if data.isEmpty { return Data() }
            try validateEmptyDeflate(data)
            return Data()
        }
        // deflate 最大压缩比约 1032:1，超出必然是伪造尺寸，先拦再分配
        guard !data.isEmpty, expectedSize <= data.count * 1032 + 1024 else {
            throw ZipError.inflateFailed
        }
        // 不能只用 compression_decode_buffer 看写出字节数：声明尺寸
        // 小于流实际正文时缓冲写满也返回声明尺寸，CRC 按截断前缀
        // 伪造就能把截断内容骗成完整文件（与空流校验同理），尾随
        // 垃圾也验不出来。改用 compression_stream 并多给 1 字节
        // 输出缓冲：只有状态 END、恰好写出声明尺寸、输入全部消费
        // 才算流与中央目录声明一致。
        var output = Data(count: expectedSize + 1)
        let status: compression_status = data.withUnsafeBytes { src in
            guard let srcBase = src.bindMemory(to: UInt8.self)
                .baseAddress else {
                return COMPRESSION_STATUS_ERROR
            }
            return output.withUnsafeMutableBytes {
                dst -> compression_status in
                guard let dstBase = dst.bindMemory(to: UInt8.self)
                    .baseAddress else {
                    return COMPRESSION_STATUS_ERROR
                }
                var stream = compression_stream(
                    dst_ptr: dstBase, dst_size: expectedSize + 1,
                    src_ptr: srcBase, src_size: data.count, state: nil
                )
                guard compression_stream_init(
                    &stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB
                ) == COMPRESSION_STATUS_OK else {
                    return COMPRESSION_STATUS_ERROR
                }
                defer { _ = compression_stream_destroy(&stream) }
                // 按 Apple 示例的顺序在 init 之后再设置源/目标，
                // 不依赖 init 是否保留结构体里预置的字段
                stream.dst_ptr = dstBase
                stream.dst_size = expectedSize + 1
                stream.src_ptr = srcBase
                stream.src_size = data.count
                while true {
                    let srcBefore = stream.src_size
                    let dstBefore = stream.dst_size
                    // 1 = COMPRESSION_STREAM_FINALIZE
                    let processStatus = compression_stream_process(
                        &stream, 1
                    )
                    if processStatus == COMPRESSION_STATUS_END {
                        let exact = stream.dst_size == 1
                            && stream.src_size == 0
                        return exact
                            ? processStatus : COMPRESSION_STATUS_ERROR
                    }
                    // OK 却既没消费输入也没产出输出，或输出已超过
                    // 声明尺寸（多给的 1 字节也被写满），一律失败；
                    // 每轮至少消费或产出 1 字节，循环必然终止
                    guard processStatus == COMPRESSION_STATUS_OK,
                          stream.dst_size > 0,
                          stream.src_size != srcBefore
                            || stream.dst_size != dstBefore else {
                        return COMPRESSION_STATUS_ERROR
                    }
                }
            }
        }
        guard status == COMPRESSION_STATUS_END else {
            throw ZipError.inflateFailed
        }
        output.removeLast()
        return output
    }

    /// 流式解码 deflate 头部 count 字节：压缩数据分块读入，
    /// 输出凑够即停，峰值内存与文件大小无关（判魔数专用）。
    /// 流在凑够之前结束/损坏/无进展一律 inflateFailed——中央目录
    /// 声明的解压尺寸大于 count，凑不够说明流与声明不一致。
    private static func inflateHead(
        handle: FileHandle, compressedSize: Int, count: Int
    ) throws -> Data {
        var output = [UInt8](repeating: 0, count: count)
        var produced = 0
        var remainingCompressed = compressedSize
        let dummy = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummy.deallocate() }
        var stream = compression_stream(
            dst_ptr: dummy, dst_size: 0,
            src_ptr: UnsafePointer(dummy), src_size: 0, state: nil
        )
        guard compression_stream_init(
            &stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB
        ) == COMPRESSION_STATUS_OK else {
            throw ZipError.inflateFailed
        }
        defer { _ = compression_stream_destroy(&stream) }
        while produced < count {
            guard remainingCompressed > 0 else {
                throw ZipError.inflateFailed
            }
            let chunkSize = min(64 * 1024, remainingCompressed)
            guard let chunk = try handle.read(upToCount: chunkSize),
                  chunk.count == chunkSize else {
                throw ZipError.inflateFailed
            }
            remainingCompressed -= chunkSize
            // 最后一块才 FINALIZE；凑够头部时可能还没喂完，属正常
            let flags: Int32 = remainingCompressed == 0 ? 1 : 0
            // process 必须在 src/dst 两个 withUnsafe 闭包内调用：
            // 指针只在闭包期间有效，逃逸出去再用是未定义行为
            let status: compression_status = chunk.withUnsafeBytes { src in
                guard let srcBase = src.bindMemory(to: UInt8.self)
                    .baseAddress else {
                    return COMPRESSION_STATUS_ERROR
                }
                stream.src_ptr = srcBase
                stream.src_size = chunk.count
                return output.withUnsafeMutableBufferPointer {
                    dst -> compression_status in
                    guard let dstBase = dst.baseAddress else {
                        return COMPRESSION_STATUS_ERROR
                    }
                    while stream.src_size > 0, produced < count {
                        stream.dst_ptr = dstBase.advanced(by: produced)
                        stream.dst_size = count - produced
                        let srcBefore = stream.src_size
                        let dstBefore = stream.dst_size
                        let processStatus = compression_stream_process(
                            &stream, flags
                        )
                        produced += dstBefore - stream.dst_size
                        if processStatus != COMPRESSION_STATUS_OK {
                            return processStatus
                        }
                        // OK 却既没消费输入也没产出输出，再循环也不会
                        // 有进展，明确失败而不是死循环
                        if stream.src_size == srcBefore,
                           stream.dst_size == dstBefore {
                            return COMPRESSION_STATUS_ERROR
                        }
                    }
                    return COMPRESSION_STATUS_OK
                }
            }
            // 闭包结束 chunk/output 缓冲指针即失效：把 stream 里的
            // src/dst 复位到 dummy，下一轮重赋值前与 destroy 时
            // 都不留悬垂指针
            stream.src_ptr = UnsafePointer(dummy)
            stream.src_size = 0
            stream.dst_ptr = dummy
            stream.dst_size = 0
            if produced >= count { break }
            // END/ERROR 都说明凑不够 count 字节，与声明尺寸矛盾
            guard status == COMPRESSION_STATUS_OK else {
                throw ZipError.inflateFailed
            }
        }
        return Data(output)
    }

    /// 验证 deflate 流是合法的空流：compression_decode_buffer 在输出
    /// 缓冲太小或流损坏时都返回 0，与真空流不可区分，伪造的
    /// uncompressed=0/crc=0 能把有正文/损坏的流骗成空文件。
    /// 改用 compression_stream：给 1 字节输出缓冲并 FINALIZE，只有
    /// 状态 END、零字节写出、输入全部消费才算真空流；有正文会写出
    /// 字节，损坏/截断会 ERROR 或未到 END，尾随垃圾会剩未消费输入。
    private static func validateEmptyDeflate(_ data: Data) throws {
        var probe: UInt8 = 0
        let status: compression_status = data.withUnsafeBytes { src in
            guard let srcBase = src.bindMemory(to: UInt8.self).baseAddress else {
                return COMPRESSION_STATUS_ERROR
            }
            return withUnsafeMutablePointer(to: &probe) { dstBase in
                var stream = compression_stream(
                    dst_ptr: dstBase, dst_size: 1,
                    src_ptr: srcBase, src_size: data.count, state: nil
                )
                guard compression_stream_init(
                    &stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB
                ) == COMPRESSION_STATUS_OK else {
                    return COMPRESSION_STATUS_ERROR
                }
                defer { _ = compression_stream_destroy(&stream) }
                // 按 Apple 示例的顺序在 init 之后再设置源/目标，
                // 不依赖 init 是否保留结构体里预置的字段
                stream.dst_ptr = dstBase
                stream.dst_size = 1
                stream.src_ptr = srcBase
                stream.src_size = data.count
                // 循环调用 process 直到 END：合法空流可以由大量空
                // stored block 组成（压缩尺寸可达 metadata 允许的
                // 1MB），一次调用未必消费完全部输入，只调一次会
                // 把这种合法空文件误判为损坏（与 inflate 同理）
                while true {
                    let srcBefore = stream.src_size
                    let dstBefore = stream.dst_size
                    // 1 = COMPRESSION_STREAM_FINALIZE
                    let processStatus = compression_stream_process(
                        &stream, 1
                    )
                    if processStatus == COMPRESSION_STATUS_END {
                        let exact = stream.dst_size == 1
                            && stream.src_size == 0
                        return exact
                            ? processStatus : COMPRESSION_STATUS_ERROR
                    }
                    // OK 却写出了字节（非空流）、或既没消费输入
                    // 也没产出（无进展），一律失败；每轮至少消费
                    // 1 字节输入，循环必然终止
                    guard processStatus == COMPRESSION_STATUS_OK,
                          stream.dst_size == 1,
                          stream.src_size != srcBefore
                            || stream.dst_size != dstBefore else {
                        return COMPRESSION_STATUS_ERROR
                    }
                }
            }
        }
        guard status == COMPRESSION_STATUS_END else {
            throw ZipError.inflateFailed
        }
    }

    // MARK: - Incremental write（逐条目写出）

    /// 增量 ZIP 写入器：add 一条写一条，最后 finish 写中央目录。
    final class Writer {
        private let handle: FileHandle
        private var centralRecords: [Data] = []
        private var offset: UInt64 = 0
        private(set) var entryCount = 0
        private var usedNames: Set<String> = []
        private var finished = false
        private var failed = false

        init(url: URL) throws {
            // createFile 失败（目录不存在/空间不足）必须明确报错，
            // 不能忽略返回值再靠后续打开句柄含糊失败
            guard FileManager.default.createFile(
                atPath: url.path, contents: nil
            ) else {
                throw ZipError.cannotCreateOutput
            }
            handle = try FileHandle(forWritingTo: url)
        }

        /// prefix 是写在正文前的小头部（如加密魔数），分开写避免拼接拷贝。
        func add(name: String, data: Data, prefix: Data = Data()) throws {
            guard !finished, !failed else { throw ZipError.invalidEntryName }
            guard entryCount < 0xFFFE, // 0xFFFF 是 ZIP64 哨兵，条目数不能达到
                  prefix.count + data.count < 0xFFFF_FFFF,
                  offset < 0xFFFF_FFFF else {
                throw ZipError.tooLarge
            }
            // 防目录穿越并与读取端用同一套规范化（含反斜杠分隔），
            // 保证写出的路径与识别世界结构时看到的路径一致
            guard let safeName = ZipArchive.normalizedPath(name),
                  !safeName.isEmpty,
                  !usedNames.contains(normalizedFileNameKey(safeName)) else {
                throw ZipError.invalidEntryName
            }
            let nameData = Data(safeName.utf8)
            guard nameData.count <= 0xFFFF,
                  offset + UInt64(30 + nameData.count + prefix.count + data.count) < 0xFFFF_FFFF else {
                throw ZipError.tooLarge
            }
            let crc = ZipArchive.crc32(prefix, data)
            let size = UInt32(prefix.count + data.count)
            let localOffset = UInt32(offset)

            var header = Data()
            header.appendUInt32(0x0403_4B50)
            header.appendUInt16(20)          // version needed
            header.appendUInt16(0x0800)      // UTF-8 flag
            header.appendUInt16(0)           // stored
            header.appendUInt16(0)           // mod time
            header.appendUInt16(0x21)        // mod date 1980-01-01
            header.appendUInt32(crc)
            header.appendUInt32(size)
            header.appendUInt32(size)
            header.appendUInt16(UInt16(nameData.count))
            header.appendUInt16(0)
            header.append(nameData)
            do {
                try handle.write(contentsOf: header)
                if !prefix.isEmpty {
                    try handle.write(contentsOf: prefix)
                }
                if !data.isEmpty {
                    try handle.write(contentsOf: data)
                }
            } catch {
                // 部分写入后 offset/中央目录与文件位置失步，后续 add/finish
                // 必须一律失败，不能产出损坏 zip
                failed = true
                throw error
            }
            offset += UInt64(header.count + prefix.count + data.count)
            usedNames.insert(normalizedFileNameKey(safeName))

            var central = Data()
            central.appendUInt32(0x0201_4B50)
            central.appendUInt16(20)
            central.appendUInt16(20)
            central.appendUInt16(0x0800)
            central.appendUInt16(0)
            central.appendUInt16(0)
            central.appendUInt16(0x21)
            central.appendUInt32(crc)
            central.appendUInt32(size)
            central.appendUInt32(size)
            central.appendUInt16(UInt16(nameData.count))
            central.appendUInt16(0)       // extra
            central.appendUInt16(0)       // comment
            central.appendUInt16(0)       // disk
            central.appendUInt16(0)       // internal attrs
            central.appendUInt32(0)       // external attrs
            central.appendUInt32(localOffset)
            central.append(nameData)
            centralRecords.append(central)
            entryCount += 1
        }

        func finish() throws {
            guard !finished, !failed else { throw ZipError.invalidEntryName }
            let centralOffset = offset
            let totalCentral = centralRecords.reduce(UInt64(0)) { $0 + UInt64($1.count) }
            // 含 EOCD 22 字节的总长也不能达到 ZIP32 哨兵，
            // 与引擎写前预计算的口径一致（Writer 自身闭合）
            guard centralOffset < 0xFFFF_FFFF, totalCentral < 0xFFFF_FFFF,
                  centralOffset + totalCentral + 22 < 0xFFFF_FFFF else {
                failed = true
                throw ZipError.tooLarge
            }
            var centralSize: UInt64 = 0
            do {
                for record in centralRecords {
                    try handle.write(contentsOf: record)
                    centralSize += UInt64(record.count)
                }
                var end = Data()
                end.appendUInt32(0x0605_4B50)
                end.appendUInt16(0)
                end.appendUInt16(0)
                end.appendUInt16(UInt16(entryCount))
                end.appendUInt16(UInt16(entryCount))
                end.appendUInt32(UInt32(centralSize))
                end.appendUInt32(UInt32(centralOffset))
                end.appendUInt16(0)
                try handle.write(contentsOf: end)
                try handle.close()
            } catch {
                // 写中央目录/EOCD 失败后文件已损坏，标记 failed 阻止
                // 再次 finish/add 把坏包当成功；finished 只在全部
                // 写出并关闭成功后才置位
                failed = true
                try? handle.close()
                throw error
            }
            finished = true
        }

        func cancel() {
            if !finished { failed = true }
            try? handle.close()
        }
    }

    // MARK: - Helpers

    /// 路径规范化：反斜杠转正斜杠，去掉空成分与 "."，".." 词法上消去
    /// 上一级；".." 逃出根目录返回 nil 由调用方拒绝（与安卓对齐），
    /// 不能静默截断到根。规范路径原样返回。
    fileprivate static func normalizedPath(_ raw: String) -> String? {
        var parts: [String] = []
        for part in raw.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/") {
            if part == "." {
                continue
            } else if part == ".." {
                if parts.isEmpty { return nil }
                parts.removeLast()
            } else {
                parts.append(String(part))
            }
        }
        return parts.joined(separator: "/")
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    static func crc32(_ parts: Data...) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for part in parts {
            for byte in part {
                crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
