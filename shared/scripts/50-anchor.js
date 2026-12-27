(function () {
function capturePositionAnchor() {
  var articles = document.querySelectorAll('article[data-testid="tweet"]');
  var best = null;
  var vh = window.innerHeight || 800;
  for (var i = 0; i < articles.length; i++) {
    var r = articles[i].getBoundingClientRect();
    // 选「底部刚好越过视口顶部（r.bottom > 0）」的最上面那条可见推文作为锚点
    if (r.bottom > 60) { // 跳过已被顶栏遮住大半的条目，优先完整可见首条（若有）
      if (!best || r.top < best.rect.top) best = { el: articles[i], rect: r };
    }
  }
  if (!best && articles.length) {
    var r0 = articles[0].getBoundingClientRect();
    best = { el: articles[0], rect: r0 };
  }
  var anchorTweetId = '';
  if (best) {
    var info = window.__XDL__.extractOwnStatusUrl(best.el);
    anchorTweetId = info ? info.tweetId : '';
  }
  return {
    url: location.href,
    anchorTweetId: anchorTweetId,       // 屏幕顶部第一条稳定推文 ID
    anchorOffsetY: best ? Math.round(best.rect.top * 10) / 10 : 0, // 该元素相对视口顶部的偏移（通常为负的小数值或正值，单位 CSS px）
    scrollTop: Math.round(window.scrollY || document.documentElement.scrollTop || 0),
    updatedAt: Date.now()
  };
}
window.__XDL__ = window.__XDL__ || {};
window.__XDL__.snapState = window.__XDL__.snapState || { lockScrollUntil: 0 };
function restoreAnchorPosition(target) {
  var start = Date.now();
  var TIMEOUT = 3000;
  window.__XDL__.snapState.lockScrollUntil = Date.now() + 3500; // 同步开启防程序化跳顶锁

  function tryOnce() {
    var el = null;
    if (target.anchorTweetId) {
      // 在时间线卡中找对应 tweetId 的 <time> 链接所属 article
      var links = document.querySelectorAll('article[data-testid="tweet"] time');
      for (var i = 0; i < links.length; i++) {
        var a = links[i].closest('a[href*="/status/"]');
        if (a && a.getAttribute('href').indexOf('/status/' + target.anchorTweetId) !== -1) {
          el = a.closest('article'); break;
        }
      }
    }
    if (el) {
      var currentRectTop = el.getBoundingClientRect().top;
      var desiredScrollY = (window.scrollY || 0) + currentRectTop - target.anchorOffsetY;
      window.scrollTo(0, Math.max(0, desiredScrollY));
      // 校验一次偏移误差，若在 120ms 内被图片撑开导致偏移 >2px 再微调最多 3 次（总预算不超过窗口期）
      return Math.abs(currentRectTop - target.anchorOffsetY) <= 2;
    }
    if (Date.now() - start < TIMEOUT) {
      setTimeout(tryOnce, 100); // 每 100ms 轮询锚点 DOM 是否被 React 渲染出来
      return false;
    }
    // 超时仍未找到锚点推文（如快照分页游标链异常）→ 退化 scrollTop 恢复
    window.scrollTo(0, Math.max(0, target.scrollTop || 0));
    return true;
  }
  return tryOnce();
}
window.__XDL__.capturePositionAnchor = capturePositionAnchor;
window.__XDL__.restorePositionAnchor = restoreAnchorPosition;
window.__XDL__.restoreAnchorJSON = function(jsonStr) {
  try { var t = typeof jsonStr === 'string' ? JSON.parse(jsonStr) : jsonStr; return restoreAnchorPosition(t); } catch (e) { return false; }
};
})();
