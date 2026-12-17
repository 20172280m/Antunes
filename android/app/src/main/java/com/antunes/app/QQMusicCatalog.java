package com.antunes.app;

import org.json.JSONArray;
import org.json.JSONObject;
import org.json.JSONException;

final class QQMusicCatalog {
    private QQMusicCatalog() {}

    static String httpsUrl(String raw) {
        if (raw == null) return "";
        String s = raw.trim();
        if (s.startsWith("//")) return "https:" + s;
        if (s.startsWith("http://")) return "https://" + s.substring(7);
        return s;
    }

    static String unescapeHtml(String raw) {
        if (raw == null || raw.isEmpty()) return "";
        return raw
            .replace("&apos;", "'")
            .replace("&#39;", "'")
            .replace("&quot;", "\"")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&#10;", "\n")
            .replace("&#13;", "\r")
            .replace("&amp;", "&");
    }

    static JSONObject normalizeQQSong(JSONObject s, int fallbackIndex) throws JSONException {
        String mid = s.optString("mid", s.optString("songmid", "")).trim();
        JSONObject fileObj = s.optJSONObject("file");
        String mediaMid = mid;
        for (JSONObject fields : new JSONObject[]{fileObj, s}) {
            if (fields == null) continue;
            for (String key : new String[]{"media_mid", "mediaMid", "strMediaMid"}) {
                if (fields.isNull(key)) continue;
                String value = fields.optString(key, "").trim();
                if (!value.isEmpty() && !value.equals(mid)) { mediaMid = value; break; }
            }
            if (!mediaMid.equals(mid)) break;
        }
        long id = s.optLong("id", s.optLong("songid", 0L));
        if (id <= 0) id = Math.abs((long) mid.hashCode()) + 1_000_000_000L;
        String name = s.optString("name", s.optString("songname", "未知歌曲"));
        JSONArray singers = s.optJSONArray("singer");
        JSONArray ar = new JSONArray();
        if (singers != null) {
            for (int j = 0; j < singers.length(); j++) {
                JSONObject sg = singers.optJSONObject(j);
                if (sg == null) continue;
                ar.put(new JSONObject()
                    .put("id", sg.optLong("id", 0))
                    .put("mid", sg.optString("mid", ""))
                    .put("name", sg.optString("name", "")));
            }
        }
        JSONObject album = s.optJSONObject("album");
        String albumName = album != null ? album.optString("name", "") : s.optString("albumname", "");
        String albumMid = album != null ? album.optString("mid", "") : s.optString("albummid", "");
        long albumId = album != null ? album.optLong("id", 0) : s.optLong("albumid", 0);
        String cover = albumMid.isEmpty() ? "" : ("https://y.gtimg.cn/music/photo_new/T002R800x800M000" + albumMid + ".jpg");
        long dt = s.optLong("interval", 0) * 1000L;
        return new JSONObject()
            .put("id", id)
            .put("mid", mid)
            .put("mediaMid", mediaMid)
            .put("name", name)
            .put("ar", ar)
            .put("al", new JSONObject().put("id", albumId).put("mid", albumMid).put("name", albumName).put("picUrl", cover))
            .put("dt", dt)
            .put("platform", "qq");
    }

    static int categoryIdFor(String name) {
        if (name == null) return 10000000;
        switch (name) {
            case "华语": return 165;
            case "流行": return 6;
            case "摇滚": return 11;
            case "民谣": return 28;
            case "电子": return 24;
            case "轻音乐": return 15;
            case "影视原声": return 133;
            case "ACG": return 39;
            case "欧美": return 167;
            case "日语": return 169;
            case "韩语": return 168;
            case "说唱": return 18;
            case "古风": return 194;
            case "爵士": return 12;
            case "古典": return 13;
            case "R&B": return 8;
            default: return 10000000;
        }
    }

    static JSONArray normalizeCommentList(JSONArray list) throws JSONException {
        JSONArray out = new JSONArray();
        if (list == null) return out;
        for (int i = 0; i < list.length(); i++) {
            JSONObject c = list.optJSONObject(i);
            if (c == null) continue;
            String content = unescapeHtml(c.optString("rootcommentcontent", c.optString("commentcontent", c.optString("content", "")))).replaceAll("\\[em\\]e\\d+\\[/em\\]", "").trim();
            if (content.isEmpty()) continue;
            long sec = c.optLong("time", 0L);
            out.put(new JSONObject()
                .put("commentId", c.optString("commentid", String.valueOf(i)))
                .put("content", content)
                .put("time", sec > 10_000_000_000L ? sec : sec * 1000L)
                .put("likedCount", c.optLong("praisenum", 0L))
                .put("liked", c.optInt("ispraise", 0) == 1)
                .put("user", new JSONObject()
                    .put("nickname", c.optString("nick", "QQ音乐用户"))
                    .put("avatarUrl", httpsUrl(c.optString("avatarurl", "")))));
        }
        return out;
    }
}
