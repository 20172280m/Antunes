package com.antunes.app;

import java.util.Locale;

final class PlatformQuality {
    private PlatformQuality() {}

    static String mapKugouQuality(String q) {
        if ("hires".equals(q) || "jymaster".equals(q) || "sky".equals(q) || "jyeffect".equals(q)) return "high";
        if ("lossless".equals(q)) return "flac";
        if ("exhigh".equals(q) || "higher".equals(q)) return "320";
        return "128";
    }

    static String mapBodianBitrate(String q) {
        if ("hires".equals(q) || "jymaster".equals(q) || "sky".equals(q) || "jyeffect".equals(q) || "lossless".equals(q)) return "2000kflac";
        if ("exhigh".equals(q) || "higher".equals(q)) return "320kmp3";
        return "128kmp3";
    }

    static int qualityRank(String q) {
        if ("standard".equals(q)) return 0;
        if ("higher".equals(q)) return 1;
        if ("exhigh".equals(q)) return 2;
        if ("lossless".equals(q)) return 3;
        if ("hires".equals(q) || "sky".equals(q) || "jyeffect".equals(q) || "jymaster".equals(q)) return 4;
        return 2;
    }

    static String inferServedQuality(String ext, int rawBitrate, String reportedQuality, String requested) {
        String reported = reportedQuality != null ? reportedQuality.trim().toLowerCase(Locale.ROOT) : "";
        switch (reported) {
            case "hires":
            case "hi-res":
            case "high":
                return "hires";
            case "flac":
            case "lossless":
            case "sq":
                return "lossless";
            case "320":
            case "exhigh":
            case "hq":
                return "exhigh";
            case "192":
            case "higher":
                return "higher";
            case "128":
            case "standard":
                return "standard";
            default:
                break;
        }
        String fmt = ext != null ? ext.toLowerCase(Locale.ROOT) : "";
        String req = MusicApi.normalizeQuality(requested);
        if ("flac".equals(fmt) || "ape".equals(fmt) || "wav".equals(fmt)) {
            return qualityRank(req) >= 4 ? "hires" : "lossless";
        }
        if ("exhigh".equals(req) || "higher".equals(req) || "standard".equals(req)) return req;
        int bps = rawBitrate > 0 ? (rawBitrate < 10_000 ? rawBitrate * 1000 : rawBitrate) : 0;
        return bps >= 256_000 ? "exhigh" : "standard";
    }

    static String mapQishuiStreamQuality(String rawQuality, String format, int bps) {
        String fmt = format != null ? format.toLowerCase(Locale.ROOT) : "";
        String name = rawQuality != null ? rawQuality.toLowerCase(Locale.ROOT).replace("_", "").replace("-", "") : "";
        boolean losslessFormat = "flac".equals(fmt) || "alac".equals(fmt) || "wav".equals(fmt)
                || "ape".equals(fmt) || "dsd".equals(fmt) || "aiff".equals(fmt);
        if (losslessFormat) {
            return name.contains("hires") ? "hires" : "lossless";
        }
        if (name.contains("highest") || name.contains("exhigh")) return "exhigh";
        if (name.contains("higher")) return "higher";
        if (name.contains("medium") || name.contains("standard") || name.contains("lower")) return "standard";
        return bps >= 256_000 ? "exhigh" : bps >= 96_000 ? "higher" : "standard";
    }
}
