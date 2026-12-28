(function () {
'use strict';
function shouldInjectDownloadButton(card) {
  if (!card) return false;
  if (window.__xdlIsLoginFlow && window.__xdlIsLoginFlow()) return false;
  // 2026 X cards have no <time> element (timestamp is plain text inside <a href=".../status/...">)
  var hasStatusLink = !!card.querySelector('a[href*="/status/"]');
  if (!card.querySelector('time') && !hasStatusLink) return false;
  if (!card.querySelector('[data-testid="reply"]') && !card.querySelector('div[role="group"]') && !card.querySelector('[class*="x-engagement-button"]')) return false;
  if (card.querySelector('[data-testid="SpacesCard"], [data-testid="spacesCard"]')) return false;
  var spaceLink = card.querySelector('a[href*="/spaces/"]');
  if (spaceLink && !card.querySelector('a[href*="/status/"]')) return false;

  // Skip ads/promoted cards (check self-owned spans near header, not nested quote text)
  var directSpans = card.querySelectorAll('span');
  for (var i = 0; i < directSpans.length; i++) {
    var sp = directSpans[i];
    var own = (window.__XDL__ && window.__XDL__.classifyNodeOwnership) ? window.__XDL__.classifyNodeOwnership(card, sp) : 'self';
    if (own !== 'self') continue;
    var txt = (sp.textContent || '').trim();
    if (txt === '推广' || txt === 'Promoted' || txt === 'Ad') {
      if (!sp.closest('[data-testid="tweetText"]')) return false;
    }
  }
  return true;
}

function extractOwnStatusUrl(card) {
  var href = null;
  // 1) Legacy <time> link
  var timeEl = card.querySelector('time');
  if (timeEl && classifyNodeOwnership(card, timeEl) === 'self') {
    var a = timeEl.closest('a[href*="/status/"]');
    if (a) href = a.getAttribute('href');
  }
  // 2) 2026 X: find self-owned /status/<id> link not inside nested quote/article, skip /photo/, /likes, /retweets
  if (!href) {
    var candidates = card.querySelectorAll('a[href*="/status/"]');
    for (var i = 0; i < candidates.length; i++) {
      var link = candidates[i];
      if (classifyNodeOwnership(card, link) !== 'self') continue;
      var rawHref = link.getAttribute('href') || '';
      if (!/\/status(?:es)?\/\d{1,25}/.test(rawHref)) continue;
      if (/\/(photo|video|likes|retweets|reposts|analytics)(\/|$|\?)/.test(rawHref)) continue;
      href = rawHref;
      break;
    }
  }
  if (!href) {
    // Last fallback: any status link on card
    var anyLink = card.querySelector('a[href*="/status/"]');
    if (anyLink) href = anyLink.getAttribute('href');
  }
  if (!href) return null;
  var m = href.match(/\/status(?:es)?\/(\d{1,25})/);
  if (!m) return null;
  var tweetId = m[1];
  var pathUserMatch = href.match(/^https?:\/\/[^/]+\/([A-Za-z0-9_]{1,30})\/status/);
  var relUserMatch = href.match(/^\/([A-Za-z0-9_]{1,30})\/status/);
  var user = pathUserMatch ? pathUserMatch[1] : (relUserMatch ? relUserMatch[1] : null);
  if (user && (user === 'i' || user === 'home' || user === 'explore' || user === 'search')) user = null;
  var canonical = user ? ('https://x.com/' + user + '/status/' + tweetId) : ('https://x.com/i/status/' + tweetId);
  return { tweetId: tweetId, tweetUrl: canonical };
}

// 判断某个节点是否属于「当前卡片自身直接拥有的媒体」还是「引用卡片内的媒体」
function hasOwnStatusLink(card) {
  var links = card.querySelectorAll('a[href*="/status/"]');
  for (var i = 0; i < links.length; i++) {
    if (links[i].closest('article') === card) return true;
  }
  return false;
}

// 2026 X 转发（转帖）列表卡外层是一个纯包装 <article>（自己不持有 /status/ 链接，所有链接与操作栏都在内层 <article> 里）
function isPureWrapperArticle(card) {
  if (!card || card.tagName !== 'ARTICLE') return false;
  if (!card.querySelector('article')) return false;
  return !hasOwnStatusLink(card);
}

function shouldSkipArticleInScan(art) {
  if (isPureWrapperArticle(art)) return true; // 跳过外层转发包装壳，保留内层真正的推文 <article> 注入按钮
  var p = art.parentElement ? art.parentElement.closest('article') : null;
  while (p) {
    if (!isPureWrapperArticle(p)) return true; // 真引用卡内部嵌套的 <article> 不单独注入，避免外层卡重复按钮
    p = p.parentElement ? p.parentElement.closest('article') : null;
  }
  return false;
}

function classifyNodeOwnership(card, node) {
  // 找节点向上最近的引用卡边界（X 引用推文常见容器：div[role="link"][tabindex="0"] 内含嵌套 tweet 结构、
  // 或带 data-testid="quoteTweet" 的容器；以工程 fixture 验证后的引用边界选择器列表 QUOTE_BOUNDARY_SELECTOR 为准）
  var QUOTE_BOUNDARY_SELECTOR = '[data-testid="quoteTweet"], div[role="blockquote"]';
  var q = node.closest(QUOTE_BOUNDARY_SELECTOR);
  if (q && card.contains(q) && q !== card) return 'quotedNested';
  // Fast exact check for 2026 <article> cards: node belongs to THIS article subtree (not a nested inner article)
  if (card.tagName === 'ARTICLE' && node.closest('article') === card) return 'self';
  // 有些版本引用卡不是 blockquote，而是内部嵌套了头像+作者栏+时间的卡片块：
  // 若 node 位于 card 内另一个「带 <time> 的子文章容器」里，也属于引用媒体而非自身
  var innerTimeOwners = card.querySelectorAll('article, [data-testid="tweet"]');
  for (var i = 0; i < innerTimeOwners.length; i++) {
    var sub = innerTimeOwners[i];
    if (sub !== card && sub.contains(node) && card.contains(sub)) return 'quotedNested';
  }
  return 'self';
}

function isTweetPhotoContainer(el) {
  if (!el || !el.closest) return false;
  return !!(el.closest('[data-testid="tweetPhoto"]') || el.closest('a[href*="/photo/"]') || el.closest('a[href*="/photo?"]'));
}

function isValidTweetImage(img) {
  if (!img) return false;
  var src = img.currentSrc || img.src || '';
  if (!src || src.indexOf('https://pbs.twimg.com/media/') !== 0) return false;
  if (src.indexOf('/profile_images/') !== -1 || src.indexOf('/profile_banners/') !== -1) return false;
  if (src.indexOf('abs.twimg.com/emoji') !== -1 || src.indexOf('/emoji/') !== -1) return false;
  if (src.indexOf('twimg.com/card_img/') !== -1 || src.indexOf('/card_img/') !== -1) return false;
  // Support both legacy tweetPhoto testid and 2026 X /photo/N anchor wrappers
  if (!isTweetPhotoContainer(img)) return false;
  return true;
}

window.__XDL__ = window.__XDL__ || {};
window.__XDL__.version = '1.1.0';
if (typeof extractOwnStatusUrl === 'function') window.__XDL__.extractOwnStatusUrl = extractOwnStatusUrl;
window.__XDL__.classifyNodeOwnership = classifyNodeOwnership; // 跨 IIFE 也统一从命名空间取
if (!Object.getOwnPropertyDescriptor(window.__XDL__, 'loginDomainActive')) {
  Object.defineProperty(window.__XDL__, 'loginDomainActive', {
    configurable: true,
    get: function () {
      var p = location.pathname || '';
      var s = location.search || '';
      return /\/i\/flow\//.test(p) || /\/i\/jf(\/|$)/.test(p) || /\/onboarding(\/|$)/.test(p) || /\/(login|signup)(\/|$)/.test(p) || /[?&]mode=(login|signup)/i.test(s);
    }
  });
}

// pbs 图片 URL 拆解与三档构造（与 §7.4.2 原生 normalizePbsImageUrl 同规则）
function pbsUrls(src) {
  var fmtQ = (String(src).match(/[?&]format=([A-Za-z]+)/i) || [])[1];
  var noQuery = src.split('?')[0].replace(/:(small|medium|large|orig|4096x4096)$/, '');
  var m = noQuery.match(/\.(jpg|jpeg|png|webp)$/i);
  var ext = fmtQ ? fmtQ.toLowerCase() : (m ? m[1].toLowerCase() : 'jpg');
  if (ext === 'jpeg') ext = 'jpg';
  var stem = m ? noQuery.slice(0, -m[0].length) : noQuery;
  var id = stem.split('/').pop() || '';
  var base = 'https://pbs.twimg.com/media/' + id;
  return {
    id: id,
    baseUrl: noQuery,
    urlOrig: base + '?format=' + ext + '&name=orig',
    urlLarge: base + '?format=' + ext + '&name=large',
    previewUrl: base + '?format=' + ext + '&name=small'
  };
}

function visualOrderSort(els) {
  var decorated = els.map(function (el, idx) {
    var r = el.getBoundingClientRect();
    return { el: el, top: r.top, left: r.left, domIdx: idx };
  });
  decorated.sort(function (a, b) {
    if (Math.abs(a.top - b.top) > 8) return a.top - b.top; // 同行容差 8px
    return a.left !== b.left ? a.left - b.left : a.domIdx - b.domIdx;
  });
  return decorated.map(function (d) { return d.el; });
}

// 第一层直接引用卡容器集合（忽略引用卡里再嵌套的第二层引用卡）
function firstLevelQuoteRoots(card) {
  var sel = '[data-testid="quoteTweet"], div[role="blockquote"]';
  var all = Array.prototype.slice.call(card.querySelectorAll(sel));
  return all.filter(function (q) {
    return !all.some(function (other) { return other !== q && other.contains(q); });
  });
}

function collectRawMediaInScope(card, rootNodes, scopeName, selfTweetInfo) {
  var items = [];
  rootNodes.forEach(function (root) {
    // 图片：root 本身是 tweetPhoto 或内部查找
    var photoBoxes = [];
    if (root.matches && root.matches('[data-testid="tweetPhoto"], a[href*="/photo/"]')) photoBoxes.push(root);
    root.querySelectorAll('[data-testid="tweetPhoto"], a[href*="/photo/"]').forEach(function (p) {
      if (!classifyNodeOwnership(card, p) || classifyNodeOwnership(card, p) === 'self') photoBoxes.push(p);
    });
    photoBoxes.forEach(function (pb) {
      var img = pb.querySelector('img');
      if (!isValidTweetImage(img)) return;
      var u = pbsUrls(img.currentSrc || img.src);
      items.push({
        type: 'image', domContainer: pb, imageMediaKey: u.id, baseUrl: u.baseUrl,
        urlOrig: u.urlOrig, urlLarge: u.urlLarge, previewUrl: u.previewUrl
      });
    });
    // 视频：每个 video 归并到可点击媒体容器，Set 去重
    var seenBoxes = [];
    root.querySelectorAll('video').forEach(function (v) {
      var box = v.closest('[data-testid="videoPlayer"]') || v.closest('[data-testid="videoComponent"]') || v.closest('div[class*="aspect-video"]') || v.parentElement;
      if (!box || seenBoxes.indexOf(box) >= 0) return;
      seenBoxes.push(box);
      var pImg = box.querySelector('img');
      var posterRaw = v.poster || (pImg ? (pImg.currentSrc || pImg.src || '') : '');
      var poster = posterRaw.indexOf('https://pbs.twimg.com/') === 0 ? posterRaw.split('?')[0] : '';
      if (poster.indexOf('https://') !== 0 && v.poster) poster = v.poster.split('?')[0];
      var vw = v.videoWidth || 0, vh = v.videoHeight || 0;
      var rect = box.getBoundingClientRect();
      items.push({
        type: 'video', domContainer: box,
        posterUrl: poster,
        domWidth: Math.round(vw || rect.width || 0),
        domHeight: Math.round(vh || rect.height || 0),
        width: Math.round(vw || 0),
        height: Math.round(vh || 0),
        kindGuess: (v.loop && v.muted) ? 'gif' : 'video' // 仅端内预估，最终 kind 以 /api/parse 结果为准
      });
    });
  });
  // 视觉排序后统一编号：mediaOrder=1..N，videoIndex 只数视频 1..M，imageIndex 1..K
  var sortedContainers = visualOrderSort(items.map(function (it) { return it.domContainer; }));
  var ordered = sortedContainers.map(function (c) { return items.filter(function (it) { return it.domContainer === c; })[0]; });
  var vSeq = 0, iSeq = 0;
  ordered.forEach(function (it, idx) {
    it.mediaOrder = idx + 1;
    it.sourceKind = scopeName;       // 'self' | 'quoted'
    it.isQuote = (scopeName === 'quoted');
    it.tweetId = selfTweetInfo.tweetId; // 注意：记录所属外层卡片 ID；quoted 时原生可另从引用卡提取
    it.tweetUrl = selfTweetInfo.tweetUrl;
    if (it.type === 'video') { vSeq += 1; it.videoIndex = vSeq; it.imageIndex = null; }
    else { iSeq += 1; it.imageIndex = iSeq; it.videoIndex = null; }
  });
  return ordered;
}

// 主采集入口：严格执行 O3（自身有媒体只取 self；自身无媒体才取第一层直接引用，标注 quoted）
function collectTweetMediaSnapshot(card, context) {
  var info = extractOwnStatusUrl(card);
  if (!info) return { tweetId: '', tweetUrl: '', isQuote: false, videoDomCount: 0, items: [] };
  // 收集非嵌套于引用边界的 self 媒体容器
  var selfRoots = [];
  card.querySelectorAll('[data-testid="tweetPhoto"], video, img').forEach(function (n) {
    if (n.tagName === 'IMG' && !isValidTweetImage(n)) return;
    if (classifyNodeOwnership(card, n) === 'self' && selfRoots.indexOf(n) < 0) selfRoots.push(n);
  });
  // 按最近公共媒体容器归组，避免 video 与其父容器重复
  var selfNormalized = [];
  selfRoots.forEach(function (n) {
    var c = n.tagName === 'VIDEO' ? (n.closest('[data-testid="videoPlayer"]') || n.closest('[data-testid="videoComponent"]') || n.closest('div[class*="aspect-video"]') || n.parentElement)
                                  : (n.closest('[data-testid="tweetPhoto"]') || n.closest('a[href*="/photo/"]'));
    if (c && selfNormalized.indexOf(c) < 0 && classifyNodeOwnership(card, c) === 'self') selfNormalized.push(c);
  });
  var selfItems = collectRawMediaInScope(card, selfNormalized, 'self', info);
  if (selfItems.length > 0) {
    return { tweetId: info.tweetId, tweetUrl: info.tweetUrl, isQuote: false,
      videoDomCount: selfItems.filter(function (x) { return x.type === 'video'; }).length,
      items: selfItems, context: context || null };
  }
  // 自身纯文字 → 只找第一层直接引用卡
  var qRoots = firstLevelQuoteRoots(card);
  var quotedItems = qRoots.length ? collectRawMediaInScope(card, [qRoots[0]], 'quoted', info) : [];
  return { tweetId: info.tweetId, tweetUrl: info.tweetUrl, isQuote: quotedItems.length > 0,
    videoDomCount: quotedItems.filter(function (x) { return x.type === 'video'; }).length,
    items: quotedItems, context: context || null };
}

// 传给原生的纯 JSON 序列化（剥离 domContainer DOM 引用，防 WKScriptMessage 序列化循环引用崩溃）
function serializeMediaItem(it) {
  var o = {};
  for (var k in it) { if (Object.prototype.hasOwnProperty.call(it, k) && k !== 'domContainer') o[k] = it[k]; }
  return o;
}

function currentPageContext() {
  var path = location.pathname || '/';
  var ctxKey = 'other';
  if (path === '/home' || path.indexOf('/home') === 0) ctxKey = 'home:foryou';
  else if (path === '/explore' || path.indexOf('/explore/') === 0) ctxKey = 'explore:default';
  else if (path.indexOf('/search') === 0) ctxKey = 'search:' + location.search.slice(0, 120);
  else if (/\/status\/\d+/.test(path)) ctxKey = 'detail:' + (path.match(/\/status\/(\d+)/) || [])[1];
  else if (path.indexOf('/notifications') === 0) ctxKey = 'notifications';
  var originTab = path.indexOf('/notifications') === 0 ? 'notifications'
    : (path.indexOf('/explore') === 0 ? 'explore' : (path.indexOf('/search') === 0 ? 'search' : 'home'));
  return { url: location.href, contextKey: ctxKey, originTab: originTab, scrollTop: Math.round(window.scrollY || 0) };
}

// media-hook.js 使用的 4 个辅助接口
window.__XDL__.currentPageContext = currentPageContext;
window.__XDL__.classifyMediaInCard = function (card, node) {
  var info = extractOwnStatusUrl(card) || { tweetId: '', tweetUrl: '' };
  var own = classifyNodeOwnership(card, node); // 'self' | 'quotedNested'
  return {
    scope: own === 'self' ? 'self' : 'quoted',
    isQuote: own !== 'self',
    tweetId: info.tweetId,
    tweetUrl: info.tweetUrl
  };
};
// 说明：播放序列按被点元素所在归属层（自身层或引用层）返回该层序列，保证「点第 2 个播第 2 个」且索引不越界；
// 下载入队仍严格走 collectTweetMediaSnapshot 的 O3 规则（自身有媒体绝不混入引用媒体）。
window.__XDL__.collectImageSequenceForOwner = function (card, ownerInfo) {
  var snap = collectTweetMediaSnapshot(card, currentPageContext());
  var pool = (ownerInfo.scope === 'quoted' && !snap.isQuote)
    ? collectRawMediaInScope(card, firstLevelQuoteRoots(card).slice(0, 1), 'quoted', ownerInfo)
    : snap.items;
  return pool.filter(function (it) { return it.type === 'image' && it.sourceKind === ownerInfo.scope; });
};
window.__XDL__.collectVideoSequenceForOwner = function (card, ownerInfo) {
  var snap = collectTweetMediaSnapshot(card, currentPageContext());
  var pool = (ownerInfo.scope === 'quoted' && !snap.isQuote)
    ? collectRawMediaInScope(card, firstLevelQuoteRoots(card).slice(0, 1), 'quoted', ownerInfo)
    : snap.items;
  return pool.filter(function (it) { return it.type === 'video' && it.sourceKind === ownerInfo.scope; });
};

// 原生 → JS 批量同步下载按钮「队列中」蓝点（不重绘推文 DOM）
window.__xdlSetTweetQueueBadge = function (tweetId, hasActiveTask) {
  var btns = document.querySelectorAll('[data-xdl-injected="1"]');
  for (var i = 0; i < btns.length; i++) {
    var b = btns[i];
    // 虚拟列表复用节点可能未刷新 dataset，先实时核对当前卡片 tweetId
    var art = b.closest('article');
    var cur = art && window.__XDL__.extractOwnStatusUrl ? window.__XDL__.extractOwnStatusUrl(art) : null;
    var effectiveId = cur ? cur.tweetId : b.dataset.xdlTweetId;
    b.classList.toggle('xdl-in-queue', effectiveId === String(tweetId) ? !!hasActiveTask : false);
  }
};

// 注入下载按钮的专属点击监听（media-hook.js 对 [data-xdl-injected="1"] 主动放行，由这里消费并拦截冒泡）
if (!window.__XDL__.downloadBtnListenerBound) {
  window.__XDL__.downloadBtnListenerBound = true;
  document.addEventListener('click', function (e) {
    if (!e || e.isTrusted !== true) return; // Only real user finger taps can enqueue downloads
    if (window.__XDL__.loginDomainActive) return;
    var btn = e.target && e.target.closest ? e.target.closest('[data-xdl-injected="1"]') : null;
    if (!btn) return;
    e.preventDefault(); e.stopPropagation(); if (e.stopImmediatePropagation) e.stopImmediatePropagation();
    // Guard against stuck parsing flag (auto-unlock after 20s so button can never permanently lock)
    var pStart = parseInt(btn.dataset.xdlParseStart || '0', 10) || 0;
    if (btn.dataset.xdlParsing === '1' && (Date.now() - pStart < 5500)) return;
    var card = btn.closest('article');
    if (!card) return;
    var info = extractOwnStatusUrl(card); // 点击瞬间实时重取，防虚拟列表复用串号
    if (!info) return;
    btn.dataset.xdlTweetId = info.tweetId; // 同步最新推文ID，确保原生 setTweetParsingBadge 能精确清理本按钮
    btn.dataset.xdlParsing = '1';
    btn.dataset.xdlParseStart = String(Date.now());
    btn.style.opacity = '0.55';
    // Local safety reset in case native callback is interrupted (never lock a button for 20s)
    setTimeout(function () {
      if (btn.dataset.xdlParseStart && Date.now() - parseInt(btn.dataset.xdlParseStart, 10) >= 5500) {
        btn.dataset.xdlParsing = '0';
        btn.dataset.xdlParseStart = '0';
        btn.style.opacity = '1';
      }
    }, 5600);
    var snap = collectTweetMediaSnapshot(card, currentPageContext());
    window.__xdlBridgeSend('media.downloadTapped', {
      tweetId: info.tweetId,
      tweetUrl: info.tweetUrl,
      isQuote: snap.isQuote,
      items: snap.items.map(serializeMediaItem),
      videoDomCount: snap.videoDomCount,
      context: currentPageContext()
    });
  }, true);
}

// —— 下载按钮幂等注入与 300ms 防抖扫描（追加在本 IIFE 内，确保函数作用域一致）——
(function () {
  var BTN_STYLE_ID = 'xdl-injected-btn-style';
  function ensureButtonStyle() {
    if (document.getElementById(BTN_STYLE_ID)) return;
    var st = document.createElement('style');
    st.id = BTN_STYLE_ID;
    st.textContent =
      '[data-xdl-injected="1"]{pointer-events:auto !important;touch-action:manipulation;user-select:none;-webkit-user-select:none;-webkit-touch-callout:none;}' +
      '[data-xdl-injected="1"]::before{content:"";position:absolute;inset:-4px;}' +
      '[data-xdl-injected="1"]:hover{background:rgba(29,155,240,.1);}' +
      '[data-xdl-injected="1"].xdl-in-queue::after{content:"";position:absolute;right:2px;top:2px;width:6px;height:6px;border-radius:9999px;background:#1d9bf0;pointer-events:none;}';
    (document.head || document.documentElement).appendChild(st);
  }

  function findOwnOpBar(card) {
    // 1) Legacy data-testid path
    var replies = card.querySelectorAll('[data-testid="reply"]');
    for (var i = 0; i < replies.length; i++) {
      var rb = replies[i];
      if (classifyNodeOwnership(card, rb) !== 'self') continue;
      var cur = rb;
      for (var depth = 0; depth < 5 && cur && cur !== card && cur.parentElement; depth++) {
        cur = cur.parentElement;
        if (cur.querySelector('[data-testid="reply"]') &&
            (cur.querySelector('[data-testid="retweet"]') || cur.querySelector('[data-testid="like"]') || cur.querySelector('[data-testid="bookmark"]'))) {
          return cur;
        }
      }
    }

    // 2) 2026 X: div[role="group"] action bar — prioritize the actual engagement icon row (eb>=2), avoid media boxes
    var groups = card.querySelectorAll('div[role="group"]');
    var fallbackGrp = null;
    for (var g = 0; g < groups.length; g++) {
      var grp = groups[g];
      if (classifyNodeOwnership(card, grp) !== 'self') continue;
      var r = grp.getBoundingClientRect();
      if (r.height > 140) continue; // Skip big composite containers (e.g. whole video/media group)
      var statusLinks = grp.querySelectorAll('a[href*="/status/"]').length;
      var engBtns = grp.querySelectorAll('[class*="x-engagement-button"]').length;
      if (engBtns >= 2 || statusLinks >= 2) {
        return grp;
      }
      if (!fallbackGrp && grp.querySelectorAll('a[aria-label], button[aria-label], [role="button"][aria-label]').length >= 3) {
        fallbackGrp = grp;
      }
    }
    if (fallbackGrp) return fallbackGrp;

    // 3) Walk up from any engagement element to common row
    var eng = card.querySelector('[class*="x-engagement-button"], a[aria-label*="回复"], a[aria-label*="Reply"]');
    if (eng && classifyNodeOwnership(card, eng) === 'self') {
      var c2 = eng;
      for (var d = 0; d < 6 && c2 && c2 !== card && c2.parentElement; d++) {
        c2 = c2.parentElement;
        if (c2.querySelectorAll('a[href*="/status/"], [class*="x-engagement-button"]').length >= 3) return c2;
      }
    }
    return null;
  }

  function ensureButtonInCard(card) {
    if (window.__XDL__.loginDomainActive || typeof window.__xdlIsLoginFlow === 'function' && window.__xdlIsLoginFlow()) {
      var olds = card.querySelectorAll('[data-xdl-injected="1"]');
      for (var r = 0; r < olds.length; r++) { if (olds[r].parentNode) olds[r].parentNode.removeChild(olds[r]); }
      return;
    }
    if (!shouldInjectDownloadButton(card)) return;
    var opBar = findOwnOpBar(card);
    if (!opBar) return;
    ensureButtonStyle();

    var btn = null;
    var kids = opBar.children;
    for (var k = 0; k < kids.length; k++) {
      if (kids[k].getAttribute && kids[k].getAttribute('data-xdl-injected') === '1') { btn = kids[k]; break; }
    }
    if (!btn) {
      btn = document.createElement('button');
      btn.setAttribute('type', 'button');
      btn.setAttribute('data-xdl-injected', '1');
      btn.setAttribute('aria-label', '下载媒体');
      btn.title = '下载媒体';
      btn.style.cssText = 'width:34px;height:34px;padding:7px;border-radius:9999px;border:none;background:transparent;display:inline-flex;align-items:center;justify-content:center;cursor:pointer;position:relative;box-sizing:border-box;flex:0 0 34px;margin:0 2px;z-index:5;pointer-events:auto;touch-action:manipulation;user-select:none;-webkit-tap-highlight-color:transparent;';
      try {
        var replyIcon = card.querySelector('[data-testid="reply"]');
        btn.style.color = replyIcon ? window.getComputedStyle(replyIcon).color : '#71767b';
      } catch (_) { btn.style.color = '#71767b'; }
      btn.innerHTML = '<svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3v12m0 0l-4.5-4.5M12 15l4.5-4.5M4 19h16"/></svg>';
      opBar.appendChild(btn);
    }
    var info = extractOwnStatusUrl(card);
    if (info) {
      btn.dataset.xdlTweetId = info.tweetId;
      btn.dataset.xdlTweetUrl = info.tweetUrl;
    }
  }

  var scanTimer = null;
  function scanAllCards() {
    if (typeof window.__xdlApplyCssGuard === 'function') window.__xdlApplyCssGuard();
    if (window.__XDL__.loginDomainActive) return;
    var arts = document.querySelectorAll('article[data-testid="tweet"], article');
    for (var i = 0; i < arts.length; i++) {
      if (shouldSkipArticleInScan(arts[i])) continue;
      try { ensureButtonInCard(arts[i]); } catch (_) {}
    }
  }
  window.__xdlRescanDownloadButtons = scanAllCards;

  // Per-card diagnostic explaining why download button is or is not injected (used by tests & diagnostics)
  window.__XDL__.diagnoseCard = function (card) {
    if (!card) return 'no-card';
    if (window.__XDL__.loginDomainActive) return 'loginDomainActive';
    var hasTime = !!card.querySelector('time');
    var statusLinks = card.querySelectorAll('a[href*="/status/"]').length;
    var hasOp = !!(card.querySelector('[data-testid="reply"]') || card.querySelector('div[role="group"]') || card.querySelector('[class*="x-engagement-button"]'));
    var info = extractOwnStatusUrl(card);
    var opBar = findOwnOpBar(card);
    var groups = Array.prototype.slice.call(card.querySelectorAll('div[role="group"]')).slice(0, 4).map(function (g) {
      return Math.round(g.getBoundingClientRect().height) + 'px/sl' + g.querySelectorAll('a[href*="/status/"]').length + '/eb' + g.querySelectorAll('[class*="x-engagement-button"]').length + '/own' + classifyNodeOwnership(card, g);
    });
    return JSON.stringify({
      hasTime: hasTime, statusLinks: statusLinks, hasOp: hasOp,
      infoId: info ? info.tweetId : null,
      hasOpBar: !!opBar,
      opBarTag: opBar ? (opBar.tagName + '/' + (opBar.getAttribute('role') || '')) : null,
      groups: groups,
      ownStatusLink: hasOwnStatusLink(card),
      pureWrapper: isPureWrapperArticle(card),
      shouldInject: shouldInjectDownloadButton(card)
    });
  };

  function scheduleScan() {
    clearTimeout(scanTimer);
    scanTimer = setTimeout(scanAllCards, 300);
  }
  function startDomObserver() {
    if (!document.documentElement) return;
    if (window.__XDL__.domObserver) { try { window.__XDL__.domObserver.disconnect(); } catch (_) {} }
    window.__XDL__.domObserver = new MutationObserver(function () { scheduleScan(); });
    window.__XDL__.domObserver.observe(document.documentElement, { childList: true, subtree: true });
    // X 虚拟列表快速滚动时 DOM 频繁复用，滚动期间节流补扫确保卡片刚露脸就有下载按钮
    window.addEventListener('scroll', function () {
      var now = Date.now();
      if (now - lastScrollScanTs < 400) return;
      lastScrollScanTs = now;
      scheduleScan();
    }, { passive: true });
  }
  var lastScrollScanTs = 0;
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', function () { scanAllCards(); startDomObserver(); }, { once: true });
  } else {
    scanAllCards();
    startDomObserver();
  }
})();

})();
