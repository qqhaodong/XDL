import os, json
from playwright.sync_api import sync_playwright

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SD = os.path.join(ROOT, 'shared/scripts')

order = ['00-bridge-adapter.js','10-css-guard.js','20-tweet-dom.js','30-media-hook.js','40-snapshot-hook.js','50-anchor.js','15-nav-guard.js']
parts = []
for name in order:
    src = open(os.path.join(SD, name)).read()
    parts.append(f"/* === {name} === */\ntry {{\n{src}\n}} catch (e) {{ window.__XDL_ERRORS__ = window.__XDL_ERRORS__ || []; window.__XDL_ERRORS__.push('{name}: ' + String(e)); }}\n")
BUNDLE = "\n\n".join(parts)

PAGE_HTML = """<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>X</title></head>
<body style="margin:0">
<main role="main" id="timeline">
  <!-- 1. Normal 2026 tweet -->
  <article id="c1" class="flex flex-col gap-1">
    <div><a href="https://m.x.com/u1/status/111"><span>12m</span></a></div>
    <div>tweet 111</div>
    <div class="relative aspect-video"><video poster="https://pbs.twimg.com/amplify_video_thumb/111/img/p.jpg" playsinline></video></div>
    <div role="group" style="display:flex;height:22px;">
      <a class="x-engagement-button" href="https://m.x.com/i/status/111" aria-label="回复">R</a>
      <a class="x-engagement-button" aria-label="转帖">RT</a>
      <a class="x-engagement-button" aria-label="喜欢">L</a>
      <a class="x-engagement-button" aria-label="书签">B</a>
      <a class="x-engagement-button" aria-label="分享">S</a>
      <a class="x-engagement-button" aria-label="更多">M</a>
    </div>
  </article>

  <!-- 2. Repost pair: outer pure wrapper article (no own /status/ link outside inner article) -->
  <article id="repost_outer" class="flex flex-col gap-1">
    <div>A 已转帖</div>
    <article id="repost_inner" class="flex flex-col gap-1">
      <div><a href="https://m.x.com/u2/status/222"><span>3h</span></a></div>
      <div>reposted tweet 222</div>
      <div class="relative aspect-video"><video poster="https://pbs.twimg.com/amplify_video_thumb/222/img/p.jpg" playsinline></video></div>
      <div role="group" style="display:flex;height:22px;">
        <a class="x-engagement-button" aria-label="回复">R</a>
        <a class="x-engagement-button" aria-label="转帖">RT</a>
        <a class="x-engagement-button" aria-label="喜欢">L</a>
        <a class="x-engagement-button" aria-label="书签">B</a>
      </div>
    </article>
  </article>

  <!-- 3. Quote tweet: outer has its own status link, inner quote is nested article -->
  <article id="quote_outer" class="flex flex-col gap-1">
    <div><a href="https://m.x.com/u3/status/333"><span>1h</span></a></div>
    <div>my quote text</div>
    <div role="blockquote" style="border:1px solid #ccc;">
      <article id="quote_inner">
        <div><a href="https://m.x.com/u4/status/444"><span>2h</span></a></div>
        <div>inner quoted text</div>
        <div role="group" style="display:flex;height:22px;">
          <a class="x-engagement-button" aria-label="回复">R</a>
          <a class="x-engagement-button" aria-label="转帖">RT</a>
          <a class="x-engagement-button" aria-label="喜欢">L</a>
        </div>
      </article>
    </div>
    <div role="group" style="display:flex;height:22px;">
      <a class="x-engagement-button" aria-label="回复">R</a>
      <a class="x-engagement-button" aria-label="转帖">RT</a>
      <a class="x-engagement-button" aria-label="喜欢">L</a>
    </div>
  </article>
</main>
</body></html>
"""

BRIDGE_JS = """
window.__SHARED_SNAP__ = %s;
window.__BRIDGE_CALLS__ = [];
window.webkit = { messageHandlers: { xdlBridge: {
  postMessage: function(env) {
    var p = env.params || {};
    if (env.method === 'media.downloadTapped') window.__BRIDGE_CALLS__.push({method: env.method, tweetId: p.tweetId, items: (p.items||[]).length});
    if (env.method === 'snapshot.record') {
      var key = (p.meta.contextKey || '') + '|' + p.meta.operationName + '|' + p.meta.bizParamsCanonical + '|' + (p.meta.cursor || '');
      window.__SHARED_SNAP__[key] = (window.__SHARED_SNAP__[key] || '') + p.bodyChunk;
      return Promise.resolve({ok: true, data: {received: true}});
    }
    if (env.method === 'snapshot.lookup') {
      var key2 = (p.contextKey || '') + '|' + p.operationName + '|' + p.bizParamsCanonical + '|' + (p.cursor || '');
      if (window.__SHARED_SNAP__[key2]) {
        return Promise.resolve({ok: true, data: {hit: true, body: window.__SHARED_SNAP__[key2], byteSize: window.__SHARED_SNAP__[key2].length}});
      }
      return Promise.resolve({ok: true, data: {hit: false}});
    }
    return Promise.resolve({ok: true, data: {accepted: true}});
  }
}}};
"""

with sync_playwright() as p:
    browser = p.chromium.launch(headless=True)
    ctx = browser.new_context(viewport={'width': 390, 'height': 844}, is_mobile=True, has_touch=True)
    live_hits = []
    def gql_route(route):
        live_hits.append(route.request.url)
        route.fulfill(status=200, content_type='application/json', body=json.dumps({"data": {"home": {"timeline": [{"id": "111"}]}}, "fromNetwork": True, "pad": "x" * 400}))
    ctx.route('**/graphql/**', gql_route)
    ctx.route('https://x.com/home', lambda route: route.fulfill(status=200, content_type='text/html', body=PAGE_HTML))

    # --- Session 1: button injection on repost vs quote + click authenticity + api.x.com recording ---
    ctx.add_init_script(script=(BRIDGE_JS % '{}') + "\n" + BUNDLE)
    page = ctx.new_page()
    page.goto('https://x.com/home', wait_until='domcontentloaded')
    page.wait_for_timeout(1800)

    layout = page.evaluate("""() => {
      var allBtns = document.querySelectorAll('[data-xdl-injected="1"]');
      return {
        errs: window.__XDL_ERRORS__ || [],
        totalBtns: allBtns.length,
        inRepostOuterDirect: (function(){
          var out = document.getElementById('repost_outer');
          var all = out.querySelectorAll('[data-xdl-injected="1"]');
          var count = 0;
          for (var i=0;i<all.length;i++) if (all[i].closest('article').id === 'repost_outer') count++;
          return count;
        })(),
        inRepostInner: document.querySelectorAll('#repost_inner [data-xdl-injected="1"]').length,
        inQuoteOuter: (function(){
          var all = document.getElementById('quote_outer').querySelectorAll('[data-xdl-injected="1"]');
          var count = 0;
          for (var i=0;i<all.length;i++) if (all[i].closest('article').id === 'quote_outer') count++;
          return count;
        })(),
        inQuoteInner: document.querySelectorAll('#quote_inner [data-xdl-injected="1"]').length
      };
    }""")
    print('LAYOUT:', json.dumps(layout, ensure_ascii=False))
    assert layout['errs'] == []
    assert layout['totalBtns'] == 3, f"Expected 3 buttons (c1, repost_inner, quote_outer), got {layout}"
    assert layout['inRepostOuterDirect'] == 0 and layout['inRepostInner'] == 1
    assert layout['inQuoteOuter'] == 1 and layout['inQuoteInner'] == 0

    # Real user click on repost inner download button -> tweetId must be 222 (inner original tweet)
    page.click('#repost_inner [data-xdl-injected="1"]')
    page.wait_for_timeout(300)
    # Synthetic click must NOT trigger download
    page.evaluate("document.querySelector('#c1 [data-xdl-injected=\"1\"]').click()")
    page.wait_for_timeout(200)
    calls = page.evaluate("window.__BRIDGE_CALLS__")
    print('BRIDGE DOWNLOAD CALLS:', calls)
    assert len(calls) == 1 and calls[0]['tweetId'] == '222', f"Repost button tap must target original tweet 222, got {calls}"

    # Record via new 2026 api.x.com/graphql endpoint
    fetch_res = page.evaluate("""async () => {
      var r = await window.fetch('https://api.x.com/graphql/abc123def456/HomeTimeline?variables=' + encodeURIComponent(JSON.stringify({count: 20})));
      var j = await r.json();
      await new Promise(function(res){ setTimeout(res, 800); });
      return { fromNet: !!j.fromNetwork, snapKeys: Object.keys(window.__SHARED_SNAP__), diag: window.__XDL__.snapDiag };
    }""")
    print('API.X RECORD:', json.dumps(fetch_res, ensure_ascii=False)[:800])
    assert fetch_res['fromNet'] is True
    assert 'home:foryou|HomeTimeline|{}|' in fetch_res['snapKeys'], f"Must record HomeTimeline under home:foryou from api.x.com URL: {fetch_res}"
    assert fetch_res['diag']['recordBridgeOk'] >= 1

    # Also verify viewer_context.json is NOT recorded
    page.evaluate("window.fetch('https://api.x.com/1.1/graphql/viewer_context.json')")
    page.wait_for_timeout(400)
    keys_after_vc = page.evaluate("Object.keys(window.__SHARED_SNAP__)")
    assert all('viewer_context' not in k for k in keys_after_vc)

    # --- Session 2: cold start with stale contextKey bootstrap ('detail:999') on /home must replay real snapshot ---
    saved = page.evaluate("window.__SHARED_SNAP__")
    ctx2 = browser.new_context(viewport={'width': 390, 'height': 844}, is_mobile=True, has_touch=True)
    live_hits2 = []
    def gql_route2(route):
        live_hits2.append(route.request.url)
        route.fulfill(status=200, content_type='application/json', body=json.dumps({"data": {"home": {"timeline": []}}, "fromNetwork": True}))
    ctx2.route('**/graphql/**', gql_route2)
    ctx2.route('https://x.com/home', lambda route: route.fulfill(status=200, content_type='text/html', body=PAGE_HTML))
    ctx2.add_init_script(script=(BRIDGE_JS % json.dumps(saved)) + "\n" + BUNDLE + "\nwindow.__XDL__.setSnapshotReplay(true, 'detail:999');")
    p2 = ctx2.new_page()
    p2.goto('https://x.com/home', wait_until='domcontentloaded')
    p2.wait_for_timeout(1200)
    replay = p2.evaluate("""async () => {
      var r = await window.fetch('https://api.x.com/graphql/abc123def456/HomeTimeline?variables=' + encodeURIComponent(JSON.stringify({count: 20})));
      var fromSnap = r.headers.get('X-XDL-Snapshot');
      var j = await r.json();
      return { fromSnap: fromSnap, fromNet: !!j.fromNetwork, ck: window.__XDL__.snapState.contextKey, diag: window.__XDL__.snapDiag };
    }""")
    print('COLD REPLAY:', json.dumps(replay, ensure_ascii=False)[:800], 'live_hits2=', len(live_hits2))
    assert replay['fromSnap'] == '1', f"Cold start must serve cached snapshot body: {replay}"
    assert replay['ck'] == 'home:foryou', f"contextKey must follow current /home URL, not stale detail:999: {replay['ck']}"
    assert replay['diag']['lookupHits'] >= 1 and len(live_hits2) == 0, "Replay hit must make ZERO live GraphQL requests"

    browser.close()
    print("ALL_REPOST_AND_APIX_E2E_ASSERTIONS_PASSED")
