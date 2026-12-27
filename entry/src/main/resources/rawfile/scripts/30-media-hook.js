(function () {
  if (window.__XDL__ && window.__XDL__.mediaHookReady) return;
  window.__XDL__ = window.__XDL__ || {};
  window.__XDL__.mediaHookReady = true;

  function findTweetCard(el) {
    if (!el || !el.closest) return null;
    var art = el.closest('article[data-testid="tweet"]') || el.closest('article');
    return art || null;
  }

  function onCaptureClick(e) {
    // Strict rule: ONLY genuine user taps (isTrusted === true) may launch native player/viewer.
    // Never respond to X script-synthesized .click() or programmatic MouseEvent on autoplay.
    if (!e || e.isTrusted !== true) return;
    if (window.__XDL__.loginDomainActive) return; // 登录页不拦截
    var t = e.target;
    if (!t || t.nodeType !== 1) return;
    if (typeof t.closest !== 'function') t = t.parentElement;
    if (!t || typeof t.closest !== 'function') return;
    // 0. 我们自己注入的下载按钮、原生操作栏按钮一律放行给各自处理器
    if (t.closest('[data-xdl-injected="1"]') ||
        t.closest('[data-testid="reply"], [data-testid="retweet"], [data-testid="like"], [data-testid="bookmark"], [data-testid="share"], [data-testid="caret"], [class*="x-engagement-button"]')) {
      return;
    }

    var card = findTweetCard(t);
    if (!card) return; // 非推文卡区域（如顶部横幅、用户头像墙）按普通链接处理

    // 0.5 2026 已报错媒体框兜底：若卡片内媒体区已显示「无法播放该媒体」，点击该区域直接拉起原生播放器（不点 X 的重新载入）
    if ((card.textContent || '').indexOf('无法播放该媒体') !== -1 || (card.textContent || '').indexOf('Unable to play media') !== -1) {
      var errBox = null;
      var allDivs = card.querySelectorAll('div');
      for (var ed = 0; ed < allDivs.length; ed++) {
        var dv = allDivs[ed];
        var dt = (dv.innerText || '').trim();
        if ((dt === '无法播放该媒体。' || dt === '无法播放该媒体' || dt.indexOf('无法播放该媒体') === 0) && dv.getBoundingClientRect().height < 360) {
          errBox = dv;
        }
      }
      if (errBox) {
        var ebr = errBox.getBoundingClientRect();
        if (e.clientX >= ebr.left && e.clientX <= ebr.right && e.clientY >= ebr.top && e.clientY <= ebr.bottom) {
          launchNativeVideoForCard(card, 1, e);
          return;
        }
      }
    }

    // 1. 图片判定：命中 tweetPhoto 内的 img（排除 emoji/头像/外链卡）
    var photoBox = t.closest('[data-testid="tweetPhoto"]') || t.closest('a[href*="/photo/"]');
    if (photoBox && (t.closest('img') || photoBox.querySelector('img'))) {
      var ownerInfo = window.__XDL__.classifyMediaInCard(card, photoBox);
      var imgs = window.__XDL__.collectImageSequenceForOwner(card, ownerInfo);
      if (imgs.length === 0) return;
      var tappedSrc = (t.currentSrc || t.src || '').split('?')[0];
      var tappedIndex = 0;
      for (var i = 0; i < imgs.length; i++) {
        if (imgs[i].baseUrl === tappedSrc || imgs[i].domContainer === photoBox || (imgs[i].domContainer && imgs[i].domContainer.querySelector('img') === t.closest('img'))) {
          tappedIndex = i; break;
        }
      }
      stopEvent(e);
      window.__xdlBridgeSend('media.imageTapped', {
        tweetId: ownerInfo.tweetId,
        tweetUrl: ownerInfo.tweetUrl,
        isQuote: ownerInfo.isQuote,
        tappedIndex: tappedIndex,
        images: imgs.map(function (it) {
          return { urlOrig: it.urlOrig, urlLarge: it.urlLarge, previewUrl: it.previewUrl, imageIndex: it.imageIndex, mediaOrder: it.mediaOrder };
        }),
        context: window.__XDL__.currentPageContext()
      });
      return;
    }

    // 2. 视频判定：命中 video 标签、视频封面 poster 或播放按钮区域
    // Note: <video> has pointer-events:none so taps land on wrapper container; check descendant <video> inside aspect-video / player box
    var videoContainer = t.closest('[data-testid="videoPlayer"], [data-testid="videoComponent"], div[class*="aspect-video"], div[class*="aspect-["]');
    // Geometric hit-test on any <video> in card (works for aspect-[9/16], inline aspect-ratio, any 2026 wrapper)
    var hitVideoEl = null;
    var cardVids = card.querySelectorAll('video');
    for (var hv = 0; hv < cardVids.length; hv++) {
      var vr = cardVids[hv].getBoundingClientRect();
      if (e.clientX >= vr.left - 6 && e.clientX <= vr.right + 6 && e.clientY >= vr.top - 6 && e.clientY <= vr.bottom + 6) {
        hitVideoEl = cardVids[hv];
        break;
      }
    }
    var videoEl = hitVideoEl || t.closest('video') || (videoContainer ? videoContainer.querySelector('video') : null);
    var playerBox = t.closest('[data-testid="videoPlayer"]') ||
                    t.closest('[data-testid="videoComponent"]') ||
                    (hitVideoEl ? (hitVideoEl.closest('div[class*="aspect-"]') || hitVideoEl.parentElement) : null) ||
                    videoContainer ||
                    (videoEl ? (videoEl.closest('div[class*="aspect-"]') || videoEl.parentElement) : null) ||
                    t.closest('[data-testid="playButton"]');
    if (playerBox || videoEl) {
      // 排除误伤非当前卡外部引用（按 O3 取归属视频列表）
      var vOwner = window.__XDL__.classifyMediaInCard(card, playerBox || videoEl);
      var vids = window.__XDL__.collectVideoSequenceForOwner(card, vOwner);
      if (vids.length === 0) return;
      var targetVideoNode = videoEl || playerBox.querySelector('video');
      var vidPos = 0;
      for (var j = 0; j < vids.length; j++) {
        var box = vids[j].domContainer;
        if ((targetVideoNode && box.contains(targetVideoNode)) || box === playerBox) { vidPos = j; break; }
      }
      stopEvent(e);
      // 立即静音暂停被点到的网页视频，防止它已在后台缓冲出声
      window.__xdlPauseAllWebVideos();
      window.__xdlBridgeSend('media.videoTapped', {
        tweetId: vOwner.tweetId,
        tweetUrl: vOwner.tweetUrl,
        isQuote: vOwner.isQuote,
        videoIndex: vidPos + 1,             // 1 起，只数视频，对应 media_index！
        posterUrl: vids[vidPos].posterUrl || '',
        domWidth: Math.round(vids[vidPos].width || 0),
        domHeight: Math.round(vids[vidPos].height || 0),
        context: window.__XDL__.currentPageContext()
      });
    }
  }

  function stopEvent(e) {
    e.preventDefault();
    e.stopPropagation();
    if (e.stopImmediatePropagation) e.stopImmediatePropagation();
  }

  window.addEventListener('click', onCaptureClick, true);

  // 拦截网页全屏 API：O6 禁止 X 自带全屏播放器与浏览器 Fullscreen 弹层
  function blockFullscreenAPI(proto, methodName) {
    if (proto && proto[methodName]) {
      proto[methodName] = function () {
        window.__xdlBridgeSend('media.fullscreenBlocked', { method: methodName });
        return Promise.reject(new DOMException('Fullscreen is handled by native player', 'NotAllowedError'));
      };
    }
  }
  if (window.Element) {
    blockFullscreenAPI(Element.prototype, 'requestFullscreen');
    blockFullscreenAPI(Element.prototype, 'webkitRequestFullscreen');
  }
  // webkitEnterFullscreen 是 HTMLVideoElement 特有方法（iOS Safari / WKWebView 视频原生全屏按钮）
  if (window.HTMLVideoElement && HTMLVideoElement.prototype.webkitEnterFullscreen) {
    blockFullscreenAPI(HTMLVideoElement.prototype, 'webkitEnterFullscreen');
  }

  // 原生播放器打开期间由原生调用：暂停所有网页内视频（关闭后【不自动恢复】，防突然出声）
  window.__xdlPauseAllWebVideos = function () {
    var vs = document.querySelectorAll('video');
    for (var i = 0; i < vs.length; i++) { try { vs[i].pause(); } catch (_) {} }
  };

  // Strict manual-only playback policy:
  // - NO web <video> may auto-load streams on scroll (preload='none', autoplay stripped).
  // - NO web <video> may play inside WKWebView (neither script autoplay nor native AVPlayer fallback);
  //   all playback is exclusively launched by a real user tap -> media.videoTapped -> native MobileVLCKit player.
  window.__xdlPauseAllWebVideos = function () {
    var vs = document.querySelectorAll('video');
    for (var i = 0; i < vs.length; i++) { try { vs[i].pause(); } catch (_) {} }
  };

  function launchNativeVideoForCard(card, preferredIndex, e) {
    if (!card || !window.__XDL__) return;
    var ownerInfo = window.__XDL__.classifyMediaInCard ? window.__XDL__.classifyMediaInCard(card, card.querySelector('div[class*="aspect-"]') || card) : { scope: 'self', isQuote: false };
    ownerInfo = ownerInfo || { scope: 'self', isQuote: false };
    if (!ownerInfo.tweetId && window.__XDL__.extractOwnStatusUrl) {
      var inf = window.__XDL__.extractOwnStatusUrl(card);
      if (inf) { ownerInfo.tweetId = inf.tweetId; ownerInfo.tweetUrl = inf.tweetUrl; }
    }
    if (!ownerInfo.tweetId || !ownerInfo.tweetUrl) return;
    var vids = window.__XDL__.collectVideoSequenceForOwner ? window.__XDL__.collectVideoSequenceForOwner(card, ownerInfo) : [];
    var pos = Math.max(0, (preferredIndex || 1) - 1);
    var firstV = vids.length > 0 ? vids[Math.min(pos, vids.length - 1)] : null;
    var posterImg = card.querySelector('img[src*="pbs.twimg.com/media/"]');
    var posterUrl = (firstV && firstV.posterUrl) ? firstV.posterUrl : (posterImg ? (posterImg.src || '') : '');
    if (e) stopEvent(e);
    if (window.__xdlPauseAllWebVideos) window.__xdlPauseAllWebVideos();
    window.__xdlBridgeSend('media.videoTapped', {
      tweetId: ownerInfo.tweetId,
      tweetUrl: ownerInfo.tweetUrl,
      isQuote: !!ownerInfo.isQuote,
      videoIndex: firstV ? (vids.indexOf(firstV) + 1) : (preferredIndex || 1),
      posterUrl: posterUrl || '',
      domWidth: firstV ? Math.round(firstV.width || 0) : 1280,
      domHeight: firstV ? Math.round(firstV.height || 0) : 720,
      context: window.__XDL__.currentPageContext()
    });
  }

  function guardOneVideo(v) {
    if (!v || v.nodeType !== 1) return;
    try { v.autoplay = false; v.removeAttribute('autoplay'); } catch (_) {}
    try {
      // Set preload='none' ONCE without calling v.load() (calling v.load() aborts stream and makes X render "无法播放该媒体"!)
      if (v.getAttribute('data-xdl-no-preload') !== '1') {
        v.setAttribute('data-xdl-no-preload', '1');
        if (v.readyState === 0) {
          v.preload = 'none';
          v.setAttribute('preload', 'none');
        }
      }
    } catch (_) {}
    try { if (!v.paused) { v.pause(); } } catch (_) {}
  }

  function sanitizeAllVideos() {
    try {
      var vs = document.querySelectorAll('video');
      for (var i = 0; i < vs.length; i++) guardOneVideo(vs[i]);
    } catch (_) {}
  }
  window.__xdlSanitizeWebVideos = sanitizeAllVideos;

  if (window.HTMLMediaElement && HTMLMediaElement.prototype.play && !window.__XDL__.playHookInstalled) {
    window.__XDL__.playHookInstalled = true;
    HTMLMediaElement.prototype.play = function () {
      var isVid = this.tagName && String(this.tagName).toUpperCase() === 'VIDEO';
      if (isVid) {
        try { this.pause(); } catch (_) {}
        return Promise.reject(new DOMException('Web video playback disabled; user tap launches native player', 'NotAllowedError'));
      }
      return Promise.resolve();
    };
  }

  // Ultimate backstop: even if WebKit's internal AVPlayer starts without JS .play(), immediately pause on play/playing
  ['play', 'playing', 'canplay'].forEach(function (evtName) {
    document.addEventListener(evtName, function (e) {
      var v = e.target;
      if (v && v.tagName && String(v.tagName).toUpperCase() === 'VIDEO') {
        try { v.pause(); } catch (_) {}
      }
    }, true);
  });

  // Native fullscreen fallback: immediately exit and pause (never auto-open native player from script events)
  document.addEventListener('webkitbeginfullscreen', function (e) {
    var v = e.target;
    if (v && v.tagName && String(v.tagName).toUpperCase() === 'VIDEO') {
      try { v.pause(); } catch (_) {}
      try { if (v.webkitExitFullscreen) v.webkitExitFullscreen(); } catch (_) {}
    }
  }, true);

  // Lazy-load guard on newly mounted <video> nodes during scroll
  var vidScanTimer = null;
  function scheduleVideoGuard() {
    clearTimeout(vidScanTimer);
    vidScanTimer = setTimeout(sanitizeAllVideos, 150);
  }
  function startVideoGuardObserver() {
    if (!document.documentElement) return;
    if (window.__XDL__.videoGuardObserver) { try { window.__XDL__.videoGuardObserver.disconnect(); } catch (_) {} }
    window.__XDL__.videoGuardObserver = new MutationObserver(scheduleVideoGuard);
    window.__XDL__.videoGuardObserver.observe(document.documentElement, { childList: true, subtree: true });
    sanitizeAllVideos();
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', function () {
      startVideoGuardObserver();
      sanitizeAllVideos();
    }, { once: true });
  } else {
    startVideoGuardObserver();
    sanitizeAllVideos();
  }
  window.addEventListener('load', sanitizeAllVideos, { once: true });
})();
