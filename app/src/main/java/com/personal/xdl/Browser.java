package com.personal.xdl;

import static com.personal.xdl.Ui.*;

import android.annotation.SuppressLint;
import android.net.Uri;
import android.view.*;
import android.webkit.*;
import android.widget.*;

import androidx.webkit.WebViewCompat;
import androidx.webkit.WebViewFeature;

import org.json.*;

import java.util.*;

final class Browser {
    static final String HOME = "https://x.com/home",
            EXPLORE = "https://x.com/explore",
            NOTIFICATIONS = "https://x.com/notifications",
            LOGIN = "https://x.com/i/flow/login";
    private static final Set<String> ORIGINS =
            new HashSet<>(
                    Arrays.asList(
                            "https://x.com",
                            "https://www.x.com",
                            "https://m.x.com",
                            "https://mobile.x.com",
                            "https://twitter.com",
                            "https://www.twitter.com",
                            "https://mobile.twitter.com"));
    private final MainActivity a;
    final LinearLayout page;
    final String root;
    private final boolean business, login, search;
    private final TextView title, hint, action;
    private final ImageView back;
    private final String anchorKey;
    private WebView web;
    private boolean replay, restored, resetting;
    private String pendingAnchor = "";
    private int generation;
    private Runnable restoreLater;

    Browser(MainActivity a, String root) {
        this.a = a;
        this.root = root;
        search = root.equals(EXPLORE);
        login = root.equals(LOGIN);
        business = root.equals(HOME) || search || root.equals(NOTIFICATIONS);
        anchorKey = search ? "explorePosition" : "homePosition";
        page = col(a);
        page.setBackgroundColor(WHITE);
        LinearLayout bar = row(a);
        pad(bar, 8, 0);
        int side = dp(a, 66);
        back = icon(a, R.drawable.ic_back, INK);
        back.setContentDescription("返回");
        pad(back, 18, 12);
        clickable(back, 0, 10, this::back);
        bar.addView(back, side, dp(a, 46));
        LinearLayout center = col(a);
        center.setGravity(Gravity.CENTER);
        title = text(a, caption(), 17, INK, true);
        hint = text(a, "", 10, DIM, false);
        title.setMaxLines(1);
        title.setGravity(Gravity.CENTER);
        hint.setGravity(Gravity.CENTER);
        center.addView(title);
        center.addView(hint);
        bar.addView(center, wide());
        action =
                action(
                        a,
                        search ? "重置" : login ? "重新开始" : business ? "" : "打开",
                        BLUE,
                        0,
                        this::reset);
        action.setContentDescription(
                search ? "重置搜索，返回探索页" : login ? "重新开始" : business ? "刷新" : "在浏览器打开");
        pad(action, 0, 0);
        if (!login && business) {
            android.graphics.drawable.Drawable d =
                    a.getDrawable(search ? R.drawable.ic_reset : R.drawable.ic_refresh).mutate();
            d.setTint(BLUE);
            int size = dp(a, search ? 18 : 21);
            d.setBounds(0, 0, size, size);
            action.setCompoundDrawablePadding(dp(a, 3));
            action.setCompoundDrawables(d, null, null, null);
            if (!search) pad(action, 22, 0);
        }
        bar.addView(action, side, dp(a, 44));
        page.addView(bar, MATCH, dp(a, 52));
        line(page);
        if (!business || a.loggedIn()) mount();
        else prompt();
    }

    private String caption() {
        if (search) return "搜索";
        if (login) return "登录 X";
        if (root.equals(HOME)) return "推文";
        if (root.equals(NOTIFICATIONS)) return "通知";
        return Uri.parse(root).getHost();
    }

    private void prompt() {
        Ui.enable(action, false);
        Ui.enable(back, false);
        LinearLayout group = col(a);
        group.setGravity(Gravity.CENTER);
        pad(group, 24, 0);
        group.addView(icon(a, R.drawable.ic_profile, BLUE), dp(a, 60), dp(a, 60));
        group.addView(gap(a, 1, 16));
        group.addView(
                text(a, search ? "登录后查看 X 探索页与搜索" : "登录后查看 X 首页时间线", 18, INK, true), WRAP, WRAP);
        TextView sub = text(a, "密码、验证码与两步验证仅在 X 官方网页内完成\n登录状态保留在本机", 13, DIM, false);
        sub.setGravity(Gravity.CENTER);
        sub.setLineSpacing(dp(a, 4), 1);
        pad(sub, 0, 16);
        group.addView(sub);
        TextView sign = action(a, "登录 X 账号", WHITE, BLUE, () -> a.login(root));
        sign.setBackground(round(a, BLUE, 24));
        group.addView(sign, dp(a, 170), dp(a, 46));
        group.addView(
                action(
                        a,
                        "在网页内直接登录",
                        BLUE,
                        0,
                        () -> {
                            page.removeView(group);
                            inlineLogin = true;
                            enable(back, true);
                            mount();
                        }));
        page.addView(group, tall());
    }

    private static boolean trusted(String url) {
        for (String origin : ORIGINS) if (MediaItem.trusted(url, origin.substring(8))) return true;
        return false;
    }

    private static boolean loginRoute(String url) {
        String p = Uri.parse(url).getPath();
        return p != null
                && (p.startsWith("/i/flow/")
                        || p.startsWith("/login")
                        || p.startsWith("/account/")
                        || p.startsWith("/i/jf/"));
    }

    private boolean inlineLogin;

    private boolean finishLogin(WebView v, String url) {
        if (v != web
                || (!login && !inlineLogin)
                || !trusted(url)
                || !"/home".equals(Uri.parse(url).getPath())) return false;
        v.post(
                () -> {
                    if (v == web) a.loginSucceeded(inlineLogin ? root : null);
                });
        return true;
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void mount() {
        WebView view = web = new WebView(a);
        WebSettings prefs = view.getSettings();
        prefs.setJavaScriptEnabled(true);
        prefs.setDomStorageEnabled(true);
        prefs.setAllowFileAccess(false);
        prefs.setAllowContentAccess(false);
        prefs.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        prefs.setMediaPlaybackRequiresUserGesture(true);
        view.setWebChromeClient(new WebChromeClient());
        if (business && !inlineLogin) {
            if (root.equals(HOME) || search) pendingAnchor = a.prefs.getString(anchorKey, "");
            replay = !pendingAnchor.isEmpty();
            installBridge(view);
        }
        view.setWebViewClient(
                new WebViewClient() {
                    @Override
                    public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                        if (!r.isForMainFrame()) return false;
                        String url = r.getUrl().toString();
                        if (!"https".equals(r.getUrl().getScheme())) return true;
                        if ((business || login) && !trusted(url)) {
                            a.openBrowser(url);
                            return true;
                        }
                        if (business && !inlineLogin && loginRoute(url)) {
                            a.login(root);
                            return true;
                        }
                        return false;
                    }

                    @Override
                    public void doUpdateVisitedHistory(WebView v, String url, boolean reload) {
                        finishLogin(v, url);
                    }

                    @Override
                    public void onPageFinished(WebView v, String url) {
                        if (v != web) return;
                        if (search && EXPLORE.equals(url)) resetting = false;
                        CookieManager.getInstance().flush();
                        if (finishLogin(v, url)) return;
                        if (business && !inlineLogin && trusted(url)) {
                            if (loginRoute(url)) {
                                a.requireLogin();
                                return;
                            }
                            js("window.__xdlSetBottomInset?.(14,0);");
                            if (replay && !restored && restoreLater == null) {
                                restoreLater = Browser.this::restore;
                                v.postDelayed(restoreLater, 3000);
                            }
                            if (!replay) js("window.__XDL__?.setSnapshotReplay?.(false)");
                            queueBadges();
                        }
                        updateHeader(url);
                    }

                    @Override
                    public void onReceivedError(
                            WebView view, WebResourceRequest req, WebResourceError e) {
                        if (req.isForMainFrame() && view == web) a.toast("网页加载失败，请检查网络后重试");
                    }
                });
        page.addView(view, tall());
        updateHeader(root);
        view.loadUrl(inlineLogin ? LOGIN : root);
    }

    private void installBridge(WebView view) {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)
                || !WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            a.toast("请更新 Android System WebView 以启用媒体功能");
            return;
        }
        WebViewCompat.addWebMessageListener(
                view,
                "xdlBridge",
                ORIGINS,
                (v, msg, origin, main, reply) -> {
                    if (!main
                            || v != web
                            || !trusted(origin.toString())
                            || loginRoute(String.valueOf(v.getUrl()))) return;
                    try {
                        String raw = msg.getData();
                        if (raw == null || raw.length() > 750000) return;
                        JSONObject env = new JSONObject(raw);
                        JSONObject p = env.getJSONObject("params");
                        String method = env.getString("method"), id = env.getString("id");
                        if (env.optInt("v") != 1 || id.length() > 80) return;
                        int token = generation;
                        java.util.function.Consumer<JSONObject> answer =
                                data -> {
                                    if (web != v || generation != token) return;
                                    try {
                                        reply.postMessage(
                                                new JSONObject()
                                                        .put("id", id)
                                                        .put("ok", true)
                                                        .put("data", data)
                                                        .toString());
                                    } catch (JSONException | RuntimeException ignored) {
                                    }
                                };
                        switch (method) {
                            case "nav.routeChanged":
                                String url = p.optString("url");
                                if (trusted(url)) updateHeader(url);
                                break;
                            case "nav.anchorReport":
                                if (resetting) break;
                                String ck = p.optString("contextKey");
                                if ((search && ck.startsWith("explore:"))
                                        || (root.equals(HOME) && ck.startsWith("home:"))) {
                                    JSONObject anchor =
                                            new JSONObject()
                                                    .put(
                                                            "scrollTop",
                                                            Math.max(0, p.optLong("scrollTop")))
                                                    .put(
                                                            "anchorOffsetY",
                                                            p.optDouble("anchorOffsetY", 0))
                                                    .put(
                                                            "anchorTweetId",
                                                            p.optString("anchorTweetId")
                                                                    .replaceAll("[^0-9]", ""));
                                    if (!p.optBoolean("scrollLocked"))
                                        a.prefs
                                                .edit()
                                                .putString(anchorKey, anchor.toString())
                                                .apply();
                                }
                                break;
                            case "nav.openExternal":
                                a.openBrowser(p.optString("url"));
                                break;
                            case "media.downloadTapped":
                            case "media.videoTapped":
                            case "media.imageTapped":
                                if (a.visible(this)) a.media.tap(method, p);
                                break;
                            case "snapshot.record":
                                a.snapshots.record(p);
                                break;
                            case "snapshot.lookup":
                                if (replay) a.snapshots.lookup(p, answer);
                                else answer.accept(new JSONObject().put("hit", false));
                                return;
                            case "snapshot.markFirstScreenReady":
                                restore();
                                break;
                            default:
                                break;
                        }
                        answer.accept(new JSONObject());
                    } catch (JSONException | IllegalArgumentException ignored) {
                    }
                });
        String init =
                "(function(){if(window!==window.top||/^\\/(login|i\\/flow|account|i\\/jf)/.test(location.pathname))return;\n"
                        + a.scripts()
                        + "\n"
                        + "window.xdlBridge.onmessage=function(e){const"
                        + " r=JSON.parse(e.data);window.__xdlBridgeOnReply(r.id,r)};\n"
                        + (replay
                                ? "window.__XDL__.setSnapshotReplay(true,'"
                                        + (search ? "explore:default" : "home:foryou")
                                        + "');"
                                : "")
                        + "\n})();";
        WebViewCompat.addDocumentStartJavaScript(view, init, ORIGINS);
    }

    private void restore() {
        if (!replay || restored || pendingAnchor.isEmpty()) return;
        restored = true;
        js(
                "window.__XDL__?.restorePositionAnchor?.(JSON.parse("
                        + JSONObject.quote(pendingAnchor)
                        + "))");
    }

    void queueBadges() {
        if (!business || web == null || inlineLogin) return;
        JSONArray posts = new JSONArray();
        for (Job j : a.downloads.list(false)) posts.put(j.item.post);
        js(
                "(()=>{const ids="
                        + posts
                        + ";document.querySelectorAll('[data-xdl-injected]').forEach(b=>{const"
                        + " t=b.dataset.xdlTweetId;if(t)window.__xdlSetTweetQueueBadge?.(t,ids.includes(t));});})()");
    }

    private void updateHeader(String url) {
        String path = String.valueOf(Uri.parse(url).getPath());
        title.setText(
                inlineLogin
                        ? "登录 X"
                        : search && path.startsWith("/search")
                                ? "搜索结果"
                                : root.equals(HOME) && path.contains("/status/")
                                        ? "推文详情"
                                        : caption());
        hint.setText(
                replay
                        ? search ? "快照回放中 · 重置返回探索页" : "快照回放中 · 刷新拉取最新"
                        : business ? "X 网页容器 · 保活中" : "");
        hint.setVisibility(business && !inlineLogin ? View.VISIBLE : View.GONE);
        enable(
                back,
                (web.canGoBack() && !(search && EXPLORE.equals(url)))
                        || inlineLogin
                        || (!root.equals(HOME) && !search));
    }

    void reset() {
        if (web == null) return;
        if (!business && !login) {
            a.openOutside(web.getUrl());
            return;
        }
        generation++;
        replay = false;
        if (restoreLater != null) web.removeCallbacks(restoreLater);
        if (search) {
            // Ignore the old document's final visibility and pagehide anchor reports.
            resetting = true;
            a.prefs.edit().remove(anchorKey).apply();
            pendingAnchor = "";
            web.stopLoading();
            web.loadUrl(EXPLORE);
        } else if (login) web.loadUrl(LOGIN);
        else web.reload();
        updateHeader(search ? EXPLORE : root);
    }

    boolean back() {
        if (inlineLogin) {
            dispose();
            inlineLogin = false;
            title.setText(caption());
            prompt();
            return true;
        }
        if (web != null && web.canGoBack() && !(search && EXPLORE.equals(web.getUrl()))) {
            web.goBack();
            return true;
        }
        if (a.overlay == this) {
            a.dismissOverlay();
            return true;
        }
        return false;
    }

    void js(String script) {
        if (web != null) web.evaluateJavascript(script, null);
    }

    void dispose() {
        generation++;
        if (web == null) return;
        WebView old = web;
        web = null;
        if (restoreLater != null) old.removeCallbacks(restoreLater);
        page.removeView(old);
        old.stopLoading();
        old.destroy();
    }
}
