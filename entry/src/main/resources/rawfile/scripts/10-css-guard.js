// 10-css-guard.js — 底栏隐藏、底部安全区占位与网页视频原生控件屏蔽（非登录流生效）
(function () {
  if (window.__XDL__ && window.__XDL__.cssReady) return;
  window.__XDL__ = window.__XDL__ || {};
  window.__XDL__.cssReady = true;

  var STYLE_ID = 'xdl-css-guard';
  var CSS = [
    '[data-testid="BottomBar"], [data-testid="AppTabBar"] { display: none !important; }',
    '[data-xdl-bottom-nav="1"] { display: none !important; }',
    ':root { --xdl-safe-bottom: calc(var(--xdl-bottom-inset-px, 0px) + var(--xdl-native-tab-h, 49px) + 10px); }',
    'body { padding-bottom: var(--xdl-safe-bottom) !important; }',
    // 禁网页 <video> 原生控件与被直接点按触发 Safari 播放器（点击穿透到外层 videoPlayer 容器由原生拦截）
    'article[data-testid="tweet"] video, article video { pointer-events: none !important; }',
    'video::-webkit-media-controls, video::-webkit-media-controls-enclosure { display: none !important; }'
  ].join('\n');

  function injectStyle() {
    try {
      if (document.getElementById(STYLE_ID)) return;
      var root = document.head || document.documentElement;
      if (!root) return;
      var s = document.createElement('style');
      s.id = STYLE_ID;
      s.textContent = CSS;
      root.appendChild(s);
    } catch (_) {}
  }

  function isBottomFixedNode(n, vh, vw) {
    if (!n || n.nodeType !== 1) return false;
    var r = n.getBoundingClientRect();
    if (!r || r.width < vw * 0.68 || r.height < 34 || r.height > 125) return false;
    if (r.top < vh * 0.52) return false;
    // 允许 iOS Home Indicator 安全区底边距（底部矩形底边在视口底边上方最多 90px 内）
    if (r.bottom < vh - 90) return false;
    var cs = window.getComputedStyle(n);
    return cs.position === 'fixed' || cs.position === 'sticky';
  }

  function findBottomBarContainer(el, vh, vw) {
    if (!el) return null;
    var cur = el;
    for (var depth = 0; depth < 6 && cur && cur !== document.body && cur !== document.documentElement; depth++) {
      if (cur.getAttribute && cur.getAttribute('data-xdl-bottom-nav') === '1') return cur;
      var r = cur.getBoundingClientRect();
      if (r && r.width >= vw * 0.68 && r.height >= 34 && r.height <= 130 && r.top >= vh * 0.52 && r.bottom >= vh - 90) {
        var cs = window.getComputedStyle(cur);
        if (cs.position === 'fixed' || cs.position === 'sticky') return cur;
      }
      cur = cur.parentElement;
    }
    // 若自身已是靠近底部的 nav/容器但 position 为 relative（外层 fixed），仍返回自身以便 CSS 隐藏其内容
    var selfR = el.getBoundingClientRect();
    if (selfR && selfR.top >= vh * 0.55 && selfR.bottom >= vh - 90 && selfR.height <= 110) return el;
    return null;
  }

  function countBottomNavLinks(container, vh) {
    if (!container || !container.querySelectorAll) return 0;
    var links = container.querySelectorAll('a[href$="/home"], a[href$="/explore"], a[href$="/notifications"], a[href$="/messages"], a[href*="/compose/"]');
    var n = 0;
    for (var i = 0; i < links.length; i++) {
      var r = links[i].getBoundingClientRect();
      if (r && r.top >= vh * 0.55 && r.width >= 20 && r.height >= 20) n++;
    }
    return n;
  }

  function markOne(container) {
    if (!container || container.getAttribute('data-xdl-bottom-nav') === '1') return;
    // 绝不隐藏包含整条时间线流（超过 3 篇推文 article）的大容器，防误杀主内容
    if (container.querySelectorAll && container.querySelectorAll('article[data-testid="tweet"]').length > 2) return;
    container.setAttribute('data-xdl-bottom-nav', '1');
    try { container.style.setProperty('display', 'none', 'important'); } catch (_) {}
  }

  function markBottomNavByPosition() {
    try {
      var vh = window.innerHeight || 0;
      var vw = window.innerWidth || 0;
      if (!vh || !vw) return;

      // A. Known testids
      var known = document.querySelectorAll('[data-testid="BottomBar"], [data-testid="AppTabBar"]');
      for (var k = 0; k < known.length; k++) {
        var c = findBottomBarContainer(known[k], vh, vw) || known[k];
        markOne(c);
      }

      // B. Fixed bottom bars: compute visible content strip inside fixed containers (handles 0-height outer wrapper)
      var allEls = document.querySelectorAll('div, nav, section, footer, header');
      for (var i = 0; i < allEls.length; i++) {
        var el = allEls[i];
        if (el.getAttribute('data-xdl-bottom-nav') === '1') continue;
        if (el.closest('article') || el.getAttribute('role') === 'dialog' || el.getAttribute('aria-modal') === 'true') continue;
        var cs = window.getComputedStyle(el);
        if (cs.position !== 'fixed' && cs.position !== 'sticky') continue;

        var r = el.getBoundingClientRect();
        var kids = el.querySelectorAll('*');
        var minTop = r.height >= 30 ? r.top : vh + 10;
        var maxBottom = r.height >= 30 ? r.bottom : -1;
        var visibleW = r.height >= 30 ? r.width : 0;
        for (var j = 0; j < Math.min(kids.length, 120); j++) {
          var kr = kids[j].getBoundingClientRect();
          if (kr.height >= 16 && kr.width >= 30 && window.getComputedStyle(kids[j]).display !== 'none') {
            if (kr.top < minTop) minTop = kr.top;
            if (kr.bottom > maxBottom) maxBottom = kr.bottom;
            if (kr.width > visibleW) visibleW = kr.width;
          }
        }
        if (minTop > vh - 170 && maxBottom >= vh - 30 && visibleW >= vw * 0.65) {
          // Verify it is nav/bottom CTA rather than a floating card/modal
          var cls = (el.getAttribute('class') || '').toString();
          var hasNavLinks = el.querySelectorAll('a[href*="/home"], a[href*="/explore"], a[href*="/notifications"], a[href*="/messages"]').length >= 2;
          var clsBottom = cls.indexOf('bottom-0') >= 0 || cls.indexOf('inset-x-0') >= 0;
          var hasOpenAppOrNav = el.querySelector('[role="navigation"], nav') !== null || countBottomNavLinks(el, vh) >= 2;
          if (hasNavLinks || (clsBottom && (hasOpenAppOrNav || el.querySelectorAll('a[href], button').length >= 2))) {
            markOne(el);
            // Also mark large child strip in case outer wrapper ignores display:none on itself via layout
            var children = el.children;
            for (var ch = 0; ch < children.length; ch++) {
              var cr = children[ch].getBoundingClientRect();
              if (cr.height >= 30 && cr.top >= vh - 170) children[ch].setAttribute('data-xdl-bottom-nav', '1');
            }
          }
        }
      }

      // C. Link cluster fallback
      var navs = document.querySelectorAll('nav, [role="navigation"]');
      for (var n = 0; n < navs.length; n++) {
        if (navs[n].getAttribute('data-xdl-bottom-nav') !== '1') {
          var target = findBottomBarContainer(navs[n], vh, vw);
          if (target) markOne(target);
        }
      }

      // D. Clean reserved bottom space on main container so no blank band remains
      var main = document.querySelector('main[role="main"]');
      if (main && main.parentElement) {
        var wrap = main.parentElement;
        var csW = window.getComputedStyle(wrap);
        var pb = parseFloat(csW.paddingBottom || '0');
        if (pb > 76) wrap.style.setProperty('padding-bottom', '64px', 'important');
      }
    } catch (_) {}
  }

  window.__xdlIsLoginFlow = function () {
    var p = location.pathname || '';
    var s = location.search || '';
    return /\/i\/flow\//.test(p) || /\/i\/jf(\/|$)/.test(p) || /\/onboarding(\/|$)/.test(p) ||
           /\/(login|signup)(\/|$)/.test(p) || /[?&]mode=(login|signup)/i.test(s);
  };

  function removeGuardStyle() {
    var s = document.getElementById(STYLE_ID);
    if (s && s.parentNode) s.parentNode.removeChild(s);
    var marked = document.querySelectorAll('[data-xdl-bottom-nav="1"]');
    for (var i = 0; i < marked.length; i++) {
      try { marked[i].style.removeProperty('display'); } catch (_) {}
      marked[i].removeAttribute('data-xdl-bottom-nav');
    }
  }

  var timer = null;
  window.__xdlApplyCssGuard = function () {
    try {
      if (window.__xdlIsLoginFlow()) { removeGuardStyle(); return; }
      injectStyle();
      markBottomNavByPosition();
    } catch (_) {}
  };
  window.__xdlSetBottomInset = function (nativeTabPx, bottomInsetPx) {
    try {
      if (document.documentElement) {
        document.documentElement.style.setProperty('--xdl-native-tab-h', nativeTabPx + 'px');
        document.documentElement.style.setProperty('--xdl-bottom-inset-px', bottomInsetPx + 'px');
      }
      window.__xdlApplyCssGuard();
    } catch (_) {}
  };

  window.addEventListener('DOMContentLoaded', window.__xdlApplyCssGuard, { once: true });
  window.addEventListener('resize', function () {
    clearTimeout(timer);
    timer = setTimeout(window.__xdlApplyCssGuard, 150);
  }, { passive: true });

  var debTimer = null;
  function startObserver() {
    if (!document.documentElement) return;
    if (window.__XDL__.cssObserver) { try { window.__XDL__.cssObserver.disconnect(); } catch (_) {} }
    window.__XDL__.cssObserver = new MutationObserver(function () {
      clearTimeout(debTimer);
      debTimer = setTimeout(window.__xdlApplyCssGuard, 300);
    });
    window.__XDL__.cssObserver.observe(document.documentElement, { childList: true, subtree: true });
    // 兜底轮询（前 15s 每 1.2s 检查一次，覆盖 React 异步布局与 style 属性重写）
    var checks = 0;
    var iv = setInterval(function () {
      checks++;
      window.__xdlApplyCssGuard();
      if (checks >= 13) clearInterval(iv);
    }, 1200);
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', startObserver, { once: true });
  else startObserver();
})();
