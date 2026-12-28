import { webview } from '@kit.ArkWeb';
import { AppConstants } from '../core/AppConstants';
import { TweetUrlNormalizer } from '../core/TweetUrlNormalizer';
import { ScriptLoader } from './ScriptLoader';
import { XdlBridgeProxy } from './BridgeGateway';
import { SnapshotStore, LookupPayload } from '../snapshot/SnapshotStore';
import { SessionManager } from '../session/SessionManager';
import { SessionStateStore, WebSessionStateRow } from '../persistence/DownloadDao';
import { RdbDatabase } from '../persistence/RdbDatabase';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';

export function isTimelineContextKey(ck: string): boolean {
  return ck.indexOf('home:') === 0 || ck.indexOf('explore') === 0 || ck.indexOf('search:') === 0;
}

export const X_LOGIN_URL = 'https://x.com/i/flow/login';

export function isLoginLikeUrl(url: string): boolean {
  const path = TweetUrlNormalizer.extractPath(url).toLowerCase();
  return /^\/(i\/flow|i\/jf|login|signup|logout|onboarding|account\/access)(\/|$)/.test(path) ||
    /[?&]mode=(login|signup)(&|#|$)/i.test(url) || url.startsWith('about:blank');
}

export type WebNavListener = (slotKey: string, url: string, kind: string) => void;
export type ExternalUrlHandler = (url: string) => void;
export type ExternalProtocolHandler = (url: string) => void;
export type PageFinishedHandler = (slotKey: string, kind: string, url: string) => void;

export class WebSlot {
  slotKey: string;
  kind: string; // 'home' | 'search' | 'login' | 'notifications' | 'external'
  controller: webview.WebviewController;
  proxy: XdlBridgeProxy;
  currentUrl: string = '';
  pageTitle: string = '';
  contextKey: string = '';
  originTab: string = 'home';
  anchorTweetId: string = '';
  anchorOffsetY: number = 0;
  scrollTop: number = 0;
  initialLoaded: boolean = false;
  isLoading: boolean = false;
  isManualRefreshing: boolean = false;
  refreshTimeoutTimer: number = -1;
  get isReplayMode(): boolean { return this.proxy.isReplayMode; }
  set isReplayMode(enabled: boolean) { this.proxy.isReplayMode = enabled; }
  replayContextKey: string = '';
  replayAnchorRestored: boolean = false;
  mergedReplayFirstBody: string = '';
  mergedReplayNextCursor: string = '';
  mergedReplayFetchedAt: number = 0;
  mergedReplayByteSize: number = 0;

  constructor(slotKey: string, kind: string) {
    this.slotKey = slotKey;
    this.kind = kind;
    this.controller = new webview.WebviewController();
    this.proxy = new XdlBridgeProxy(kind, this.controller);
    this.proxy.replayFirstPageHandler = (op: string, biz: string) => {
      return this.lookupMergedReplayFirstPage(op, biz);
    };
    this.originTab = kind === 'search' ? 'search' : (kind === 'home' ? 'home' : kind);
  }

  prepareColdStartReplay(saved: WebSessionStateRow): void {
    // Restore the position and snapshot separately from the tab's initial route.
    const home = this.kind === 'home';
    const ck = saved.snapshotContextKey;
    const compatible = home ? ck.startsWith('home:') : ck.startsWith('explore') || ck.startsWith('search:');
    this.currentUrl = home ? AppConstants.homeRoot : AppConstants.exploreRoot;
    this.contextKey = compatible ? ck : (home ? 'home:foryou' : 'explore:default');
    this.replayContextKey = this.contextKey;
    this.isReplayMode = true;
    this.replayAnchorRestored = false;
    this.clearMergedReplayCache();
    this.anchorTweetId = saved.anchorTweetId;
    this.anchorOffsetY = saved.anchorOffsetY;
    this.scrollTop = saved.scrollTop;
  }

  clearMergedReplayCache(): void {
    this.mergedReplayFirstBody = '';
    this.mergedReplayNextCursor = '';
    this.mergedReplayFetchedAt = 0;
    this.mergedReplayByteSize = 0;
  }

  private lookupMergedReplayFirstPage(op: string, biz: string): LookupPayload | undefined {
    if (!this.isReplayMode || this.isManualRefreshing || this.anchorTweetId.length === 0) {
      this.clearMergedReplayCache();
      return undefined;
    }
    let ck = this.contextKey;
    if (!isTimelineContextKey(ck)) ck = this.replayContextKey;
    if (ck.length === 0) return undefined;

    if (this.mergedReplayFirstBody.length === 0) {
      const built = SnapshotStore.shared().buildMergedReplayFirstPage(ck, op, biz, this.anchorTweetId);
      if (built === undefined) return undefined;
      this.mergedReplayFirstBody = built.body;
      this.mergedReplayNextCursor = built.nextCursor;
      this.mergedReplayFetchedAt = built.fetchedAt;
      this.mergedReplayByteSize = built.byteSize;
    }
    return SnapshotStore.shared().buildLookupPayload(
      this.mergedReplayFirstBody, this.mergedReplayFetchedAt, this.mergedReplayNextCursor, this.mergedReplayByteSize
    );
  }

  markLoadedByComponent(): void {
    this.initialLoaded = true;
  }

  navigateTo(url: string): boolean {
    try {
      this.controller.loadUrl(url);
    } catch (e) {
      // Login routing may set the initial URL before the resident Web is mounted.
      if (!this.initialLoaded) this.currentUrl = url;
      return false;
    }
    this.clearMergedReplayCache();
    this.initialLoaded = true;
    this.currentUrl = url;
    this.isLoading = true;
    return true;
  }

  resetSearch(ownerUserId: string): boolean {
    if (this.kind !== 'search' || !this.navigateTo(AppConstants.exploreRoot)) return false;
    this.isReplayMode = false;
    this.replayContextKey = '';
    this.replayAnchorRestored = false;
    this.contextKey = 'explore:default';
    this.originTab = 'explore';
    this.anchorTweetId = '';
    this.anchorOffsetY = 0;
    this.scrollTop = 0;
    this.persistSessionState(ownerUserId, false);
    return true;
  }

  runJs(script: string): void {
    try {
      this.controller.runJavaScript(script).catch(() => {});
    } catch (e) {}
  }

  persistSessionState(ownerUserId: string, preservePreviousAnchor: boolean = true): void {
    if (this.kind !== 'home' && this.kind !== 'search') return;
    // 读取数据库已有行，防止登录页 URL、详情页 contextKey、空锚点或锁滚动 0 值覆盖上次有效浏览位置
    let old: WebSessionStateRow | undefined = undefined;
    try {
      if (RdbDatabase.shared().isReady()) old = SessionStateStore.loadState(this.kind);
    } catch (e) {}

    let lastUrl = this.currentUrl;
    if (this.kind === 'home' && /^\/notifications(\/|$)/.test(TweetUrlNormalizer.extractPath(lastUrl))) return;
    if (isLoginLikeUrl(lastUrl) && old !== undefined && old.lastUrl.length > 0 && !isLoginLikeUrl(old.lastUrl)) {
      lastUrl = old.lastUrl;
    }
    let ctx = this.contextKey;
    if (!isTimelineContextKey(ctx) && old !== undefined && isTimelineContextKey(old.snapshotContextKey)) {
      ctx = old.snapshotContextKey;
    }
    let aid = this.anchorTweetId;
    let aoff = this.anchorOffsetY;
    let st = this.scrollTop;
    if (preservePreviousAnchor && aid.length === 0 && old !== undefined && old.anchorTweetId.length > 0) {
      aid = old.anchorTweetId;
      aoff = old.anchorOffsetY;
      if (st <= 0) st = old.scrollTop;
    }

    const row: WebSessionStateRow = {
      tabId: this.kind,
      lastUrl: lastUrl,
      lastNonRootBackUrl: '',
      anchorTweetId: aid,
      anchorOffsetY: aoff,
      scrollTop: st,
      snapshotContextKey: ctx,
      contextChainJson: '',
      ownerUserId: ownerUserId,
      updatedAt: Date.now()
    };
    SessionStateStore.saveState(row);
  }
}

/**
 * Registry of Web slots: Home & Search are resident and never destroyed on tab switch;
 * login/notifications/external slots are created for overlays and removed on overlay close.
 */
export class WebRegistry {
  private static instance: WebRegistry = new WebRegistry();
  static shared(): WebRegistry { return WebRegistry.instance; }

  slots: Map<string, WebSlot> = new Map<string, WebSlot>();
  onNavListener: WebNavListener | undefined = undefined;
  onExternalUrl: ExternalUrlHandler | undefined = undefined;
  onExternalProtocol: ExternalProtocolHandler | undefined = undefined;
  onPageFinished: PageFinishedHandler | undefined = undefined;

  getOrCreate(slotKey: string, kind: string): WebSlot {
    let s = this.slots.get(slotKey);
    if (s === undefined) {
      s = new WebSlot(slotKey, kind);
      this.slots.set(slotKey, s);
    }
    return s;
  }

  remove(slotKey: string): void {
    this.slots.delete(slotKey);
  }

  businessSlots(): WebSlot[] {
    const out: WebSlot[] = [];
    const h = this.slots.get('home');
    if (h !== undefined) out.push(h);
    const s = this.slots.get('search');
    if (s !== undefined) out.push(s);
    return out;
  }

  allTrustedSlots(): WebSlot[] {
    const out: WebSlot[] = [];
    this.slots.forEach((s: WebSlot) => { out.push(s); });
    return out;
  }
}

function emitExternalProtocol(url: string): void {
  const fn = WebRegistry.shared().onExternalProtocol;
  if (fn !== undefined) fn(url);
}

function emitExternalUrl(url: string): void {
  const fn = WebRegistry.shared().onExternalUrl;
  if (fn !== undefined) fn(url);
}

function handleWebLoadIntercept(slot: WebSlot, event: OnLoadInterceptEvent): boolean {
  const url = event.data.getRequestUrl();
  const isMain = event.data.isMainFrame();
  if (!isMain) return false;

  const low = url.toLowerCase();
  if (low.startsWith('about:')) return false;
  if (low.startsWith('mailto:') || low.startsWith('tel:') || low.startsWith('sms:')) {
    const h = WebRegistry.shared().onExternalProtocol;
    if (h !== undefined) h(url);
    return true;
  }
  if (low.startsWith('blob:')) return true;
  if (!low.startsWith('http://') && !low.startsWith('https://')) return true;

  const host = TweetUrlNormalizer.extractHost(url);
  const isX = TweetUrlNormalizer.isTrustedXHost(host);
  const isTco = host === 't.co';

  if (!isX || isTco) {
    // Non-X hosts or t.co links -> P-08 read-only isolated page
    if (slot.kind !== 'external' && (event.data.isRequestGesture() || isTco || slot.kind === 'home' || slot.kind === 'search')) {
      emitExternalUrl(url);
    }
    return true;
  }
  return false;
}

function handleWebWindowNew(slot: WebSlot, event: OnWindowNewEvent): void {
  const target = event.targetUrl ?? '';
  const host = TweetUrlNormalizer.extractHost(target);
  if (TweetUrlNormalizer.isTrustedXHost(host) && TweetUrlNormalizer.isSameHttpOrigin(target, slot.currentUrl)) {
    // Open target=_blank X links inside current WebView so history/back works naturally
    try { slot.controller.loadUrl(target); } catch (e) {}
  } else if (target.length > 0) {
    emitExternalUrl(target);
  }
  // Do NOT bind event.handler to a new Web component -> popup windows are never created
}

function handleWebPageBegin(slot: WebSlot, url: string): void {
  slot.initialLoaded = true;
  slot.currentUrl = url;
  slot.isLoading = true;
  if (slot.isReplayMode && slot.replayContextKey.length > 0) {
    slot.runJs(ScriptLoader.enableSnapshotReplayJS(slot.replayContextKey));
  } else if (slot.kind === 'search') {
    slot.runJs(ScriptLoader.disableSnapshotReplayJS());
  }
}

function handleWebPageEnd(slot: WebSlot, url: string): void {
  slot.currentUrl = url;
  slot.isLoading = false;
  DiagnosticsKit.shared().log('web', `didFinish kind=${slot.kind} url=${url.substring(0, 100)}`);

  // Safer injection fallback: evaluate bundle directly if adapter missing (checked via Promise result)
  try {
    slot.controller.runJavaScript('typeof window.__xdlBridgeSend === "function"').then((res: string) => {
      if (res === 'false' || res === '' || res === 'undefined') {
        slot.runJs(ScriptLoader.businessBundle());
      }
      slot.runJs('window.__xdlSetBottomInset && window.__xdlSetBottomInset(14, 0);');
      if (slot.isReplayMode && slot.replayContextKey.length > 0) {
        slot.runJs(ScriptLoader.enableSnapshotReplayJS(slot.replayContextKey));
      }
      if (slot.isManualRefreshing) {
        clearTimeout(slot.refreshTimeoutTimer);
        slot.refreshTimeoutTimer = -1;
        slot.isManualRefreshing = false;
        const path = TweetUrlNormalizer.extractPath(slot.currentUrl);
        if (path === '/home' || path === '/explore' || path.length === 0 || path === '/') {
          slot.runJs('window.scrollTo(0, 0);');
        }
      }
    }).catch(() => {});
  } catch (e) {}

  try { SessionManager.shared().noteAccountHandleFromUrl(url); } catch (e) {}
  if (slot.kind === 'home' || slot.kind === 'search') {
    SessionManager.shared().refreshFromWebCookies();
    slot.persistSessionState(SessionManager.shared().currentUserId);
  }
  const fn = WebRegistry.shared().onPageFinished;
  if (fn !== undefined) {
    fn(slot.slotKey, slot.kind, url);
  }
}

/**
 * Business Web host (Home/Search resident or P-07 notifications).
 * Only business pages receive the JS bridge and media/snapshot scripts.
 */
@Component
export struct BusinessWebHost {
  @Prop slotKey: string;
  @Prop kind: string = 'home';
  @Prop startUrl: string;
  @Prop contextKey: string = '';
  @Prop isActive: boolean = true;

  private slot: WebSlot = WebRegistry.shared().getOrCreate('default', 'home');
  private initialSrc: string = '';
  private startScript: string = '';

  aboutToAppear(): void {
    this.slot = WebRegistry.shared().getOrCreate(this.slotKey, this.kind);
    if (this.slot.contextKey.length === 0) this.slot.contextKey = this.contextKey;
    // Fixed immutable src per component mount: tab switches / parent re-renders NEVER cause loadUrl reload.
    this.initialSrc = this.slot.currentUrl.length > 0 ? this.slot.currentUrl : this.startUrl;
    const baseScript = ScriptLoader.businessBundle();
    this.startScript = baseScript + (this.slot.isReplayMode && this.slot.replayContextKey.length > 0
      ? '\n' + ScriptLoader.enableSnapshotReplayJS(this.slot.replayContextKey) : '');
  }

  build() {
    Web({ src: this.initialSrc, controller: this.slot.controller })
      .javaScriptAccess(true)
      .domStorageAccess(true)
      .mixedMode(MixedMode.None)
      .javaScriptOnDocumentStart([
        {
          script: this.startScript,
          scriptRules: ScriptLoader.trustedRules()
        }
      ])
      .javaScriptProxy({
        object: this.slot.proxy,
        name: AppConstants.bridgeHandlerName,
        methodList: ['postMessage', 'playerAction'],
        controller: this.slot.controller
      })
      .onLoadIntercept((event: OnLoadInterceptEvent) => {
        return handleWebLoadIntercept(this.slot, event);
      })
      .onWindowNew((event: OnWindowNewEvent) => {
        handleWebWindowNew(this.slot, event);
      })
      .onPageBegin((event: OnPageBeginEvent) => {
        handleWebPageBegin(this.slot, event.url);
      })
      .onPageEnd((event: OnPageEndEvent) => {
        handleWebPageEnd(this.slot, event.url);
      })
      .width('100%')
      .height('100%')
      .visibility(this.isActive ? Visibility.Visible : Visibility.Hidden)
  }
}

/** X owns the whole sign-in flow. Never inject the business bundle, including on page-end fallback. */
@Component
export struct LoginWebHost {
  @Prop slotKey: string;
  onLoginHint: (hint: string) => void = (_hint: string): void => {};
  private slot: WebSlot = new WebSlot('', 'login');

  aboutToAppear(): void {
    this.slot.slotKey = this.slotKey;
    WebRegistry.shared().slots.set(this.slotKey, this.slot);
  }

  build() {
    Web({ src: X_LOGIN_URL, controller: this.slot.controller })
      .javaScriptAccess(true)
      .domStorageAccess(true)
      .mixedMode(MixedMode.None)
      .onLoadIntercept((event: OnLoadInterceptEvent) => handleWebLoadIntercept(this.slot, event))
      .onWindowNew((event: OnWindowNewEvent) => handleWebWindowNew(this.slot, event))
      .onPageBegin((event: OnPageBeginEvent) => {
        this.slot.currentUrl = event.url;
        this.onLoginHint('');
      })
      .onErrorReceive((event: OnErrorReceiveEvent) => {
        if (event.request.isMainFrame()) this.onLoginHint('登录页加载失败，请检查网络后点「重新开始」。');
      })
      .onHttpErrorReceive((event: OnHttpErrorReceiveEvent) => {
        const status = event.response.getResponseCode();
        if (event.request.isMainFrame()) {
          this.onLoginHint('X 登录页暂时不可用，请稍后再试。');
        } else if (event.request.getRequestMethod() === 'POST' &&
          TweetUrlNormalizer.isTrustedXHost(TweetUrlNormalizer.extractHost(event.request.getRequestUrl()))) {
          if (status === 429) this.onLoginHint('X 提示请求过于频繁，请稍后再试。');
          else if (status >= 500) this.onLoginHint('X 暂时无法处理请求，请稍后再试。');
        }
      })
      .onPageEnd((event: OnPageEndEvent) => {
        this.slot.currentUrl = event.url;
        const finished = WebRegistry.shared().onPageFinished;
        if (finished !== undefined) finished(this.slotKey, 'login', event.url);
      })
      .width('100%')
      .height('100%')
  }
}

/**
 * P-08 external page container: STRICTLY NO javaScriptProxy, NO business scripts, isolated lifecycle.
 * Never navigates back to X via script injection.
 */
@Component
export struct ExternalWebHost {
  @Prop slotKey: string;
  @Prop startUrl: string;

  private slot: WebSlot = WebRegistry.shared().getOrCreate('ext_default', 'external');
  private initialSrc: string = '';

  aboutToAppear(): void {
    this.slot = WebRegistry.shared().getOrCreate(this.slotKey, 'external');
    this.initialSrc = this.slot.currentUrl.length > 0 ? this.slot.currentUrl : this.startUrl;
  }

  aboutToDisappear(): void {
    try {
      this.slot.controller.removeCache(true);
      this.slot.controller.clearHistory();
    } catch (e) {}
    WebRegistry.shared().remove(this.slotKey);
  }

  build() {
    Web({ src: this.initialSrc, controller: this.slot.controller })
      .javaScriptAccess(true)
      .domStorageAccess(true)
      .onLoadIntercept((event: OnLoadInterceptEvent) => {
        const url = event.data.getRequestUrl();
        if (!event.data.isMainFrame()) return false;
        const low = url.toLowerCase();
        if (low.startsWith('about:')) return false;
        if (low.startsWith('mailto:') || low.startsWith('tel:') || low.startsWith('sms:')) {
          const h = WebRegistry.shared().onExternalProtocol;
    if (h !== undefined) h(url);
          return true;
        }
        return false;
      })
      .onWindowNew((event: OnWindowNewEvent) => {
        if (event.targetUrl && event.targetUrl.length > 0) {
          emitExternalUrl(event.targetUrl);
        }
      })
      .onPageEnd((event: OnPageEndEvent) => {
        this.slot.currentUrl = event.url;
        this.slot.isLoading = false;
      })
      .width('100%')
      .height('100%')
  }
}
