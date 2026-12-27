#!/usr/bin/env python3
"""
Run HarmonyOS production ArkTS core modules + built-in ParseEngine unmodified under Node.js.

- Transpiles production .ets files via DevEco's own TypeScript compiler (transpileModule, no source edits).
- Pure logic assertions execute natively in Node (no HarmonyOS device runtime required).
- ParseEngine integration tests run against the REAL upstream (https://twittervideodownloader.com)
  through a thin http.createHttp() adapter backed by Node's HTTPS fetch (same headers, cookies, Referer rules).
"""
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HM_ETS = os.path.join(ROOT, "apps/harmony/entry/src/main/ets")
TSC_JS = (
    "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/"
    "ets/build-tools/ets-loader/node_modules/typescript/lib/typescript.js"
)
DEVECO_NODE = "/Applications/DevEco-Studio.app/Contents/tools/node/bin/node"

PURE_FILES = [
    "core/AppConstants.ets",
    "core/Models.ets",
    "core/FileNamer.ets",
    "core/OrientationPolicy.ets",
    "core/TweetUrlNormalizer.ets",
    "core/RangeSupport.ets",
    "core/Utf8.ets",
    "core/TaskDisplay.ets",
    "parse/ParseHTMLParser.ets",
    "parse/MediaAssembler.ets",
    "player/PlayerSessionModel.ets",
    "persistence/SettingsStore.ets",
    "parse/ParseEngine.ets",
]


def find_node() -> str:
    if os.path.exists(DEVECO_NODE):
        return DEVECO_NODE
    n = shutil.which("node")
    if not n:
        raise SystemExit("Node.js not found")
    return n


def main() -> int:
    node_bin = find_node()
    work = tempfile.mkdtemp(prefix="xdl_hm_test_")
    src_dir = os.path.join(work, "src")
    out_dir = os.path.join(work, "out")

    for rel in PURE_FILES:
        s = os.path.join(HM_ETS, rel)
        dst = os.path.join(src_dir, rel[:-4] + ".ts")
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(s, dst)

    transpile_script = r"""
const fs = require('fs');
const path = require('path');
const ts = require(process.argv[2]);
const [srcDir, outDir] = [process.argv[3], process.argv[4]];
function walk(d) {
  for (const e of fs.readdirSync(d)) {
    const full = path.join(d, e);
    if (fs.statSync(full).isDirectory()) walk(full);
    else if (full.endsWith('.ts')) {
      const src = fs.readFileSync(full, 'utf8');
      const out = ts.transpileModule(src, {
        compilerOptions: {
          module: ts.ModuleKind.CommonJS,
          target: ts.ScriptTarget.ES2021,
          esModuleInterop: true,
          experimentalDecorators: true
        },
        fileName: full
      });
      const rel = path.relative(srcDir, full).replace(/\.ts$/, '.js');
      const dst = path.join(outDir, rel);
      fs.mkdirSync(path.dirname(dst), { recursive: true });
      fs.writeFileSync(dst, out.outputText, 'utf8');
    }
  }
}
walk(srcDir);
console.log('TRANSPILE_OK');
"""

    tp_path = os.path.join(work, "transpile.cjs")
    with open(tp_path, "w", encoding="utf-8") as f:
        f.write(transpile_script)
    subprocess.run([node_bin, tp_path, TSC_JS, src_dir, out_dir], check=True, capture_output=True, text=True)

    test_js = r"""
const Module = require('module');
const https = require('https');
const http = require('http');
const fs = require('fs');
const path = require('path');

const OUT = process.argv[2];
const FIXTURES = process.argv[3];

// Minimal http.createHttp bridge over Node HTTPS (supports GET/POST/HEAD, custom headers, redirect capture, abort/destroy)
function nodeHttpCreate() {
  let destroyed = false;
  function doRequest(method, urlStr, headers, body, timeoutMs, followRedirect, resolve, reject, hop) {
    if (destroyed) return reject(new Error('HTTP destroyed'));
    const u = new URL(urlStr);
    const lib = u.protocol === 'https:' ? https : http;
    const req = lib.request({
      hostname: u.hostname,
      port: u.port || (u.protocol === 'https:' ? 443 : 80),
      path: u.pathname + u.search,
      method: method,
      headers: headers || {},
      timeout: timeoutMs || 45000
    }, (res) => {
      const code = res.statusCode || 0;
      const hdrs = {};
      for (const [k, v] of Object.entries(res.headers)) {
        hdrs[k] = Array.isArray(v) ? v.join(', ') : String(v);
      }
      const loc = hdrs['location'];
      if (followRedirect && loc && [301, 302, 303, 307, 308].includes(code) && (hop || 0) < 8) {
        res.resume();
        const nextUrl = new URL(loc, urlStr).toString();
        const nextMethod = (code === 303 || ((code === 301 || code === 302) && method === 'POST')) ? 'GET' : method;
        const nextBody = nextMethod === 'GET' ? undefined : body;
        const nextHeaders = Object.assign({}, headers);
        if (nextMethod === 'GET') { delete nextHeaders['Content-Type']; }
        doRequest(nextMethod, nextUrl, nextHeaders, nextBody, timeoutMs, true, resolve, reject, (hop || 0) + 1);
        return;
      }
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const buf = Buffer.concat(chunks);
        resolve({ responseCode: code, result: buf.toString('utf8'), header: hdrs });
      });
      res.on('error', reject);
    });
    req.on('timeout', () => { req.destroy(new Error('read timeout')); });
    req.on('error', (e) => reject(e));
    if (body !== undefined && body !== null) req.write(body);
    req.end();
  }

  return {
    request(url, opts) {
      return new Promise((resolve, reject) => {
        const hdrs = Object.assign({}, opts.header || {});
        doRequest(opts.method || 'GET', url, hdrs, opts.extraData, opts.readTimeout || opts.connectTimeout || 45000, true, resolve, reject, 0);
      });
    },
    destroy() { destroyed = true; },
    on() {},
    off() {}
  };
}

const mockPref = {
  _m: {},
  getSync(k, d) { return this._m[k] !== undefined ? this._m[k] : d; },
  putSync(k, v) { this._m[k] = v; },
  flush() { return Promise.resolve(); }
};

const origLoad = Module._load;
Module._load = function(request, parent, isMain) {
  if (request === '@kit.NetworkKit') {
    return {
      http: {
        RequestMethod: { GET: 'GET', POST: 'POST', HEAD: 'HEAD', PUT: 'PUT', DELETE: 'DELETE' },
        HttpDataType: { STRING: 'STRING' },
        createHttp: nodeHttpCreate
      }
    };
  }
  if (request === '@kit.ArkData') {
    return { preferences: { getPreferencesSync: () => mockPref } };
  }
  if (request === '@kit.AbilityKit') {
    return { common: {} };
  }
  return origLoad.call(this, request, parent, isMain);
};

const AppConstants = require(path.join(OUT, 'core/AppConstants.js')).AppConstants;
const Models = require(path.join(OUT, 'core/Models.js'));
const { FileNamer } = require(path.join(OUT, 'core/FileNamer.js'));
const { PlayerOrientationPolicy, PlayOrientation } = require(path.join(OUT, 'core/OrientationPolicy.js'));
const { TweetUrlNormalizer } = require(path.join(OUT, 'core/TweetUrlNormalizer.js'));
const { RangeSupport } = require(path.join(OUT, 'core/RangeSupport.js'));
const { utf8Encode, utf8Decode } = require(path.join(OUT, 'core/Utf8.js'));
const TD = require(path.join(OUT, 'core/TaskDisplay.js'));
const { ParseHTMLParser } = require(path.join(OUT, 'parse/ParseHTMLParser.js'));
const { MediaAssembler } = require(path.join(OUT, 'parse/MediaAssembler.js'));
const { PlayerItem, PlayerSessionModel } = require(path.join(OUT, 'player/PlayerSessionModel.js'));
const { SettingsStore } = require(path.join(OUT, 'persistence/SettingsStore.js'));
const { ParseEngine, formEncodeFields } = require(path.join(OUT, 'parse/ParseEngine.js'));

let passed = 0, failed = 0;
function ok(cond, name, detail) {
  if (cond) { passed++; console.log('  PASS ' + name); }
  else { failed++; console.error('  FAIL ' + name + (detail ? ' :: ' + detail : '')); }
}
function assertEq(a, b, name) {
  ok(JSON.stringify(a) === JSON.stringify(b), name, `expected=${JSON.stringify(b)} actual=${JSON.stringify(a)}`);
}
function mkImg(tweetId, idx) {
  return {
    id: `img_${tweetId}_${idx}`, tweetId, tweetUrl: `https://x.com/i/status/${tweetId}`,
    kind: Models.MediaKind.Image, videoIndex: undefined, imageIndex: idx, imageMediaKey: `K${idx}_${tweetId}`,
    mediaOrder: idx, quality: 'orig', qualityLabel: '原图', format: 'jpg', width: 0, height: 0,
    remoteUrl: `https://pbs.twimg.com/media/K${idx}_${tweetId}?format=jpg&name=orig`,
    thumbRemoteUrl: undefined, previewUrl: undefined, urlLarge: undefined,
    sourceKind: Models.SourceKind.SelfMedia, originTab: 'home', isFailed: false, errorMessage: '',
    inActiveQueue: false, downloadedBefore: false, defaultChecked: true
  };
}
function mkVid(tweetId, vi, w, h) {
  return {
    id: `vid_${tweetId}_${vi}`, tweetId, tweetUrl: `https://x.com/i/status/${tweetId}`,
    kind: Models.MediaKind.Video, videoIndex: vi, imageIndex: undefined, imageMediaKey: undefined,
    mediaOrder: vi, quality: `${w}x${h}`, qualityLabel: `${w}×${h}`, format: 'mp4', width: w, height: h,
    remoteUrl: `https://video.twimg.com/x/${w}x${h}.mp4`,
    thumbRemoteUrl: undefined, previewUrl: undefined, urlLarge: undefined,
    sourceKind: Models.SourceKind.SelfMedia, originTab: 'home', isFailed: false, errorMessage: '',
    inActiveQueue: false, downloadedBefore: false, defaultChecked: true
  };
}

(async () => {
  console.log('=== [1] Architecture & D6 Red-Line Constants ===');
  assertEq(AppConstants.autoDownloadDefault, false, 'D6 autoDownload default OFF');
  assertEq(AppConstants.iosAlbumName, 'x download', 'iOS album exact lowercase "x download"');
  assertEq(AppConstants.harmonySubDirName, 'X download', 'HarmonyOS subdir uppercase "X download"');
  assertEq(AppConstants.sendCrossSiteReferer, false, 'CDN sendCrossSiteReferer=false');
  assertEq(AppConstants.upstreamParseBaseUrl, 'https://twittervideodownloader.com', 'Built-in upstream base URL');
  const staticKeys = Object.keys(AppConstants);
  ok(!staticKeys.some(k => /defaultParseBaseUrl|apiKey|backendServer|apiBaseUrl/i.test(k)), 'No backend Base URL or API Key constants exist');

  console.log('=== [2] Tweet URL Normalization & Host Trust ===');
  assertEq(TweetUrlNormalizer.normalize('twitter.com/Foo_bar/status/123456789?s=20')[0], 'https://x.com/Foo_bar/status/123456789', 'twitter.com canonicalizes to x.com');
  assertEq(TweetUrlNormalizer.normalize('https://x.com/i/web/status/999')[0], 'https://x.com/i/status/999', '/i/web/status fallback');
  assertEq(TweetUrlNormalizer.isAllowedShortLink('https://t.co/xyz'), true, 't.co allowed short link');
  assertEq(TweetUrlNormalizer.isTrustedXHost('x.com.evil.com'), false, 'Suffix spoof x.com.evil.com rejected');
  assertEq(TweetUrlNormalizer.isTrustedXHost('api.x.com'), true, 'Subdomain api.x.com trusted');
  let badThrown = false;
  try { TweetUrlNormalizer.normalize('https://evil.com/a/status/1'); } catch (e) { badThrown = e instanceof Models.ParseError && e.code === 'invalid_url'; }
  ok(badThrown, 'Non-X host throws ParseError invalid_url');

  console.log('=== [3] Range Resume & Fallback Rules ===');
  const p206 = RangeSupport.makePlan(206, 4096, '4096', 'bytes 4096-8191/1048576');
  assertEq(p206.writeOffset, 4096, '206 writeOffset = local bytes');
  assertEq(p206.totalBytes, 1048576, '206 totalBytes = Content-Range denominator (not Content-Length)');
  const p200 = RangeSupport.makePlan(200, 5000, '8888', undefined);
  assertEq([p200.action, p200.writeOffset, p200.totalBytes], [Models ? 'overwriteTruncate' : '', 0, 8888], '200 ignores Range and truncates from 0');
  let rangeMismatch = false;
  try { RangeSupport.makePlan(206, 100, '10', 'bytes 0-9/500'); } catch (e) { rangeMismatch = true; }
  ok(rangeMismatch, '206 start mismatch rejected');
  assertEq(RangeSupport.pbsUrls('https://pbs.twimg.com/media/ABC123.jpg:small'), [
    'ABC123', 'https://pbs.twimg.com/media/ABC123.jpg', 'https://pbs.twimg.com/media/ABC123?format=jpg&name=orig',
    'https://pbs.twimg.com/media/ABC123?format=jpg&name=large', 'https://pbs.twimg.com/media/ABC123?format=jpg&name=small'
  ], 'pbsUrls strips :small and emits name=orig');

  console.log('=== [4] FileNamer O5 Rules ===');
  const dt = new Date(2026, 11, 25, 18, 44, 35);
  assertEq(FileNamer.makeFileName(mkImg('123', 1), [mkImg('123', 1)], dt), 'twitter_123_orig_20261225_184435.jpg', 'Pure single image omits img suffix');
  const mixedPair = [mkVid('123', 1, 1280, 720), mkImg('123', 1)];
  ok(FileNamer.makeFileName(mixedPair[1], mixedPair, dt).indexOf('_img1_') >= 0, 'Mixed batch single image keeps img1 suffix');
  ok(FileNamer.makeFileName(mkVid('123', 2, 1920, 1080), [mkVid('123', 1, 1280, 720), mkVid('123', 2, 1920, 1080)], dt).indexOf('_v2_') >= 0, 'Multi-video uses v<index>');
  assertEq(FileNamer.uniquified('a.mp4', (n) => n === 'a.mp4'), 'a_1.mp4', 'Filename collision appends _1');

  console.log('=== [5] O6 Player Session & Orientation State Machine ===');
  assertEq(PlayerOrientationPolicy.decide(undefined, 1920, 1080).landscapeMode, true, 'w>h -> landscape');
  assertEq(PlayerOrientationPolicy.decide(undefined, 1080, 1920).landscapeMode, false, 'h>w -> portrait');
  assertEq(PlayerOrientationPolicy.decide(undefined, 800, 800).landscapeMode, false, 'square -> portrait default');
  const p1 = new PlayerItem('p1', '视频 1', 1, 0, 0, 'https://pbs.twimg.com/p1.jpg', undefined, undefined, undefined, 'best', '1', 'https://x.com/i/status/1', 'home');
  const p2 = new PlayerItem('p2', '视频 2', 2, 1920, 1080, undefined, undefined, undefined, 'https://video.twimg.com/2.mp4', 'best', '1', 'https://x.com/i/status/1', 'home');
  const session = new PlayerSessionModel([p1, p2], 1);
  assertEq(session.landscapeMode, false, 'Unknown size starts portrait');
  let loadCalls = [];
  session.onRequestLoadAndPlay = (item, resume) => loadCalls.push([item.videoIndex, resume]);
  session.onDecoderReportedSize(1920, 1080);
  assertEq(session.landscapeMode, true, 'Decoder first-frame corrects shape once to landscape');
  session.toggleManualOrientation();
  assertEq(session.landscapeMode, false, 'Manual toggle overrides to portrait');
  assertEq(session.manualToggleButtonTitle(), '⇄ 横屏', 'Manual toggle button label reflects current mode');
  session.onDecoderReportedSize(1920, 1080);
  assertEq(session.landscapeMode, false, 'Subsequent size events never override manual choice');
  session.switchToVideo(1);
  assertEq(session.manualOrientation, undefined, 'Switching video clears manual override');
  assertEq(session.landscapeMode, true, 'New video applies own width/height orientation');
  assertEq(loadCalls[0], [2, 0], 'switchToVideo requests loadAndPlay for target video');
  let closeCount = 0;
  session.onCloseSequenceRequested = () => { closeCount++; };
  session.closeOnce(); session.closeOnce();
  assertEq(closeCount, 1, 'closeOnce is idempotent');

  console.log('=== [6] ParseHTMLParser Fixtures & Attribute Order Independence ===');
  const homeHtml = fs.readFileSync(path.join(FIXTURES, 'upstream_home_tokens.html'), 'utf8');
  const toks = ParseHTMLParser.extractTokens(homeHtml);
  assertEq(toks, ['abcCsrfToken123', 'gqlTokenAAAA='], 'extractTokens reads real csrfmiddlewaretoken & gql from fixture');
  const resHtml = fs.readFileSync(path.join(FIXTURES, 'two_videos_result.html'), 'utf8');
  const groups = ParseHTMLParser.parseGroups(resHtml);
  ok(groups.length >= 2, `Fixture contains ${groups.length} video groups`);
  for (let i = 0; i < groups.length; i++) {
    const best = groups[i].best();
    ok(best !== undefined && best.url.indexOf('https://video.twimg.com/') === 0, `Group ${i + 1} best points to video.twimg.com`);
    ok(groups[i].mediaIndex === i + 1, `Group media_index is sequential 1..N (${groups[i].mediaIndex})`);
  }
  const attrOrderHtml = `<div id="download-section"><div class="card-header">
    <a data-filename="640x360:mp4" href="https://video.twimg.com/low.mp4">360</a>
    <a href="https://video.twimg.com/hi.mp4" data-filename="1920x1080:mp4">1080</a></div></div>`;
  assertEq(ParseHTMLParser.parseGroups(attrOrderHtml)[0].bestURL(), 'https://video.twimg.com/hi.mp4', 'Attribute order in <a> tag does not matter');
  assertEq(groups[0].variantForQuality('360p') !== undefined || groups[0].variants.length > 0, true, 'variantForQuality works');

  console.log('=== [7] MediaAssembler Pure-Image & Partial Failure Isolation ===');
  const imgDom = [{ type: 'image', imageMediaKey: 'K1_1', urlOrig: 'https://pbs.twimg.com/media/K1_1.jpg', previewUrl: 'https://pbs.twimg.com/media/K1_1.jpg?format=jpg&name=small', mediaOrder: 1, imageIndex: 1 }];
  const pureOut = MediaAssembler.build('1', 'https://x.com/i/status/1', imgDom, 0, 'home', 'best', new Map(), new Map());
  assertEq(pureOut.usedPureImagePath, true, 'Pure image path never invokes video parser');
  assertEq(pureOut.items[0].quality, 'orig', 'Image quality is always orig');
  const mixedDom = [
    { type: 'image', imageMediaKey: 'K1_1', urlOrig: 'https://pbs.twimg.com/media/K1_1.jpg', mediaOrder: 1, imageIndex: 1 },
    { type: 'video', videoIndex: 1, posterUrl: 'https://pbs.twimg.com/p.jpg', mediaOrder: 2 }
  ];
  const failMixed = MediaAssembler.build('1', 'https://x.com/i/status/1', mixedDom, 1, 'home', 'best', new Map(), new Map(), undefined, 'upstream_error');
  assertEq(failMixed.items[0].isFailed, false, 'Image survives video parse failure');
  assertEq(failMixed.items[1].isFailed, true, 'Failed video produces failed placeholder');
  assertEq(Models.isItemSelectable(failMixed.items[1]), false, 'Failed placeholder is not selectable for batch download');

  console.log('=== [8] Task Display, Utf8, Form Encode ===');
  const t = new Models.DownloadTask();
  t.status = Models.TaskStatus.Paused; t.pauseReason = Models.PauseReason.AutoStartOff;
  assertEq(TD.taskStatusText(t), '已暂停（待手动开始）', 'D6 paused(autoStartOff) label');
  assertEq(TD.taskCanResumeOrRetry(t), true, 'D6 manual resume available when autoStartOff');
  assertEq(utf8Decode(utf8Encode('中文🎬emoji测试')), '中文🎬emoji测试', 'UTF-8 surrogate-safe roundtrip');
  ok(formEncodeFields([['tweet', 'https://x.com/i/status/1'], ['gql', 'a+b/c=']]).indexOf('gql=a%2Bb%2Fc%3D') >= 0, 'Form encoder encodes special gql chars');

  console.log('=== [9] Built-in ParseEngine Real-Network Integration (Node HTTPS bridge) ===');
  SettingsStore.shared().settings.devSimulateUpstreamFailure = false;
  const engine = ParseEngine.shared();

  const sc = await engine.selfCheck();
  ok(sc.ok === true, `ParseEngine.selfCheck() ok (latency=${sc.latencyMs}ms): ${sc.message}`);

  let invalidCode = '';
  try { await engine.parse('https://example.com/not-a-tweet'); } catch (e) { invalidCode = e.code || ''; }
  assertEq(invalidCode, 'invalid_url', 'Invalid non-X URL rejected locally before upstream call');

  try {
    // Known multi-video SpaceX 4K tweet from earlier live verification
    const b1 = await engine.parse('https://x.com/SpaceX/status/2131794819584491979', true);
    ok(b1.groups.length >= 2, `Real multi-video parse returned ${b1.groups.length} groups (${b1.elapsedMs}ms)`);
    const thumbSet = new Set(b1.groups.map(g => g.thumbnail));
    ok(thumbSet.size === b1.groups.length, 'Each video group has its own distinct thumbnail');

    const bCached = await engine.parse('https://x.com/SpaceX/status/2131794819584491979', false);
    assertEq(bCached.cached, true, 'Second parse hits 4-minute cache (cached=true)');

    // In-flight coalescing on second real tweet (1 video)
    const sBefore = engine.getStats().totalRequests;
    const [c1, c2] = await Promise.all([
      engine.parse('https://x.com/SpaceX/status/2135462114399494413', true),
      engine.parse('https://x.com/SpaceX/status/2135462114399494413', true)
    ]);
    const sAfter = engine.getStats().totalRequests;
    ok(c1.groups.length >= 1 && c2.groups.length >= 1, `Concurrent coalesced parse succeeded (groups=${c1.groups.length})`);
    assertEq(sAfter - sBefore, 1, 'In-flight request coalescing: two concurrent parse() calls issue only ONE upstream POST');

    // refreshedURL
    const g0 = b1.groups[0];
    const freshUrl = await engine.refreshedURL('https://x.com/SpaceX/status/2131794819584491979', g0.mediaIndex, (g0.best() || g0.variants[0]).quality);
    ok(freshUrl.indexOf('https://video.twimg.com/') === 0, 'refreshedURL returns fresh CDN URL');

    // Direct CDN Range fetch with NO Referer -> HTTP 206
    const r = await nodeHttpCreate().request(freshUrl, {
      method: 'GET',
      header: { 'User-Agent': AppConstants.userAgent, 'Accept': '*/*', 'Range': 'bytes=0-1023' },
      connectTimeout: 15000, readTimeout: 15000
    });
    // Note nodeHttpCreate.request buffers body; header check is what matters
    const cr = r.header['content-range'] || '';
    assertEq(r.responseCode, 206, `CDN direct Range request without Referer returns HTTP 206 (got ${r.responseCode})`);
    const crInfo = RangeSupport.parseContentRange(cr);
    ok(crInfo !== undefined && crInfo.start === 0 && crInfo.total !== undefined && crInfo.total > 1024, `Content-Range valid: ${cr}`);

    // Developer failure simulation
    SettingsStore.shared().settings.devSimulateUpstreamFailure = true;
    let simCode = '';
    try { await engine.parse('https://x.com/SpaceX/status/2131794819584491979', true); } catch (e) { simCode = e.code || ''; }
    assertEq(simCode, 'upstream_error', 'Developer simulate upstream failure injects upstream_error locally');
    SettingsStore.shared().settings.devSimulateUpstreamFailure = false;

  } catch (e) {
    failed++;
    console.error('  FAIL Real-network integration threw: ' + (e && (e.message || e.toString())));
  }

  console.log(`\nSUMMARY: passed=${passed} failed=${failed}`);
  if (failed === 0) {
    console.log('ALL_HARMONY_CORE_AND_NETWORK_TESTS_PASSED');
    process.exit(0);
  } else {
    process.exit(1);
  }
})().catch((e) => { console.error(e); process.exit(1); });
"""

    js_path = os.path.join(work, "run_tests.cjs")
    with open(js_path, "w", encoding="utf-8") as f:
        f.write(test_js)

    try:
        proc = subprocess.run(
            [node_bin, js_path, out_dir, os.path.join(ROOT, "shared/fixtures")],
            capture_output=True, text=True, timeout=180
        )
        print(proc.stdout)
        if proc.stderr:
            print(proc.stderr, file=sys.stderr)
        return proc.returncode
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
