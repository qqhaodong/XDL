package com.personal.xdl;

import static com.personal.xdl.Ui.*;

import android.app.*;
import android.content.*;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.webkit.*;
import android.widget.*;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

public final class MainActivity extends Activity {
    FrameLayout canvas;
    Downloads downloads;
    SharedPreferences prefs;
    MediaActions media;
    SnapshotCache snapshots;
    Browser home, search, overlay;
    DownloadPane queue;
    private LinearLayout panels, settings;
    private final TextView[] labels = new TextView[4];
    private final ImageView[] icons = new ImageView[4];
    private TextView badge;
    private int tab;
    private int videoOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED;
    private String loginTarget, bundle;
    private TextView hud;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Runnable queueListener = this::queueChanged;
    private final Runnable hideHud = () -> hud.setVisibility(View.GONE);

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        applyOrientation();
        downloads = Downloads.get(this);
        prefs = downloads.settings;
        snapshots = new SnapshotCache(this);
        media = new MediaActions(this);
        canvas = new FrameLayout(this);
        canvas.setBackgroundColor(WHITE);
        if (Build.VERSION.SDK_INT >= 30) getWindow().setDecorFitsSystemWindows(false);
        canvas.setOnApplyWindowInsetsListener(
                (view, ins) -> {
                    view.setPadding(
                            ins.getSystemWindowInsetLeft(),
                            ins.getSystemWindowInsetTop(),
                            ins.getSystemWindowInsetRight(),
                            ins.getSystemWindowInsetBottom());
                    return ins.consumeSystemWindowInsets();
                });
        setContentView(canvas);
        panels = col(this);
        canvas.addView(panels, MATCH, MATCH);
        FrameLayout stack = new FrameLayout(this);
        panels.addView(stack, tall());
        queue = new DownloadPane(this);
        settings = col(this);
        stack.addView(queue.page, MATCH, MATCH);
        stack.addView(settings, MATCH, MATCH);
        line(panels);
        LinearLayout bar = row(this);
        panels.addView(bar, MATCH, dp(this, 56));
        int[] ids = {
            R.drawable.ic_home, R.drawable.ic_search, R.drawable.ic_download, R.drawable.ic_settings
        };
        String[] names = {"推文", "搜索", "下载", "设置"};
        for (int i = 0; i < 4; i++) {
            int index = i;
            FrameLayout cell = new FrameLayout(this);
            LinearLayout group = col(this);
            group.setGravity(Gravity.CENTER);
            icons[i] = icon(this, ids[i], DIM);
            labels[i] = text(this, names[i], 11, DIM, true);
            group.addView(icons[i], dp(this, 24), dp(this, 24));
            group.addView(gap(this, 1, 3));
            group.addView(labels[i], WRAP, WRAP);
            cell.addView(group, MATCH, MATCH);
            if (i == 2) {
                badge = text(this, "", 10, WHITE, true);
                badge.setGravity(Gravity.CENTER);
                pad(badge, 5, 1);
                badge.setMinWidth(dp(this, 17));
                badge.setBackground(round(this, RED, 10));
                FrameLayout.LayoutParams lp =
                        frame(WRAP, dp(this, 17), Gravity.CENTER_HORIZONTAL | Gravity.TOP);
                lp.topMargin = dp(this, 2);
                cell.addView(badge, lp);
                badge.setTranslationX(dp(this, 14));
            }
            clickable(cell, 0, 12, () -> select(index));
            cell.setContentDescription(names[i]);
            bar.addView(cell, new LinearLayout.LayoutParams(0, MATCH, 1));
        }
        hud = text(this, "", 14, WHITE, true);
        hud.setBackground(round(this, 0xe5222226, 14));
        pad(hud, 18, 12);
        hud.setVisibility(View.GONE);
        FrameLayout.LayoutParams lp = frame(WRAP, WRAP, Gravity.CENTER_HORIZONTAL | Gravity.BOTTOM);
        lp.bottomMargin = dp(this, 86);
        canvas.addView(hud, lp);
        rebuildWeb();
        select("downloads".equals(getIntent().getAction()) ? 2 : 0);
    }

    @Override
    public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        applyOrientation();
    }

    @Override
    public void onMultiWindowModeChanged(boolean multiWindow, Configuration config) {
        super.onMultiWindowModeChanged(multiWindow, config);
        applyOrientation();
    }

    void rotateVideo() {
        if (isInMultiWindowMode()) {
            toast("请在全屏窗口中旋转视频");
            return;
        }
        videoOrientation =
                getResources().getConfiguration().orientation == Configuration.ORIENTATION_LANDSCAPE
                        ? ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                        : ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE;
        applyOrientation();
    }

    void restoreBrowsingOrientation() {
        videoOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED;
        applyOrientation();
    }

    private void applyOrientation() {
        int target = videoOrientation;
        if (isInMultiWindowMode()) {
            target = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED;
        } else if (target == ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                && getResources().getConfiguration().smallestScreenWidthDp < 600) {
            // Compact phones default to portrait. Large screens follow the system.
            target = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT;
        }
        if (getRequestedOrientation() != target) setRequestedOrientation(target);
    }

    @Override
    protected void onStart() {
        super.onStart();
        downloads.addListener(queueListener);
        queueChanged();
    }

    @Override
    protected void onStop() {
        downloads.removeListener(queueListener);
        super.onStop();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        if ("downloads".equals(intent.getAction())) {
            dismissOverlay();
            media.close();
            select(2);
        }
    }

    private void rebuildWeb() {
        FrameLayout stack = (FrameLayout) panels.getChildAt(0);
        if (home != null) {
            stack.removeView(home.page);
            stack.removeView(search.page);
            home.dispose();
            search.dispose();
        }
        home = new Browser(this, Browser.HOME);
        search = new Browser(this, Browser.EXPLORE);
        stack.addView(home.page, MATCH, MATCH);
        stack.addView(search.page, MATCH, MATCH);
        select(tab);
    }

    void select(int id) {
        tab = id;
        View[] pages = {home.page, search.page, queue.page, settings};
        for (int i = 0; i < 4; i++) {
            pages[i].setVisibility(i == tab ? View.VISIBLE : View.GONE);
            icons[i].setColorFilter(i == tab ? BLUE : DIM);
            labels[i].setTextColor(i == tab ? BLUE : DIM);
        }
        if (tab == 2) queue.render();
        if (tab == 3) SettingsPane.build(this, settings);
    }

    boolean visible(Browser b) {
        return overlay != null ? b == overlay : b == home && tab == 0 || b == search && tab == 1;
    }

    private void queueChanged() {
        int count = downloads.list(false).size();
        badge.setText(count > 99 ? "99+" : String.valueOf(count));
        badge.setVisibility(count > 0 ? View.VISIBLE : View.GONE);
        if (tab == 2) queue.render();
        if (home != null) {
            home.queueBadges();
            search.queueBadges();
        }
    }

    String scripts() {
        if (bundle != null) return bundle;
        StringBuilder out = new StringBuilder();
        for (String name :
                new String[] {
                    "00-bridge-adapter",
                    "10-css-guard",
                    "20-tweet-dom",
                    "30-media-hook",
                    "40-snapshot-hook",
                    "50-anchor",
                    "15-nav-guard"
                }) {
            try (BufferedReader reader =
                    new BufferedReader(
                            new InputStreamReader(
                                    getAssets().open("scripts/" + name + ".js"),
                                    StandardCharsets.UTF_8))) {
                out.append("try{\n");
                String line;
                while ((line = reader.readLine()) != null) out.append(line).append('\n');
                out.append("\n}catch(e){console.warn('XDL script skipped',e);}\n");
            } catch (IOException e) {
                throw new IllegalStateException(e);
            }
        }
        return bundle = out.toString();
    }

    boolean loggedIn() {
        return prefs.getBoolean("logged", false);
    }

    void login(String target) {
        loginTarget = target;
        showOverlay(Browser.LOGIN);
    }

    void requireLogin() {
        if (loggedIn()) {
            clearSession();
            toast("登录状态已失效，请重新登录");
        }
    }

    void loginSucceeded(String target) {
        if (target != null) loginTarget = target;
        dismissOverlay();
        prefs.edit().putBoolean("logged", true).apply();
        rebuildWeb();
        if (Browser.NOTIFICATIONS.equals(loginTarget)) showOverlay(Browser.NOTIFICATIONS);
        else select(Browser.EXPLORE.equals(loginTarget) ? 1 : 0);
        toast("登录成功");
    }

    private void clearSession() {
        dismissOverlay();
        prefs.edit().remove("logged").remove("explorePosition").remove("homePosition").apply();
        rebuildWeb();
        snapshots.clear();
    }

    void logout(boolean switchUser) {
        confirm(
                this,
                switchUser ? "退出并切换账号？" : "退出登录？",
                "本机登录状态和浏览快照将清除，下载文件和记录会保留。",
                "确认退出",
                () -> {
                    clearSession();
                    WebStorage.getInstance().deleteAllData();
                    CookieManager.getInstance()
                            .removeAllCookies(
                                    ok -> {
                                        CookieManager.getInstance().flush();
                                        if (switchUser && !isDestroyed()) login(Browser.HOME);
                                    });
                });
    }

    void showOverlay(String url) {
        dismissOverlay();
        overlay = new Browser(this, url);
        canvas.addView(overlay.page, MATCH, MATCH);
    }

    void dismissOverlay() {
        if (overlay != null) {
            canvas.removeView(overlay.page);
            overlay.dispose();
            overlay = null;
        }
    }

    void openBrowser(String url) {
        if ("https".equals(Uri.parse(url).getScheme())) showOverlay(url);
    }

    void openOutside(String url) {
        if (url == null || !"https".equals(Uri.parse(url).getScheme())) return;
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)));
        } catch (ActivityNotFoundException e) {
            toast("没有可用的浏览器");
        }
    }

    void withWifiCheck(java.util.function.Consumer<Boolean> action) {
        if (downloads.needsWifi())
            confirm(
                    this,
                    "当前非 Wi-Fi 网络",
                    "已开启「仅 Wi-Fi 下载」，是否仅本次使用移动网络？",
                    "本次继续",
                    () -> action.accept(true));
        else action.accept(false);
    }

    void toast(String message) {
        if (isDestroyed()) return;
        main.removeCallbacks(hideHud);
        hud.setText(message);
        hud.bringToFront();
        hud.setVisibility(View.VISIBLE);
        main.postDelayed(hideHud, 2400);
    }

    @Override
    public void onBackPressed() {
        if (media.close()) return;
        if (overlay != null) {
            overlay.back();
            return;
        }
        if (tab == 2 && queue.exitBatch()) return;
        if (tab == 0 && home.back() || tab == 1 && search.back()) return;
        if (tab != 0) select(0);
        else super.onBackPressed();
    }

    @Override
    protected void onPause() {
        media.pause();
        for (Browser b : new Browser[] {home, search}) b.js("window.__XDL__?.flushAnchorNow?.()");
        CookieManager.getInstance().flush();
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        main.removeCallbacksAndMessages(null);
        media.destroy();
        queue.dispose();
        dismissOverlay();
        home.dispose();
        search.dispose();
        snapshots.close();
        super.onDestroy();
    }
}
