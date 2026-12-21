package ci.kz.kotiya.savedecrypt.engine;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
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
            int n;
            while ((n = in.read(buf)) > 0) {
                // 大文件循环里也要查取消，不能等整个条目拷完
                checkCancelled(cancelled);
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
