package com.personal.xdl;

import static com.personal.xdl.Ui.*;

import android.app.AlertDialog;
import android.view.*;
import android.widget.*;

import java.io.File;
import java.util.*;

final class SettingsPane {
    private final MainActivity a;
    private final LinearLayout body;
    private LinearLayout group;
    private int taps;

    static void build(MainActivity a, LinearLayout page) {
        new SettingsPane(a, page);
    }

    private SettingsPane(MainActivity a, LinearLayout page) {
        this.a = a;
        page.removeAllViews();
        page.setBackgroundColor(BG);
        TextView header = text(a, "设置", 22, INK, true);
        pad(header, 16, 0);
        header.setBackgroundColor(WHITE);
        page.addView(header, MATCH, dp(a, 54));
        line(page);
        ScrollView scroll = new ScrollView(a);
        body = col(a);
        pad(body, 14, 10);
        scroll.addView(body);
        page.addView(scroll, tall());

        section("消息与账号");
        entry(
                "X 通知",
                "",
                () -> {
                    if (a.loggedIn()) a.showOverlay(Browser.NOTIFICATIONS);
                    else a.login(Browser.NOTIFICATIONS);
                });
        entry("当前账号", a.loggedIn() ? "已登录" : "未登录", null);
        if (a.loggedIn()) {
            entry("切换账号", "", () -> a.logout(true));
            entry("退出登录", "", () -> a.logout(false));
        } else entry("登录 X 账号", "", () -> a.login(Browser.HOME));
        section("下载设置");
        toggle("是否立即下载", "auto");
        choice(
                "默认下载清晰度",
                "quality",
                new String[] {"最佳", "1080p", "720p", "480p"},
                new String[] {"best", "1080p", "720p", "480p"},
                0);
        choice("同时下载任务数", "concurrency", new String[] {"1", "2", "3", "4", "5"}, null, 1);
        choice("单任务下载线程数", "downloadThreads", new String[] {"0", "1", "2", "4", "8"}, null, 0);
        TextView hint = text(a, "智能分配会按文件大小选择 1～8 线程。所有任务合计最多 32 线程，不支持分片时使用单线程。", 12, DIM, false);
        pad(hint, 14, 6);
        group.addView(hint, MATCH, WRAP);
        toggle("仅 Wi-Fi 下载", "wifi");
        entry(
                "保存位置",
                "系统相册 · x download",
                () -> info("保存位置", "视频保存在 Movies/x download，图片保存在 Pictures/x download。"));
        section("存储与缓存");
        entry(
                "存储占用明细",
                "",
                () -> {
                    long local = 0;
                    for (Job j : a.downloads.list(false)) local += j.done;
                    info(
                            "存储占用明细",
                            "下载临时文件    "
                                    + Job.bytes(local)
                                    + "\n浏览快照    "
                                    + Job.bytes(snapshotBytes()));
                });
        choice("快照空间上限", "snapshotMB", new String[] {"100", "200", "500"}, null, 1);
        entry(
                "清理浏览快照",
                Job.bytes(snapshotBytes()),
                () ->
                        confirm(
                                a,
                                "清理浏览快照？",
                                "已下载文件和任务会保留。",
                                "清理",
                                () -> {
                                    a.snapshots.clear();
                                    a.prefs
                                            .edit()
                                            .remove("explorePosition")
                                            .remove("homePosition")
                                            .apply();
                                    a.toast("已清理浏览快照");
                                    body.postDelayed(
                                            () -> {
                                                if (body.isShown()) a.select(3);
                                            },
                                            200);
                                }));
        section("服务与关于");
        entry("内置解析引擎自检", "", a.media::selfCheck);
        entry("开源许可证", "", this::licenses);
        entry(
                "使用与版权说明 / 隐私说明",
                "",
                () ->
                        info(
                                "使用与版权说明 / 隐私说明",
                                "仅保存自己拥有或获授权的内容。网页和登录由 X 提供。请求解析视频时，应用会将对应推文的公开链接发送给"
                                        + " twittervideodownloader.com。登录信息不参与解析。浏览快照及下载历史保存在本机。"));
        entry(
                "版本号与开发者设置",
                BuildConfig.VERSION_NAME + "（" + BuildConfig.BUILD_NUMBER + "）",
                () -> {
                    if (++taps == 5) {
                        taps = 0;
                        info(
                                "运行信息",
                                android.os.Build.SUPPORTED_ABIS[0]
                                        + " · Android "
                                        + android.os.Build.VERSION.RELEASE
                                        + "\n正在下载列表    "
                                        + a.downloads.list(false).size()
                                        + " 项\n已下载    "
                                        + a.downloads.list(true).size()
                                        + " 项");
                    }
                });
        TextView footer = text(a, "X 媒体浏览器与下载器", 12, DIM, false);
        footer.setGravity(Gravity.CENTER);
        pad(footer, 0, 20);
        body.addView(footer, MATCH, WRAP);
    }

    private void licenses() {
        String[] names = {
            "LibVLC Android · LGPL 2.1", "AndroidX WebKit · Apache 2.0", "jsoup · MIT"
        };
        String[] files = {"LGPL-2.1.txt", "Apache-2.0.txt", "jsoup.txt"};
        new AlertDialog.Builder(a)
                .setTitle("开源许可证")
                .setItems(
                        names,
                        (d, i) -> {
                            try (java.io.InputStream in =
                                            a.getAssets().open("licenses/" + files[i]);
                                    Scanner scan = new Scanner(in, "UTF-8")) {
                                info(names[i], scan.useDelimiter("\\A").next());
                            } catch (java.io.IOException e) {
                                a.toast("无法加载许可证");
                            }
                        })
                .show();
    }

    private long snapshotBytes() {
        long n = 0;
        File[] files = new File(a.getCacheDir(), "timeline").listFiles();
        if (files != null) for (File f : files) n += f.length();
        return n;
    }

    private void info(String title, String msg) {
        new AlertDialog.Builder(a)
                .setTitle(title)
                .setMessage(msg)
                .setPositiveButton("知道了", null)
                .show();
    }

    private void section(String label) {
        TextView header = text(a, label, 13, DIM, true);
        pad(header, 6, 10);
        body.addView(header);
        group = col(a);
        group.setBackground(round(a, WHITE, 14));
        body.addView(group, MATCH, WRAP);
    }

    private LinearLayout item(String title) {
        if (group.getChildCount() > 0) line(group);
        LinearLayout r = row(a);
        pad(r, 14, 6);
        r.setMinimumHeight(dp(a, 50));
        r.addView(text(a, title, 15, INK, false), wide());
        group.addView(r, MATCH, WRAP);
        return r;
    }

    private TextView entry(String title, String value, Runnable click) {
        LinearLayout r = item(title);
        TextView detail = text(a, value, 13, DIM, false);
        r.addView(detail);
        if (click != null) {
            r.addView(text(a, "  ›", 20, 0xffb6b6be, false));
            clickable(r, 0, 12, click);
        }
        return detail;
    }

    private void choice(
            String title, String key, String[] options, String[] values, int defaultIndex) {
        boolean size = key.equals("snapshotMB");
        String[] labels = options.clone();
        if (size) for (int i = 0; i < labels.length; i++) labels[i] += " MB";
        if (key.equals("downloadThreads")) {
            labels[0] = "智能分配";
            for (int i = 1; i < labels.length; i++) labels[i] += " 线程";
        }
        String[] stored = values != null ? values : options;
        int current =
                Arrays.asList(stored)
                        .indexOf(
                                values != null
                                        ? a.prefs.getString(key, values[defaultIndex])
                                        : String.valueOf(
                                                a.prefs.getInt(
                                                        key,
                                                        Integer.parseInt(options[defaultIndex]))));
        int[] selected = {current < 0 ? defaultIndex : current};
        TextView value = entry(title, labels[selected[0]], null);
        LinearLayout r = (LinearLayout) value.getParent();
        r.addView(text(a, "  ›", 20, 0xffb6b6be, false));
        clickable(
                r,
                0,
                12,
                () ->
                        new AlertDialog.Builder(a)
                                .setTitle(title)
                                .setSingleChoiceItems(
                                        labels,
                                        selected[0],
                                        (d, i) -> {
                                            selected[0] = i;
                                            value.setText(labels[i]);
                                            if (values != null)
                                                a.prefs.edit().putString(key, values[i]).apply();
                                            else
                                                a.prefs
                                                        .edit()
                                                        .putInt(key, Integer.parseInt(options[i]))
                                                        .apply();
                                            a.downloads.networkChanged();
                                            d.dismiss();
                                        })
                                .setNegativeButton("取消", null)
                                .show());
    }

    private void toggle(String title, String key) {
        LinearLayout r = item(title);
        Switch control = new Switch(a);
        control.setChecked(a.prefs.getBoolean(key, false));
        control.setContentDescription(title);
        control.setOnCheckedChangeListener(
                (button, checked) -> {
                    a.prefs.edit().putBoolean(key, checked).apply();
                    if (key.equals("wifi")) a.downloads.networkChanged();
                });
        r.addView(control);
        clickable(r, 0, 12, control::toggle);
    }
}
