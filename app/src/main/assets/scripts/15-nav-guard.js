// 15-nav-guard.js — SPA 路由状态上报、外链只读页接管与滚动锚点节流上报
(function () {
  if (window.__XDL__ && window.__XDL__.navGuardReady) return;
  window.__XDL__ = window.__XDL__ || {};
  window.__XDL__.navGuardReady = true;

  function contextInfo() {
    var path = location.pathname || '/';
    var ctxKey = 'other', subTab = '', originTab = 'home';
    if (path === '/home' || path.indexOf('/home') === 0) {
      originTab = 'home';
      subTab = /following/i.test(location.search) ? 'following' : 'foryou';
      ctxKey = 'home:' + subTab;
    } else if (path === '/explore' || path.indexOf('/explore/') === 0) {
      originTab = 'explore';
      ctxKey = 'explore:default';
    } else if (path.indexOf('/search') === 0) {
      originTab = 'search';
      var f = (location.search.match(/[?&]f=([^&]+)/) || [])[1] || 'top';
      var q = decodeURIComponent((location.search.match(/[?&]q=([^&]+)/) || [])[1] || '');
      subTab = f;
      ctxKey = 'search:' + f + ':' + q.slice(0, 80);
    } else if (/\/status\/\d+/.test(path)) {
      originTab = 'home';
      ctxKey = 'detail:' + (path.match(/\/status\/(\d+)/) || [])[1];
    } else if (path.indexOf('/notifications') === 0) {
      originTab = 'notifications';
      ctxKey = 'notifications';
    }
    return { contextKey: ctxKey, subTab: subTab, originTab: originTab };
  }

  var lastReportedUrl = '';
  function reportRoute(force) {
    var url = location.href;
    if (!force && url === lastReportedUrl) return;
    lastReportedUrl = url;
    if (typeof window.__xdlApplyCssGuard === 'function') window.__xdlApplyCssGuard();
    if (typeof window.__xdlRescanDownloadButtons === 'function') window.__xdlRescanDownloadButtons();
    var ci = contextInfo();
    if (window.__XDL__ && typeof window.__XDL__.updateSnapshotContextKey === 'function') {
      window.__XDL__.updateSnapshotContextKey(ci.contextKey);
    }
    window.__xdlBridgeSend('nav.routeChanged', {
      url: url,
      title: document.title || 'X',
      canGoBack: history.length > 1,
      contextKey: ci.contextKey,
      subTab: ci.subTab,
      originTab: ci.originTab
    });
  }

  var origPush = history.pushState;
  history.pushState = function () {
    // 跳转详情/打开路由弹窗前，先强刷一次离开页的真实浏览位置，避免库里只存到详情页路由或弹窗锚点
    reportAnchorNow(120);
    var r = origPush.apply(this, arguments);
    setTimeout(function () { reportRoute(true); }, 60);
    return r;
  };
  var origReplace = history.replaceState;
  history.replaceState = function () {
    reportAnchorNow(120);
    var r = origReplace.apply(this, arguments);
    setTimeout(function () { reportRoute(true); }, 60);
    return r;
  };
  window.addEventListener('popstate', function () { setTimeout(function () { reportRoute(true); }, 60); });
  window.addEventListener('hashchange', function () { reportRoute(true); });

  // 捕获阶段处理 mailto/tel/sms 与外部非 X 链接（内置只读页打开）
  document.addEventListener('click', function (e) {
    if (!e || e.isTrusted !== true) return;
    if (window.__XDL__.loginDomainActive) return;
    var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
    if (!a) return;
    var href = a.href || '';
    if (/^(mailto:|tel:|sms:)/i.test(href)) {
      e.preventDefault(); e.stopPropagation();
      if (e.stopImmediatePropagation) e.stopImmediatePropagation();
      window.__xdlBridgeSend('nav.externalProtocol', { url: href });
      return;
    }
    if (/^https?:\/\//i.test(href)) {
      try {
        var u = new URL(href, location.origin);
        var h = u.hostname.toLowerCase();
        var isX = h === 'x.com' || h.endsWith('.x.com') || h === 'twitter.com' || h.endsWith('.twitter.com');
        if (!isX && h !== 'video.twimg.com' && h !== 'pbs.twimg.com') {
          e.preventDefault(); e.stopPropagation();
          if (e.stopImmediatePropagation) e.stopImmediatePropagation();
          window.__xdlBridgeSend('nav.openExternal', { url: u.href });
        }
      } catch (_) {}
    }
  }, true);

  // 位置锚点上报：滚动节流 500ms（对齐 AppConstants.anchorRecordThrottleMs）；
  // 弹窗锁滚动期间不重复上报缓存锚点；touchend / visibilitychange / pagehide 立即强刷，防滑完马上退后台丢位置
  var lastAnchorTs = 0;
  function reportAnchorNow(minIntervalMs) {
    try {
      if (window.__xdlIsLoginFlow && window.__xdlIsLoginFlow()) return;
      var now = Date.now();
      if (now - lastAnchorTs < (minIntervalMs == null ? 500 : minIntervalMs)) return;
      if (typeof window.__XDL__.capturePositionAnchor !== 'function') return;
      var a = window.__XDL__.capturePositionAnchor();
      // 弹窗锁滚动且没有新位置变化时不重复写库
      if (a.reusedLastGood && a.scrollLocked && minIntervalMs >= 200 && minIntervalMs < 1000) return;
      lastAnchorTs = now;
      a.contextKey = contextInfo().contextKey;
      window.__xdlBridgeSend('nav.anchorReport', a);
    } catch (_) {}
  }

  window.__XDL__.flushAnchorNow = function () { reportAnchorNow(0); };

  window.addEventListener('scroll', function () {
    reportAnchorNow(500);
  }, { passive: true });

  window.addEventListener('touchend', function () {
    setTimeout(function () { reportAnchorNow(400); }, 300);
  }, { passive: true });

  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState === 'hidden') reportAnchorNow(0);
  });
  window.addEventListener('pagehide', function () { reportAnchorNow(0); });
  window.addEventListener('freeze', function () { reportAnchorNow(0); });

  function boot() {
    reportRoute(true);
    setTimeout(function () { reportRoute(true); }, 500);
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot, { once: true });
  else boot();
})();
