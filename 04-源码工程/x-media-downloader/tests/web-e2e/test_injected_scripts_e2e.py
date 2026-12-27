import os, json
from playwright.sync_api import sync_playwright

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SD = os.path.join(ROOT, 'shared/scripts')

order = ['00-bridge-adapter.js','10-css-guard.js','20-tweet-dom.js','30-media-hook.js','40-snapshot-hook.js','50-anchor.js','15-nav-guard.js']
parts = []
for name in order:
    src = open(os.path.join(SD, name)).read()
    parts.append(f"/* === {name} === */\ntry {{\n{src}\n}} catch (e) {{ window.__XDL_ERRORS__ = window.__XDL_ERRORS__ || []; window.__XDL_ERRORS__.push('{name}: ' + String(e)); }}\n")
parts.append("""(function(){function applyInset(){if(window.__xdlSetBottomInset)window.__xdlSetBottomInset(49,20);}applyInset();setTimeout(applyInset,600);})();
window.addEventListener('DOMContentLoaded', function(){ setTimeout(function(){ if(window.__xdlApplyCssGuard) window.__xdlApplyCssGuard(); if(window.__xdlRescanDownloadButtons) window.__xdlRescanDownloadButtons(); }, 200); });
""")
BUNDLE = "\n\n".join(parts)

PAGE_HTML = """<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>X</title></head>
<body style="margin:0;background:#fff;font-family:-apple-system,sans-serif;">
<header style="height:50px;border-bottom:1px solid #eee;">Timeline Top Bar</header>
<main role="main" id="timeline"></main>

<div id="bottom-fixed-wrap" style="position:fixed;bottom:0;left:0;right:0;background:#fff;border-top:1px solid #ddd;height:52px;z-index:999;display:flex;">
  <nav role="navigation" aria-label="Primary" style="position:static;display:flex;width:100%;justify-content:space-around;align-items:center;height:52px;">
    <a href="/home" style="display:block;padding:14px;">Home</a>
    <a href="/explore" style="display:block;padding:14px;">Explore</a>
    <a href="/notifications" style="display:block;padding:14px;">Notif</a>
    <a href="/messages" style="display:block;padding:14px;">Msg</a>
  </nav>
</div>

<script>
function renderCard(id, kind) {
  var art = document.createElement('article');
  art.setAttribute('data-testid', 'tweet');
  art.style.cssText = 'padding:12px;border-bottom:1px solid #eee;';
  var mediaHtml = '';
  if (kind === 'video') {
    mediaHtml = '<div data-testid="videoPlayer" style="height:180px;background:#111;position:relative;margin:8px 0;">' +
      '<video autoplay muted loop preload="auto" src="https://video.twimg.com/ext_tw_video/1/pu/vid/720x1280/a.mp4" poster="https://pbs.twimg.com/ext_tw_video_thumb/1/pu/img/p.jpg" width="320" height="180"></video>' +
      '<div data-testid="playButton" style="position:absolute;left:140px;top:70px;width:44px;height:44px;background:rgba(0,0,0,.6);color:#fff;text-align:center;line-height:44px;">▶</div></div>';
  } else {
    mediaHtml = '<div data-testid="tweetPhoto" style="margin:8px 0;"><img src="https://pbs.twimg.com/media/IMG' + id + '?format=jpg&name=small" style="width:200px;height:120px;"></div>';
  }
  art.innerHTML =
    '<div><a href="/SomeUser/status/' + id + '"><time>12m</time></a></div>' +
    '<div data-testid="tweetText">Sample tweet ' + id + '</div>' +
    mediaHtml +
    '<div class="action-bar-row" style="display:flex;justify-content:space-between;align-items:center;margin-top:8px;color:#71767b;">' +
      '<div class="icon-wrap"><div data-testid="reply" role="button" style="width:30px;height:30px;">R</div></div>' +
      '<div class="icon-wrap"><div data-testid="retweet" role="button" style="width:30px;height:30px;">RT</div></div>' +
      '<div class="icon-wrap"><div data-testid="like" role="button" style="width:30px;height:30px;">L</div></div>' +
      '<div class="icon-wrap"><div data-testid="bookmark" role="button" style="width:30px;height:30px;">B</div></div>' +
    '</div>';
  document.getElementById('timeline').appendChild(art);
}

window.fetch('/i/api/graphql/abc123/HomeTimeline?variables=' + encodeURIComponent(JSON.stringify({count: 20})))
  .then(function(r){ return r.json(); })
  .then(function(){
    renderCard('111111111', 'video');
    renderCard('222222222', 'image');
  });
</script>
</body></html>
"""

native_bridge_js = """
window.__SHARED_SNAP__ = %s;
window.__BRIDGE_CALLS__ = [];
window.__SNAPSHOT_HITS__ = 0;
window.webkit = { messageHandlers: { xdlBridge: {
  postMessage: function(env) {
    var p = env.params || {};
    window.__BRIDGE_CALLS__.push({method: env.method, tweetId: p.tweetId, videoIndex: p.videoIndex});
    if (env.method === 'snapshot.record') {
      var key = (p.meta.contextKey || '') + '|' + p.meta.operationName + '|' + p.meta.bizParamsCanonical + '|' + (p.meta.cursor || '');
      window.__SHARED_SNAP__[key] = p.bodyChunk;
      return Promise.resolve({ok: true, data: {received: true}});
    }
    if (env.method === 'snapshot.lookup') {
      var key2 = (p.contextKey || '') + '|' + p.operationName + '|' + p.bizParamsCanonical + '|' + (p.cursor || '');
      if (window.__SHARED_SNAP__[key2]) {
        window.__SNAPSHOT_HITS__++;
        return Promise.resolve({ok: true, data: {hit: true, body: window.__SHARED_SNAP__[key2], byteSize: window.__SHARED_SNAP__[key2].length}});
      }
      return Promise.resolve({ok: true, data: {hit: false}});
    }
    return Promise.resolve({ok: true, data: {accepted: true, queueActiveTweetIds: []}});
  }
}}};
"""

def build_init(enable_replay, ctx_key, shared_snap):
    b = (native_bridge_js % json.dumps(shared_snap)) + "\n" + BUNDLE
    if enable_replay:
        b += f"\nwindow.__XDL__.setSnapshotReplay(true, {json.dumps(ctx_key)});\n"
    b += "\nwindow.__INIT_SCRIPT_FINISHED__ = true;\n"
    return b

with sync_playwright() as p:
    browser = p.chromium.launch(headless=True)
    ctx = browser.new_context(viewport={'width': 390, 'height': 844}, is_mobile=True, has_touch=True)

    live_graphql_hits = {'count': 0}
    def handle_gql(route):
        live_graphql_hits['count'] += 1
        route.fulfill(status=200, content_type='application/json', body=json.dumps({"live": "network", "n": live_graphql_hits['count'], "data": {"items": [{"id": str(i), "text": "Sample tweet body for snapshot test " * 3} for i in range(5)]}}))
    ctx.route('**/i/api/graphql/**', handle_gql)
    ctx.route('https://x.com/home', lambda route: route.fulfill(status=200, content_type='text/html', body=PAGE_HTML))

    ctx.add_init_script(script=build_init(False, '', {}))
    page = ctx.new_page()
    page.goto('https://x.com/home', wait_until='domcontentloaded')
    page.wait_for_timeout(2500)

    s1 = page.evaluate("""() => {
      var wrap = document.getElementById('bottom-fixed-wrap');
      var btns = document.querySelectorAll('[data-xdl-injected="1"]');
      var firstCard = document.querySelector('article[data-testid="tweet"]');
      return {
        initFinished: window.__INIT_SCRIPT_FINISHED__ === true,
        scriptErrors: window.__XDL_ERRORS__ || [],
        bottomWrapDisplay: getComputedStyle(wrap).display,
        injectedButtonCount: btns.length,
        firstBtnParentClass: btns[0] ? btns[0].parentElement.className : null,
        btnWidth: btns[0] ? btns[0].getBoundingClientRect().width : 0,
        btnColor: btns[0] ? getComputedStyle(btns[0]).color : '',
        videoPointerEvents: getComputedStyle(firstCard.querySelector('video')).pointerEvents
      };
    }""")
    print('SESSION 1:', json.dumps(s1, ensure_ascii=False, indent=2))
    assert s1['initFinished'] is True and s1['scriptErrors'] == []
    assert s1['bottomWrapDisplay'] == 'none', 'Bottom bar must be hidden'
    assert s1['injectedButtonCount'] == 2, 'Both cards get download buttons'
    assert s1['firstBtnParentClass'] == 'action-bar-row', 'Button in action bar row, not single icon wrapper'
    assert s1['btnWidth'] >= 30, 'Button width rendered properly'
    assert s1['videoPointerEvents'] == 'none', 'Video pointer-events disabled so taps reach wrapper'

    # --- Manual-only playback & launch verification (user requirement) ---
    # Simulate scrolling & X's autoplay engine doing script .play() + synthetic untrusted clicks
    auto_result = page.evaluate("""async () => {
      window.scrollBy(0, 300);
      var v = document.querySelector('video');
      var vp = document.querySelector('[data-testid="videoPlayer"]');
      try { await v.play(); } catch (_) {}
      vp.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true}));
      v.click();
      var pb = document.querySelector('[data-testid="playButton"]');
      pb.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true}));
      await new Promise(function(r){ setTimeout(r, 500); });
      return {
        hasAutoplayAttr: v.hasAttribute('autoplay'),
        autoplayProp: v.autoplay,
        preload: v.preload,
        paused: v.paused
      };
    }""")
    print('AUTO SCROLL SIMULATION (must not play/preload or launch player):', auto_result)
    assert auto_result['hasAutoplayAttr'] is False, 'autoplay attribute must be stripped'
    assert auto_result['autoplayProp'] is False, 'autoplay property must be false'
    assert auto_result['preload'] == 'none', 'video preload must be forced to none (no auto stream buffering)'
    assert auto_result['paused'] is True, 'video must remain paused'
    evs_before_manual = page.evaluate("() => window.__BRIDGE_CALLS__.filter(m => m.method === 'media.videoTapped')")
    assert len(evs_before_manual) == 0, f'Synthetic autoplay clicks must NOT launch native player, got {evs_before_manual}'

    page.locator('[data-xdl-injected="1"]').first.click(force=True)
    page.wait_for_timeout(300)
    page.locator('[data-testid="playButton"]').first.click(force=True)
    page.wait_for_timeout(300)
    evs_manual_video = page.evaluate("() => window.__BRIDGE_CALLS__.filter(m => m.method === 'media.videoTapped')")
    assert len(evs_manual_video) == 1, f'Real user tap must trigger exactly ONE media.videoTapped, got {evs_manual_video}'
    play_blocked = page.evaluate("""async () => {
      try { await document.querySelector('video').play(); return false; }
      catch (e) { return true; }
    }""")
    assert play_blocked, 'Web video play() blocked'

    evs = page.evaluate("() => window.__BRIDGE_CALLS__.filter(m => m.method.indexOf('media.') === 0)")
    print('Media bridge calls:', json.dumps(evs, ensure_ascii=False))
    assert any(e['method'] == 'media.downloadTapped' and e['tweetId'] == '111111111' for e in evs), 'media.downloadTapped delivered with tweetId'
    assert any(e['method'] == 'media.videoTapped' and e['tweetId'] == '111111111' and e['videoIndex'] == 1 for e in evs), 'media.videoTapped delivered to native player'

    recorded = page.evaluate("() => window.__SHARED_SNAP__")
    print('Recorded snapshot keys:', list(recorded.keys()), 'session1 live gql hits:', live_graphql_hits['count'])
    assert len(recorded) >= 1 and all(not k.startswith('|') for k in recorded.keys()), 'Snapshots recorded under non-empty contextKey'

    ctx2 = browser.new_context(viewport={'width': 390, 'height': 844}, is_mobile=True, has_touch=True)
    ctx2.route('**/i/api/graphql/**', handle_gql)
    ctx2.route('https://x.com/home', lambda route: route.fulfill(status=200, content_type='text/html', body=PAGE_HTML))
    ctx2.add_init_script(script=build_init(True, 'home:foryou', recorded))
    page2 = ctx2.new_page()
    live_graphql_hits['count'] = 0
    page2.goto('https://x.com/home', wait_until='domcontentloaded')
    page2.wait_for_timeout(2000)

    s2 = page2.evaluate("""() => ({
      scriptErrors: window.__XDL_ERRORS__ || [],
      snapshotHits: window.__SNAPSHOT_HITS__,
      replayEnabled: window.__XDL__.snapState.replayEnabled,
      contextKey: window.__XDL__.snapState.contextKey,
      injectedBtnCount: document.querySelectorAll('[data-xdl-injected="1"]').length
    })""")
    print('SESSION 2 COLD START:', json.dumps(s2, ensure_ascii=False), 'LIVE GraphQL hits:', live_graphql_hits['count'])
    assert s2['scriptErrors'] == []
    assert s2['snapshotHits'] >= 1 and live_graphql_hits['count'] == 0, 'Cold start served from snapshot, zero live GraphQL requests'
    assert s2['injectedBtnCount'] >= 2

    browser.close()
    print('ALL_PLAYWRIGHT_E2E_ASSERTIONS_PASSED')
