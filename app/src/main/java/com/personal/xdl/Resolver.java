package com.personal.xdl;

import org.jsoup.Connection;
import org.jsoup.Jsoup;
import org.jsoup.nodes.*;

import java.io.IOException;
import java.util.*;
import java.util.regex.*;

/**
 * The public video parser receives only a canonical post URL. WebView data never enters this
 * client.
 */
final class Resolver {
    private static final String BASE = "https://twittervideodownloader.com";
    private static final Pattern SIZE = Pattern.compile("(\\d{2,5})[x×](\\d{2,5})");
    private final Map<String, List<List<MediaItem>>> cache = new LinkedHashMap<>();
    private final Map<String, Long> fetched = new HashMap<>();
    private long lastRequest;

    static int height(MediaItem item) {
        String[] parts = item.quality.split("x");
        return Math.min(Integer.parseInt(parts[0]), Integer.parseInt(parts[1]));
    }

    static MediaItem choose(List<MediaItem> variants, String preference) throws IOException {
        if (variants.isEmpty()) throw new IOException("未找到可用清晰度");
        int max =
                preference.matches("[0-9]+p")
                        ? Integer.parseInt(preference.replace("p", ""))
                        : Integer.MAX_VALUE;
        for (MediaItem m : variants)
            if (m.quality.equals(preference) || (max != Integer.MAX_VALUE && height(m) <= max))
                return m;
        return variants.get(max == Integer.MAX_VALUE ? 0 : variants.size() - 1);
    }

    static List<List<MediaItem>> parse(String id, Document doc, boolean quote) throws IOException {
        List<List<MediaItem>> groups = new ArrayList<>();
        for (Element card : doc.select(".card")) {
            Element img = card.selectFirst("img[src]");
            String thumb = img == null ? "" : img.attr("src");
            Map<String, MediaItem> byQuality = new LinkedHashMap<>();
            for (Element a : card.select("a[href]")) {
                String href = a.attr("href");
                Matcher size = SIZE.matcher(a.attr("data-filename") + " " + a.text() + " " + href);
                if (!size.find() || !href.contains(".mp4")) continue;
                String q = size.group(1) + "x" + size.group(2);
                MediaItem item = new MediaItem(id, groups.size() + 1, q, href, thumb, true, quote);
                if (item.valid()) byQuality.putIfAbsent(q, item);
            }
            if (!byQuality.isEmpty()) {
                List<MediaItem> variants = new ArrayList<>(byQuality.values());
                variants.sort(Comparator.comparingInt(Resolver::height).reversed());
                groups.add(variants);
            }
        }
        if (groups.isEmpty()) throw new IOException("未找到可播放的公开视频，请稍后重试");
        return groups;
    }

    synchronized List<List<MediaItem>> videos(String id, boolean quote, boolean refresh)
            throws IOException {
        if (!id.matches("[0-9]{1,24}")) throw new IOException("推文地址无效");
        String key = id + ":" + quote;
        if (!refresh && System.currentTimeMillis() - fetched.getOrDefault(key, 0L) < 240000)
            return cache.get(key);
        long wait = 1100 - (System.currentTimeMillis() - lastRequest);
        if (wait > 0)
            try {
                Thread.sleep(wait);
            } catch (InterruptedException e) {
                throw new IOException(e);
            }
        lastRequest = System.currentTimeMillis();
        Connection client =
                Jsoup.newSession()
                        .timeout(45000)
                        .userAgent(
                                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36"
                                        + " (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36");
        Document start = client.newRequest().url(BASE + "/en/").get();
        Element form = start.selectFirst("form:has(input[name=tweet])");
        if (form == null) throw new IOException("解析服务暂时不可用");
        Connection req =
                client.newRequest()
                        .url(BASE + "/download")
                        .referrer(BASE + "/en/")
                        .header("Origin", BASE)
                        .data("tweet", "https://x.com/i/status/" + id);
        for (Element field : form.select("input[type=hidden][name]")) {
            String name = field.attr("name");
            if (name.equals("gql") || name.equals("csrfmiddlewaretoken"))
                req.data(name, field.val());
        }
        List<List<MediaItem>> result = parse(id, req.post(), quote);
        if (cache.size() >= 48) {
            cache.clear();
            fetched.clear();
        }
        fetched.put(key, System.currentTimeMillis());
        cache.put(key, result);
        return result;
    }
}
