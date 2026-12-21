import ci.kz.kotiya.savedecrypt.engine.SaveDecryptEngine;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;
import java.io.FileOutputStream;

/**
 * 引擎自检（CI 构建前跑）：合成明文存档 → 加密 → 解密，逐文件哈希比对；
 * 自定义密钥往返；旧版 AES 魔数报错；已解密再解密报错；路径穿越拒绝。
 * 传样本 .mcworld 路径作参数时，额外对真实样本做加密/解密往返比对。
 */
public class EngineTest {
    static int passed = 0;

    static void check(boolean cond, String name) {
        if (!cond) throw new AssertionError("FAIL: " + name);
        passed++;
        System.out.println("ok - " + name);
    }

    static Map<String, String> hashes(File zipFile) throws Exception {
        Map<String, String> map = new LinkedHashMap<>();
        try (ZipFile zip = new ZipFile(zipFile)) {
            var entries = zip.entries();
            while (entries.hasMoreElements()) {
                ZipEntry e = entries.nextElement();
                byte[] data = zip.getInputStream(e).readAllBytes();
                byte[] digest = MessageDigest.getInstance("SHA-256").digest(data);
                StringBuilder sb = new StringBuilder();
                for (byte b : digest) sb.append(String.format("%02x", b));
                map.put(e.getName(), sb.toString());
            }
        }
        return map;
    }

    static File makePlainSave(File dir, String outerFolder) throws Exception {
        File f = new File(dir, "plain.zip");
        try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(f))) {
            String p = outerFolder.isEmpty() ? "" : outerFolder + "/";
            write(out, p + "level.dat", "level-data-1234567890".getBytes(StandardCharsets.UTF_8));
            write(out, p + "levelname.txt", "测试世界".getBytes(StandardCharsets.UTF_8));
            write(out, p + "db/CURRENT", "MANIFEST-000006\n".getBytes(StandardCharsets.UTF_8));
            byte[] manifest = new byte[200];
            for (int i = 0; i < manifest.length; i++) manifest[i] = (byte) (i * 7);
            write(out, p + "db/MANIFEST-000006", manifest);
            byte[] ldb = new byte[100000];
            for (int i = 0; i < ldb.length; i++) ldb[i] = (byte) (i % 251);
            write(out, p + "db/000007.ldb", ldb);
            write(out, p + "db/000008.log", "plain-log".getBytes(StandardCharsets.UTF_8));
            write(out, p + "config", "netease-account-secret".getBytes(StandardCharsets.UTF_8));
        }
        return f;
    }

    static void write(ZipOutputStream out, String name, byte[] data) throws Exception {
        out.putNextEntry(new ZipEntry(name));
        out.write(data);
        out.closeEntry();
    }

    static void writeStored(ZipOutputStream out, String name, byte[] data)
            throws Exception {
        ZipEntry entry = new ZipEntry(name);
        entry.setMethod(ZipEntry.STORED);
        entry.setSize(data.length);
        java.util.zip.CRC32 crc = new java.util.zip.CRC32();
        crc.update(data);
        entry.setCrc(crc.getValue());
        out.putNextEntry(entry);
        out.write(data);
        out.closeEntry();
    }

    static int indexOf(byte[] haystack, byte[] needle) {
        outer:
        for (int i = 0; i + needle.length <= haystack.length; i++) {
            for (int j = 0; j < needle.length; j++) {
                if (haystack[i + j] != needle[j]) continue outer;
            }
            return i;
        }
        return -1;
    }

    public static void main(String[] args) throws Exception {
        File dir = Files.createTempDirectory("engine-test").toFile();
        File outDir = new File(dir, "out");

        // 1) 明文（带外层文件夹+config）→ 加密 → 解密，核心文件哈希一致、config 被剥掉
        File plain = makePlainSave(dir, "我的世界存档");
        var enc = SaveDecryptEngine.process(plain, outDir,
                SaveDecryptEngine.Mode.ENCRYPT, "", true, null);
        check(enc.output.exists(), "encrypt produces file");
        var scan = SaveDecryptEngine.scan(enc.output);
        check(scan.encrypted == 3, "scan encrypted count=3 (CURRENT/MANIFEST/ldb), got " + scan.encrypted);
        check("88329851".equals(scan.keyText), "scan key default, got " + scan.keyText);
        check("测试世界".equals(scan.worldName), "scan world name");
        var dec = SaveDecryptEngine.process(enc.output, outDir,
                SaveDecryptEngine.Mode.DECRYPT, "", true, null);
        check(dec.output.getName().endsWith(".mcworld"), "decrypt exports .mcworld");
        Map<String, String> decHashes = hashes(dec.output);
        check(!decHashes.containsKey("config"), "config stripped");
        check(decHashes.containsKey("level.dat") && decHashes.containsKey("db/CURRENT"),
                "root layout, no outer folder");
        // 与明文核心比对（明文带外层前缀，手动对齐）
        Map<String, String> plainHashes = hashes(plain);
        for (String name : decHashes.keySet()) {
            check(decHashes.get(name).equals(plainHashes.get("我的世界存档/" + name)),
                    "roundtrip hash " + name);
        }

        // 2) 自定义密钥往返 + 扫描反推
        var enc2 = SaveDecryptEngine.process(plain, outDir,
                SaveDecryptEngine.Mode.ENCRYPT, "mykey123", true, null);
        var scan2 = SaveDecryptEngine.scan(enc2.output);
        check("mykey123".equals(scan2.keyText), "scan custom key, got " + scan2.keyText);
        var dec2 = SaveDecryptEngine.process(enc2.output, outDir,
                SaveDecryptEngine.Mode.DECRYPT, "", true, null);
        check(hashes(dec2.output).equals(decHashes), "custom key roundtrip hashes");

        // 3) 已解密再解密报错；已加密再加密报错
        expectError(() -> SaveDecryptEngine.process(dec.output, outDir,
                SaveDecryptEngine.Mode.DECRYPT, "", true, null), "already decrypted blocked");
        expectError(() -> SaveDecryptEngine.process(enc.output, outDir,
                SaveDecryptEngine.Mode.ENCRYPT, "", true, null), "already encrypted blocked");

        // 4) 旧版 AES 魔数只识别报错
        File oldSave = new File(dir, "old.zip");
        try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(oldSave))) {
            write(out, "level.dat", "x".getBytes(StandardCharsets.UTF_8));
            write(out, "db/CURRENT", new byte[]{(byte) 0x90, 0x1D, 0x30, 0x01, 1, 2, 3});
        }
        var oldScan = SaveDecryptEngine.scan(oldSave);
        check(oldScan.oldEncrypted == 1, "old magic scanned");
        expectError(() -> SaveDecryptEngine.process(oldSave, outDir,
                SaveDecryptEngine.Mode.DECRYPT, "", true, null), "old encryption blocked");

        // 5) 路径穿越拒绝
        File evil = new File(dir, "evil.zip");
        try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(evil))) {
            write(out, "../level.dat", "x".getBytes(StandardCharsets.UTF_8));
        }
        expectError(() -> SaveDecryptEngine.scan(evil), "traversal rejected");

        // 6) 非存档报错
        File notSave = new File(dir, "not.zip");
        try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(notSave))) {
            write(out, "readme.txt", "hi".getBytes(StandardCharsets.UTF_8));
        }
        expectError(() -> SaveDecryptEngine.scan(notSave), "not a save rejected");

        // 6.5) 密钥校验：8 字节 / 16 位十六进制 / 留空默认，非法报错
        check(SaveDecryptEngine.parseKey("").length == 8, "empty key = default");
        check(SaveDecryptEngine.parseKey("mykey123").length == 8, "8-byte key ok");
        check(SaveDecryptEngine.parseKey("0123456789abcdef").length == 8, "16-hex key ok");
        expectError(() -> SaveDecryptEngine.parseKey("short"), "short key rejected");
        expectError(() -> SaveDecryptEngine.parseKey("0123456789abcdeg"), "non-hex key rejected");

        // 6.6) 扫描结构化字段：hasDb/currentEncrypted/encryptable
        check(scan.hasDb && scan.currentEncrypted && scan.encryptable == 3,
                "scan structured fields");
        var plainScan = SaveDecryptEngine.scan(plain);
        check(plainScan.hasDb && !plainScan.currentEncrypted
                && plainScan.encryptable == 3, "plain scan structured fields");

        // 6.7) 取消真停：cancelled 为真立即抛 CancellationException 且不产出
        int beforeCancel = outDir.list() == null ? 0 : outDir.list().length;
        boolean cancelledThrown = false;
        try {
            SaveDecryptEngine.process(plain, outDir,
                    SaveDecryptEngine.Mode.ENCRYPT, "", true, null,
                    () -> true, "plain.zip");
        } catch (java.util.concurrent.CancellationException e) {
            cancelledThrown = true;
        }
        check(cancelledThrown, "cancellation throws");
        int afterCancel = outDir.list() == null ? 0 : outDir.list().length;
        check(afterCancel == beforeCancel, "cancellation leaves no output");

        // 6.8) 大小写变体双世界判歧义，不静默合并
        File caseWorlds = new File(dir, "case.zip");
        try (ZipOutputStream out = new ZipOutputStream(
                new FileOutputStream(caseWorlds))) {
            write(out, "World/level.dat", "x".getBytes(StandardCharsets.UTF_8));
            write(out, "world/level.dat", "y".getBytes(StandardCharsets.UTF_8));
        }
        expectError(() -> SaveDecryptEngine.scan(caseWorlds),
                "case-variant worlds ambiguous");

        // 6.9) 完整性检测：明文/加密/截断/非存档/CRC 损坏/旧魔数，且只读
        var plainReport = SaveDecryptEngine.checkIntegrity(plain);
        check(plainReport.verdict == SaveDecryptEngine.Verdict.PLAIN,
                "integrity plain verdict, got " + plainReport.verdict);
        check(plainReport.items.size() == 8, "integrity 8 items");
        var encReport = SaveDecryptEngine.checkIntegrity(enc.output);
        check(encReport.verdict == SaveDecryptEngine.Verdict.OK_DECRYPTABLE,
                "integrity encrypted verdict, got " + encReport.verdict);
        check(encReport.items.stream().allMatch(
                i -> i.status == SaveDecryptEngine.CheckStatus.PASS),
                "integrity encrypted all pass");

        byte[] encBytes = Files.readAllBytes(enc.output.toPath());
        File truncatedFile = new File(dir, "truncated.zip");
        Files.write(truncatedFile.toPath(),
                java.util.Arrays.copyOf(encBytes, encBytes.length / 2));
        check(SaveDecryptEngine.checkIntegrity(truncatedFile).verdict
                        == SaveDecryptEngine.Verdict.TRUNCATED,
                "integrity truncated verdict");

        File textFile = new File(dir, "note.txt");
        Files.writeString(textFile.toPath(), "not a zip at all");
        check(SaveDecryptEngine.checkIntegrity(textFile).verdict
                        == SaveDecryptEngine.Verdict.NOT_A_SAVE,
                "integrity not-zip verdict");
        check(SaveDecryptEngine.checkIntegrity(notSave).verdict
                        == SaveDecryptEngine.Verdict.NOT_A_SAVE,
                "integrity plain-zip-not-save verdict");
        check(SaveDecryptEngine.checkIntegrity(oldSave).verdict
                        == SaveDecryptEngine.Verdict.OLD_ENCRYPTED,
                "integrity old-magic verdict");

        // STORED 条目翻转数据字节 -> CRC 不符 -> 真损坏
        File storedSave = new File(dir, "stored.zip");
        byte[] marker = "CRC-MARKER-DATA-0123456789".getBytes(StandardCharsets.UTF_8);
        try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(storedSave))) {
            writeStored(out, "level.dat", "level-data-1234567890".getBytes(StandardCharsets.UTF_8));
            writeStored(out, "db/CURRENT", "MANIFEST-000006\n".getBytes(StandardCharsets.UTF_8));
            writeStored(out, "db/MANIFEST-000006", marker);
        }
        check(SaveDecryptEngine.checkIntegrity(storedSave).verdict
                        == SaveDecryptEngine.Verdict.PLAIN,
                "integrity stored plain verdict");
        byte[] storedBytes = Files.readAllBytes(storedSave.toPath());
        int markerAt = indexOf(storedBytes, marker);
        check(markerAt > 0, "stored marker located");
        storedBytes[markerAt] ^= 0xFF;
        File corruptSave = new File(dir, "corrupt.zip");
        Files.write(corruptSave.toPath(), storedBytes);
        var corruptReport = SaveDecryptEngine.checkIntegrity(corruptSave);
        check(corruptReport.verdict == SaveDecryptEngine.Verdict.DAMAGED,
                "integrity crc-corrupt verdict, got " + corruptReport.verdict);
        check(corruptReport.items.get(2).status
                        == SaveDecryptEngine.CheckStatus.FAIL,
                "integrity crc item fails");

        // 只读：检测前后文件字节不变
        byte[] beforeCheck = Files.readAllBytes(enc.output.toPath());
        SaveDecryptEngine.checkIntegrity(enc.output);
        check(java.util.Arrays.equals(beforeCheck,
                        Files.readAllBytes(enc.output.toPath())),
                "integrity check is read-only");

        // 7) 真实样本往返（可选参数）
        if (args.length > 0) {
            File sample = new File(args[0]);
            var sampleEnc = SaveDecryptEngine.process(sample, outDir,
                    SaveDecryptEngine.Mode.ENCRYPT, "", true, null);
            var sampleDec = SaveDecryptEngine.process(sampleEnc.output, outDir,
                    SaveDecryptEngine.Mode.DECRYPT, "", true, null);
            check(hashes(sampleDec.output).equals(hashes(sample)),
                    "real sample roundtrip hashes identical");
        }

        System.out.println("ALL " + passed + " CHECKS PASSED");
    }

    interface ThrowingRunnable { void run() throws Exception; }

    static void expectError(ThrowingRunnable r, String name) {
        try {
            r.run();
        } catch (Exception e) {
            check(true, name + " (" + e.getMessage() + ")");
            return;
        }
        check(false, name + " - no error thrown");
    }
}
