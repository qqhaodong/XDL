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

export function isLoginLikeUrl(url: string): boolean {
  const low = url.toLowerCase();
  return low.indexOf('/i/flow/') >= 0 || low.indexOf('/i/jf/') >= 0 || low.indexOf('/login') >= 0 ||
    low.indexOf('mode=login') >= 0 || low.indexOf('/logout') >= 0 || low.indexOf('about:blank') >= 0;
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
  manualRefreshToken: number = 0;
  isReplayMode: boolean = false;
  replayContextKey: string = '';
  replayAnchorRestored: boolean = false;
  mergedReplayFirstBody: string = '';
  mergedReplayNextCursor: string = '';
  mergedReplayFetchedAt: number = 0;
  mergedReplayByteSize: number = 0;
  pendingColdReplaySpa: boolean = false;
  coldReplaySpaTarget: string = '';
  coldReplaySpaTimerIds: number[] = [];

  cancelColdReplaySpa(): void {
    this.pendingColdReplaySpa = false;
    for (let i = 0; i < this.coldReplaySpaTimerIds.length; i++) {
      clearTimeout(this.coldReplaySpaTimerIds[i]);
    }
    this.coldReplaySpaTimerIds = [];
  }

  runColdReplaySpaPush(): void {
    if (!this.pendingColdReplaySpa || this.coldReplaySpaTarget.length === 0) return;
    const ck = this.replayContextKey.split("'").join('');
    const target = this.coldReplaySpaTarget.split("'").join('');
    const js = `(function(){try{if(window.__XDL__&&window.__XDL__.setSnapshotReplay){window.__XDL__.setSnapshotReplay(true,'${ck}');}var u=new URL('${target}',location.origin);if(location.pathname!==u.pathname){history.pushState({},'',u.pathname+u.search);}window.dispatchEvent(new PopStateEvent('popstate',{state:{}}));}catch(e){}})();`;
    this.runJs(js);
  }

  scheduleColdReplaySpa(): void {
    this.cancelColdReplaySpaTimersOnly();
    const delays: number[] = [1200, 2600, 4200, 6500, 9000];
    for (let i = 0; i < delays.length; i++) {
      const id = setTimeout(() => {
        this.runColdReplaySpaPush();
      }, delays[i]);
      this.coldReplaySpaTimerIds.push(id);
    }
    // Hard fallback: never leave pendingColdReplaySpa stuck beyond 11.5s
    const doneId = setTimeout(() => {
      if (this.pendingColdReplaySpa) {
        this.finishOrReloadColdReplay('11.5s hard fallback', 11500);
      }
    }, 11500);
    this.coldReplaySpaTimerIds.push(doneId);
  }

  /**
   * Cold-replay stuck recovery: probe the LIVE document URL. If the SPA pushes all failed and the
   * shell is still at /notifications, hard-navigate (loadUrl) to the target so the user is NEVER
   * stranded on the bootstrap shell page; if the SPA already moved the document, just cancel.
   */
  finishOrReloadColdReplay(reason: string, probeDelayMs: number): void {
    const target = this.coldReplaySpaTarget.length > 0 ? this.coldReplaySpaTarget : AppConstants.homeRoot;
    try {
      this.controller.runJavaScript('location.pathname').then((pn: string) => {
        if (!this.pendingColdReplaySpa) return;
        if (pn.indexOf('/notifications') >= 0 || pn.length === 0) {
          DiagnosticsKit.shared().log('web', `冷启动快照壳页卡在/notifications（${reason}），硬导航到 ${target}`);
          this.navigateTo(target);
        } else {
          this.cancelColdReplaySpa();
          this.currentUrl = target;
        }
      }).catch(() => {
        if (this.pendingColdReplaySpa) {
          DiagnosticsKit.shared().log('web', `冷启动壳页探测失败（${reason}），硬导航到 ${target}`);
          this.navigateTo(target);
        }
      });
    } catch (e) {
      if (this.pendingColdReplaySpa) this.navigateTo(target);
    }
  }

  private cancelColdReplaySpaTimersOnly(): void {
    for (let i = 0; i < this.coldReplaySpaTimerIds.length; i++) {
      clearTimeout(this.coldReplaySpaTimerIds[i]);
    }
    this.coldReplaySpaTimerIds = [];
  }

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

  navigateTo(url: string): void {
    if (this.pendingColdReplaySpa) this.cancelColdReplaySpa();
    this.clearMergedReplayCache();
    this.initialLoaded = true;
    this.currentUrl = url;
    this.isLoading = true;
    try {
      this.controller.loadUrl(url);
    } catch (e) {
      this.initialLoaded = false;
    }
  }

  runJs(script: string): void {
    try {
      this.controller.runJavaScript(script).catch(() => {});
    } catch (e) {}
  }

  persistSessionState(ownerUserId: string): void {
    if (this.pendingColdReplaySpa) return; // Never persist transient bootstrap route as home lastUrl
    if (this.kind !== 'home' && this.kind !== 'search') return;
    // 读取数据库已有行，防止登录页 URL、详情页 contextKey、空锚点或锁滚动 0 值覆盖上次有效浏览位置
    let old: WebSessionStateRow | undefined = undefined;
    try {
      if (RdbDatabase.shared().isReady()) old = SessionStateStore.loadState(this.kind);
    } catch (e) {}

    let lastUrl = this.currentUrl;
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
    if (aid.length === 0 && old !== undefined && old.anchorTweetId.length > 0) {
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
  if (slot.pendingColdReplaySpa && url.indexOf('/notifications') >= 0) {
    // Bootstrap shell document: keep logical currentUrl as home root until SPA lands on /home
    slot.currentUrl = slot.coldReplaySpaTarget.length > 0 ? slot.coldReplaySpaTarget : 'https://x.com/home';
  } else {
    slot.currentUrl = url;
  }
  slot.isLoading = true;
  if (slot.isReplayMode && slot.replayContextKey.length > 0) {
    slot.runJs(ScriptLoader.enableSnapshotReplayJS(slot.replayContextKey));
  }
}

function handleWebPageEnd(slot: WebSlot, url: string): void {
  if (slot.pendingColdReplaySpa && url.indexOf('/notifications') >= 0) {
    slot.isLoading = false;
    slot.currentUrl = slot.coldReplaySpaTarget.length > 0 ? slot.coldReplaySpaTarget : 'https://x.com/home';
    // Ensure business scripts are installed on the bootstrap document (document-start script race fallback),
    // ONLY THEN enable snapshot replay and schedule SPA navigation so SPA inherits live __XDL__ hooks.
    try {
      slot.controller.runJavaScript('typeof window.__xdlBridgeSend === "function"').then((res: string) => {
        if (!slot.pendingColdReplaySpa) return;
        if (res === 'false' || res === '' || res === 'undefined') {
          slot.runJs(ScriptLoader.businessBundle());
        }
        if (slot.replayContextKey.length > 0) slot.runJs(ScriptLoader.enableSnapshotReplayJS(slot.replayContextKey));
        slot.scheduleColdReplaySpa();
      }).catch(() => {
        if (slot.pendingColdReplaySpa) slot.scheduleColdReplaySpa();
      });
    } catch (e) {
      slot.scheduleColdReplaySpa();
    }
    DiagnosticsKit.shared().log('web', `冷启动快照引导壳加载完成，补注入检查后准备SPA跳转 ck=${slot.replayContextKey}`);
    return;
  }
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
 * All non-external containers share identical origin/method/whitelist enforcement via XdlBridgeProxy.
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
    // When local cold-start replay is armed, boot on lightweight non-home shell (/notifications) so X's in-memory
    // query cache has NO HomeTimeline; then SPA-navigate to /home to make X fetch HomeTimeline via main-thread XHR,
    // which 40-snapshot-hook answers from the local snapshot with ZERO network HomeTimeline refresh.
    if (this.slot.pendingColdReplaySpa && this.kind === 'home') {
      this.initialSrc = 'https://x.com/notifications';
      this.slot.currentUrl = this.slot.coldReplaySpaTarget.length > 0 ? this.slot.coldReplaySpaTarget : this.startUrl;
    } else {
      this.initialSrc = this.slot.currentUrl.length > 0 ? this.slot.currentUrl : this.startUrl;
    }
    // Cold-start replay bootstrap appended AFTER 40-snapshot-hook.js defines setSnapshotReplay (before page scripts run)
    const baseScript = this.kind === 'login' ? ScriptLoader.loginOnlyBundle() : ScriptLoader.businessBundle();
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
