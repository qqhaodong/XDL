(function () {
var DIALOG_SELECTOR = '[role="dialog"], [aria-modal="true"], [data-testid="sheetDialog"], [data-testid="modal"], [data-testid="Dialog"], [data-testid="Drawer"]';

function isInDialog(node) {
  if (!node || !node.closest) return false;
  try { return !!node.closest(DIALOG_SELECTOR); } catch (_) { return false; }
}

function isElementVisible(el) {
  if (!el || !el.getBoundingClientRect) return false;
  try {
    var cs = window.getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden') return false;
  } catch (_) {}
  try { if (el.closest && el.closest('[aria-hidden="true"]')) return false; } catch (_) {}
  var r = el.getBoundingClientRect();
  return !!(r && r.width > 0 && r.height > 0);
}

function isLoginFlowNow() {
  try { return !!(window.__xdlIsLoginFlow && window.__xdlIsLoginFlow()); } catch (_) { return false; }
}

function hasVisibleDialog() {
  try {
    var ds = document.querySelectorAll(DIALOG_SELECTOR);
    for (var i = 0; i < ds.length; i++) {
      if (isElementVisible(ds[i])) return true;
    }
  } catch (_) {}
  return false;
}

function isBodyScrollLocked() {
  try {
    var bs = document.body ? document.body.style : null;
    var hs = document.documentElement ? document.documentElement.style : null;
    if (bs && bs.position === 'fixed') return true;
    if (bs && bs.overflow === 'hidden') return true;
    if (hs && hs.overflow === 'hidden') return true;
    if (document.body && window.getComputedStyle && hasVisibleDialog()) {
      var cb = window.getComputedStyle(document.body);
      if (cb && (cb.overflow === 'hidden' || cb.overflowY === 'hidden')) return true;
    }
  } catch (_) {}
  return false;
}

function effectiveScrollY() {
  try {
    // 弹窗 fixed 锁滚动时 window.scrollY 常为 0，真实浏览深度保存在 body.style.top = -scrollY 中
    if (document.body && document.body.style.position === 'fixed') {
      var topPx = parseFloat(document.body.style.top || '0');
      if (!isNaN(topPx) && topPx !== 0) return -topPx;
    }
  } catch (_) {}
  return window.scrollY || (document.documentElement && document.documentElement.scrollTop) || 0;
}

function extractTweetIdOfArticle(article) {
  try {
    if (window.__XDL__ && typeof window.__XDL__.extractOwnStatusUrl === 'function') {
      var info = window.__XDL__.extractOwnStatusUrl(article);
      if (info && info.tweetId) return String(info.tweetId);
    }
  } catch (_) {}
  var links = article.querySelectorAll('a[href*="/status/"]');
  for (var i = 0; i < links.length; i++) {
    var m = (links[i].getAttribute('href') || '').match(/\/status(?:es)?\/(\d{1,25})/);
    if (m) return m[1];
  }
  return '';
}

// 只采集主时间线推文：排除所有弹窗/对话框内的 article、隐藏节点、嵌套引用卡
function listTimelineArticles() {
  var all = document.querySelectorAll('article[data-testid="tweet"]');
  var out = [];
  for (var i = 0; i < all.length; i++) {
    var a = all[i];
    if (isInDialog(a)) continue;
    try {
      if (a.parentElement && a.parentElement.closest('article')) continue;
    } catch (_) {}
    if (!isElementVisible(a)) continue;
    out.push(a);
  }
  return out;
}

function capturePositionAnchor() {
  window.__XDL__ = window.__XDL__ || {};
  window.__XDL__.snapState = window.__XDL__.snapState || { lockScrollUntil: 0 };
  var locked = isBodyScrollLocked();
  var loginFlow = isLoginFlowNow();
  var list = listTimelineArticles();
  var best = null;
  for (var i = 0; i < list.length; i++) {
    var r = list[i].getBoundingClientRect();
    if (r.bottom > 60) {
      if (!best || r.top < best.rect.top) best = { el: list[i], rect: r };
    }
  }
  if (!best && list.length) {
    best = { el: list[0], rect: list[0].getBoundingClientRect() };
  }
  var anchorTweetId = best ? extractTweetIdOfArticle(best.el) : '';
  var res = {
    url: location.href,
    anchorTweetId: anchorTweetId,
    anchorOffsetY: best ? Math.round(best.rect.top * 10) / 10 : 0,
    scrollTop: Math.round(effectiveScrollY()),
    updatedAt: Date.now(),
    scrollLocked: locked || loginFlow
  };

  // 正常非弹窗时间线状态：记录为「最近一次可信位置」，供弹窗打开期间回退使用
  if (!res.scrollLocked && best && anchorTweetId) {
    window.__XDL__.lastGoodTimelineAnchor = {
      url: res.url,
      anchorTweetId: res.anchorTweetId,
      anchorOffsetY: res.anchorOffsetY,
      scrollTop: res.scrollTop,
      updatedAt: res.updatedAt,
      scrollLocked: false
    };
    return res;
  }

  // 弹窗锁滚动或登录页跳转期间：不拿弹窗内推文 / scrollY=0 覆盖历史位置，返回最近一次可信锚点
  var lg = window.__XDL__.lastGoodTimelineAnchor;
  if ((res.scrollLocked || !anchorTweetId) && lg && lg.anchorTweetId) {
    return {
      url: lg.url,
      anchorTweetId: lg.anchorTweetId,
      anchorOffsetY: lg.anchorOffsetY,
      scrollTop: lg.scrollTop,
      updatedAt: Date.now(),
      scrollLocked: true,
      reusedLastGood: true,
      currentUrl: location.href
    };
  }
  return res;
}

// 恢复期间临时解除弹窗对 body/html 的滚动锁（不改 X 原始内联样式；弹窗关闭后自动移除）
function ensureRestoreUnlockStyle() {
  try {
    var s = document.getElementById('xdl-restore-unlock');
    if (!s) {
      s = document.createElement('style');
      s.id = 'xdl-restore-unlock';
      s.textContent = 'html, body { overflow: visible !important; overflow-y: visible !important; } body { position: static !important; top: auto !important; height: auto !important; }';
      (document.head || document.documentElement).appendChild(s);
    }
  } catch (_) {}
}

function scheduleUnlockStyleCleanup() {
  var checks = 0;
  var iv = setInterval(function () {
    checks++;
    var style = null;
    try { style = document.getElementById('xdl-restore-unlock'); } catch (_) {}
    if (!style || checks > 30) { clearInterval(iv); return; }
    // 弹窗仍在锁滚动时保留解锁，让用户仍能手动浏览快照；弹窗关闭后立即恢复原样式
    if (!hasVisibleDialog() && !isBodyScrollLocked()) {
      if (style.parentNode) style.parentNode.removeChild(style);
      clearInterval(iv);
    }
  }, 500);
}

// 防 focus() / scrollIntoView() 把已恢复的位置拉回弹窗或顶部（窗口期内生效，原方法只包装一次）
function installScrollFocusGuards() {
  window.__XDL__ = window.__XDL__ || {};
  window.__XDL__.snapState = window.__XDL__.snapState || { lockScrollUntil: 0 };
  function lockedNow() {
    return Date.now() < (window.__XDL__.snapState.lockScrollUntil || 0);
  }
  if (!window.__XDL__.__origFocus && typeof HTMLElement !== 'undefined' && HTMLElement.prototype.focus) {
    window.__XDL__.__origFocus = HTMLElement.prototype.focus;
    HTMLElement.prototype.focus = function (opts) {
      if (lockedNow()) {
        try { return window.__XDL__.__origFocus.call(this, { preventScroll: true }); } catch (_) {}
      }
      try { return window.__XDL__.__origFocus.apply(this, arguments); } catch (_) { return undefined; }
    };
  }
  if (!window.__XDL__.__origScrollIntoView && typeof Element !== 'undefined' && Element.prototype.scrollIntoView) {
    window.__XDL__.__origScrollIntoView = Element.prototype.scrollIntoView;
    Element.prototype.scrollIntoView = function () {
      if (lockedNow() && !(window.__XDL__ && window.__XDL__._anchorRestoreInternalScroll)) return;
      return window.__XDL__.__origScrollIntoView.apply(this, arguments);
    };
  }
}

function findAnchorElement(anchorId) {
  if (!anchorId) return null;
  var idStr = String(anchorId);
  var list = listTimelineArticles();
  for (var i = 0; i < list.length; i++) {
    if (extractTweetIdOfArticle(list[i]) === idStr) return list[i];
  }
  // 兼容非标准 article：按链接路径段精确匹配（避免 /status/123 误匹配 /status/1234）
  var links = document.querySelectorAll('article[data-testid="tweet"] a[href*="/status/"]');
  for (var j = 0; j < links.length; j++) {
    if (isInDialog(links[j])) continue;
    var href = links[j].getAttribute('href') || '';
    var m = href.match(/\/status(?:es)?\/(\d{1,25})(?=$|[/?#])/);
    if (m && m[1] === idStr) {
      var art = links[j].closest('article');
      if (art && !isInDialog(art)) return art;
    }
  }
  return null;
}

function rawScrollToY(y) {
  var targetY = Math.max(0, y);
  var nativeST = window.__XDL__ && window.__XDL__.__origScrollTo;
  try {
    if (typeof nativeST === 'function') {
      nativeST.call(window, 0, targetY);
      return;
    }
  } catch (_) {}
  window.__XDL__._anchorRestoreInternalScroll = true;
  try { window.scrollTo(0, targetY); } catch (_) {}
  window.__XDL__._anchorRestoreInternalScroll = false;
}

function restoreAnchorPosition(target) {
  target = target || {};
  var start = Date.now();
  var TIMEOUT = 3000;          // 寻找锚点推文 DOM 的最长窗口
  var SETTLE_MS = 1400;        // 图片/字体/弹窗收起后的二次纠偏窗口
  window.__XDL__ = window.__XDL__ || {};
  window.__XDL__.snapState = window.__XDL__.snapState || { lockScrollUntil: 0 };
  window.__XDL__.snapState.lockScrollUntil = Date.now() + 3600;

  installScrollFocusGuards();
  ensureRestoreUnlockStyle();
  scheduleUnlockStyleCleanup();

  var desiredOffsetY = Number(target.anchorOffsetY) || 0;
  var fallbackScrollTop = Math.max(0, Number(target.scrollTop) || 0);
  var anchorId = target.anchorTweetId ? String(target.anchorTweetId) : '';
  var lockedAnchor = null;     // 一旦锁定到目标推文，后续微调只跟随该元素（或同 ID 新元素）
  var settledOkCount = 0;
  var lastFallbackY = -1;
  var lastPageNudgeTs = 0;

  function alignToAnchorOnce() {
    var el = lockedAnchor && lockedAnchor.isConnected ? lockedAnchor : findAnchorElement(anchorId);
    if (el) {
      lockedAnchor = el;
      var currentRectTop = el.getBoundingClientRect().top;
      var curY = window.scrollY || document.documentElement.scrollTop || 0;
      var desiredScrollY = Math.max(0, curY + currentRectTop - desiredOffsetY);
      if (Math.abs(currentRectTop - desiredOffsetY) > 1.5) {
        rawScrollToY(desiredScrollY);
      }
      var newRectTop = el.getBoundingClientRect().top;
      return Math.abs(newRectTop - desiredOffsetY) <= 2.5;
    }
    return false;
  }

  // 锚点命中后：持续 1.4s 纠偏（图片/封面撑开、React 虚拟列表重排、弹窗延迟挂载抢焦点都能拉回）
  function startSettleLoop(phaseLabel) {
    var sStart = Date.now();
    function tick() {
      var elapsed = Date.now() - sStart;
      window.__XDL__.snapState.lockScrollUntil = Math.max(window.__XDL__.snapState.lockScrollUntil || 0, Date.now() + 700);
      if (phaseLabel === 'anchor') {
        var ok = alignToAnchorOnce();
        if (ok) settledOkCount++; else settledOkCount = 0;
        if (elapsed >= SETTLE_MS || settledOkCount >= 5) {
          window.__XDL__.snapState.restoreCompleted = { mode: 'anchor', id: anchorId, at: Date.now(), ok: ok };
          return;
        }
      } else {
        // 兜底 scrollTop：文档高度不足时先滚到当前最大可滚位置，内容加载变高后继续逼近目标 scrollTop
        var curY = window.scrollY || document.documentElement.scrollTop || 0;
        var maxY = Math.max(0, (document.documentElement ? document.documentElement.scrollHeight : 0) - (window.innerHeight || 800));
        var targetY = fallbackScrollTop;
        if (curY !== targetY || lastFallbackY !== targetY) {
          if (Math.abs(curY - Math.min(targetY, maxY)) > 2) rawScrollToY(targetY);
          lastFallbackY = targetY;
        }
        if (elapsed >= SETTLE_MS) {
          window.__XDL__.snapState.restoreCompleted = { mode: 'scrollTop', scrollTop: fallbackScrollTop, at: Date.now(), ok: true };
          return;
        }
      }
      setTimeout(tick, 140);
    }
    setTimeout(tick, 140);
  }

  // 无锚点 ID：立即按 scrollTop 恢复，不空等 3 秒
  if (!anchorId) {
    rawScrollToY(fallbackScrollTop);
    startSettleLoop('scrollTop');
    return true;
  }

  // 有锚点 ID：首次立即尝试命中；未命中则每 100ms 轮询并主动向下逼近触发本地快照游标链加载
  var firstAligned = alignToAnchorOnce();
  if (firstAligned) {
    startSettleLoop('anchor');
    return true;
  }

  var pageNudgeCount = 0;
  function tryOnce() {
    window.__XDL__.snapState.lockScrollUntil = Date.now() + 1500;
    var el = findAnchorElement(anchorId);
    if (el) {
      lockedAnchor = el;
      alignToAnchorOnce();
      startSettleLoop('anchor');
      return;
    }
    var now = Date.now();
    if (now - start < TIMEOUT) {
      // 主动触发本地缓存游标页加载（不请求首屏，只向当前页底部翻动让 X IntersectionObserver 拉取下一页快照）
      var vh = window.innerHeight || 800;
      var docH = Math.max(
        document.documentElement ? document.documentElement.scrollHeight : 0,
        document.body ? document.body.scrollHeight : 0
      );
      if (docH > 0 && now - lastPageNudgeTs >= 280 && pageNudgeCount < 40) {
        lastPageNudgeTs = now;
        pageNudgeCount++;
        var curY = window.scrollY || 0;
        if (curY < docH - vh * 0.3) {
          rawScrollToY(Math.min(curY + Math.round(vh * 0.85), Math.max(0, docH - vh)));
        }
      }
      setTimeout(tryOnce, 100);
      return;
    }
    // 超时仍找不到锚点推文 → 退化 scrollTop 恢复并持续纠偏 1.4s（解决首屏高度不足被钳制在第一页底部的问题）
    rawScrollToY(fallbackScrollTop);
    startSettleLoop('scrollTop');
  }
  setTimeout(tryOnce, 100);
  return false;
}

window.__XDL__ = window.__XDL__ || {};
window.__XDL__.snapState = window.__XDL__.snapState || { lockScrollUntil: 0 };
window.__XDL__.capturePositionAnchor = capturePositionAnchor;
window.__XDL__.restorePositionAnchor = restoreAnchorPosition;
window.__XDL__.restoreAnchorJSON = function(jsonStr) {
  try { var t = typeof jsonStr === 'string' ? JSON.parse(jsonStr) : jsonStr; return restoreAnchorPosition(t); } catch (e) { return false; }
};
})();
