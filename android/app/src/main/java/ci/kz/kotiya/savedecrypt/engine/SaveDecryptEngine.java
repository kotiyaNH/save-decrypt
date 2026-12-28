package ci.kz.kotiya.savedecrypt.engine;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.text.Normalizer;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.Files;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.zip.CRC32;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;

/**
 * 网易存档解密引擎（安卓版，与 iOS v0.6.28 同逻辑）。
 *
 * 网易版在标准基岩版 LevelDB 文件（db/CURRENT、MANIFEST-*、*.ldb、*.sst、LOCK）
 * 前加 4 字节魔数头 0x801D3001，正文用 8 字节密钥循环 XOR。
 * 默认密钥 ASCII "88329851"；解不出 CURRENT 时用已知明文 "MANIFEST" 反推自定义密钥。
 * 解密去掉外层文件夹与网易 config，重新打包为 .mcworld（根目录布局）。
 * 旧版加密头 0x901D3001（AES）只识别报错，不解密。
 *
 * 大存档逐文件流式处理，峰值内存约为缓冲区大小，不整包载入。
 */
public final class SaveDecryptEngine {

    public static final byte[] MAGIC = {(byte) 0x80, 0x1D, 0x30, 0x01};
    public static final byte[] OLD_MAGIC = {(byte) 0x90, 0x1D, 0x30, 0x01};
    public static final byte[] DEFAULT_KEY = "88329851".getBytes(StandardCharsets.US_ASCII);

    static final long MAX_ENTRY_SIZE = 1024L * 1024 * 1024;      // 单文件 1GB
    static final long MAX_TOTAL_SIZE = 4L * 1024 * 1024 * 1024;  // 总量 4GB
    static final int MAX_ENTRIES = 65534;
    static final int MAX_CURRENT_SIZE = 64 * 1024;
    private static final int BUFFER = 128 * 1024;

    public enum Mode { DECRYPT, ENCRYPT }

    public interface Progress {
        void onProgress(String stage, double fraction);
    }

    public static final class EngineException extends IOException {
        public EngineException(String message) { super(message); }
    }

    public static final class Scan {
        public String worldName;
        public int encrypted;
        public int oldEncrypted;
        public int plain;
        public int totalFiles;
        public String keyText;
        public boolean hasDb;
        public boolean currentEncrypted;
        public int encryptable;
    }

    public static final class Result {
        public File output;
        public String worldName;
        public int encryptedCount;
        public String keyText;
    }

    private SaveDecryptEngine() {}

    // ---------- 条目元数据 ----------

    private static final class Meta {
        ZipEntry entry;
        String name;       // 规范化后的完整路径
        long size;
    }

    private static final class WorldItem {
        String relative;
        Meta meta;
    }

    private static List<Meta> readMetas(ZipFile zip) throws IOException {
        List<Meta> metas = new ArrayList<>();
        long totalSize = 0;
        long totalNameBytes = 0;
        int totalEntries = 0;
        Enumeration<? extends ZipEntry> entries = zip.entries();
        while (entries.hasMoreElements()) {
            ZipEntry entry = entries.nextElement();
            // 目录条目也计数：只数文件时海量目录条目能绕过上限
            totalEntries++;
            if (totalEntries > MAX_ENTRIES) {
                throw new EngineException("存档太大了（文件数过多），暂时不支持。");
            }
            String raw = entry.getName();
            totalNameBytes += raw.getBytes(StandardCharsets.UTF_8).length;
            if (totalNameBytes > 8L * 1024 * 1024) {
                throw new EngineException("存档太大了（文件名总量异常），暂时不支持。");
            }
            for (int i = 0; i < raw.length(); i++) {
                char c = raw.charAt(i);
                if (c < 0x20 || c == 0x7F) {
                    throw new EngineException("压缩包里有无效的文件名，无法可靠打包，请重新打包存档。");
                }
            }
            String normalized = normalizePath(raw);
            long size = entry.getSize();
            if (size < 0) {
                throw new EngineException("压缩包里有大小未知的条目，无法可靠处理，请重新打包存档。");
            }
            if (entry.isDirectory() || normalized.isEmpty()) {
                if (size > 0) {
                    throw new EngineException("压缩包里有不支持的条目类型，无法可靠读取，请重新打包存档。");
                }
                continue;
            }
            String[] parts = normalized.split("/");
            if (parts.length > 64) {
                throw new EngineException("压缩包里有无效的文件名（路径太深），请重新打包存档。");
            }
            for (String part : parts) {
                if (part.getBytes(StandardCharsets.UTF_8).length > 255) {
                    throw new EngineException("压缩包里有无效的文件名（单段太长），请重新打包存档。");
                }
                // 尾随空格/点、冒号在 Windows/导入端会被截断或拒绝，
                // 与 iOS 校验对齐（控制符已在上面整名检查）
                if (part.endsWith(" ") || part.endsWith(".")
                        || part.contains(":")) {
                    throw new EngineException("压缩包里有无效的文件名，无法可靠打包，请重新打包存档。");
                }
            }
            if (size > MAX_ENTRY_SIZE) {
                throw new EngineException("存档太大了（单文件超过 1GB），暂时不支持。");
            }
            if (size > 0) {
                totalSize += size;
                if (totalSize > MAX_TOTAL_SIZE) {
                    throw new EngineException("存档太大了（超过 4GB），暂时不支持。");
                }
            }
            Meta meta = new Meta();
            meta.entry = entry;
            meta.name = normalized;
            meta.size = size;
            metas.add(meta);
        }
        return metas;
    }

    /** 反斜杠转正斜杠，去空段与 "."，".." 词法消去，逃出根目录直接拒绝（防路径穿越）。 */
    static String normalizePath(String raw) throws EngineException {
        String slash = raw.replace('\\', '/');
        List<String> out = new ArrayList<>();
        for (String part : slash.split("/")) {
            if (part.isEmpty() || part.equals(".")) continue;
            if (part.equals("..")) {
                if (out.isEmpty()) {
                    throw new EngineException("压缩包里有越界路径（..），无法可靠处理，请重新打包存档。");
                }
                out.remove(out.size() - 1);
                continue;
            }
            out.add(part);
        }
        return String.join("/", out);
    }

    // ---------- 世界根目录定位 ----------

    private static String worldPrefix(List<Meta> metas) throws EngineException {
        String best = null;
        int bestDepth = Integer.MAX_VALUE;
        boolean ambiguous = false;
        List<String> all = new ArrayList<>();
        for (Meta meta : metas) {
            String lower = meta.name.toLowerCase(Locale.ROOT);
            if (lower.equals("level.dat") || lower.endsWith("/level.dat")) {
                String prefix = meta.name.substring(0, meta.name.length() - "level.dat".length());
                all.add(prefix);
                int depth = countChar(prefix, '/');
                if (depth < bestDepth) {
                    best = prefix;
                    bestDepth = depth;
                    ambiguous = false;
                } else if (depth == bestDepth && best != null
                        && !prefix.equals(best)) {
                    ambiguous = true;
                }
            }
        }
        if (best == null) {
            throw new EngineException("压缩包里没有找到 level.dat，这不是一个完整的世界存档。");
        }
        if (ambiguous) {
            throw new EngineException("压缩包里有多个同层级的世界存档，无法确定要处理哪一个，请拆开后逐个选择。");
        }
        for (String other : all) {
            if (other.equals(best)) continue;
            if (best.isEmpty()) {
                if (countChar(other, '/') <= 1) {
                    throw new EngineException("压缩包里有多个世界存档，请拆开后逐个选择。");
                }
            } else if (!other.toLowerCase(Locale.ROOT)
                    .startsWith(best.toLowerCase(Locale.ROOT))) {
                throw new EngineException("压缩包里有多个世界存档，请拆开后逐个选择。");
            }
        }
        return best;
    }

    private static int countChar(String s, char c) {
        int n = 0;
        for (int i = 0; i < s.length(); i++) if (s.charAt(i) == c) n++;
        return n;
    }

    private static List<WorldItem> worldItems(List<Meta> metas, String prefix,
                                              boolean dropConfig) throws EngineException {
        String[] prefixParts = prefix.isEmpty()
                ? new String[0] : prefix.replaceAll("/$", "").split("/");
        List<WorldItem> result = new ArrayList<>();
        for (Meta meta : metas) {
            String[] nameParts = meta.name.split("/");
            if (nameParts.length <= prefixParts.length) continue;
            boolean matches = true;
            for (int i = 0; i < prefixParts.length; i++) {
                if (!nameParts[i].equalsIgnoreCase(prefixParts[i])) {
                    matches = false;
                    break;
                }
            }
            if (!matches) continue;
            StringBuilder rel = new StringBuilder();
            for (int i = prefixParts.length; i < nameParts.length; i++) {
                if (rel.length() > 0) rel.append('/');
                rel.append(nameParts[i]);
            }
            String relative = rel.toString();
            if (dropConfig && relative.equalsIgnoreCase("config")) continue;
            relative = canonicalize(relative);
            WorldItem item = new WorldItem();
            item.relative = relative;
            item.meta = meta;
            result.add(item);
        }
        // 同路径重复只保留最后一条（大小写/NFC 规范化后撞名同理）
        Map<String, Integer> lastIndex = new HashMap<>();
        for (int i = 0; i < result.size(); i++) {
            lastIndex.put(normalizedKey(result.get(i).relative), i);
        }
        List<WorldItem> deduped = new ArrayList<>();
        for (int i = 0; i < result.size(); i++) {
            if (lastIndex.get(normalizedKey(result.get(i).relative)) == i) {
                deduped.add(result.get(i));
            }
        }
        // 文件/目录祖先冲突：非空祖先文件丢弃会静默丢数据，明确报错。
        // 按路径段排序后用栈扫一遍：后代紧跟祖先，栈顶是当前路径
        // 的祖先时标记它有后代。按整串字典序不行（"a-" 会插在
        // "a" 与 "a/b" 之间），必须逐段比较、短路径在前。
        List<String> sortedKeys = new ArrayList<>();
        for (WorldItem item : deduped) sortedKeys.add(normalizedKey(item.relative));
        sortedKeys.sort((a, b) -> {
            String[] pa = a.split("/");
            String[] pb = b.split("/");
            int n = Math.min(pa.length, pb.length);
            for (int i = 0; i < n; i++) {
                int c = pa[i].compareTo(pb[i]);
                if (c != 0) return c;
            }
            return Integer.compare(pa.length, pb.length);
        });
        Set<String> ancestors = new HashSet<>();
        Deque<String> stack = new ArrayDeque<>();
        for (String key : sortedKeys) {
            while (!stack.isEmpty()
                    && !key.startsWith(stack.peek() + "/")) {
                stack.pop();
            }
            if (!stack.isEmpty()) ancestors.add(stack.peek());
            stack.push(key);
        }
        List<WorldItem> filtered = new ArrayList<>();
        for (WorldItem item : deduped) {
            String key = normalizedKey(item.relative);
            boolean hasDescendant = ancestors.contains(key);
            if (hasDescendant) {
                if (item.meta.size > 0) {
                    throw new EngineException("压缩包里有文件与同名文件夹冲突的条目，无法可靠处理，请重新打包后再试。");
                }
                continue;
            }
            filtered.add(item);
        }
        boolean hasLevelDat = false;
        for (WorldItem item : filtered) {
            if (item.relative.equals("level.dat")) hasLevelDat = true;
        }
        if (!hasLevelDat) {
            throw new EngineException("压缩包里没有找到 level.dat，这不是一个完整的世界存档。");
        }
        return filtered;
    }

    private static String canonicalize(String relative) {
        String[] parts = relative.split("/");
        if (parts[0].equalsIgnoreCase("db")) parts[0] = "db";
        if (parts.length == 2 && parts[0].equals("db")) {
            String lower = parts[1].toLowerCase(Locale.ROOT);
            if (lower.equals("current")) {
                parts[1] = "CURRENT";
            } else if (lower.equals("lock")) {
                parts[1] = "LOCK";
            } else if (lower.startsWith("manifest-")) {
                parts[1] = "MANIFEST-" + parts[1].substring(9);
            } else if (lower.endsWith(".ldb") || lower.endsWith(".sst")
                    || lower.endsWith(".log")) {
                parts[1] = parts[1].substring(0, parts[1].length() - 4)
                        + lower.substring(lower.length() - 4);
            }
        }
        if (parts.length == 1) {
            String lower = parts[0].toLowerCase(Locale.ROOT);
            if (lower.equals("level.dat")) parts[0] = "level.dat";
            else if (lower.equals("level.dat_old")) parts[0] = "level.dat_old";
            else if (lower.equals("levelname.txt")) parts[0] = "levelname.txt";
        }
        return String.join("/", parts);
    }

    private static String normalizedKey(String path) {
        return Normalizer.normalize(path, Normalizer.Form.NFC)
                .toLowerCase(Locale.ROOT);
    }

    // ---------- 文件名分类 ----------

    private static String dbDirectName(String relative) {
        String[] parts = relative.split("/");
        if (parts.length != 2 || !parts[0].equals("db")) return null;
        return parts[1];
    }

    private static boolean isManifestName(String name) {
        String lower = name.toLowerCase(Locale.ROOT);
        if (!lower.startsWith("manifest-")) return false;
        String digits = lower.substring("manifest-".length());
        if (digits.isEmpty()) return false;
        for (int i = 0; i < digits.length(); i++) {
            char c = digits.charAt(i);
            if (c < '0' || c > '9') return false;
        }
        return true;
    }

    /** 判魔数/解密范围：CURRENT / MANIFEST-* / LOCK / *.ldb / *.sst（.log 明文除外）。 */
    private static boolean isMagicChecked(String relative) {
        String name = dbDirectName(relative);
        if (name == null) return false;
        String lower = name.toLowerCase(Locale.ROOT);
        return lower.equals("current") || lower.equals("lock")
                || isManifestName(name)
                || (lower.endsWith(".ldb") && lower.length() > 4)
                || (lower.endsWith(".sst") && lower.length() > 4);
    }

    /** 加密范围：CURRENT / MANIFEST-* / *.ldb / *.sst（不含 LOCK/.log，与样本一致）。 */
    private static boolean shouldEncrypt(String relative) {
        String name = dbDirectName(relative);
        if (name == null) return false;
        String lower = name.toLowerCase(Locale.ROOT);
        return lower.equals("current") || isManifestName(name)
                || (lower.endsWith(".ldb") && lower.length() > 4)
                || (lower.endsWith(".sst") && lower.length() > 4);
    }

    // ---------- 读取小文件/头部 ----------

    private static byte[] readUpTo(ZipFile zip, Meta meta, int maxBytes) throws IOException {
        try (InputStream in = new BufferedInputStream(zip.getInputStream(meta.entry))) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            long total = 0;
            int n;
            while ((n = in.read(buf)) > 0) {
                total += n;
                if (total > MAX_ENTRY_SIZE) {
                    throw new EngineException("存档太大了（单文件超过 1GB），暂时不支持。");
                }
                int take = (int) Math.min(n, (long) maxBytes - out.size());
                if (take > 0) out.write(buf, 0, take);
                if (out.size() >= maxBytes) break;
            }
            return out.toByteArray();
        }
    }

    private static boolean startsWith(byte[] data, byte[] prefix) {
        if (data.length < prefix.length) return false;
        for (int i = 0; i < prefix.length; i++) {
            if (data[i] != prefix[i]) return false;
        }
        return true;
    }

    private static byte[] xorCopy(byte[] data, int offset, byte[] key) {
        byte[] out = new byte[data.length - offset];
        for (int i = 0; i < out.length; i++) {
            out[i] = (byte) (data[offset + i] ^ key[i % key.length]);
        }
        return out;
    }

    // ---------- 密钥 ----------

    public static byte[] parseKey(String keyText) throws EngineException {
        if (keyText == null) return DEFAULT_KEY.clone();
        byte[] raw = keyText.getBytes(StandardCharsets.UTF_8);
        if (raw.length == 8) return raw;
        String trimmed = keyText.trim();
        if (trimmed.isEmpty()) return DEFAULT_KEY.clone();
        byte[] trimmedBytes = trimmed.getBytes(StandardCharsets.UTF_8);
        if (trimmedBytes.length == 8) return trimmedBytes;
        if (trimmed.length() == 16 && isHex(trimmed)) {
            byte[] bytes = new byte[8];
            for (int i = 0; i < 8; i++) {
                bytes[i] = (byte) Integer.parseInt(trimmed.substring(i * 2, i * 2 + 2), 16);
            }
            return bytes;
        }
        throw new EngineException("密钥需要是 8 个字节（英文字符）或扫描出的 16 位十六进制，留空使用默认密钥。");
    }

    private static boolean isHex(String s) {
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            boolean ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')
                    || (c >= 'A' && c <= 'F');
            if (!ok) return false;
        }
        return true;
    }

    public static String keyDescription(byte[] key) {
        boolean printable = true;
        for (byte b : key) {
            if (b < 0x20 || b >= 0x7F) printable = false;
        }
        if (printable) return new String(key, StandardCharsets.US_ASCII);
        StringBuilder sb = new StringBuilder();
        for (byte b : key) sb.append(String.format(Locale.ROOT, "%02X", b));
        return sb.toString();
    }

    private static byte[] resolveKey(byte[] currentData) throws EngineException {
        if (currentData == null || !startsWith(currentData, MAGIC)) {
            throw new EngineException("无法识别这个存档的加密密钥，可能不是网易版存档，或格式已更新。");
        }
        byte[] plain = xorCopy(currentData, MAGIC.length, DEFAULT_KEY);
        if (startsWith(plain, "MANIFEST-".getBytes(StandardCharsets.US_ASCII))) {
            return DEFAULT_KEY.clone();
        }
        int payload = currentData.length - MAGIC.length;
        if (payload < 9) {
            throw new EngineException("无法识别这个存档的加密密钥，可能不是网易版存档，或格式已更新。");
        }
        byte[] known = "MANIFEST".getBytes(StandardCharsets.US_ASCII);
        byte[] derived = new byte[8];
        for (int i = 0; i < 8; i++) {
            derived[i] = (byte) (currentData[MAGIC.length + i] ^ known[i]);
        }
        byte[] check = xorCopy(currentData, MAGIC.length, derived);
        if (!startsWith(check, "MANIFEST-".getBytes(StandardCharsets.US_ASCII))) {
            throw new EngineException("无法识别这个存档的加密密钥，可能不是网易版存档，或格式已更新。");
        }
        return derived;
    }

    /** CURRENT 全文恰好 MANIFEST-<数字> 加可选单个换行时返回所指 MANIFEST 名。 */
    private static String validatedManifestName(byte[] data) {
        String text = new String(data, StandardCharsets.UTF_8);
        String body = text;
        if (body.endsWith("\r\n")) body = body.substring(0, body.length() - 2);
        else if (body.endsWith("\n")) body = body.substring(0, body.length() - 1);
        if (isManifestName(body) && body.startsWith("MANIFEST-")) return body;
        return null;
    }

    private static void validateStructure(List<WorldItem> world, String manifestName,
                                          Set<String> encryptedNames) throws EngineException {
        boolean manifestOk = false;
        boolean levelDatOk = false;
        for (WorldItem item : world) {
            if (normalizedKey(item.relative)
                    .equals(normalizedKey("db/" + manifestName))) {
                long effective = item.meta.size
                        - (encryptedNames.contains(item.relative) ? MAGIC.length : 0);
                if (effective > 0) manifestOk = true;
            }
            if (item.relative.equals("level.dat") && item.meta.size > 0) {
                levelDatOk = true;
            }
        }
        if (!manifestOk) {
            throw new EngineException("db/CURRENT 指向的 MANIFEST 不存在或内容不合法，存档可能已损坏，无法可靠处理。");
        }
        if (!levelDatOk) {
            throw new EngineException("压缩包里没有找到 level.dat，这不是一个完整的世界存档。");
        }
    }

    private static String worldName(ZipFile zip, List<WorldItem> world) {
        for (WorldItem item : world) {
            if (item.relative.equals("levelname.txt") && item.meta.size <= 65536) {
                try {
                    byte[] data = readUpTo(zip, item.meta, 65536);
                    String text = new String(data, StandardCharsets.UTF_8).trim();
                    return text.isEmpty() ? null : text;
                } catch (IOException e) {
                    return null;
                }
            }
        }
        return null;
    }

    // ---------- 完整性检测（只读，不修改原文件，不改变解密/加密算法） ----------

    public enum CheckStatus { PASS, WARN, FAIL }

    public enum Verdict {
        OK_DECRYPTABLE, PLAIN, TRUNCATED, NOT_A_SAVE, DAMAGED, OLD_ENCRYPTED
    }

    public static final class CheckItem {
        public final String title;
        public final CheckStatus status;
        public final String detail;

        CheckItem(String title, CheckStatus status, String detail) {
            this.title = title;
            this.status = status;
            this.detail = detail;
        }
    }

    public static final class IntegrityReport {
        public final List<CheckItem> items;
        public final Verdict verdict;
        public final String verdictTitle;
        public final String suggestion;
        public long fileSize;
        public int entryCount;
        public long totalUncompressedSize;
        public String worldPrefix;
        public int encrypted;
        public int oldEncrypted;
        public int plain;

        IntegrityReport(List<CheckItem> items, Verdict verdict,
                        String verdictTitle, String suggestion) {
            this.items = items;
            this.verdict = verdict;
            this.verdictTitle = verdictTitle;
            this.suggestion = suggestion;
        }
    }

    // 检测项下标（固定顺序，与 UI 展示一致）
    private static final int CHK_HEAD = 0;
    private static final int CHK_EOCD = 1;
    private static final int CHK_CRC = 2;
    private static final int CHK_LEVEL = 3;
    private static final int CHK_DB = 4;
    private static final int CHK_MAGIC = 5;
    private static final int CHK_COUNT = 6;
    private static final int CHK_ROOT = 7;
    private static final String[] CHK_TITLES = {
            "文件头（PK）", "中央目录（EOCD）", "条目 CRC 与大小",
            "level.dat", "db/CURRENT 与 MANIFEST", "加密魔数",
            "条目数与总大小", "世界根定位",
    };

    private static int u16(byte[] b, int off) {
        return (b[off] & 0xFF) | ((b[off + 1] & 0xFF) << 8);
    }

    private static long u32(byte[] b, int off) {
        return (b[off] & 0xFFL) | ((b[off + 1] & 0xFFL) << 8)
                | ((b[off + 2] & 0xFFL) << 16) | ((b[off + 3] & 0xFFL) << 24);
    }

    private static String formatBytes(long bytes) {
        if (bytes < 1024) return bytes + " B";
        if (bytes < 1024 * 1024) {
            return String.format(Locale.ROOT, "%.1f KB", bytes / 1024.0);
        }
        if (bytes < 1024L * 1024 * 1024) {
            return String.format(Locale.ROOT, "%.1f MB", bytes / 1024.0 / 1024.0);
        }
        return String.format(Locale.ROOT, "%.2f GB",
                bytes / 1024.0 / 1024.0 / 1024.0);
    }

    private static boolean looksTruncated(IOException e) {
        if (e instanceof java.io.EOFException) return true;
        String m = e.getMessage();
        if (m == null) return false;
        String lower = m.toLowerCase(Locale.ROOT);
        return lower.contains("unexpected end") || lower.contains("truncated")
                || lower.contains("eof");
    }

    /**
     * 检查存档是否损坏：逐项给出通过/警告/失败与结论建议。
     * 全程只读（RandomAccessFile "r" + ZipFile），不写原文件；
     * 任何异常都收进报告，不向外抛。条目 CRC 需整包流式读一遍，
     * 大存档耗时与大小成正比，峰值内存为缓冲区大小。
     */
    public static IntegrityReport checkIntegrity(File file) {
        CheckStatus[] status = new CheckStatus[CHK_TITLES.length];
        String[] detail = new String[CHK_TITLES.length];
        for (int i = 0; i < status.length; i++) {
            status[i] = CheckStatus.FAIL;
            detail[i] = "未检测";
        }
        IntegrityReport report;
        long fileSize = file == null ? 0 : file.length();
        boolean empty = fileSize == 0;
        boolean notZip = false;
        boolean truncated = false;
        boolean eocdFound = false;
        boolean zipOpened = false;
        boolean hasLevelDat = false;
        boolean hasDbKey = false;
        boolean currentEncrypted = false;
        int encEncryptable = 0;
        int plainEncryptable = 0;
        int oldCount = 0;
        int entryCount = 0;
        long totalUncompressed = 0;
        String worldPrefix = null;
        int encryptedCount = 0;
        int plainCount = 0;

        try {
            // 1) 文件头 PK
            byte[] head = new byte[4];
            int headRead = 0;
            if (!empty) {
                try (RandomAccessFile raf = new RandomAccessFile(file, "r")) {
                    headRead = raf.read(head);
                }
            }
            boolean headPk = headRead >= 2 && head[0] == 'P' && head[1] == 'K';
            if (empty) {
                status[CHK_HEAD] = CheckStatus.FAIL;
                detail[CHK_HEAD] = "文件是空的（0 字节）";
                truncated = true;
            } else if (!headPk) {
                status[CHK_HEAD] = CheckStatus.FAIL;
                detail[CHK_HEAD] = "文件头不是 PK，这不是 ZIP / .mcworld 容器";
                notZip = true;
            } else if (headRead >= 4 && head[2] == 5 && head[3] == 6) {
                status[CHK_HEAD] = CheckStatus.WARN;
                detail[CHK_HEAD] = "只有空 ZIP 的结束标记，包里没有任何文件";
            } else if (headRead >= 4 && head[2] == 7 && head[3] == 8) {
                status[CHK_HEAD] = CheckStatus.WARN;
                detail[CHK_HEAD] = "分卷 ZIP 标记，单文件可能只是其中一卷";
            } else if (headRead >= 4 && head[2] == 3 && head[3] == 4) {
                status[CHK_HEAD] = CheckStatus.PASS;
                detail[CHK_HEAD] = "ZIP 文件头 PK 正常（" + formatBytes(fileSize) + "）";
            } else {
                status[CHK_HEAD] = CheckStatus.WARN;
                detail[CHK_HEAD] = "文件头以 PK 开头，但标记不常见";
            }

            // 2) EOCD 中央目录完整性（手动解析，不只靠 ZipFile 能否打开）
            if (headPk && !empty) {
                long tailLenLong = Math.min(fileSize, 22L + 65535L);
                int tailLen = (int) tailLenLong;
                byte[] tail = new byte[tailLen];
                try (RandomAccessFile raf = new RandomAccessFile(file, "r")) {
                    raf.seek(fileSize - tailLen);
                    raf.readFully(tail);
                }
                int eocdAt = -1;
                boolean trailingJunk = false;
                for (int i = tailLen - 22; i >= 0; i--) {
                    if (tail[i] == 0x50 && tail[i + 1] == 0x4B
                            && tail[i + 2] == 0x05 && tail[i + 3] == 0x06
                            && u16(tail, i + 20) == tailLen - i - 22) {
                        eocdAt = i;
                        break;
                    }
                }
                if (eocdAt < 0) {
                    for (int i = tailLen - 22; i >= 0; i--) {
                        if (tail[i] == 0x50 && tail[i + 1] == 0x4B
                                && tail[i + 2] == 0x05 && tail[i + 3] == 0x06) {
                            eocdAt = i;
                            trailingJunk = true;
                            break;
                        }
                    }
                }
                if (eocdAt < 0) {
                    status[CHK_EOCD] = CheckStatus.FAIL;
                    detail[CHK_EOCD] = "找不到中央目录结束记录（EOCD），文件尾部缺失";
                    truncated = true;
                } else {
                    eocdFound = true;
                    long eocdPos = fileSize - tailLen + eocdAt;
                    int eocdEntries = u16(tail, eocdAt + 10);
                    long cdSize = u32(tail, eocdAt + 12);
                    long cdOffset = u32(tail, eocdAt + 16);
                    boolean zip64 = eocdEntries == 0xFFFF
                            || cdSize == 0xFFFFFFFFL || cdOffset == 0xFFFFFFFFL;
                    if (zip64) {
                        status[CHK_EOCD] = CheckStatus.WARN;
                        detail[CHK_EOCD] = "ZIP64 中央目录，完整性靠逐条目校验确认";
                    } else if (eocdPos - cdSize < 0) {
                        status[CHK_EOCD] = CheckStatus.FAIL;
                        detail[CHK_EOCD] = "中央目录记录的范围超出文件实际大小";
                        truncated = true;
                    } else {
                        long cdStart = eocdPos - cdSize;
                        long pos = cdStart;
                        int cdCount = 0;
                        String cdError = null;
                        try (RandomAccessFile raf =
                                     new RandomAccessFile(file, "r")) {
                            byte[] fixed = new byte[46];
                            while (pos < eocdPos) {
                                if (eocdPos - pos < 46) {
                                    cdError = "中央目录条目头不完整";
                                    break;
                                }
                                raf.seek(pos);
                                raf.readFully(fixed);
                                if (!(fixed[0] == 0x50 && fixed[1] == 0x4B
                                        && fixed[2] == 0x01 && fixed[3] == 0x02)) {
                                    cdError = "中央目录条目标记损坏（第 "
                                            + (cdCount + 1) + " 条）";
                                    break;
                                }
                                long step = 46L + u16(fixed, 28)
                                        + u16(fixed, 30) + u16(fixed, 32);
                                pos += step;
                                cdCount++;
                                if (cdCount > MAX_ENTRIES + 1) {
                                    cdError = "中央目录条目数异常过多";
                                    break;
                                }
                            }
                        }
                        if (cdError != null) {
                            status[CHK_EOCD] = CheckStatus.FAIL;
                            detail[CHK_EOCD] = cdError;
                        } else if (pos != eocdPos) {
                            status[CHK_EOCD] = CheckStatus.FAIL;
                            detail[CHK_EOCD] = "中央目录长度与 EOCD 记录不符";
                        } else if (cdCount != eocdEntries) {
                            status[CHK_EOCD] = CheckStatus.FAIL;
                            detail[CHK_EOCD] = "中央目录实际 " + cdCount
                                    + " 条，与 EOCD 记录的 " + eocdEntries + " 条不符";
                        } else if (cdStart != cdOffset || trailingJunk) {
                            status[CHK_EOCD] = CheckStatus.WARN;
                            detail[CHK_EOCD] = "EOCD 完整（" + cdCount + " 条），但"
                                    + (trailingJunk ? "文件尾部有多余数据"
                                            : "包前有附加数据");
                        } else {
                            status[CHK_EOCD] = CheckStatus.PASS;
                            detail[CHK_EOCD] = "EOCD 完整，中央目录 " + cdCount + " 条";
                        }
                    }
                }
            } else if (!empty) {
                detail[CHK_EOCD] = "未检测：不是 ZIP 容器";
            } else {
                detail[CHK_EOCD] = "未检测：文件为空";
            }

            // 3~8) 打开条目逐项核对（EOCD 缺失时 ZipFile 也打不开，跳过）
            if (headPk && eocdFound) {
                try (ZipFile zip = new ZipFile(file)) {
                    zipOpened = true;
                    List<ZipEntry> entries = new ArrayList<>();
                    List<Meta> metas = new ArrayList<>();
                    int badNames = 0;
                    int unknownSizes = 0;
                    long maxEntrySize = 0;
                    Enumeration<? extends ZipEntry> en = zip.entries();
                    while (en.hasMoreElements()) {
                        ZipEntry entry = en.nextElement();
                        entries.add(entry);
                        entryCount++;
                        if (entry.isDirectory()) continue;
                        long size = entry.getSize();
                        if (size < 0) unknownSizes++;
                        else {
                            totalUncompressed += size;
                            if (size > maxEntrySize) maxEntrySize = size;
                        }
                        String normalized;
                        try {
                            normalized = normalizePath(entry.getName());
                        } catch (EngineException e) {
                            badNames++;
                            continue;
                        }
                        if (normalized.isEmpty()) continue;
                        Meta meta = new Meta();
                        meta.entry = entry;
                        meta.name = normalized;
                        meta.size = size;
                        metas.add(meta);
                    }
                    Set<String> seenKeys = new HashSet<>();
                    int duplicates = 0;
                    for (Meta meta : metas) {
                        if (!seenKeys.add(normalizedKey(meta.name))) duplicates++;
                    }

                    // 世界根定位（复用引擎判定；失败时退到最浅 level.dat
                    // 继续做其余检测，根定位项本身如实报失败）
                    List<WorldItem> world = null;
                    try {
                        worldPrefix = worldPrefix(metas);
                        world = worldItems(metas, worldPrefix, false);
                        status[CHK_ROOT] = CheckStatus.PASS;
                        detail[CHK_ROOT] = worldPrefix.isEmpty()
                                ? "世界根在压缩包根目录"
                                : "世界根在外层文件夹「" + worldPrefix + "」下";
                    } catch (EngineException e) {
                        status[CHK_ROOT] = CheckStatus.FAIL;
                        detail[CHK_ROOT] = e.getMessage();
                    }
                    if (world == null) {
                        String shallowest = null;
                        for (Meta meta : metas) {
                            String lower = meta.name.toLowerCase(Locale.ROOT);
                            if (lower.equals("level.dat")
                                    || lower.endsWith("/level.dat")) {
                                String p = meta.name.substring(0,
                                        meta.name.length() - "level.dat".length());
                                if (shallowest == null
                                        || countChar(p, '/')
                                                < countChar(shallowest, '/')) {
                                    shallowest = p;
                                }
                            }
                        }
                        world = new ArrayList<>();
                        if (shallowest != null) {
                            if (worldPrefix == null) worldPrefix = shallowest;
                            for (Meta meta : metas) {
                                if (meta.name.length() > shallowest.length()
                                        && meta.name.regionMatches(true, 0,
                                                shallowest, 0,
                                                shallowest.length())) {
                                    WorldItem item = new WorldItem();
                                    item.relative = canonicalize(
                                            meta.name.substring(
                                                    shallowest.length()));
                                    item.meta = meta;
                                    world.add(item);
                                }
                            }
                        }
                    }

                    // 定位关键文件
                    Meta levelMeta = null;
                    Meta currentMeta = null;
                    List<Meta> manifestMetas = new ArrayList<>();
                    Map<ZipEntry, String> relativeByEntry = new HashMap<>();
                    for (WorldItem item : world) {
                        relativeByEntry.put(item.meta.entry, item.relative);
                        if (item.relative.equals("level.dat")) {
                            levelMeta = item.meta;
                        }
                        if (item.relative.equals("db/CURRENT")) {
                            currentMeta = item.meta;
                        }
                        String direct = dbDirectName(item.relative);
                        if (direct != null && isManifestName(direct)) {
                            manifestMetas.add(item.meta);
                        }
                        if (isMagicChecked(item.relative)) hasDbKey = true;
                    }
                    hasLevelDat = levelMeta != null;

                    // 条目 CRC/大小：整包流式读，顺带抓关键文件头/CURRENT 全文
                    Map<ZipEntry, byte[]> heads = new HashMap<>();
                    byte[] currentData = null;
                    boolean levelReadOk = false;
                    int crcChecked = 0;
                    int crcBad = 0;
                    int readErrors = 0;
                    int skippedOversize = 0;
                    String firstProblem = null;
                    long totalRead = 0;
                    byte[] buf = new byte[BUFFER];
                    for (ZipEntry entry : entries) {
                        if (entry.isDirectory()) continue;
                        String relative = relativeByEntry.get(entry);
                        boolean wantHead = relative != null
                                && isMagicChecked(relative);
                        boolean isCurrent = currentMeta != null
                                && entry == currentMeta.entry;
                        if (entry.getSize() > MAX_ENTRY_SIZE
                                || totalRead > MAX_TOTAL_SIZE) {
                            skippedOversize++;
                            if (firstProblem == null) {
                                firstProblem = entry.getName() + " 超过支持上限";
                            }
                            continue;
                        }
                        CRC32 crc = new CRC32();
                        long read = 0;
                        boolean abortedOversize = false;
                        ByteArrayOutputStream headOut =
                                wantHead ? new ByteArrayOutputStream() : null;
                        ByteArrayOutputStream currentOut = isCurrent
                                ? new ByteArrayOutputStream() : null;
                        try (InputStream in = new BufferedInputStream(
                                zip.getInputStream(entry))) {
                            int n;
                            while ((n = in.read(buf)) > 0) {
                                crc.update(buf, 0, n);
                                read += n;
                                totalRead += n;
                                if (headOut != null && headOut.size() < 4) {
                                    headOut.write(buf, 0,
                                            Math.min(n, 4 - headOut.size()));
                                }
                                if (currentOut != null
                                        && currentOut.size()
                                                <= MAX_CURRENT_SIZE) {
                                    currentOut.write(buf, 0, Math.min(n,
                                            MAX_CURRENT_SIZE + 1
                                                    - currentOut.size()));
                                }
                                if (totalRead > MAX_TOTAL_SIZE) {
                                    abortedOversize = true;
                                    break;
                                }
                            }
                        } catch (IOException e) {
                            readErrors++;
                            if (looksTruncated(e)) truncated = true;
                            if (firstProblem == null) {
                                firstProblem = entry.getName() + " 读取失败："
                                        + e.getMessage();
                            }
                            continue;
                        }
                        if (headOut != null) heads.put(entry, headOut.toByteArray());
                        if (currentOut != null) {
                            currentData = currentOut.toByteArray();
                        }
                        if (levelMeta != null && entry == levelMeta.entry) {
                            levelReadOk = read == entry.getSize()
                                    || entry.getSize() < 0;
                        }
                        if (abortedOversize) {
                            skippedOversize++;
                            if (firstProblem == null) {
                                firstProblem = "解压总量超过支持上限";
                            }
                            continue;
                        }
                        boolean sizeOk = entry.getSize() < 0
                                || read == entry.getSize();
                        boolean crcOk = entry.getCrc() < 0
                                || crc.getValue() == entry.getCrc();
                        if (!sizeOk && read < entry.getSize()) truncated = true;
                        if (sizeOk && crcOk) {
                            crcChecked++;
                        } else {
                            crcBad++;
                            if (firstProblem == null) {
                                firstProblem = entry.getName()
                                        + (!crcOk ? " CRC 校验不符"
                                                : " 实际大小与记录不符");
                            }
                        }
                    }
                    if (crcBad > 0 || readErrors > 0 || skippedOversize > 0) {
                        status[CHK_CRC] = CheckStatus.FAIL;
                        detail[CHK_CRC] = firstProblem
                                + (crcBad + readErrors + skippedOversize > 1
                                        ? "（共 " + (crcBad + readErrors
                                                + skippedOversize) + " 个条目有问题）"
                                        : "");
                    } else if (unknownSizes > 0 || duplicates > 0 || badNames > 0) {
                        status[CHK_CRC] = CheckStatus.WARN;
                        detail[CHK_CRC] = crcChecked + " 个条目 CRC 与大小相符"
                                + (duplicates > 0 ? "，但有 " + duplicates
                                        + " 个重名条目" : "")
                                + (badNames > 0 ? "，但有 " + badNames
                                        + " 个无效路径名" : "")
                                + (unknownSizes > 0 ? "，但有 " + unknownSizes
                                        + " 个条目大小未记录" : "");
                    } else {
                        status[CHK_CRC] = CheckStatus.PASS;
                        detail[CHK_CRC] = crcChecked + " 个条目 CRC 与大小全部相符";
                    }

                    // level.dat
                    if (levelMeta == null) {
                        status[CHK_LEVEL] = CheckStatus.FAIL;
                        detail[CHK_LEVEL] = "没有找到 level.dat";
                    } else if (levelMeta.size == 0) {
                        status[CHK_LEVEL] = CheckStatus.FAIL;
                        detail[CHK_LEVEL] = "level.dat 是空文件（0 字节）";
                    } else if (!levelReadOk) {
                        status[CHK_LEVEL] = CheckStatus.FAIL;
                        detail[CHK_LEVEL] = "level.dat 存在但读取不完整";
                    } else if (levelMeta.size > 0 && levelMeta.size < 8) {
                        status[CHK_LEVEL] = CheckStatus.WARN;
                        detail[CHK_LEVEL] = "level.dat 异常小（"
                                + levelMeta.size + " 字节）";
                    } else {
                        status[CHK_LEVEL] = CheckStatus.PASS;
                        detail[CHK_LEVEL] = "level.dat 存在且可读（"
                                + formatBytes(Math.max(levelMeta.size, 0)) + "）";
                    }

                    // 加密魔数（db 关键文件；混合判定只看可加密范围，
                    // LOCK/.log 明文属正常，不算混合）
                    for (WorldItem item : world) {
                        if (!isMagicChecked(item.relative)) continue;
                        byte[] h = heads.get(item.meta.entry);
                        boolean enc = h != null && startsWith(h, MAGIC);
                        boolean old = h != null && startsWith(h, OLD_MAGIC);
                        if (enc) encryptedCount++;
                        else if (old) oldCount++;
                        else plainCount++;
                        if (shouldEncrypt(item.relative)) {
                            if (enc) encEncryptable++;
                            else if (!old) plainEncryptable++;
                        }
                        if (item.relative.equals("db/CURRENT")) {
                            currentEncrypted = enc;
                        }
                    }
                    if (!hasDbKey) {
                        status[CHK_MAGIC] = CheckStatus.FAIL;
                        detail[CHK_MAGIC] = "没有 db 数据库关键文件，无法识别加密状态";
                    } else if (oldCount > 0) {
                        status[CHK_MAGIC] = CheckStatus.WARN;
                        detail[CHK_MAGIC] = "含旧版 AES 加密魔数 0x901D3001（"
                                + oldCount + " 个），这种存档无法解密";
                    } else if (encEncryptable > 0 && plainEncryptable > 0) {
                        status[CHK_MAGIC] = CheckStatus.WARN;
                        detail[CHK_MAGIC] = "加密状态混合：网易魔数 0x801D3001 "
                                + encEncryptable + " 个、明文 "
                                + plainEncryptable + " 个";
                    } else if (encEncryptable > 0) {
                        status[CHK_MAGIC] = CheckStatus.PASS;
                        detail[CHK_MAGIC] = "网易加密魔数 0x801D3001（"
                                + encEncryptable + " 个 db 文件）";
                    } else {
                        status[CHK_MAGIC] = CheckStatus.PASS;
                        detail[CHK_MAGIC] = "db 文件均为明文，无加密魔数";
                    }

                    // db/CURRENT 与 MANIFEST
                    List<String> dbProblems = new ArrayList<>();
                    String referenced = null;
                    if (currentMeta == null) {
                        dbProblems.add("缺少 db/CURRENT");
                    } else if (currentMeta.size > MAX_CURRENT_SIZE) {
                        dbProblems.add("db/CURRENT 异常过大（超过 64KB）");
                    } else if (currentData == null) {
                        dbProblems.add("db/CURRENT 读取失败");
                    } else if (startsWith(currentData, OLD_MAGIC)) {
                        dbProblems.add("db/CURRENT 是旧版 AES 加密，无法核对指向");
                    } else if (startsWith(currentData, MAGIC)) {
                        try {
                            byte[] key = resolveKey(currentData);
                            referenced = validatedManifestName(
                                    xorCopy(currentData, MAGIC.length, key));
                            if (referenced == null) {
                                dbProblems.add("db/CURRENT 解密后内容不合法");
                            }
                        } catch (EngineException e) {
                            dbProblems.add("db/CURRENT 密钥无法识别");
                        }
                    } else {
                        referenced = validatedManifestName(currentData);
                        if (referenced == null) {
                            dbProblems.add("db/CURRENT 内容不合法"
                                    + "（应指向 MANIFEST-<数字>）");
                        }
                        if (encEncryptable > 0) {
                            dbProblems.add("CURRENT 未加密但其他 db 文件已加密"
                                    + "，状态混合");
                        }
                    }
                    if (manifestMetas.isEmpty()) {
                        dbProblems.add("缺少 MANIFEST 文件");
                    } else if (referenced != null) {
                        boolean found = false;
                        for (Meta meta : manifestMetas) {
                            String direct = dbDirectName(
                                    relativeByEntry.get(meta.entry));
                            long effective = meta.size
                                    - (startsWith(
                                            heads.getOrDefault(meta.entry,
                                                    new byte[0]), MAGIC)
                                            ? MAGIC.length : 0);
                            if (referenced.equals(direct) && effective > 0) {
                                found = true;
                            }
                        }
                        if (!found) {
                            dbProblems.add("CURRENT 指向的 db/" + referenced
                                    + " 不存在或为空");
                        }
                    }
                    if (dbProblems.isEmpty()) {
                        status[CHK_DB] = CheckStatus.PASS;
                        detail[CHK_DB] = "db/CURRENT 指向 db/" + referenced
                                + "，且该 MANIFEST 存在";
                    } else {
                        status[CHK_DB] = CheckStatus.FAIL;
                        detail[CHK_DB] = String.join("；", dbProblems);
                    }

                    // 条目数与总大小
                    if (entryCount > MAX_ENTRIES
                            || totalUncompressed > MAX_TOTAL_SIZE
                            || maxEntrySize > MAX_ENTRY_SIZE) {
                        status[CHK_COUNT] = CheckStatus.FAIL;
                        detail[CHK_COUNT] = "共 " + entryCount + " 个条目、解压后 "
                                + formatBytes(totalUncompressed)
                                + "，超过本工具支持上限";
                    } else {
                        status[CHK_COUNT] = CheckStatus.PASS;
                        detail[CHK_COUNT] = "共 " + entryCount + " 个条目、解压后 "
                                + formatBytes(totalUncompressed)
                                + "，压缩包 " + formatBytes(fileSize);
                    }
                } catch (IOException e) {
                    if (looksTruncated(e)) truncated = true;
                    if (status[CHK_EOCD] == CheckStatus.PASS) {
                        status[CHK_EOCD] = CheckStatus.FAIL;
                        detail[CHK_EOCD] = "中央目录无法打开：" + e.getMessage();
                    }
                    detail[CHK_CRC] = "未能校验：压缩包打不开";
                    detail[CHK_LEVEL] = "未检测：压缩包打不开";
                    detail[CHK_DB] = "未检测：压缩包打不开";
                    detail[CHK_MAGIC] = "未检测：压缩包打不开";
                    detail[CHK_COUNT] = "未检测：压缩包打不开";
                    detail[CHK_ROOT] = "未检测：压缩包打不开";
                }
            } else {
                String why = empty ? "文件为空"
                        : notZip ? "不是 ZIP 容器" : "中央目录缺失";
                for (int i = CHK_CRC; i < status.length; i++) {
                    detail[i] = "未检测：" + why;
                }
            }
        } catch (Exception e) {
            // 检测本身出错也给结论，不把异常抛给 UI
            if (detail[CHK_CRC].equals("未检测")) {
                detail[CHK_CRC] = "检测中断：" + e.getMessage();
            }
        }

        // 结论判定（顺序即优先级）
        Verdict verdict;
        String title;
        String suggestion;
        boolean anyFail = false;
        boolean anyWarn = false;
        for (CheckStatus s : status) {
            if (s == CheckStatus.FAIL) anyFail = true;
            if (s == CheckStatus.WARN) anyWarn = true;
        }
        if (notZip) {
            verdict = Verdict.NOT_A_SAVE;
            title = "不是存档包";
            suggestion = "请确认选的是世界存档 .zip / .mcworld 文件；"
                    + "如果是 .7z/.rar 等格式，先解压再重新打包为 ZIP。";
        } else if (truncated) {
            verdict = Verdict.TRUNCATED;
            title = "文件不完整（疑似截断）";
            suggestion = "文件尾部或条目数据缺失，多半是下载/复制没完成。"
                    + "请重新下载或重新导出存档，不要用这个文件覆盖原存档。";
        } else if (zipOpened && !hasLevelDat && !hasDbKey) {
            verdict = Verdict.NOT_A_SAVE;
            title = "不是存档包";
            suggestion = "这是普通压缩包，里面没有 level.dat 和 db 数据库。"
                    + "请改选世界存档文件。";
        } else if (oldCount > 0) {
            verdict = Verdict.OLD_ENCRYPTED;
            title = "旧版加密，无法解密";
            suggestion = "这是旧版 AES 加密存档，本工具无法解密。"
                    + "请保留原文件，尝试用旧版游戏导出或联系存档来源。";
        } else if (anyFail) {
            verdict = Verdict.DAMAGED;
            title = "存档已损坏或结构异常";
            suggestion = "上面标 ✗ 的项目有问题。建议先备份这个文件，"
                    + "再从游戏重新导出一份存档；不要用它覆盖完好的原存档。";
        } else if (encEncryptable > 0 && currentEncrypted) {
            verdict = Verdict.OK_DECRYPTABLE;
            title = "完好，可解密";
            suggestion = "存档结构完整，可以开始解密。处理前建议先备份原文件。";
        } else if (plainEncryptable > 0) {
            verdict = Verdict.PLAIN;
            title = "已是明文";
            suggestion = "存档完好且未加密，可直接导入国际版；"
                    + "如需转回网易格式，切换到加密模式。";
        } else {
            verdict = Verdict.DAMAGED;
            title = "存档已损坏或结构异常";
            suggestion = "没有可处理的 db 数据库文件，"
                    + "建议从游戏重新导出一份存档。";
        }
        if (anyWarn && (verdict == Verdict.OK_DECRYPTABLE
                || verdict == Verdict.PLAIN)) {
            suggestion += "有警告项，处理前务必备份原文件。";
        }

        List<CheckItem> items = new ArrayList<>();
        for (int i = 0; i < CHK_TITLES.length; i++) {
            items.add(new CheckItem(CHK_TITLES[i], status[i], detail[i]));
        }
        report = new IntegrityReport(items, verdict, title, suggestion);
        report.fileSize = fileSize;
        report.entryCount = entryCount;
        report.totalUncompressedSize = totalUncompressed;
        report.worldPrefix = worldPrefix;
        report.encrypted = encryptedCount;
        report.oldEncrypted = oldCount;
        report.plain = plainCount;
        return report;
    }

    // ---------- 扫描 ----------

    public static Scan scan(File file) throws IOException {
        try (ZipFile zip = new ZipFile(file)) {
            List<Meta> metas = readMetas(zip);
            String prefix = worldPrefix(metas);
            List<WorldItem> world = worldItems(metas, prefix, false);
            Scan result = new Scan();
            result.totalFiles = world.size();
            byte[] currentData = null;
            List<String> manifestNames = new ArrayList<>();
            Map<String, Long> manifestSizes = new HashMap<>();
            long levelDatSize = 0;
            for (WorldItem item : world) {
                if (item.relative.startsWith("db/")) result.hasDb = true;
                if (shouldEncrypt(item.relative)) result.encryptable++;
                boolean magicChecked = isMagicChecked(item.relative);
                boolean isCurrent = item.relative.equals("db/CURRENT");
                if (item.relative.equals("level.dat")) levelDatSize = item.meta.size;
                boolean currentUsable = isCurrent && item.meta.size <= MAX_CURRENT_SIZE;
                byte[] data = new byte[0];
                if (magicChecked) {
                    data = readUpTo(zip, item.meta,
                            currentUsable ? MAX_CURRENT_SIZE : MAGIC.length);
                }
                if (magicChecked && startsWith(data, MAGIC)) {
                    result.encrypted++;
                    if (isCurrent) result.currentEncrypted = true;
                    if (currentUsable) currentData = data;
                } else if (magicChecked && startsWith(data, OLD_MAGIC)) {
                    result.oldEncrypted++;
                } else {
                    result.plain++;
                }
                String direct = dbDirectName(item.relative);
                if (direct != null && isManifestName(direct)) {
                    manifestNames.add(direct);
                    manifestSizes.put(direct, item.meta.size
                            - (startsWith(data, MAGIC) ? MAGIC.length : 0));
                }
            }
            result.worldName = worldName(zip, world);
            // 报告密钥与解密同标准：CURRENT 全文合法、MANIFEST 存在非空、level.dat 非空
            if (currentData != null && levelDatSize > 0) {
                int payload = currentData.length - MAGIC.length;
                for (String manifestName : manifestNames) {
                    if (manifestSizes.getOrDefault(manifestName, 0L) <= 0) continue;
                    byte[] plain = (manifestName + "\n").getBytes(StandardCharsets.US_ASCII);
                    if (payload == plain.length && plain.length >= 8) {
                        byte[] derived = new byte[plain.length];
                        for (int i = 0; i < plain.length; i++) {
                            derived[i] = (byte) (currentData[MAGIC.length + i] ^ plain[i]);
                        }
                        byte[] key = new byte[8];
                        System.arraycopy(derived, 0, key, 0, 8);
                        boolean repeats = true;
                        for (int i = 0; i < derived.length; i++) {
                            if (derived[i] != key[i % 8]) repeats = false;
                        }
                        if (repeats) {
                            result.keyText = keyDescription(key);
                            break;
                        }
                    }
                }
                if (result.keyText == null && payload >= 10) {
                    byte[] known = "MANIFEST".getBytes(StandardCharsets.US_ASCII);
                    byte[] key = new byte[8];
                    for (int i = 0; i < 8; i++) {
                        key[i] = (byte) (currentData[MAGIC.length + i] ^ known[i]);
                    }
                    byte[] plainCurrent = xorCopy(currentData, MAGIC.length, key);
                    String manifestName = validatedManifestName(plainCurrent);
                    if (manifestName != null
                            && manifestSizes.getOrDefault(manifestName, 0L) > 0) {
                        result.keyText = keyDescription(key);
                    }
                }
            }
            return result;
        } catch (java.util.zip.ZipException e) {
            throw new EngineException("这个文件不是 ZIP / .mcworld 压缩包。");
        }
    }

    // ---------- 解密 / 加密 ----------

    public static Result process(File input, File outputDir, Mode mode,
                                 String keyText, boolean exportAsMcWorld,
                                 Progress progress) throws IOException {
        return process(input, outputDir, mode, keyText, exportAsMcWorld,
                progress, null, null);
    }

    public static Result process(File input, File outputDir, Mode mode,
                                 String keyText, boolean exportAsMcWorld,
                                 Progress progress,
                                 java.util.function.BooleanSupplier cancelled,
                                 String fallbackName) throws IOException {
        checkCancelled(cancelled);
        if (progress != null) progress.onProgress("正在读取存档…", 0.15);
        try (ZipFile zip = new ZipFile(input)) {
            List<Meta> metas = readMetas(zip);
            String prefix = worldPrefix(metas);
            boolean decrypt = mode == Mode.DECRYPT;
            List<WorldItem> world = worldItems(metas, prefix, decrypt);

            Set<String> encryptedNames = new HashSet<>();
            byte[] currentData = null;
            byte[] key;
            int encryptableCount = 0;

            if (progress != null) progress.onProgress(
                    decrypt ? "正在识别加密密钥…" : "正在检查存档…", 0.4);
            boolean hasNonEmptyPayload = false;
            for (WorldItem item : world) {
                if (shouldEncrypt(item.relative)) encryptableCount++;
                if (!isMagicChecked(item.relative)) continue;
                boolean isCurrent = item.relative.equals("db/CURRENT");
                if (isCurrent && item.meta.size > MAX_CURRENT_SIZE) {
                    throw new EngineException("db/CURRENT 文件异常过大（超过 64KB），存档可能已损坏，无法可靠处理。");
                }
                if (!decrypt && shouldEncrypt(item.relative)
                        && item.meta.size > MAX_ENTRY_SIZE - MAGIC.length) {
                    throw new EngineException("存档太大了（单文件超过 1GB），暂时不支持。");
                }
                byte[] data = readUpTo(zip, item.meta,
                        isCurrent ? MAX_CURRENT_SIZE : MAGIC.length);
                if (startsWith(data, OLD_MAGIC)) {
                    throw new EngineException("检测到旧版加密（AES），这种存档目前无法解密。");
                }
                if (startsWith(data, MAGIC)) {
                    if (!decrypt) {
                        throw new EngineException("这个存档已经是加密状态了，不需要再次加密。");
                    }
                    encryptedNames.add(item.relative);
                    if (item.meta.size > MAGIC.length) hasNonEmptyPayload = true;
                    if (isCurrent) currentData = data;
                } else if (isCurrent) {
                    currentData = data;
                }
            }

            if (decrypt) {
                if (encryptedNames.isEmpty()) {
                    throw new EngineException("这个存档已经是解密状态了，不需要再次解密。");
                }
                key = hasNonEmptyPayload ? resolveKey(currentData) : DEFAULT_KEY.clone();
                if (hasNonEmptyPayload) {
                    if (currentData == null || !startsWith(currentData, MAGIC)) {
                        throw new EngineException("无法识别这个存档的加密密钥，可能不是网易版存档，或格式已更新。");
                    }
                    byte[] plainCurrent = xorCopy(currentData, MAGIC.length, key);
                    String manifestName = validatedManifestName(plainCurrent);
                    if (manifestName == null) {
                        throw new EngineException("db/CURRENT 指向的 MANIFEST 不存在或内容不合法，存档可能已损坏，无法可靠处理。");
                    }
                    validateStructure(world, manifestName, encryptedNames);
                } else {
                    boolean levelDatOk = false;
                    for (WorldItem item : world) {
                        if (item.relative.equals("level.dat") && item.meta.size > 0) {
                            levelDatOk = true;
                        }
                    }
                    if (!levelDatOk) {
                        throw new EngineException("压缩包里没有找到 level.dat，这不是一个完整的世界存档。");
                    }
                }
            } else {
                key = parseKey(keyText);
                if (encryptableCount == 0) {
                    throw new EngineException("这个存档里没有可加密的 db 数据库文件，无法加密。");
                }
                String manifestName = currentData == null
                        ? null : validatedManifestName(currentData);
                if (manifestName == null) {
                    throw new EngineException("db/CURRENT 指向的 MANIFEST 不存在或内容不合法，存档可能已损坏，无法可靠处理。");
                }
                validateStructure(world, manifestName, encryptedNames);
            }

            String name = worldName(zip, world);
            String baseName = sanitize(name);
            if (baseName == null && fallbackName != null) {
                String fb = fallbackName;
                int fbDot = fb.lastIndexOf('.');
                baseName = sanitize(fbDot > 0 ? fb.substring(0, fbDot) : fb);
            }
            if (baseName == null) {
                String fileName = input.getName()
                        .replaceFirst("^[0-9a-f]{8}-", "");
                int dot = fileName.lastIndexOf('.');
                baseName = sanitize(dot > 0 ? fileName.substring(0, dot) : fileName);
            }
            if (baseName == null) baseName = "存档";
            String ext = decrypt && exportAsMcWorld ? "mcworld" : "zip";
            String suffix = decrypt ? "解密" : "加密";

            if (!outputDir.exists() && !outputDir.mkdirs()) {
                throw new EngineException("无法创建结果文件，请检查本机可用空间后重试。");
            }
            // 写出总量预检（防 zip bomb 解压后撑爆空间）
            long totalOut = 0;
            for (WorldItem item : world) {
                long size = Math.max(item.meta.size, 0);
                if (decrypt && encryptedNames.contains(item.relative)) size -= MAGIC.length;
                if (!decrypt && shouldEncrypt(item.relative)) size += MAGIC.length;
                totalOut += Math.max(size, 0);
                if (totalOut > MAX_TOTAL_SIZE) {
                    throw new EngineException("存档太大了（超过 4GB），暂时不支持。");
                }
            }
            if (outputDir.getUsableSpace() > 0
                    && outputDir.getUsableSpace() < totalOut + 16L * 1024 * 1024) {
                throw new EngineException("本机可用空间不足，无法写出结果文件，请先清理空间。");
            }

            File temp = new File(outputDir, ".tmp-" + UUID.randomUUID());
            try {
                try (OutputStream fos = new BufferedOutputStream(new FileOutputStream(temp));
                     ZipOutputStream out = new ZipOutputStream(fos)) {
                    int total = Math.max(world.size(), 1);
                    long[] totalWritten = {0};
                    for (int i = 0; i < world.size(); i++) {
                        checkCancelled(cancelled);
                        WorldItem item = world.get(i);
                        boolean transform = decrypt
                                ? encryptedNames.contains(item.relative)
                                : shouldEncrypt(item.relative);
                        out.putNextEntry(new ZipEntry(item.relative));
                        if (!decrypt && transform) out.write(MAGIC);
                        copyTransformed(zip, item.meta, out, transform, decrypt, key,
                                cancelled, totalWritten);
                        out.closeEntry();
                        if (progress != null && i % 20 == 0) {
                            progress.onProgress(decrypt ? "正在解密数据库…" : "正在加密数据库…",
                                    0.55 + 0.4 * i / total);
                        }
                    }
                }
                // 不覆盖已有结果：move 不带 REPLACE_EXISTING，
                // 撞名（并发同名结果刚落盘）换名重试
                File output = null;
                for (int attempt = 0; attempt < 20 && output == null; attempt++) {
                    File candidate = uniqueOutput(outputDir, baseName, suffix, ext);
                    try {
                        Files.move(temp.toPath(), candidate.toPath());
                        output = candidate;
                    } catch (FileAlreadyExistsException e) {
                        // 换一个名字再试
                    }
                }
                if (output == null) {
                    throw new EngineException("无法创建结果文件，请检查本机可用空间后重试。");
                }
                Result result = new Result();
                result.output = output;
                result.worldName = name;
                result.encryptedCount = decrypt ? encryptedNames.size() : encryptableCount;
                result.keyText = keyDescription(key);
                if (progress != null) progress.onProgress("完成", 1.0);
                return result;
            } catch (IOException | RuntimeException e) {
                //noinspection ResultOfMethodCallIgnored
                temp.delete();
                throw e;
            }
        } catch (java.util.zip.ZipException e) {
            throw new EngineException("这个文件不是 ZIP / .mcworld 压缩包，或文件已损坏。");
        }
    }

    /** 流式拷贝单个条目；transform 时解密跳过魔数头并 XOR，加密直接 XOR。 */
    private static void checkCancelled(
            java.util.function.BooleanSupplier cancelled) {
        if (cancelled != null && cancelled.getAsBoolean()) {
            throw new java.util.concurrent.CancellationException("已取消");
        }
    }

    private static void copyTransformed(ZipFile zip, Meta meta, OutputStream out,
                                        boolean transform, boolean decrypt,
                                        byte[] key,
                                        java.util.function.BooleanSupplier cancelled,
                                        long[] totalWritten) throws IOException {
        try (InputStream in = new BufferedInputStream(zip.getInputStream(meta.entry))) {
            byte[] buf = new byte[BUFFER];
            long written = 0;
            long skip = transform && decrypt ? MAGIC.length : 0;
            long expected = meta.size - skip;
            if (meta.size < 0 || expected < 0) {
                throw new EngineException("压缩包里有大小未知的条目，无法可靠处理，请重新打包存档。");
            }
            long position = 0; // 正文内偏移（XOR 周期对齐）
            // 原始条目 CRC 校验：STORED 条目 ZipFile 流不验 CRC，
            // 只比字节数会把翻字节的损坏包静默变换成「成功」结果。
            // 对变换前的原始字节（含解密时跳过的魔数头）顺带算 CRC，
            // 拷完与中央目录记录比对。
            CRC32 crc = new CRC32();
            int n;
            while ((n = in.read(buf)) > 0) {
                // 大文件循环里也要查取消，不能等整个条目拷完
                checkCancelled(cancelled);
                crc.update(buf, 0, n);
                int start = 0;
                if (skip > 0) {
                    int skipped = (int) Math.min(skip, n);
                    start = skipped;
                    skip -= skipped;
                }
                if (start >= n) continue;
                int length = n - start;
                written += length;
                totalWritten[0] += length;
                if (totalWritten[0] > MAX_TOTAL_SIZE) {
                    throw new EngineException("存档太大了（超过 4GB），暂时不支持。");
                }
                if (written > MAX_ENTRY_SIZE) {
                    throw new EngineException("存档太大了（单文件超过 1GB），暂时不支持。");
                }
                if (transform) {
                    for (int i = 0; i < length; i++) {
                        buf[start + i] = (byte) (buf[start + i]
                                ^ key[(int) ((position + i) % key.length)]);
                    }
                }
                position += length;
                out.write(buf, start, length);
            }
            // 写完比对期望字节：条目被截断/尺寸说谎时明确报错，
            // 不能产出一个看似成功的结果包
            if (written != expected) {
                throw new EngineException("存档文件已损坏（条目大小与记录不符），无法可靠处理，请重新打包后再试。");
            }
            if (meta.entry.getCrc() >= 0 && crc.getValue() != meta.entry.getCrc()) {
                throw new EngineException("存档文件已损坏（条目 CRC 校验不符），无法可靠处理，请重新打包后再试。");
            }
        }
    }

    private static File uniqueOutput(File dir, String baseName, String suffix, String ext) {
        File output = new File(dir, baseName + "_" + suffix + "." + ext);
        if (!output.exists()) return output;
        // 换名重试直到不撞名，绝不覆盖已有结果
        for (int attempt = 0; attempt < 100; attempt++) {
            String stamp = UUID.randomUUID().toString().substring(0, 8);
            File candidate = new File(
                    dir, baseName + "_" + suffix + "_" + stamp + "." + ext);
            if (!candidate.exists()) return candidate;
        }
        return new File(dir, baseName + "_" + suffix + "_"
                + UUID.randomUUID() + "." + ext);
    }

    static String sanitize(String name) {
        if (name == null || name.isEmpty()) return null;
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < name.length(); i++) {
            char c = name.charAt(i);
            if ("/\\:*?\"<>|".indexOf(c) >= 0 || c < 0x20 || c == 0x7F) {
                sb.append('_');
            } else {
                sb.append(c);
            }
        }
        String cleaned = sb.toString().trim();
        while (cleaned.startsWith(".") || cleaned.startsWith(" ")) {
            cleaned = cleaned.substring(1);
        }
        while (cleaned.endsWith(".") || cleaned.endsWith(" ")) {
            cleaned = cleaned.substring(0, cleaned.length() - 1);
        }
        while (cleaned.getBytes(StandardCharsets.UTF_8).length > 180
                && !cleaned.isEmpty()) {
            cleaned = cleaned.substring(0, cleaned.length() - 1);
        }
        if (!cleaned.isEmpty()
                && Character.isHighSurrogate(cleaned.charAt(cleaned.length() - 1))) {
            cleaned = cleaned.substring(0, cleaned.length() - 1);
        }
        return cleaned.isEmpty() ? null : cleaned;
    }
}
