package com.antunes.app;

import android.content.Context;
import android.media.MediaMetadataRetriever;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.util.AtomicFile;
import org.json.JSONObject;
import java.io.*;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.UUID;

final class OfflineDownload {
    record Entry(File audio, JSONObject metadata) {}

    static String owner(MusicApi api, QQMusicAuth qq, ExtraPlatformAuth extra) {
        try {
            if (extra.isLoggedIn() && !extra.activeScope().isEmpty()) return extra.activeScope();
            if (qq.isLoggedIn()) {
                String uin = qq.status().optString("uin").trim();
                if (!uin.isEmpty()) return "qq:" + uin;
            }
            if (api.activeAccountId() > 0) return "ne:" + api.activeAccountId();
        } catch (Exception ignored) {}
        return "guest";
    }

    static File directory(Context context, String owner) {
        return new File(context.getFilesDir(), "audio/accounts/" + owner.replaceAll("[^A-Za-z0-9._-]", "_"));
    }

    static AtomicFile metadata(File dir, String key) { return new AtomicFile(new File(dir, key + ".json")); }

    static synchronized Entry read(File dir, String key, String owner) {
        if (!key.matches("[a-z0-9_]+")) return null;
        try {
            JSONObject info = new JSONObject(new String(metadata(dir, key).readFully(), StandardCharsets.UTF_8));
            if (owner != null && !info.optString("owner", owner).equals(owner)) return null;
            String name = info.optString("audioName", key + ".audio");
            if (!name.equals(key + ".audio") && !name.matches(key + "-[0-9a-f-]{36}\\.audio")) return null;
            File audio = new File(dir, name);
            return audio.isFile() ? new Entry(audio, info) : null;
        } catch (Exception ignored) { return null; }
    }

    // Publish the new audio and its metadata together: until the pointer commits, readers still see the prior pair.
    static synchronized void publish(File dir, String key, File pending, JSONObject info, String owner) throws Exception {
        Entry previous = read(dir, key, owner);
        File audio = new File(dir, key + "-" + UUID.randomUUID() + ".audio");
        info.put("owner", owner).put("audioName", audio.getName()).put("bytes", pending.length());
        if (!pending.renameTo(audio)) throw new IOException("音频保存失败");
        AtomicFile metadata = metadata(dir, key);
        FileOutputStream stream = null;
        try {
            stream = metadata.startWrite();
            stream.write(info.toString().getBytes(StandardCharsets.UTF_8));
            metadata.finishWrite(stream);
            stream = null;
            Entry saved = read(dir, key, owner);
            if (saved == null || !saved.audio().equals(audio)) throw new IOException("元数据保存失败");
        } catch (Exception e) {
            if (stream != null) metadata.failWrite(stream);
            audio.delete();
            throw e;
        }
        if (previous != null) previous.audio().delete();
    }

    static synchronized void delete(File dir, String key, String owner) throws IOException {
        Entry entry = read(dir, key, owner);
        if (entry == null) return;
        if (!entry.audio().delete()) throw new IOException("文件删除失败");
        metadata(dir, key).delete();
    }

    static synchronized void migrateLegacy(Context context, String owner) {
        if ("guest".equals(owner)) return;
        File root = new File(context.getFilesDir(), "audio");
        File target = directory(context, owner);
        if (!target.isDirectory() && !target.mkdirs()) return;
        // Recover explicitly owned downloads, including copies misplaced by older migrations. Keep ambiguous and conflicting originals.
        migrateFrom(root, target, owner);
        File[] accounts = new File(root, "accounts").listFiles(File::isDirectory);
        if (accounts != null) for (File from : accounts) if (!from.equals(target)) migrateFrom(from, target, owner);
    }

    private static void migrateFrom(File from, File target, String owner) {
        File[] records = from.listFiles((dir, name) -> name.endsWith(".json"));
        if (records == null) return;
        for (File record : records) {
            String key = record.getName().substring(0, record.getName().length() - 5);
            Entry entry = read(from, key, owner);
            if (entry == null || !owner.equals(entry.metadata().optString("owner")) ||
                    metadata(target, key).getBaseFile().exists()) continue;
            File tmp = null;
            try {
                tmp = File.createTempFile("migration-", ".part", target);
                try (InputStream input = new FileInputStream(entry.audio()); FileOutputStream output = new FileOutputStream(tmp)) {
                    byte[] buffer = new byte[32768];
                    for (int n; (n = input.read(buffer)) != -1;) output.write(buffer, 0, n);
                    output.getFD().sync();
                }
                publish(target, key, tmp, entry.metadata(), owner);
                if (entry.audio().delete()) metadata(from, key).delete();
            } catch (Exception ignored) {
                // The original remains accessible to a future migration.
            } finally {
                if (tmp != null) tmp.delete();
            }
        }
    }

    static File qishuiLocalFile(Context context, String address) throws Exception {
        File root = new File(context.getCacheDir(), "qishui_audio").getCanonicalFile();
        File file = new File(URI.create(address)).getCanonicalFile();
        if (!root.equals(file.getParentFile()) || !file.isFile()) throw new IOException("无效的本地音频");
        return file;
    }

    static boolean completeRange(String range, long total) {
        return total > 0 && ("bytes 0-" + (total - 1) + "/" + total).equals(range);
    }

    static boolean coversTrack(long duration, long expected) {
        return duration >= 1000 && (expected < 15000 || duration >= expected * .92 || expected - duration <= 4000);
    }

    /// 同一等级的不同叫法：网易云「无损」= QQ「SQ」，网易云「Hi-Res」= QQ「高解析」。
    static boolean sameLevel(String a, String b) {
        String x = canonicalLevel(a), y = canonicalLevel(b);
        return !x.isEmpty() && x.equals(y);
    }

    private static String canonicalLevel(String quality) {
        if (quality == null) return "";
        String value = quality.trim().toLowerCase(java.util.Locale.ROOT);
        return "higher".equals(value) ? "exhigh" : value;   // 旧版本存下的「较高」
    }

    /// 别的账号下载过的同一首：列表仍按账号过滤，播放可以借用。
    static Entry anyAccount(Context context, String key, String requestedQuality) {
        File[] dirs = new File(context.getFilesDir(), "audio/accounts").listFiles();
        if (dirs == null) return null;
        for (File dir : dirs) {
            if (!dir.isDirectory()) continue;
            Entry entry = read(dir, key, null);
            if (entry != null && sameLevel(quality(entry), requestedQuality)) return entry;
        }
        return null;
    }

    /**
     * 「本地文件大于一切」：同一首在本机任意账号、任意平台下过，只要档位正好是当前所选音质就直接用。
     * 跨平台不能按编号找（网易云与 QQ 的同一首歌 id 不同），所以按离线元数据里的歌名/歌手/时长认歌
     * （{@link PlaybackSources#sameSong}，与 iOS 同一套规则）。
     * preferredOwner 的目录先查，其余账号按目录名排序，同一档位有多份时选择稳定。
     */
    static Entry anyAccountAnyPlatform(Context context, JSONObject track, String requestedQuality, String preferredOwner) {
        // 云盘曲目没有可靠的平台编号，同名可能不是同一份录音，不参与借用。
        if (track.has("pc") || !track.optString("kugouCloudAudioId", "").isEmpty()) return null;
        File[] dirs = new File(context.getFilesDir(), "audio/accounts").listFiles(File::isDirectory);
        if (dirs == null) return null;
        File own = preferredOwner == null ? null : directory(context, preferredOwner);
        Arrays.sort(dirs, (a, b) -> a.equals(own) != b.equals(own)
                ? (a.equals(own) ? -1 : 1) : a.getName().compareTo(b.getName()));
        for (File dir : dirs) {
            File[] records = dir.listFiles((d, name) -> name.endsWith(".json"));
            if (records == null) continue;
            Arrays.sort(records);
            for (File record : records) {
                String key = record.getName().substring(0, record.getName().length() - 5);
                Entry entry = read(dir, key, null);   // 指针与音频文件都校验过，坏记录自然跳过
                if (entry == null || !PlaybackSources.sameSong(track, entry.metadata())) continue;
                if (sameLevel(quality(entry), requestedQuality)) return entry;
            }
        }
        return null;
    }

    static String quality(Entry entry) {
        String recorded = entry.metadata().optString("quality", "");
        if (!recorded.isEmpty()) return recorded;
        try { return inspect(entry.audio(), entry.metadata().optLong("duration", entry.metadata().optLong("dt", 0)), false); }
        catch (IOException ignored) { return ""; }
    }

    static String verify(File file, long expectedDurationMs) throws IOException {
        return inspect(file, expectedDurationMs, true);
    }

    private static long lastAudioSampleMs(File file) throws IOException {
        MediaExtractor extractor = new MediaExtractor();
        try {
            extractor.setDataSource(file.getAbsolutePath());
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                String mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME);
                if (mime == null || !mime.startsWith("audio/")) continue;
                extractor.selectTrack(i);
                long last = -1;
                do {
                    last = Math.max(last, extractor.getSampleTime());
                } while (extractor.advance());
                return last < 0 ? -1 : last / 1000;
            }
            return -1;
        } finally { extractor.release(); }
    }

    private static String inspect(File file, long expectedDurationMs, boolean checkSamples) throws IOException {
        if (file.length() < 4096) throw new IOException("音频下载不完整");
        byte[] header = new byte[42];
        int read = 0;
        try (InputStream input = new FileInputStream(file)) {
            for (int n; read < header.length && (n = input.read(header, read, header.length - read)) > 0;) read += n;
        }
        boolean flac = read >= 4 && header[0]=='f' && header[1]=='L' && header[2]=='a' && header[3]=='C';
        MediaMetadataRetriever retriever = new MediaMetadataRetriever();
        try {
            retriever.setDataSource(file.getAbsolutePath());
            long duration = Long.parseLong(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION));
            if (!"yes".equals(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO))
                    || !coversTrack(duration, expectedDurationMs))
                throw new IOException("音频不完整或只有试听");
            if (checkSamples && !coversTrack(lastAudioSampleMs(file), Math.max(duration, expectedDurationMs)))
                throw new IOException("音频数据未覆盖整曲");
            // Leading tags can precede STREAMINFO. The extractor still identifies FLAC.
            if (flac || "audio/flac".equalsIgnoreCase(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE))) {
                if (flac && read == 42 && (header[4] & 0x7f) == 0 && header[5] == 0 && header[6] == 0 && header[7] == 34) {
                    long info = 0;
                    for (int i = 18; i < 26; i++) info = (info << 8) | (header[i] & 255L);
                    if ((info >>> 44) > 48_000 || ((info >>> 36) & 31) + 1 > 16) return "hires";
                }
                return "lossless";
            }
            double bitrate = file.length() * 8000.0 / duration;
            return bitrate <= 128_000 ? "standard" : bitrate <= 192_000 ? "higher" : "exhigh";
        } catch (RuntimeException e) {
            throw new IOException("下载的内容不是可播放音频", e);
        } finally { try { retriever.release(); } catch (Exception ignored) {} }
    }
}
