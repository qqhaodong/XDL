package com.personal.xdl;

import org.json.*;

import java.net.URI;
import java.util.Locale;

final class MediaItem {
    final String post, quality, url, thumb;
    final int index;
    final boolean video, quoted;

    MediaItem(
            String post,
            int index,
            String quality,
            String url,
            String thumb,
            boolean video,
            boolean quoted) {
        this.post = post;
        this.index = index;
        this.quality = quality;
        this.url = url;
        this.thumb = thumb;
        this.video = video;
        this.quoted = quoted;
    }

    static boolean trusted(String url, String host) {
        try {
            URI u = URI.create(url);
            return "https".equalsIgnoreCase(u.getScheme())
                    && host.equalsIgnoreCase(u.getHost())
                    && u.getUserInfo() == null
                    && (u.getPort() == -1 || u.getPort() == 443);
        } catch (RuntimeException e) {
            return false;
        }
    }

    boolean valid() {
        return post.matches("[0-9]{1,24}")
                && index > 0
                && index <= 16
                && (video
                        ? trusted(url, "video.twimg.com")
                                && quality.matches("[0-9]{1,5}x[0-9]{1,5}")
                        : trusted(url, "pbs.twimg.com")
                                && url.startsWith("https://pbs.twimg.com/media/"));
    }

    String key() {
        return post + (video ? ":v" + index + ":" + quality : ":i" + URI.create(url).getPath());
    }

    String ext() {
        if (video) return "mp4";
        String path = url.toLowerCase(Locale.ROOT);
        for (String type : new String[] {"png", "webp", "gif"}) {
            if (path.contains("format=" + type) || path.contains("." + type)) return type;
        }
        return "jpg";
    }

    String label() {
        return (video ? "视频 " + index + " · " + quality.replace("x", "×") : "图片 " + index + " · 原图")
                + (quoted ? " · 引用媒体" : "");
    }

    JSONObject json() throws JSONException {
        return new JSONObject()
                .put("post", post)
                .put("i", index)
                .put("q", quality)
                .put("url", url)
                .put("thumb", thumb)
                .put("video", video)
                .put("quote", quoted);
    }

    static MediaItem from(JSONObject j) throws JSONException {
        return new MediaItem(
                j.getString("post"),
                j.getInt("i"),
                j.getString("q"),
                j.getString("url"),
                j.optString("thumb"),
                j.getBoolean("video"),
                j.optBoolean("quote"));
    }
}
