(function () {
  if (window.__XDL__ && window.__XDL__.snapHookInstalled) return;
  window.__XDL__ = window.__XDL__ || {};
  window.__XDL__.snapHookInstalled = true;

  var state = {
    replayEnabled: false,        // 仅冷启动快照恢复窗口期为 true；手动刷新后设为 false
    contextKey: '',              // 当前页面快照上下文，如 home:foryou
    protectedAnchorIds: {},      // 防程序化跳顶
    lockScrollUntil: 0,
    seq: 0
  };
  window.__XDL__.snapState = state;
  var snapDiag = {
    fetchCalls: 0,
    xhrCalls: 0,
    parsedGqlCount: 0,
    disallowedOps: [],
    parseFailedGraphqlUrls: [],
    allowedOpsSeen: [],
    recordCalls: 0,
    recordBridgeOk: 0,
    recordErrors: [],
    lookupCalls: 0,
    lookupHits: 0
  };
  window.__XDL__.snapDiag = snapDiag;

  function pushUnique(arr, val, cap) {
    if (!val) return;
    var s = String(val).slice(0, 160);
    if (arr.indexOf(s) < 0 && arr.length < (cap || 40)) arr.push(s);
  }

  // 与 15-nav-guard contextInfo().contextKey 完全一致的派生规则，确保录制键与回放键一致
  function deriveContextKey() {
    var path = location.pathname || '/';
    if (path === '/home' || path.indexOf('/home') === 0) {
      return /following/i.test(location.search) ? 'home:following' : 'home:foryou';
    }
    if (path === '/explore' || path.indexOf('/explore/') === 0) return 'explore:default';
    if (path.indexOf('/search') === 0) {
      var f = (location.search.match(/[?&]f=([^&]+)/) || [])[1] || 'top';
      var q = decodeURIComponent((location.search.match(/[?&]q=([^&]+)/) || [])[1] || '');
      return 'search:' + f + ':' + q.slice(0, 80);
    }
    if (/\/status\/\d+/.test(path)) return 'detail:' + ((path.match(/\/status\/(\d+)/) || [])[1] || '');
    if (path.indexOf('/notifications') === 0) return 'notifications';
    return 'other';
  }

  function effectiveContextKey() {
    // Always derive from the CURRENT location first so a stale restored snapshot_context_key (e.g. detail:xxx
    // persisted from a previous screen while last_url is /home) can never poison lookup/record keys.
    var derived = deriveContextKey();
    if (derived && derived !== 'other') {
      state.contextKey = derived;
      return derived;
    }
    return state.contextKey || derived || 'other';
  }

  window.__XDL__.updateSnapshotContextKey = function (ck) {
    if (ck && typeof ck === 'string') state.contextKey = ck;
  };

  var origFetch = window.fetch.bind(window);
  var origOpen = XMLHttpRequest.prototype.open;
  var origSend = XMLHttpRequest.prototype.send;

  // 0. 抑制 Service Worker 旁路（防止 SW 自行 fetch 绕过 window.fetch hook）
  if (navigator.serviceWorker && navigator.serviceWorker.register) {
    try {
      navigator.serviceWorker.register = function () {
        return Promise.reject(new DOMException('Service worker disabled by app container', 'SecurityError'));
      };
    } catch (_) {}
  }

  // 从 URL 或 POST body 解析 GraphQL 请求元信息
  // 2026 X 已迁移到 https://api.x.com/graphql/<queryId>/<operationName>（不再带 /i/api 前缀），旧路径一并兼容
  function parseGraphQLRequest(input, init) {
    try {
      var urlStr = (typeof input === 'string') ? input : (input && input.url);
      if (!urlStr || urlStr.indexOf('graphql') === -1) return null;
      var u = new URL(urlStr, location.origin);
      var h = u.hostname || '';
      var trustedHost = (h === 'x.com' || h === 'twitter.com' || h.endsWith('.x.com') || h.endsWith('.twitter.com'));
      if (!trustedHost) return null;
      var parts = u.pathname.split('/').filter(Boolean);
      var idx = parts.indexOf('graphql');
      if (idx < 0 || !parts[idx + 1] || !parts[idx + 2]) return null;
      var opName = parts[idx + 2].split('?')[0];
      // Operation name must be a GraphQL identifier (rejects viewer_context.json etc.)
      if (!/^[A-Za-z][A-Za-z0-9_]{1,80}$/.test(opName)) return null;
      var method = ((init && init.method) || (input && input.method) || 'GET').toUpperCase();
      if (method !== 'GET' && method !== 'POST') return null;

      var vars = {};
      if (u.searchParams.get('variables')) {
        try { vars = JSON.parse(u.searchParams.get('variables')); } catch (_) {}
      }
      var body = (init && typeof init.body === 'string') ? init.body
        : ((input && typeof input.body === 'string') ? input.body : null);
      if (method === 'POST' && body) {
        try {
          var b = JSON.parse(body);
          if (b && b.variables) vars = b.variables;
          if (b && b.operationName) opName = b.operationName;
        } catch (_) {}
      }
      return { opName: opName, vars: vars, method: method, url: u.href };
    } catch (_) { return null; }
  }

  function canonicalize(opName, vars) {
    var keep = {};
    if (opName === 'SearchTimeline') {
      keep.rawQuery = vars.rawQuery || '';
      keep.product = vars.product || 'Top';
    } else if (opName === 'TweetDetail') {
      keep.tweetId = vars.tweetId || vars.focalTweetId || '';
      keep.focalTweetId = vars.focalTweetId || vars.tweetId || '';
    } else if (opName === 'UserTweets') {
      keep.userId = vars.userId || '';
    } else {
      // HomeTimeline / HomeLatestTimeline / ExplorePage 主集由 contextKey 决定，bizParams 归一为空对象
      keep = {};
    }
    // key 字典序紧凑序列化
    var keys = Object.keys(keep).sort();
    var pairs = keys.map(function (k) { return JSON.stringify(k) + ':' + JSON.stringify(keep[k]); });
    return '{' + pairs.join(',') + '}';
  }

  function allowedOp(opName) {
    // genericTimelineQuery / explorePageQuery: X 2026 Explore timeline operation variants
    return /^(HomeTimeline|HomeLatestTimeline|ExplorePage|explorePageQuery|genericTimelineQuery|SearchTimeline|TweetDetail|UserTweets)$/.test(opName);
  }

  function lookupSnapshot(meta) {
    snapDiag.lookupCalls++;
    var p = window.__xdlBridgeSend('snapshot.lookup', {
      contextKey: effectiveContextKey(),
      operationName: meta.opName,
      bizParamsCanonical: canonicalize(meta.opName, meta.vars),
      cursor: (meta.vars.cursor || ''),
      pageKind: meta.vars.cursor ? 'page' : 'first'
    });
    return Promise.race([
      p,
      new Promise(function (_, rej) { setTimeout(function () { rej(new Error('lookup_timeout')); }, 1500); })
    ]);
  }

  // 大响应分片还原：≤1.2MB 原生直返 data.body；>1.2MB 原生返回 { transferId, chunkCount }，JS 按 256KB 分片拉取拼接
  function readSnapshotBody(data) {
    if (!data) return Promise.resolve(null);
    if (typeof data.body === 'string') return Promise.resolve(data.body);
    if (!data.transferId || !data.chunkCount || data.chunkCount > 64) return Promise.resolve(null);
    var parts = new Array(data.chunkCount);
    var chain = Promise.resolve();
    for (var s = 0; s < data.chunkCount; s++) {
      (function (seq) {
        chain = chain.then(function () {
          return window.__xdlBridgeSend('snapshot.readChunk', { transferId: data.transferId, seq: seq });
        }).then(function (r) {
          if (!r || !r.ok || !r.data || typeof r.data.bodyChunk !== 'string') throw new Error('chunk_missing');
          parts[seq] = r.data.bodyChunk;
        });
      })(s);
    }
    var assembled = chain.then(function () { return parts.join(''); });
    // 分片读取整体最多 4 秒，超时宁可放行真实网络也不能让 X 骨架屏卡死
    return Promise.race([
      assembled,
      new Promise(function (_, rej) { setTimeout(function () { rej(new Error('read_chunks_timeout')); }, 4000); })
    ]);
  }

  var firstScreenNotified = false;
  function notifyFirstScreenRendered(cursorVal) {
    if (firstScreenNotified || cursorVal) return; // 仅首屏（空 cursor）通知一次
    firstScreenNotified = true;
    setTimeout(function () {
      var rendered = document.querySelectorAll('article').length;
      window.__xdlBridgeSend('snapshot.markFirstScreenReady', { anchorTweetId: '', renderedCount: rendered });
    }, 300); // 等 X React commit 首屏 DOM 后再由原生下发 §6.6 锚点恢复脚本
  }

  // 异步读取完整 body 字符串（用于录制 XHR/fetch 响应原文，不修改返回给 X 的响应）
  function recordResponse(meta, status, bodyText, responseUrl) {
    if (status !== 200 || !bodyText || bodyText.length < 32 || bodyText.length > 8 * 1024 * 1024) return;
    if (bodyText.trim().charAt(0) !== '{') return;
    var transferId = 'tr_' + Date.now() + '_' + (++state.seq);
    var CHUNK = 240 * 1024;
    // Parse asynchronously to validate clean GraphQL body (never record error bodies -> prevents poisoning cold replay!)
    Promise.resolve().then(function () {
      var parsed = null;
      try { parsed = JSON.parse(bodyText); } catch (_) { parsed = null; }
      if (!parsed || typeof parsed !== 'object') return;
      if (parsed.errors && parsed.errors.length) {
        snapDiag.skippedErrorBody = (snapDiag.skippedErrorBody || 0) + 1;
        return; // X GraphQL error JSON: never cache it!
      }
      if (!parsed.data) return;
      snapDiag.recordCalls++;
      var totalChunks = Math.ceil(bodyText.length / CHUNK);
      var chain = Promise.resolve();
      for (var i = 0; i < totalChunks; i++) {
        (function (seqIdx, chunkStr) {
          chain = chain.then(function () {
            return window.__xdlBridgeSend('snapshot.record', {
              meta: {
                contextKey: effectiveContextKey(),
                operationName: meta.opName,
                bizParamsCanonical: canonicalize(meta.opName, meta.vars),
                cursor: meta.vars.cursor || '',
                requestUrlNoQueryAuth: meta.url.split('?')[0]
              },
              transferId: transferId, seq: seqIdx, totalChunks: totalChunks,
              bodyChunk: chunkStr
            });
          }).then(function (res) {
            if (res && res.ok) snapDiag.recordBridgeOk++;
            else pushUnique(snapDiag.recordErrors, (res && res.error ? (res.error.code + ':' + res.error.message) : JSON.stringify(res)), 15);
          }).catch(function (e) {
            pushUnique(snapDiag.recordErrors, 'catch:' + String(e), 15);
          });
        })(i, bodyText.slice(i * CHUNK, (i + 1) * CHUNK));
      }
    });
  }

  function inspectMetaForDiag(input, init, meta) {
    if (meta) {
      snapDiag.parsedGqlCount++;
      pushUnique(snapDiag.allowedOpsSeen, meta.opName, 40);
      if (!allowedOp(meta.opName)) pushUnique(snapDiag.disallowedOps, meta.opName, 40);
      return;
    }
    try {
      var u = (typeof input === 'string') ? input : (input && input.url);
      if (u && (u.indexOf('graphql') !== -1 || u.indexOf('/i/api/') !== -1)) {
        var pu = new URL(u, location.origin);
        pushUnique(snapDiag.parseFailedGraphqlUrls, pu.pathname.slice(0, 80), 20);
      }
    } catch (_) {}
  }

  // 1. hook fetch
  window.fetch = function (input, init) {
    snapDiag.fetchCalls++;
    var meta = parseGraphQLRequest(input, init);
    inspectMetaForDiag(input, init, meta);
    if (!meta || !allowedOp(meta.opName)) return origFetch(input, init);

    if (state.replayEnabled) {
      return lookupSnapshot(meta).then(function (res) {
        if (res && res.ok && res.data && res.data.hit) {
          snapDiag.lookupHits++;
          return readSnapshotBody(res.data).then(function (bodyText) {
            if (typeof bodyText === 'string') {
              // 通知原生已回放一页，供原生推进游标链状态与 LRU 访问时间
              window.__xdlBridgeSend('snapshot.pageReplayed', { contextKey: effectiveContextKey(), operationName: meta.opName, cursor: meta.vars.cursor || '' });
              notifyFirstScreenRendered(meta.vars.cursor || '');
              return new Response(bodyText, {
                status: 200,
                statusText: 'OK',
                headers: { 'Content-Type': 'application/json; charset=utf-8', 'X-XDL-Snapshot': '1' }
              });
            }
            return doRealFetchAndRecord(input, init, meta);
          }, function () { return doRealFetchAndRecord(input, init, meta); });
        }
        // 本地无该游标快照 → 用户下滑翻页链尽头，放行真实请求并录制新页
        return doRealFetchAndRecord(input, init, meta);
      }).catch(function () {
        return doRealFetchAndRecord(input, init, meta);
      });
    }
    return doRealFetchAndRecord(input, init, meta);
  };

  function doRealFetchAndRecord(input, init, meta) {
    return origFetch(input, init).then(function (resp) {
      // 只 clone 读文本异步录制，原 resp 原封不动返回给 X
      try {
        resp.clone().text().then(function (txt) { recordResponse(meta, resp.status, txt, resp.url); });
      } catch (_) {}
      // 首页快照未命中、走真实网络首屏时也要通知原生做位置恢复，避免干等原生 3s 超时
      notifyFirstScreenRendered(meta.vars.cursor || '');
      return resp;
    });
  }

  // 2. hook XMLHttpRequest（X 部分接口或降级路径使用 XHR）
  XMLHttpRequest.prototype.open = function (method, url) {
    snapDiag.xhrCalls++;
    this.__xdlMeta = parseGraphQLRequest(String(url), { method: method });
    inspectMetaForDiag(String(url), { method: method }, this.__xdlMeta);
    return origOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function (body) {
    var xhr = this;
    var meta = xhr.__xdlMeta;
    if (!meta || !allowedOp(meta.opName)) return origSend.apply(this, arguments);

    // XHR 回放需替换底层请求：用 fetch 包装后通过 Object.defineProperty 伪造 XHR readyState/responseText
    if (state.replayEnabled) {
      lookupSnapshot(meta).then(function (res) {
        if (res && res.ok && res.data && res.data.hit) {
          readSnapshotBody(res.data).then(function (text) {
            if (typeof text === 'string') {
              deliverSyntheticXHR(xhr, text);
              window.__xdlBridgeSend('snapshot.pageReplayed', { contextKey: effectiveContextKey(), operationName: meta.opName, cursor: meta.vars.cursor || '' });
              notifyFirstScreenRendered(meta.vars.cursor || '');
            } else {
              runRealXHR(xhr, meta, body);
            }
          }, function () { runRealXHR(xhr, meta, body); });
        } else {
          runRealXHR(xhr, meta, body);
        }
      }).catch(function () { runRealXHR(xhr, meta, body); });
      return;
    }
    runRealXHR(xhr, meta, body);
  };

  function deliverSyntheticXHR(xhr, text) {
    setTimeout(function () {
      // Individual try/catch per property so one non-redefinable prop never prevents load events from firing
      try { Object.defineProperty(xhr, 'readyState', { value: 4, configurable: true }); } catch (_) {}
      try { Object.defineProperty(xhr, 'status', { value: 200, configurable: true }); } catch (_) {}
      try { Object.defineProperty(xhr, 'statusText', { value: 'OK', configurable: true }); } catch (_) {}
      try { Object.defineProperty(xhr, 'responseText', { value: text, configurable: true }); } catch (_) {}
      try { Object.defineProperty(xhr, 'response', { value: text, configurable: true }); } catch (_) {}
      try { if (typeof xhr.onreadystatechange === 'function') xhr.onreadystatechange(new Event('readystatechange')); } catch (_) {}
      try { if (typeof xhr.onload === 'function') xhr.onload(new Event('load')); } catch (_) {}
      try { xhr.dispatchEvent(new Event('readystatechange')); } catch (_) {}
      try { xhr.dispatchEvent(new Event('load')); } catch (_) {}
      try { xhr.dispatchEvent(new Event('loadend')); } catch (_) {}
    }, 0);
  }

  function runRealXHR(xhr, meta, body) {
    // 注意：若 open 尚未执行真实请求（上面 replayEnabled 分支没调 origOpen），需要先调 origOpen
    if (xhr.readyState === 0) origOpen.call(xhr, meta.method, meta.url, true);
    xhr.addEventListener('loadend', function () {
      try {
        if (xhr.status === 200 && typeof xhr.responseText === 'string') {
          recordResponse(meta, xhr.status, xhr.responseText, xhr.responseURL);
        }
      } catch (_) {}
    }, { once: true });
    origSend.call(xhr, body);
  }

  // 3. 回放恢复期抑制非用户手势程序化跳顶（窗口期由原生开启；同时拦截 window.scroll，X 前端两种方法都会调）
  var origScrollTo = window.scrollTo;
  window.__XDL__.__origScrollTo = origScrollTo;
  function guardedProgrammaticScroll(x, y) {
    if (window.__XDL__._anchorRestoreInternalScroll) {
      return origScrollTo.apply(window, arguments);
    }
    if (Date.now() < state.lockScrollUntil) {
      var top = (typeof x === 'object' && x !== null) ? x.top : y;
      if ((top || 0) === 0) return; // 忽略程序性跳顶 scrollTo/scroll(0)，用户真实触摸滚动不走 window.scrollTo
    }
    return origScrollTo.apply(window, arguments);
  }
  window.scrollTo = guardedProgrammaticScroll;
  window.scroll = guardedProgrammaticScroll;

  window.__XDL__.setSnapshotReplay = function (enabled, contextKey) {
    state.replayEnabled = !!enabled;
    if (contextKey) state.contextKey = contextKey;
  };

  // Early document-start bootstrap hook (injected by native restoreSessionStateForInitial before this script ran)
  if (window.__XDL_BOOT_REPLAY__) {
    state.replayEnabled = true;
    state.contextKey = String(window.__XDL_BOOT_REPLAY__);
  }
})();