package com.personal.xdl;

import static com.personal.xdl.Ui.*;

import android.app.*;
import android.graphics.*;
import android.net.Uri;
import android.view.*;
import android.widget.*;

import org.json.*;
import org.jsoup.Jsoup;

import java.io.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;

final class MediaActions {
    private final MainActivity a;
    private final Downloads downloads;
    private final ExecutorService images = Executors.newFixedThreadPool(3);
    private final ExecutorService parse = Executors.newSingleThreadExecutor();
    private final Set<String> pending = new HashSet<>();
    private Viewer viewer;
    private boolean destroyed;

    MediaActions(MainActivity a) {
        this.a = a;
        this.downloads = a.downloads;
    }

    void tap(String method, JSONObject p) {
        String post = p.optString("tweetId");
        if (!post.matches("[0-9]{1,24}") || viewer != null) return;
        boolean video = method.equals("media.videoTapped"),
                photo = method.equals("media.imageTapped");
        boolean quoted = p.optBoolean("isQuote");
        if (!video && !photo) {
            List<Job> paused = new ArrayList<>();
            for (Job j : downloads.list(false))
                if (j.item.post.equals(post) && j.state.canStart()) paused.add(j);
            if (!paused.isEmpty()) {
                a.withWifiCheck(allow -> downloads.resume(paused, allow));
                return;
            }
        }
        if (!pending.add(post)) return;
        boolean needsVideos = video || !photo && p.optInt("videoDomCount") > 0;
        if (needsVideos) a.toast("正在解析视频…");
        parse.execute(
                () -> {
                    List<List<MediaItem>> groups = new ArrayList<>();
                    List<MediaItem> items = new ArrayList<>();
                    String error = "";
                    try {
                        if (needsVideos) groups = downloads.resolver.videos(post, quoted, false);
                    } catch (Exception e) {
                        error = "未能解析视频，请检查网络或稍后重试";
                    }
                    String pref = a.prefs.getString("quality", "best");
                    if (video) {
                        for (List<MediaItem> g : groups)
                            try {
                                items.add(Resolver.choose(g, pref));
                            } catch (IOException ignored) {
                            }
                    } else {
                        JSONArray array = p.optJSONArray(photo ? "images" : "items");
                        for (int i = 0; array != null && i < Math.min(16, array.length()); i++) {
                            JSONObject entry = array.optJSONObject(i);
                            if (entry == null) continue;
                            if ("video".equals(entry.optString("type"))) {
                                int index = entry.optInt("videoIndex", 1) - 1;
                                if (index >= 0 && index < groups.size())
                                    try {
                                        items.add(Resolver.choose(groups.get(index), pref));
                                    } catch (IOException ignored) {
                                    }
                            } else {
                                MediaItem item =
                                        new MediaItem(
                                                post,
                                                entry.optInt("imageIndex", i + 1),
                                                "orig",
                                                entry.optString("urlOrig"),
                                                entry.optString("previewUrl"),
                                                false,
                                                quoted);
                                if (item.valid()) items.add(item);
                            }
                        }
                        if (items.isEmpty() && !photo)
                            for (List<MediaItem> g : groups)
                                try {
                                    items.add(Resolver.choose(g, pref));
                                } catch (IOException ignored) {
                                }
                    }
                    List<List<MediaItem>> choices = groups;
                    String warning = error;
                    int index = video ? p.optInt("videoIndex", 1) - 1 : p.optInt("tappedIndex", 0);
                    a.runOnUiThread(
                            () -> {
                                pending.remove(post);
                                if (destroyed || a.isFinishing()) return;
                                if (!warning.isEmpty()) a.toast(warning);
                                if (items.isEmpty()) {
                                    if (warning.isEmpty()) a.toast("未找到可用媒体");
                                    return;
                                }
                                if (video || photo) {
                                    if (index < 0 || index >= items.size()) {
                                        a.toast("未找到对应的媒体");
                                        return;
                                    }
                                    open(items, index, choices, null);
                                } else if (items.size() == 1 && !items.get(0).video)
                                    enqueue(items, false);
                                else picker(items, choices);
                            });
                });
    }

    private void picker(List<MediaItem> items, List<List<MediaItem>> choices) {
        ScrollView scroller = new ScrollView(a);
        LinearLayout box = col(a);
        pad(box, 16, 10);
        scroller.addView(box);
        List<CheckBox> checks = new ArrayList<>();
        for (int i = 0; i < items.size(); i++) {
            int pos = i;
            MediaItem m = items.get(i);
            LinearLayout line = row(a);
            CheckBox check = new CheckBox(a);
            checks.add(check);
            Runnable show =
                    () -> {
                        MediaItem item = items.get(pos);
                        boolean active = downloads.find(item, false) != null;
                        check.setEnabled(!active);
                        check.setChecked(!active);
                        String label =
                                item.video
                                        ? a.getString(
                                                R.string.video_item,
                                                item.index,
                                                item.quality.replace("x", "×"))
                                        : a.getString(R.string.image_item, item.index);
                        if (item.quoted) label = a.getString(R.string.quoted_item, label);
                        if (active) label = a.getString(R.string.queued_item, label);
                        else if (downloads.find(item, true) != null) {
                            label = a.getString(R.string.downloaded_item, label);
                        }
                        check.setText(label);
                    };
            show.run();
            line.addView(check, wide());
            if (m.video && choices.size() >= m.index) {
                List<MediaItem> options = choices.get(m.index - 1);
                line.addView(
                        action(
                                a,
                                "清晰度",
                                BLUE,
                                PALE,
                                () -> {
                                    String[] labels = new String[options.size()];
                                    for (int j = 0; j < labels.length; j++)
                                        labels[j] = options.get(j).quality;
                                    new AlertDialog.Builder(a)
                                            .setTitle("选择清晰度")
                                            .setItems(
                                                    labels,
                                                    (d, k) -> {
                                                        items.set(pos, options.get(k));
                                                        show.run();
                                                    })
                                            .show();
                                }));
            }
            box.addView(line, MATCH, dp(a, 58));
        }
        AlertDialog dlg =
                new AlertDialog.Builder(a)
                        .setTitle("选择下载媒体")
                        .setView(scroller)
                        .setNegativeButton("取消", null)
                        .setPositiveButton("下载", null)
                        .create();
        dlg.show();
        dlg.getButton(AlertDialog.BUTTON_POSITIVE)
                .setOnClickListener(
                        v -> {
                            List<MediaItem> picked = new ArrayList<>();
                            for (int i = 0; i < checks.size(); i++)
                                if (checks.get(i).isChecked()) picked.add(items.get(i));
                            if (picked.isEmpty()) {
                                a.toast("请选择需要下载的媒体");
                                return;
                            }
                            enqueue(picked, false, dlg::dismiss);
                        });
    }

    void enqueue(List<MediaItem> items, boolean immediate) {
        enqueue(items, immediate, () -> {});
    }

    private void enqueue(List<MediaItem> items, boolean immediate, Runnable accepted) {
        List<MediaItem> add = new ArrayList<>();
        int duplicate = 0;
        for (MediaItem m : items) {
            Job active = downloads.find(m, false);
            if (active != null) {
                if (immediate && active.state.canStart()) {
                    a.withWifiCheck(
                            allow -> downloads.resume(Collections.singletonList(active), allow));
                    return;
                }
                continue;
            }
            if (downloads.find(m, true) != null) duplicate++;
            add.add(m);
        }
        if (add.isEmpty()) {
            a.toast("媒体已在下载队列中");
            return;
        }
        Runnable proceed =
                () -> {
                    boolean start = immediate || a.prefs.getBoolean("auto", false);
                    java.util.function.Consumer<Boolean> run =
                            allow -> {
                                downloads.add(add, start, allow);
                                accepted.run();
                                a.toast(start ? "已加入下载队列" : "已加入队列（暂停中），可在下载页手动开始");
                            };
                    if (immediate) a.withWifiCheck(run);
                    else run.accept(false);
                };
        if (duplicate > 0)
            confirm(a, "该媒体已下载过", duplicate + " 项已有下载记录。继续下载将保留原文件并新增一份。", "继续下载", proceed);
        else proceed.run();
    }

    void openLocal(Job j) {
        List<Job> group = new ArrayList<>();
        for (Job other : downloads.list(true))
            if (other.item.post.equals(j.item.post) && other.item.video == j.item.video)
                group.add(other);
        group.sort(Comparator.comparingInt(t -> t.item.index));
        List<MediaItem> items = new ArrayList<>();
        for (Job job : group) items.add(job.item);
        if (group.contains(j)) open(items, group.indexOf(j), Collections.emptyList(), group);
    }

    private void open(
            List<MediaItem> items, int index, List<List<MediaItem>> variants, List<Job> local) {
        close();
        viewer = new Viewer(a, items, index, variants, local);
    }

    void pause() {
        if (viewer != null) viewer.pause();
    }

    boolean close() {
        if (viewer == null) return false;
        viewer.dispose();
        viewer = null;
        return true;
    }

    void selfCheck() {
        a.toast("正在检查内置解析引擎…");
        parse.execute(
                () -> {
                    try {
                        boolean ready =
                                Jsoup.connect("https://twittervideodownloader.com/en/")
                                                .timeout(20000)
                                                .get()
                                                .selectFirst("form:has(input[name=tweet])")
                                        != null;
                        a.runOnUiThread(() -> a.toast(ready ? "解析服务可访问，已找到解析表单" : "未找到解析表单"));
                    } catch (IOException e) {
                        a.runOnUiThread(() -> a.toast("解析服务暂时不可用"));
                    }
                });
    }

    void image(ImageView view, String url, boolean small) {
        view.setTag(url);
        if (url.isEmpty()
                || !(url.startsWith("content://media/") || MediaItem.trusted(url, "pbs.twimg.com")))
            return;
        images.execute(
                () -> {
                    try {
                        Uri uri = Uri.parse(url);
                        if (small && "content".equals(uri.getScheme())) {
                            Bitmap thumbnail =
                                    a.getContentResolver()
                                            .loadThumbnail(
                                                    uri, new android.util.Size(200, 200), null);
                            showImage(view, url, thumbnail);
                            return;
                        }
                        ImageDecoder.Source src;
                        if ("content".equals(uri.getScheme()))
                            src = ImageDecoder.createSource(a.getContentResolver(), uri);
                        else {
                            HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
                            c.setInstanceFollowRedirects(false);
                            c.setReadTimeout(20000);
                            c.setConnectTimeout(12000);
                            try (InputStream in = c.getInputStream();
                                    ByteArrayOutputStream buf = new ByteArrayOutputStream()) {
                                byte[] bytes = new byte[32768];
                                int n;
                                while ((n = in.read(bytes)) > 0) {
                                    if (buf.size() > 32 * 1024 * 1024) throw new IOException();
                                    buf.write(bytes, 0, n);
                                }
                                src =
                                        ImageDecoder.createSource(
                                                java.nio.ByteBuffer.wrap(buf.toByteArray()));
                            } finally {
                                c.disconnect();
                            }
                        }
                        Bitmap bmp =
                                ImageDecoder.decodeBitmap(
                                        src,
                                        (dec, info, s) -> {
                                            int side =
                                                    Math.max(
                                                            info.getSize().getWidth(),
                                                            info.getSize().getHeight());
                                            dec.setTargetSampleSize(
                                                    Math.max(1, side / (small ? 180 : 2400)));
                                        });
                        showImage(view, url, bmp);
                    } catch (Exception e) {
                        if (!small)
                            a.runOnUiThread(
                                    () -> {
                                        if (destroyed || !url.equals(view.getTag())) return;
                                        if (url.contains("name=orig"))
                                            image(
                                                    view,
                                                    url.replace("name=orig", "name=large"),
                                                    false);
                                        else a.toast("图片加载失败");
                                    });
                    }
                });
    }

    private void showImage(ImageView view, String source, Bitmap bitmap) {
        a.runOnUiThread(
                () -> {
                    if (!destroyed && source.equals(view.getTag())) view.setImageBitmap(bitmap);
                });
    }

    void destroy() {
        destroyed = true;
        close();
        images.shutdownNow();
        parse.shutdownNow();
    }
}
