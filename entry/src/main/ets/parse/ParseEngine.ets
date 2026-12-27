import { http } from '@kit.NetworkKit';
import { AppConstants } from '../core/AppConstants';
import { ParseBundle, ParseError, VideoGroup, VideoVariant } from '../core/Models';
import { TweetUrlNormalizer } from '../core/TweetUrlNormalizer';
import { ParseHTMLParser } from './ParseHTMLParser';
import { SettingsStore } from '../persistence/SettingsStore';

export interface ParseSelfCheckResult {
  ok: boolean;
  latencyMs: number;
  engineLine: string;
  message: string;
}

export interface ParseEngineStats {
  totalRequests: number;
  cacheHits: number;
  failures: number;
  lastUpstreamLatencyMs: number;
}

interface HttpCallResult {
  code: number;
  text: string;
  header: Object | undefined;
}

interface CacheEntry {
  bundle: ParseBundle;
  cachedAt: number;
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(resolve, ms);
  });
}

/** RFC3986-ish form component encoder (alnum and -._* left unescaped, space -> %20). */
export function formEncodeField(s: string): string {
  return encodeURIComponent(s).replace(/!/g, '%21').replace(/'/g, '%27').replace(/\(/g, '%28').replace(/\)/g, '%29');
}

export function formEncodeFields(fields: Array<string[]>): string {
  const pairs: string[] = [];
  for (let i = 0; i < fields.length; i++) {
    pairs.push(`${formEncodeField(fields[i][0])}=${formEncodeField(fields[i][1])}`);
  }
  pairs.sort();
  return pairs.join('&');
}

function readHeaderCaseInsensitive(obj: Object | undefined, key: string): string {
  if (obj === undefined) return '';
  const rec = obj as Record<string, string>;
  const target = key.toLowerCase();
  // JSON.parse path handles header strings too
  let jsonText = '';
  if (typeof obj === 'string') {
    jsonText = obj;
  } else {
    try { jsonText = JSON.stringify(obj); } catch (e) { jsonText = ''; }
  }
  const keys = Object.keys(rec);
  for (let i = 0; i < keys.length; i++) {
    if (keys[i].toLowerCase() === target) {
      const v = rec[keys[i]];
      return v !== undefined ? String(v) : '';
    }
  }
  if (jsonText.length > 2) {
    try {
      const parsed = JSON.parse(jsonText) as Record<string, string>;
      const k2 = Object.keys(parsed);
      for (let i = 0; i < k2.length; i++) {
        if (k2[i].toLowerCase() === target) return String(parsed[k2[i]]);
      }
    } catch (e) {}
  }
  return '';
}

/**
 * Built-in in-process ParseEngine for HarmonyOS (no external backend Base URL / API key).
 * Runs 3-step HTTPS flow directly inside App process against https://twittervideodownloader.com:
 *   1) GET /en/ -> session cookies (csrftoken) + hidden csrfmiddlewaretoken & gql
 *   2) POST /download with Cookie (incl. cloudflares=<epochSec>) + same-origin Referer/Origin ONLY here
 *   3) Parse result HTML card-header groups -> VideoGroup (best per media_index, per-group poster, variants)
 *
 * X account cookies are NEVER attached to upstream requests (isolated manual cookie jar).
 */
export class ParseEngine {
  private static instance: ParseEngine = new ParseEngine();
  static shared(): ParseEngine { return ParseEngine.instance; }

  private cookieJar: Map<string, string> = new Map<string, string>();
  private csrfToken: string = '';
  private gqlToken: string = '';
  private sessionFetchedAtMs: number = 0;
  private lastUpstreamStartMs: number = 0;

  private cache: Map<string, CacheEntry> = new Map<string, CacheEntry>();
  private inflight: Map<string, Promise<ParseBundle>> = new Map<string, Promise<ParseBundle>>();
  private sessionPromise: Promise<void> | undefined = undefined;

  private stats: ParseEngineStats = {
    totalRequests: 0, cacheHits: 0, failures: 0, lastUpstreamLatencyMs: 0
  };

  private readonly baseUrl: string = AppConstants.upstreamParseBaseUrl;

  clearCache(): void {
    this.cache.clear();
  }

  getStats(): ParseEngineStats {
    return {
      totalRequests: this.stats.totalRequests,
      cacheHits: this.stats.cacheHits,
      failures: this.stats.failures,
      lastUpstreamLatencyMs: this.stats.lastUpstreamLatencyMs
    };
  }

  private async throttleUpstream(): Promise<void> {
    const now = Date.now();
    const gap = now - this.lastUpstreamStartMs;
    if (gap < AppConstants.parseMinIntervalMs) {
      await sleep(AppConstants.parseMinIntervalMs - gap);
    }
    this.lastUpstreamStartMs = Date.now();
  }

  private buildHeaders(extraCookie?: string, isPostDownload: boolean = false): Record<string, string> {
    const h: Record<string, string> = {
      'User-Agent': AppConstants.parseUpstreamUserAgent,
      'Accept-Language': isPostDownload ? '*' : 'en-US,en;q=0.9'
    };
    h['Accept'] = isPostDownload ? '*/*' : 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8';
    // Never attach X cookies; only our own isolated upstream cookie jar
    const pairs: string[] = [];
    this.cookieJar.forEach((v: string, k: string) => { pairs.push(`${k}=${v}`); });
    if (extraCookie !== undefined && extraCookie.length > 0) pairs.push(extraCookie);
    if (pairs.length > 0) h['Cookie'] = pairs.join('; ');
    if (isPostDownload) {
      // Same-origin CSRF headers allowed ONLY on the upstream /download POST
      h['Referer'] = `${this.baseUrl}${AppConstants.upstreamHomePath}`;
      h['Origin'] = this.baseUrl;
      h['Content-Type'] = 'application/x-www-form-urlencoded; charset=UTF-8';
    }
    return h;
  }

  private absorbCookies(headerObj: Object | undefined): void {
    const raw = readHeaderCaseInsensitive(headerObj, 'set-cookie');
    if (raw.length === 0) return;
    // Set-Cookie header string may concatenate multiple cookies; parse name=value pairs defensively
    const chunks = raw.split(/,\s*(?=[A-Za-z0-9_\-]+=)/);
    for (let i = 0; i < chunks.length; i++) {
      const first = chunks[i].split(';')[0].trim();
      const eq = first.indexOf('=');
      if (eq <= 0) continue;
      const name = first.substring(0, eq).trim();
      const value = first.substring(eq + 1).trim();
      if (name.length > 0) this.cookieJar.set(name, value);
    }
  }

  private async doHttp(
    method: http.RequestMethod,
    url: string,
    headers: Record<string, string>,
    body?: string,
    followRedirect: boolean = true
  ): Promise<HttpCallResult> {
    const req = http.createHttp();
    const opt: http.HttpRequestOptions = {
      method: method,
      header: headers,
      usingCache: false,
      connectTimeout: AppConstants.parseConnectTimeoutSec * 1000,
      readTimeout: AppConstants.parseTimeoutSec * 1000,
      expectDataType: http.HttpDataType.STRING
    };
    if (body !== undefined) opt.extraData = body;
    try {
      const resp = await req.request(url, opt);
      const raw = resp.result;
      const text = typeof raw === 'string' ? raw : JSON.stringify(raw);
      const out: HttpCallResult = { code: Number(resp.responseCode), text: text, header: resp.header };
      return out;
    } finally {
      req.destroy();
    }
  }

  private fetchSession(forceRefresh: boolean): Promise<void> {
    const expired = Date.now() - this.sessionFetchedAtMs > AppConstants.upstreamSessionTtlSec * 1000;
    if (!forceRefresh && this.csrfToken.length > 0 && this.gqlToken.length > 0 && !expired) {
      return Promise.resolve();
    }
    if (!forceRefresh && this.sessionPromise !== undefined) return this.sessionPromise;

    const p = this.doFetchSessionInner();
    this.sessionPromise = p;
    return p.then(() => {
      if (this.sessionPromise === p) this.sessionPromise = undefined;
    }, (err: Error) => {
      if (this.sessionPromise === p) this.sessionPromise = undefined;
      throw err;
    });
  }

  private async doFetchSessionInner(): Promise<void> {
    await this.throttleUpstream();
    const url = `${this.baseUrl}${AppConstants.upstreamHomePath}`;
    let r: HttpCallResult;
    try {
      r = await this.doHttp(http.RequestMethod.GET, url, this.buildHeaders(undefined, false));
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      throw new ParseError('upstream_error', `访问上游首页失败: ${msg}`);
    }
    this.absorbCookies(r.header);
    if (r.code !== 200) {
      throw new ParseError('upstream_error', `访问上游首页返回 HTTP ${r.code}`, r.code);
    }
    const tokens = ParseHTMLParser.extractTokens(r.text);
    if (tokens.length < 2) {
      throw new ParseError('upstream_error', '未能从上游首页提取 csrf/gql 令牌（上游页面结构可能已变更）');
    }
    this.csrfToken = tokens[0];
    this.gqlToken = tokens[1];
    this.sessionFetchedAtMs = Date.now();
  }

  private async postDownloadHtml(tweetUrl: string): Promise<string> {
    let lastErr: ParseError | undefined = undefined;
    for (let attempt = 0; attempt < 2; attempt++) {
      await this.fetchSession(attempt > 0);
      const ts = `${Math.floor(Date.now() / 1000)}`;
      const headers = this.buildHeaders(`cloudflares=${ts}`, true);
      const body = formEncodeFields([
        ['csrfmiddlewaretoken', this.csrfToken],
        ['tweet', tweetUrl],
        ['gql', this.gqlToken]
      ]);
      await this.throttleUpstream();
      const start = Date.now();
      try {
        const r = await this.doHttp(http.RequestMethod.POST, `${this.baseUrl}${AppConstants.upstreamDownloadPath}`, headers, body);
        this.stats.totalRequests++;
        this.stats.lastUpstreamLatencyMs = Date.now() - start;
        this.absorbCookies(r.header);
        const retryable = r.code === 403 || r.code === 419 || r.code === 429 || r.code === 500 || r.code === 502 || r.code === 503 || r.code === 504;
        if (retryable && attempt === 0) {
          lastErr = new ParseError('upstream_error', `上游暂时返回 HTTP ${r.code}，换会话重试`, r.code);
          continue;
        }
        if (r.code !== 200) {
          throw new ParseError('upstream_error', `上游解析返回 HTTP ${r.code}`, r.code);
        }
        // Upstream redirects non-video / deleted tweets to /error (HTML error page has no download-section)
        if (r.text.indexOf('id="download-section"') < 0) {
          // Try parseGroups anyway if card-header exists in unusual markup; otherwise raise no_video
          if (r.text.indexOf('video.twimg.com') < 0) {
            throw new ParseError('no_video', '该推文不存在、不含视频/动图，或上游暂时无法获取该推文');
          }
        }
        return r.text;
      } catch (e) {
        if (e instanceof ParseError) {
          if (e.code === 'no_video') { this.stats.failures++; throw e; }
          lastErr = new ParseError(e.code, e.message, e.httpStatus);
          if (e.httpStatus === 400 || e.httpStatus === 404) { this.stats.failures++; throw e; }
          continue;
        }
        lastErr = new ParseError('upstream_error', e instanceof Error ? e.message : String(e));
      }
    }
    this.stats.failures++;
    if (lastErr !== undefined) throw new ParseError(lastErr.code, lastErr.message, lastErr.httpStatus);
    throw new ParseError('upstream_error', '请求上游解析失败: 网络异常');
  }

  private async resolveShortLinkIfNeeded(raw: string): Promise<string> {
    if (!TweetUrlNormalizer.isAllowedShortLink(raw)) return raw;
    let s = raw.trim();
    if (s.indexOf('://') < 0) s = 'https://' + s;
    const req = http.createHttp();
    try {
      const h: Record<string, string> = { 'User-Agent': AppConstants.userAgent };
      const opt: http.HttpRequestOptions = {
        method: http.RequestMethod.HEAD,
        header: h,
        connectTimeout: 10000,
        readTimeout: 15000,
        usingCache: false
      };
      const resp = await req.request(s, opt);
      // Follow redirects manually to inspect final URL via Location chain if server did not auto-follow to x.com
      let loc = readHeaderCaseInsensitive(resp.header, 'location');
      let cur = s;
      let hops = 0;
      while (loc.length > 0 && hops < 5) {
        if (loc.charAt(0) === '/') loc = 'https://t.co' + loc;
        cur = loc;
        hops++;
        const r2 = await req.request(cur, opt);
        loc = readHeaderCaseInsensitive(r2.header, 'location');
        if (r2.responseCode === 200) break;
      }
      if (cur !== s) return cur;
    } catch (e) {
      throw new ParseError('invalid_url', '无法展开 t.co 短链');
    } finally {
      req.destroy();
    }
    throw new ParseError('invalid_url', '无法展开 t.co 短链');
  }

  async parse(tweetUrl: string, refresh: boolean = false): Promise<ParseBundle> {
    const tStart = Date.now();
    const expanded = await this.resolveShortLinkIfNeeded(tweetUrl);
    const norm = TweetUrlNormalizer.normalize(expanded);
    const key = norm[0];
    const tweetId = norm[1];

    if (!refresh) {
      const hit = this.cache.get(key);
      if (hit !== undefined && Date.now() - hit.cachedAt < AppConstants.parseCacheTtlSec * 1000) {
        this.stats.cacheHits++;
        const copy = new ParseBundle();
        copy.tweetId = hit.bundle.tweetId;
        copy.tweetUrl = hit.bundle.tweetUrl;
        copy.groups = hit.bundle.groups;
        copy.fetchedAt = hit.bundle.fetchedAt;
        copy.elapsedMs = hit.bundle.elapsedMs;
        copy.cached = true;
        return copy;
      }
    }
    // Single-flight coalescing per canonical tweet URL applies regardless of refresh flag (parity with iOS)
    const running = this.inflight.get(key);
    if (running !== undefined) return running;

    const job: Promise<ParseBundle> = this.runParseJob(key, tweetId, tStart);
    this.inflight.set(key, job);
    try {
      return await job;
    } finally {
      this.inflight.delete(key);
    }
  }

  private async runParseJob(key: string, tweetId: string, tStart: number): Promise<ParseBundle> {
    if (SettingsStore.shared().settings.devSimulateUpstreamFailure) {
      throw new ParseError('upstream_error', '开发者设置已开启「模拟上游故障」（502）');
    }
    const html = await this.postDownloadHtml(key);
    const groups = ParseHTMLParser.parseGroups(html);
    const bundle = new ParseBundle();
    bundle.tweetId = tweetId;
    bundle.tweetUrl = key;
    bundle.groups = groups;
    bundle.fetchedAt = Date.now();
    bundle.elapsedMs = Date.now() - tStart;
    bundle.cached = false;

    const entry: CacheEntry = { bundle: bundle, cachedAt: Date.now() };
    this.cache.set(key, entry);
    if (this.cache.size > 500) {
      const now = Date.now();
      this.cache.forEach((v: CacheEntry, k: string) => {
        if (now - v.cachedAt >= AppConstants.parseCacheTtlSec * 1000) this.cache.delete(k);
      });
    }
    return bundle;
  }

  async refreshedURL(tweetUrl: string, mediaIndex: number, quality: string): Promise<string> {
    const bundle = await this.parse(tweetUrl, true);
    const group = bundle.groupFor(mediaIndex);
    if (group === undefined) {
      throw new ParseError('media_not_found', `刷新后未找到第 ${mediaIndex} 个视频分组`);
    }
    for (let i = 0; i < group.variants.length; i++) {
      if (group.variants[i].quality === quality) return group.variants[i].url;
    }
    const chosen = group.variantForQuality(quality);
    if (chosen === undefined) throw new ParseError('quality_not_found', '刷新后该分组无可用清晰度');
    return chosen.url;
  }

  async selfCheck(): Promise<ParseSelfCheckResult> {
    const t0 = Date.now();
    try {
      await this.fetchSession(true);
      const ms = Date.now() - t0;
      return {
        ok: true, latencyMs: ms,
        engineLine: '内置解析引擎（App 进程内原生运行）',
        message: `引擎就绪 · 上游首页与令牌获取成功 · ${ms} ms`
      };
    } catch (e) {
      const ms = Date.now() - t0;
      const msg = e instanceof ParseError ? e.message : (e instanceof Error ? e.message : String(e));
      return {
        ok: false, latencyMs: ms,
        engineLine: '内置解析引擎（App 进程内原生运行）',
        message: `自检失败：${msg}（${ms} ms）`
      };
    }
  }

  invalidateCache(tweetUrl: string): void {
    try {
      this.cache.delete(TweetUrlNormalizer.normalize(tweetUrl)[0]);
    } catch (e) {
      this.cache.delete(tweetUrl);
    }
  }
}
