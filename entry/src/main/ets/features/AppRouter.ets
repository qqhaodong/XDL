import { common, Want } from '@kit.AbilityKit';
import { AppConstants } from '../core/AppConstants';
import {
  UnifiedMediaItem, DomMediaItem, ImageSequenceItem, DownloadTask, MediaKind, SourceKind, TaskStatus,
  ParseBundle, ParseError, VideoGroup, VideoVariant, isItemSelectable, itemDedupeKey,
  BridgeParams
} from '../core/Models';
import { TweetUrlNormalizer } from '../core/TweetUrlNormalizer';
import { RangeSupport } from '../core/RangeSupport';
import { SettingsStore } from '../persistence/SettingsStore';
import { RdbDatabase } from '../persistence/RdbDatabase';
import { DownloadDao, SessionStateStore, makeUuid } from '../persistence/DownloadDao';
import { SessionManager } from '../session/SessionManager';
import { SnapshotStore } from '../snapshot/SnapshotStore';
import { ParseEngine } from '../parse/ParseEngine';
import { MediaAssembler } from '../parse/MediaAssembler';
import { DownloadScheduler, isOnWiFiNow } from '../download/DownloadScheduler';
import { StorageExporter } from '../download/StorageExporter';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';
import { BridgeBus, BridgeDelegate } from '../web/BridgeGateway';
import { WebRegistry, WebSlot, isTimelineContextKey } from '../web/WebHost';
import { ScriptLoader } from '../web/ScriptLoader';
import { PlayerItem, PlayerSessionModel } from '../player/PlayerSessionModel';

export enum TabId {
  Home = 'home',
  Search = 'search',
  Downloads = 'downloads',
  Settings = 'settings'
}

export interface PushPageItem {
  id: string;
  kind: string; // 'notifications' | 'external' | 'settingsSub'
  url: string;
  settingsKey: string;
  title: string;
}

export interface LoginPresentationModel {
  id: string;
  targetKind: string; // 'homeTimeline' | 'explore' | 'notifications' | 'restoreURL'
  targetUrl: string;
  slotKey: string;
}

export interface MediaPickerDraftModel {
  id: string;
  tweetId: string;
  tweetUrl: string;
  items: UnifiedMediaItem[];
  domItems: DomMediaItem[];
  videoDomCount: number;
  originTab: string;
  checkedIds: string[];
}

export interface ConfirmRequestModel {
  id: string;
  title: string;
  message: string;
  confirmTitle: string;
  isDestructive: boolean;
  showsDeleteOriginalToggle: boolean;
  deleteOriginalChecked: boolean;
  onConfirm: (deleteOriginalChecked: boolean) => void;
}

export interface ImageViewerLaunchModel {
  items: ImageSequenceItem[];
  initialIndex: number;
  tweetId: string;
  tweetUrl: string;
}

interface AnchorCaptureShape {
  anchorTweetId?: string;
  anchorOffsetY?: number;
  scrollTop?: number;
  scrollLocked?: boolean;
  reusedLastGood?: boolean;
}

export class AppRouter implements BridgeDelegate {
  private static instance: AppRouter = new AppRouter();
  static shared(): AppRouter { return AppRouter.instance; }

  selectedTab: TabId = TabId.Home;
  pushStack: PushPageItem[] = [];
  mediaPickerDraft: MediaPickerDraftModel | undefined = undefined;
  activeConfirm: ConfirmRequestModel | undefined = undefined;
  activePlayerSession: PlayerSessionModel | undefined = undefined;
  imageViewer: ImageViewerLaunchModel | undefined = undefined;
  loginPresentation: LoginPresentationModel | undefined = undefined;

  toastText: string = '';
  toastActionTitle: string = '';
  toastAction: (() => void) | undefined = undefined;

  initialHomeUrl: string = AppConstants.homeRoot;
  initialSearchUrl: string = AppConstants.exploreRoot;
  homeResumeTip: string = '';
  searchResumeTip: string = '';
  engineSelfCheckText: string = '';
  engineSelfChecking: boolean = false;
  filesDir: string = '';

  private context: common.UIAbilityContext | undefined = undefined;
  private initialized: boolean = false;
  private initPromise: Promise<void> | undefined = undefined;
  private listeners: Array<() => void> = [];
  private loginPollTimer: number = -1;
  private toastTimer: number = -1;
  downloadHudVisible: boolean = false;
  downloadHudText: string = '';
  private downloadHudTimer: number = -1;
  private refreshTimeoutTimer: number = -1;
  private lastAnchorPersistMs: number = 0;
  private lastBackgroundCaptureMs: number = 0;

  subscribe(l: () => void): () => void {
    this.listeners.push(l);
    return (): void => { this.listeners = this.listeners.filter((x: () => void) => x !== l); };
  }

  notify(): void {
    for (let i = 0; i < this.listeners.length; i++) this.listeners[i]();
  }

  init(context: common.UIAbilityContext): Promise<void> {
    if (this.initPromise !== undefined) return this.initPromise;
    this.context = context;
    this.initPromise = this.doInit(context);
    return this.initPromise;
  }

  private async doInit(context: common.UIAbilityContext): Promise<void> {
    if (this.initialized) return;
    SettingsStore.shared().init(context);
    DiagnosticsKit.shared().initDir(context.filesDir);
    this.filesDir = context.filesDir;
    await RdbDatabase.shared().init(context);
    DownloadDao.shared().init(context);
    SessionManager.shared().init(context);
    SnapshotStore.shared().init(context);
    StorageExporter.shared().init(context);

    SessionManager.shared().restoreCookiesFromVaultIfNeeded();
    SessionManager.shared().onSessionCleared = () => {
      this.pushStack = [];
      this.dismissLoginInternal();
      this.mediaPickerDraft = undefined;
      const h = WebRegistry.shared().slots.get('home');
      if (h !== undefined) h.isReplayMode = false;
      const s = WebRegistry.shared().slots.get('search');
      if (s !== undefined) s.isReplayMode = false;
      this.initialHomeUrl = AppConstants.homeRoot;
      this.initialSearchUrl = AppConstants.exploreRoot;
      this.notify();
    };

    DownloadScheduler.shared().onToast = (msg: string) => { this.showToast(msg); };
    DownloadScheduler.shared().onTasksChangedForTweet = (ids: string[]) => { this.syncTweetQueueBadges(ids); };
    DownloadScheduler.shared().init();

    BridgeBus.shared().delegate = this;
    BridgeBus.shared().toastHandler = (msg: string) => { this.showToast(msg); };
    BridgeBus.shared().uiActionHandler = (action: string): string => {
      if (action === 'tab:home') { this.selectTab(TabId.Home); return 'tab=home'; }
      if (action === 'tab:search') { this.selectTab(TabId.Search); return 'tab=search'; }
      if (action === 'tab:downloads') { this.selectTab(TabId.Downloads); return 'tab=downloads'; }
      if (action === 'tab:settings') { this.selectTab(TabId.Settings); return 'tab=settings'; }
      if (action === 'dlseg:active') { this.selectTab(TabId.Downloads); SettingsStore.shared().setDownloadSegment('active'); return 'seg=active'; }
      if (action === 'dlseg:completed') { this.selectTab(TabId.Downloads); SettingsStore.shared().setDownloadSegment('completed'); return 'seg=completed'; }
      if (action === 'confirm:accept') {
        const c = this.activeConfirm;
        if (c !== undefined) {
          this.activeConfirm = undefined;
          this.notify();
          c.onConfirm(c.deleteOriginalChecked);
          return 'confirmed';
        }
        return 'no_confirm';
      }
      if (action === 'confirm:cancel') {
        if (this.activeConfirm !== undefined) {
          this.activeConfirm = undefined;
          this.notify();
          return 'cancelled';
        }
        return 'no_confirm';
      }
      return '';
    };
    WebRegistry.shared().onExternalUrl = (url: string) => { this.pushExternalPage(url); };
    WebRegistry.shared().onExternalProtocol = (url: string) => { this.handleExternalProtocol(url, 'web'); };
    WebRegistry.shared().onPageFinished = (slotKey: string, kind: string, url: string) => {
      if (kind === 'login') this.checkLoginCompletion();
    };

    SettingsStore.shared().subscribe(() => { this.notify(); });
    SessionManager.shared().subscribe(() => { this.notify(); });
    DownloadScheduler.shared().subscribe(() => { this.notify(); });

    // Cold start snapshot replay preparation (logged-in users with previous session state)
    if (SessionManager.shared().isLoggedIn) {
      this.prepareColdStartReplay('home', AppConstants.homeRoot, 'home:foryou');
      this.prepareColdStartReplay('search', AppConstants.exploreRoot, 'explore:default');
    }

    this.initialized = true;
    DiagnosticsKit.shared().log('app', 'HarmonyOS App 核心模块初始化完成（API 12 基线，内置解析引擎）');
    this.notify();
  }

  private prepareColdStartReplay(tabId: string, rootUrl: string, defaultContextKey: string): void {
    const saved = SessionStateStore.loadState(tabId);
    if (saved === undefined) return;
    const curOwner = SessionManager.shared().currentUserId;
    if (saved.ownerUserId.length > 0 && curOwner.length > 0 && saved.ownerUserId !== curOwner) return; // Never cross-account replay
    if (saved.lastUrl.length === 0) return;

    const slot = WebRegistry.shared().getOrCreate(tabId, tabId);
    let cleanCtx = saved.snapshotContextKey.length > 0 ? saved.snapshotContextKey : defaultContextKey;
    if (cleanCtx.indexOf('detail:') === 0 || cleanCtx === 'notifications') cleanCtx = defaultContextKey;
    slot.contextKey = cleanCtx;
    slot.replayContextKey = cleanCtx;
    slot.isReplayMode = true;
    slot.replayAnchorRestored = false;
    slot.clearMergedReplayCache();
    slot.anchorTweetId = saved.anchorTweetId;
    slot.anchorOffsetY = saved.anchorOffsetY;
    slot.scrollTop = saved.scrollTop;
    // Arm SPA cold-start replay only for home when a first-page HomeTimeline snapshot actually exists in DB.
    if (tabId === 'home') {
      try {
        const hit = SnapshotStore.shared().lookup(cleanCtx, 'HomeTimeline', '{}', '').hit;
        if (hit) {
          slot.pendingColdReplaySpa = true;
          slot.coldReplaySpaTarget = rootUrl;
        }
      } catch (e) {}
    }
    if (tabId === 'home') this.homeResumeTip = '已为你开启本地浏览快照加速，首屏可即时恢复';
    else this.searchResumeTip = '已为你开启本地浏览快照加速，首屏可即时恢复';

    // Fallback anchor restore after anchorRestoreTimeoutMs if markFirstScreenReady does not arrive
    setTimeout(() => {
      if (slot.pendingColdReplaySpa) {
        slot.cancelColdReplaySpa();
        slot.currentUrl = rootUrl;
      }
      if (slot.isReplayMode && !slot.replayAnchorRestored) {
        this.restoreAnchorInSlot(slot);
      }
    }, AppConstants.anchorRestoreTimeoutMs + 500);
  }

  // === Toast ===

  showToast(text: string, actionTitle?: string, action?: () => void): void {
    if (this.toastTimer !== -1) { clearTimeout(this.toastTimer); this.toastTimer = -1; }
    this.toastText = text;
    this.toastActionTitle = actionTitle ?? '';
    this.toastAction = action;
    this.notify();
    this.toastTimer = setTimeout(() => {
      this.dismissToast();
    }, action !== undefined ? 4500 : 2800);
  }

  dismissToast(): void {
    if (this.toastTimer !== -1) { clearTimeout(this.toastTimer); this.toastTimer = -1; }
    this.toastText = '';
    this.toastActionTitle = '';
    this.toastAction = undefined;
    this.notify();
  }

  showDownloadHud(text: string): void {
    if (this.downloadHudTimer !== -1) { clearTimeout(this.downloadHudTimer); this.downloadHudTimer = -1; }
    this.downloadHudText = text;
    this.downloadHudVisible = true;
    this.notify();
    // Hard safety cap: HUD ALWAYS disappears on timeout (12s max) and never eats touches.
    this.downloadHudTimer = setTimeout(() => {
      this.downloadHudTimer = -1;
      this.downloadHudVisible = false;
      this.setTweetParsingBadge('', false);
      DiagnosticsKit.shared().log('download', '下载HUD达到超时上限自动消失并解锁按钮');
      this.notify();
    }, 12000);
  }

  hideDownloadHud(): void {
    if (this.downloadHudTimer !== -1) { clearTimeout(this.downloadHudTimer); this.downloadHudTimer = -1; }
    this.downloadHudVisible = false;
    this.notify();
  }

  jumpToDownloads(): void {
    this.selectedTab = TabId.Downloads;
    SettingsStore.shared().setDownloadSegment('active');
    this.notify();
  }

  jumpToCompleted(): void {
    this.selectedTab = TabId.Downloads;
    SettingsStore.shared().setDownloadSegment('completed');
    this.notify();
  }

  // === Tab & Login ===

  selectTab(tab: TabId): void {
    if (tab === TabId.Home || tab === TabId.Search) {
      if (!SessionManager.shared().isLoggedIn) {
        this.selectedTab = tab;
        this.requestLogin(tab === TabId.Home ? 'homeTimeline' : 'explore');
        this.notify();
        return;
      }
    }
    if (tab === TabId.Downloads) {
      try { DownloadScheduler.shared().refreshFromDB(); } catch (e) {}
    }
    this.selectedTab = tab;
    this.notify();
  }

  openNotificationsEntry(): void {
    if (SessionManager.shared().isLoggedIn) {
      this.pushNotificationsPage();
    } else {
      this.requestLogin('notifications');
    }
    this.notify();
  }

  pushNotificationsPage(): void {
    const page: PushPageItem = {
      id: 'push:notifications', kind: 'notifications', url: AppConstants.notificationsUrl,
      settingsKey: '', title: '通知'
    };
    this.pushStack.push(page);
    this.notify();
  }

  pushExternalPage(urlString: string): void {
    const low = urlString.trim().toLowerCase();
    if (!low.startsWith('https://') && !low.startsWith('http://')) {
      this.showToast('链接地址无效');
      return;
    }
    const page: PushPageItem = {
      id: `push:external:${makeUuid()}`, kind: 'external', url: urlString,
      settingsKey: '', title: TweetUrlNormalizer.extractHost(urlString)
    };
    this.pushStack.push(page);
    this.notify();
  }

  pushSettingsSub(key: string): void {
    let title = key;
    switch (key) {
      case 'quality': title = '默认下载清晰度'; break;
      case 'concurrency': title = '同时下载任务数'; break;
      case 'licenses': title = '开源许可证'; break;
      case 'legal': title = '使用与版权说明'; break;
      case 'renew': title = '侧载与调试签名说明'; break;
      case 'developer': title = '开发者设置'; break;
      case 'storageDetail': title = '存储占用明细'; break;
      default:
        if (key.startsWith('licenseText:')) title = '许可证全文';
    }
    const page: PushPageItem = {
      id: `push:settings:${key}:${makeUuid()}`, kind: 'settingsSub', url: '',
      settingsKey: key, title: title
    };
    this.pushStack.push(page);
    this.notify();
  }

  popTopPushPage(): void {
    if (this.pushStack.length === 0) return;
    const top = this.pushStack.pop();
    if (top !== undefined && (top.kind === 'notifications' || top.kind === 'external')) {
      // Slot cleanup handled when component unmounts (notifications slot removed explicitly here too)
      if (top.kind === 'notifications') WebRegistry.shared().remove(top.id);
    }
    this.notify();
  }

  requestLogin(targetKind: string, customUrl?: string): void {
    this.dismissLoginInternal();
    let targetUrl = customUrl ?? '';
    if (targetUrl.length === 0) {
      switch (targetKind) {
        case 'explore': targetUrl = AppConstants.exploreRoot; break;
        case 'notifications': targetUrl = AppConstants.notificationsUrl; break;
        default: targetUrl = AppConstants.homeRoot; break;
      }
    }
    const lp: LoginPresentationModel = {
      id: makeUuid(),
      targetKind: targetKind,
      targetUrl: targetUrl,
      slotKey: `login_${makeUuid()}`
    };
    this.loginPresentation = lp;
    this.loginPollTimer = setInterval(() => {
      this.checkLoginCompletion();
    }, 1200);
    this.showToast('请在官方网页完成登录，原生不会读取密码');
    this.notify();
  }

  private dismissLoginInternal(): void {
    if (this.loginPollTimer !== -1) { clearInterval(this.loginPollTimer); this.loginPollTimer = -1; }
    if (this.loginPresentation !== undefined) {
      WebRegistry.shared().remove(this.loginPresentation.slotKey);
    }
    this.loginPresentation = undefined;
  }

  cancelLogin(): void {
    this.dismissLoginInternal();
    this.showToast('已取消登录');
    this.notify();
  }

  checkLoginCompletion(): void {
    const lp = this.loginPresentation;
    if (lp === undefined) return;
    SessionManager.shared().refreshFromWebCookies();
    if (!SessionManager.shared().isLoggedIn) return;

    const slot = WebRegistry.shared().slots.get(lp.slotKey);
    const curUrl = slot !== undefined ? slot.currentUrl : lp.targetUrl;
    const path = TweetUrlNormalizer.extractPath(curUrl);
    if (path.indexOf('/i/flow/login') >= 0 || path.indexOf('/i/flow/signup') >= 0 || path.indexOf('/i/jf') === 0 || (path.indexOf('/onboarding') >= 0 && curUrl.indexOf('mode=login') >= 0)) return;

    // Login succeeded
    SessionManager.shared().refreshFromWebCookies();
    const targetKind = lp.targetKind;
    this.dismissLoginInternal();
    this.showToast('登录成功');

    switch (targetKind) {
      case 'homeTimeline':
        this.selectedTab = TabId.Home;
        this.navigateResidentToRootIfNeeded('home', AppConstants.homeRoot);
        break;
      case 'explore':
        this.selectedTab = TabId.Search;
        this.navigateResidentToRootIfNeeded('search', AppConstants.exploreRoot);
        break;
      case 'notifications':
        this.selectedTab = TabId.Settings;
        this.pushNotificationsPage();
        break;
      case 'restoreURL': {
        const isSearch = TweetUrlNormalizer.extractPath(lp.targetUrl).indexOf('/explore') === 0;
        this.selectedTab = isSearch ? TabId.Search : TabId.Home;
        const slotKey = isSearch ? 'search' : 'home';
        const s = WebRegistry.shared().getOrCreate(slotKey, slotKey);
        s.navigateTo(lp.targetUrl);
        break;
      }
      default:
        this.selectedTab = TabId.Home;
        this.navigateResidentToRootIfNeeded('home', AppConstants.homeRoot);
    }
    this.notify();
  }

  private navigateResidentToRootIfNeeded(kind: string, rootUrl: string): void {
    const s = WebRegistry.shared().getOrCreate(kind, kind);
    s.isReplayMode = false;
    const path = TweetUrlNormalizer.extractPath(s.currentUrl);
    if (s.currentUrl.length === 0 || path.indexOf('login') >= 0 || path.indexOf('/i/flow') >= 0) {
      s.navigateTo(rootUrl);
    }
  }

  /** Mid-session session loss recovery: remember current business URL and re-login to it. */
  requestReLoginForCurrent(): void {
    const tab = this.selectedTab === TabId.Search ? 'search' : 'home';
    const slot = WebRegistry.shared().slots.get(tab);
    const curUrl = slot !== undefined && slot.currentUrl.length > 0 ? slot.currentUrl : (tab === 'search' ? AppConstants.exploreRoot : AppConstants.homeRoot);
    this.requestLogin('restoreURL', curUrl);
  }

  // === Unified Back State Machine (PRD §2.3 / O6 / §3.3) ===

  handleBack(): boolean {
    if (this.activeConfirm !== undefined) {
      this.activeConfirm = undefined;
      this.notify();
      return true;
    }
    if (this.mediaPickerDraft !== undefined) {
      this.mediaPickerDraft = undefined;
      this.notify();
      return true;
    }
    if (this.activePlayerSession !== undefined) {
      this.activePlayerSession.closeOnce();
      return true;
    }
    if (this.imageViewer !== undefined) {
      this.imageViewer = undefined;
      this.notify();
      return true;
    }
    if (this.loginPresentation !== undefined) {
      this.showConfirm(
        '取消登录？',
        '取消后需要登录的功能将暂时不可用，可稍后从设置或页面重新登录。',
        '确认取消登录',
        true,
        false,
        (_d: boolean) => { this.cancelLogin(); }
      );
      return true;
    }
    if (this.pushStack.length > 0) {
      const top = this.pushStack[this.pushStack.length - 1];
      if (top.kind === 'notifications') {
        const slot = WebRegistry.shared().slots.get(top.id);
        if (slot !== undefined) {
          const p = TweetUrlNormalizer.extractPath(slot.currentUrl);
          if (p !== '/notifications' && slot.controller.accessBackward()) {
            slot.controller.backward(); // Back inside notifications sub-route first (§3.3)
            return true;
          }
        }
      }
      this.popTopPushPage();
      return true;
    }
    if (this.selectedTab === TabId.Home || this.selectedTab === TabId.Search) {
      const slot = WebRegistry.shared().slots.get(this.selectedTab);
      if (slot !== undefined) {
        const path = TweetUrlNormalizer.extractPath(slot.currentUrl);
        const rootPath = this.selectedTab === TabId.Home ? '/home' : '/explore';
        if (path !== rootPath && path.length > 0 && slot.controller.accessBackward()) {
          slot.controller.backward(); // NEVER reload / NEVER loadUrl(root)!
          return true;
        }
      }
    }
    if (this.selectedTab !== TabId.Home) {
      this.selectedTab = TabId.Home;
      this.notify();
      return true;
    }
    return true; // At home root: keep app alive (never accidental close on browser back)
  }

  // === Manual Refresh (AC-17 / AC-32) ===

  manualRefreshBusiness(tabKey: string): void {
    const slotKey = tabKey === 'search' ? 'search' : 'home';
    const slot = WebRegistry.shared().slots.get(slotKey);
    if (slot === undefined) {
      this.showToast('页面尚未就绪');
      return;
    }
    if (slot.isManualRefreshing) return;
    slot.isManualRefreshing = true;
    slot.isReplayMode = false;
    slot.clearMergedReplayCache();
    const wasColdSpa = slot.pendingColdReplaySpa;
    slot.cancelColdReplaySpa();
    SnapshotStore.shared().clearProtectedLocks();
    if (slotKey === 'home') this.homeResumeTip = '';
    else this.searchResumeTip = '';

    slot.runJs(ScriptLoader.disableSnapshotReplayJS());
    slot.runJs(ScriptLoader.captureAnchorJS);
    try {
      if (wasColdSpa) slot.navigateTo(slot.coldReplaySpaTarget.length > 0 ? slot.coldReplaySpaTarget : AppConstants.homeRoot);
      else slot.controller.refresh();
    } catch (e) {}

    const token = Date.now();
    slot.manualRefreshToken = token;
    if (this.refreshTimeoutTimer !== -1) clearTimeout(this.refreshTimeoutTimer);
    this.refreshTimeoutTimer = setTimeout(() => {
      if (slot.isManualRefreshing && slot.manualRefreshToken === token) {
        slot.isManualRefreshing = false;
        this.showToast('刷新超时，已保留当前浏览内容');
        this.notify();
      }
    }, AppConstants.manualRefreshTimeoutMs);
    this.showToast('正在刷新…');
    this.notify();
  }

  manualRefreshAuxiliary(slotId: string): void {
    const slot = WebRegistry.shared().slots.get(slotId);
    if (slot !== undefined) {
      try { slot.controller.refresh(); } catch (e) {}
      this.showToast('正在刷新…');
    }
  }

  // === Confirm dialog helper ===

  showConfirm(
    title: string, message: string, confirmTitle: string, isDestructive: boolean,
    showsToggle: boolean, onConfirm: (checked: boolean) => void
  ): void {
    const c: ConfirmRequestModel = {
      id: makeUuid(),
      title: title,
      message: message,
      confirmTitle: confirmTitle,
      isDestructive: isDestructive,
      showsDeleteOriginalToggle: showsToggle,
      deleteOriginalChecked: true,
      onConfirm: onConfirm
    };
    this.activeConfirm = c;
    this.notify();
  }

  requestLogoutConfirm(switchAccount: boolean): void {
    this.showConfirm(
      switchAccount ? '退出并切换账号？' : '确认退出登录？',
      '退出将清除本机 X 登录 Cookie 与浏览快照（防止串号看到上一账号内容）。已下载的文件和下载记录会完整保留。',
      switchAccount ? '退出并去登录' : '退出登录',
      true,
      false,
      (_d: boolean) => {
        SessionManager.shared().performLogoutCleanup(() => {
          SnapshotStore.shared().clearAllSnapshots();
        });
        this.showToast('已退出登录');
        if (switchAccount) this.requestLogin('homeTimeline');
      }
    );
  }

  requestClearSnapshotsConfirm(): void {
    this.showConfirm(
      '清理浏览快照？',
      '清理后，冷启动将无法恢复旧时间线快照，下次打开会正常联网加载。不会影响当前页面、下载任务和已下载文件。',
      '确认清理',
      true,
      false,
      (_d: boolean) => {
        SnapshotStore.shared().clearAllSnapshots();
        this.showToast('浏览快照已清理');
      }
    );
  }

  runEngineSelfCheck(): void {
    if (this.engineSelfChecking) return;
    this.engineSelfChecking = true;
    this.engineSelfCheckText = '正在自检内置解析引擎…';
    this.notify();
    ParseEngine.shared().selfCheck().then((r) => {
      this.engineSelfChecking = false;
      this.engineSelfCheckText = r.message;
      this.notify();
    }).catch(() => {
      this.engineSelfChecking = false;
      this.engineSelfCheckText = '自检失败：未知错误';
      this.notify();
    });
  }

  // === Media selection M-01 ===

  private setTweetParsingBadge(tweetId: string, parsing: boolean): void {
    const idEsc = tweetId.replace(/[^0-9]/g, '');
    const js = `(function(){var bs=document.querySelectorAll('[data-xdl-injected="1"]');for(var i=0;i<bs.length;i++){var b=bs[i];if(!${parsing ? 'true' : 'false'}){if(b.dataset.xdlParsing==='1'){b.dataset.xdlParsing='0';b.dataset.xdlParseStart='0';b.style.opacity='1';}continue;}var cur=null;try{var art=b.closest('article');if(art&&window.__XDL__&&window.__XDL__.extractOwnStatusUrl){var ex=window.__XDL__.extractOwnStatusUrl(art);cur=ex?ex.tweetId:null;}}catch(e){}if(b.dataset.xdlTweetId==='${idEsc}'||cur==='${idEsc}'){b.dataset.xdlTweetId='${idEsc}';b.dataset.xdlParsing='1';b.dataset.xdlParseStart=String(Date.now());b.style.opacity='0.55';}}})();`;
    const slots = WebRegistry.shared().businessSlots();
    for (let i = 0; i < slots.length; i++) slots[i].runJs(js);
  }

  syncTweetQueueBadges(tweetIds: string[]): void {
    const nonCompleted = DownloadDao.shared().nonCompletedTweetIds();
    const limit = Math.min(64, tweetIds.length);
    for (let i = 0; i < limit; i++) {
      const tid = tweetIds[i].replace(/[^0-9]/g, '');
      if (tid.length === 0) continue;
      const has = nonCompleted.indexOf(tid) >= 0;
      const js = `window.__xdlSetTweetQueueBadge && window.__xdlSetTweetQueueBadge('${tid}', ${has ? 'true' : 'false'});`;
      const slots = WebRegistry.shared().businessSlots();
      for (let j = 0; j < slots.length; j++) slots[j].runJs(js);
    }
  }

  isReady(): boolean {
    return this.initialized;
  }

  toggleDraftItem(itemId: string): void {
    const draft = this.mediaPickerDraft;
    if (draft === undefined) return;
    let target: UnifiedMediaItem | undefined = undefined;
    for (let i = 0; i < draft.items.length; i++) {
      if (draft.items[i].id === itemId) { target = draft.items[i]; break; }
    }
    if (target === undefined || !isItemSelectable(target)) return;
    if (draft.checkedIds.indexOf(itemId) >= 0) {
      draft.checkedIds = draft.checkedIds.filter((id: string) => id !== itemId);
    } else {
      draft.checkedIds = draft.checkedIds.concat([itemId]);
    }
    this.mediaPickerDraft = this.cloneDraftWithItems(draft, draft.items.slice());
    this.notify();
  }

  toggleDraftSelectAll(): void {
    const draft = this.mediaPickerDraft;
    if (draft === undefined) return;
    const selectable: string[] = [];
    for (let i = 0; i < draft.items.length; i++) {
      if (isItemSelectable(draft.items[i])) selectable.push(draft.items[i].id);
    }
    let allChecked = selectable.length > 0;
    for (let i = 0; i < selectable.length; i++) {
      if (draft.checkedIds.indexOf(selectable[i]) < 0) { allChecked = false; break; }
    }
    draft.checkedIds = allChecked ? [] : selectable;
    this.mediaPickerDraft = this.cloneDraftWithItems(draft, draft.items.slice());
    this.notify();
  }

  confirmMediaPicker(): void {
    const draft = this.mediaPickerDraft;
    if (draft === undefined) return;
    const selected: UnifiedMediaItem[] = [];
    for (let i = 0; i < draft.items.length; i++) {
      const it = draft.items[i];
      if (draft.checkedIds.indexOf(it.id) >= 0 && isItemSelectable(it)) selected.push(it);
    }
    if (selected.length === 0) return;
    this.mediaPickerDraft = undefined;
    this.showDownloadHud('正在加入下载队列…');
    DownloadScheduler.shared().enqueueItems(selected, false).then((r) => {
      this.hideDownloadHud();
      if (r.addedTasks.length === 0) {
        this.showToast('所选媒体已在下载队列中', '去查看', () => { this.jumpToDownloads(); });
      } else if (r.autoDownloadApplied) {
        this.showToast(`已添加 ${r.addedTasks.length} 个下载任务`, '查看', () => { this.jumpToDownloads(); });
      } else {
        this.showToast('已加入队列（暂停中），可在下载页手动开始', '去下载', () => { this.jumpToDownloads(); });
      }
      this.notify();
    }).catch((e: Error) => {
      DiagnosticsKit.shared().log('download', `多选入队失败: ${e instanceof Error ? e.message : String(e)}`);
      this.hideDownloadHud();
      this.showToast('加入下载队列失败，请重试');
      this.notify();
    });
    this.notify();
  }

  retryFailedPickerItem(itemId: string): void {
    const draft = this.mediaPickerDraft;
    if (draft === undefined) return;
    const draftId = draft.id;
    let idx = -1;
    for (let i = 0; i < draft.items.length; i++) {
      if (draft.items[i].id === itemId) { idx = i; break; }
    }
    if (idx < 0) return;
    const target = draft.items[idx];
    const targetVI = target.videoIndex ?? 1;
    target.qualityLabel = '重试解析中…';
    target.errorMessage = '';
    this.mediaPickerDraft = this.cloneDraftWithItems(draft, draft.items.slice());
    this.notify();

    ParseEngine.shared().parse(draft.tweetUrl, true).then((bundle) => {
      const cur = this.mediaPickerDraft;
      if (cur === undefined || cur.id !== draftId) return;
      const pos = cur.items.findIndex((it: UnifiedMediaItem) => it.id === itemId);
      if (pos < 0) return;
      const group = bundle.groupFor(targetVI) ?? (bundle.groups.length > 0 ? bundle.groups[0] : undefined);
      const chosen = group !== undefined ? group.variantForQuality(SettingsStore.shared().settings.defaultQuality) : undefined;
      if (group === undefined || chosen === undefined) {
        cur.items[pos].qualityLabel = '解析失败';
        cur.items[pos].errorMessage = '重试后该视频分组仍无可用片源';
        this.mediaPickerDraft = this.cloneDraftWithItems(cur, cur.items.slice());
        this.showToast('重试后仍未找到该视频片源');
        return;
      }
      const activeKeys = DownloadDao.shared().activeDedupeKeys();
      const doneKeys = DownloadDao.shared().downloadedDedupeKeys();
      const kind = target.kind === MediaKind.Gif ? MediaKind.Gif : MediaKind.Video;
      const poster = (group.thumbnail !== undefined && group.thumbnail.length > 0) ? group.thumbnail : target.thumbRemoteUrl;
      const repl: UnifiedMediaItem = {
        id: target.id, // Reuse slot id for 1:1 replacement in place
        tweetId: cur.tweetId,
        tweetUrl: cur.tweetUrl,
        kind: kind,
        videoIndex: targetVI,
        imageIndex: undefined,
        imageMediaKey: undefined,
        mediaOrder: target.mediaOrder,
        quality: chosen.quality,
        qualityLabel: VideoGroup.variantQualityDisplay(chosen),
        format: 'mp4',
        width: chosen.width ?? target.width,
        height: chosen.height ?? target.height,
        remoteUrl: chosen.url,
        thumbRemoteUrl: poster,
        previewUrl: poster,
        urlLarge: undefined,
        sourceKind: target.sourceKind,
        originTab: cur.originTab,
        isFailed: false,
        errorMessage: '',
        inActiveQueue: false,
        downloadedBefore: false,
        defaultChecked: true
      };
      const dk = itemDedupeKey(repl);
      repl.inActiveQueue = activeKeys.has(dk);
      repl.downloadedBefore = doneKeys.has(dk);
      repl.defaultChecked = isItemSelectable(repl);
      cur.items[pos] = repl;
      cur.checkedIds = cur.checkedIds.filter((cid: string) => cid !== target.id);
      if (isItemSelectable(repl)) cur.checkedIds.push(target.id);
      this.mediaPickerDraft = this.cloneDraftWithItems(cur, cur.items.slice());
      this.showToast('视频解析成功，已自动勾选');
      this.notify();
    }).catch((e: Error) => {
      const cur = this.mediaPickerDraft;
      if (cur === undefined || cur.id !== draftId) return;
      const pos = cur.items.findIndex((it: UnifiedMediaItem) => it.id === itemId);
      if (pos < 0) return;
      const msg = e instanceof ParseError ? e.message : '网络异常';
      cur.items[pos].qualityLabel = '解析失败';
      cur.items[pos].errorMessage = msg;
      this.mediaPickerDraft = this.cloneDraftWithItems(cur, cur.items.slice());
      this.showToast(`重试仍失败：${msg}`);
    });
  }

  private cloneDraftWithItems(d: MediaPickerDraftModel, items: UnifiedMediaItem[]): MediaPickerDraftModel {
    return {
      id: d.id, tweetId: d.tweetId, tweetUrl: d.tweetUrl,
      items: items, domItems: d.domItems, videoDomCount: d.videoDomCount,
      originTab: d.originTab, checkedIds: d.checkedIds.slice()
    };
  }

  // === Player & Viewer ===

  openPlayer(items: PlayerItem[], initialVideoIndex: number): void {
    // Never replace an active PlayerSessionModel under a mounted PlayerPage (would orphan callbacks & break close)
    if (this.activePlayerSession !== undefined) {
      DiagnosticsKit.shared().log('player', '已有播放器会话在显示，忽略重复 openPlayer');
      return;
    }
    DiagnosticsKit.shared().log('player', `openPlayer 拉起原生播放器 items=${items.length} initIdx=${initialVideoIndex}`);
    const session = new PlayerSessionModel(items, initialVideoIndex);
    this.activePlayerSession = session;
    this.notify();

    // Background enrich multi-video sequence via single-flight ParseEngine (never blocks current playback)
    const first = items.length > 0 ? items[0] : undefined;
    if (first !== undefined && first.tweetUrl.length > 0 && !items.every((it: PlayerItem) => it.isLocalSource())) {
      const sid = session.sessionId;
      ParseEngine.shared().parse(first.tweetUrl, false).then((bundle) => {
        if (session.isClosing || this.activePlayerSession === undefined || this.activePlayerSession.sessionId !== sid) return;
        this.enrichPlayerSessionItems(session, bundle, first.originTab);
      }).catch(() => {});
    }
  }

  private enrichPlayerSessionItems(session: PlayerSessionModel, bundle: ParseBundle, originTab: string): void {
    if (bundle.groups.length <= 1) return;
    const curItem = session.currentItem();
    const curVI = curItem !== undefined ? curItem.videoIndex : (session.index + 1);
    const defaultQ = SettingsStore.shared().settings.defaultQuality;
    const allTasks = DownloadDao.shared().fetchAll();
    const newItems: PlayerItem[] = [];

    for (let i = 0; i < bundle.groups.length; i++) {
      const g = bundle.groups[i];
      const chosen = g.variantForQuality(defaultQ) ?? g.best();
      if (chosen === undefined) continue;
      let existing: PlayerItem | undefined = undefined;
      let localTask: DownloadTask | undefined = undefined;
      for (let j = 0; j < session.items.length; j++) {
        if (session.items[j].videoIndex === g.mediaIndex) existing = session.items[j];
      }
      for (let j = 0; j < allTasks.length; j++) {
        const t = allTasks[j];
        if (t.isCompleted() && t.tweetId === bundle.tweetId && t.videoIndex === g.mediaIndex && taskIsVideo(t.kind)) {
          localTask = t; break;
        }
      }
      const w = chosen.width ?? (existing !== undefined ? existing.width : 0);
      const h = chosen.height ?? (existing !== undefined ? existing.height : 0);
      const poster = existing !== undefined && existing.posterUrl !== undefined ? existing.posterUrl : g.thumbnail;
      const direct = existing !== undefined && existing.directCdnUrl !== undefined ? existing.directCdnUrl : chosen.url;
      newItems.push(new PlayerItem(
        existing !== undefined ? existing.id : makeUuid(),
        `视频 ${g.mediaIndex}`,
        g.mediaIndex, w, h, poster, localTask, undefined, direct, chosen.quality,
        bundle.tweetId, bundle.tweetUrl, originTab
      ));
    }
    if (newItems.length <= 1) return;
    session.items = newItems;
    for (let i = 0; i < newItems.length; i++) {
      if (newItems[i].videoIndex === curVI) {
        // Only update index pointer if user hasn't manually switched mid-load
        if (session.index < session.items.length && session.items[session.index].videoIndex !== curVI) {
          session.index = i;
        }
        break;
      }
    }
    session.notifyState();
  }

  closePlayerOverlay(): void {
    this.activePlayerSession = undefined;
    // Ensure native player active flag cleared without resuming web videos
    const slots = WebRegistry.shared().allTrustedSlots();
    for (let i = 0; i < slots.length; i++) {
      slots[i].runJs('window.__xdlNativePlayerActive = false;');
    }
    this.notify();
  }

  openImageViewer(items: ImageSequenceItem[], initialIndex: number, tweetId: string, tweetUrl: string): void {
    if (items.length === 0) return;
    const clamped = Math.max(0, Math.min(items.length - 1, initialIndex));
    const m: ImageViewerLaunchModel = {
      items: items, initialIndex: clamped, tweetId: tweetId, tweetUrl: tweetUrl
    };
    this.imageViewer = m;
    this.notify();
  }

  closeImageViewer(): void {
    this.imageViewer = undefined;
    this.notify();
  }

  openCompletedTask(task: DownloadTask): void {
    const localUri = StorageExporter.shared().playableUri(task);
    if (task.kind === MediaKind.Image) {
      const seq: ImageSequenceItem = {
        urlOrig: task.remoteUrl,
        urlLarge: task.remoteUrl,
        previewUrl: task.thumbRemoteUrl ?? task.remoteUrl,
        imageMediaKey: task.imageMediaKey ?? '',
        imageIndex: task.videoIndex !== undefined ? task.videoIndex : 1,
        mediaOrder: task.mediaOrder,
        localUri: localUri
      };
      this.openImageViewer([seq], 0, task.tweetId, task.tweetUrl);
      return;
    }
    const item = new PlayerItem(
      task.id,
      task.kind === MediaKind.Gif ? '动图' : '推文视频',
      task.videoIndex ?? 1,
      task.width ?? 0,
      task.height ?? 0,
      task.thumbRemoteUrl,
      task,
      localUri,
      undefined,
      task.quality,
      task.tweetId,
      task.tweetUrl,
      task.originTab
    );
    this.openPlayer([item], item.videoIndex);
  }

  enqueueViewerOriginal(item: UnifiedMediaItem): void {
    DownloadScheduler.shared().enqueueItems([item], false).then((r) => {
      if (r.addedTasks.length === 0) {
        this.showToast('该原图已在下载队列中', '去查看', () => { this.jumpToDownloads(); });
      } else if (r.autoDownloadApplied) {
        this.showToast('已开始下载当前原图', '查看', () => { this.jumpToDownloads(); });
      } else {
        this.showToast('已加入队列（暂停中）', '去下载', () => { this.jumpToDownloads(); });
      }
    });
  }

  // === BridgeDelegate implementation ===

  private async exportPendingAuthForTweet(ids: string[], tweetId: string): Promise<void> {
    this.showDownloadHud('正在导出到设备…');
    this.setTweetParsingBadge(tweetId, true);
    let okCount = 0;
    for (let i = 0; i < ids.length; i++) {
      try {
        const ok = await DownloadScheduler.shared().authorizeAndSave(ids[i]);
        if (ok) okCount++;
      } catch (e) {}
    }
    this.hideDownloadHud();
    this.setTweetParsingBadge(tweetId, false);
    if (okCount > 0) {
      this.showToast(`已导出 ${okCount} 个文件到设备`, '去查看', () => { this.jumpToDownloads(); });
    } else {
      this.showToast('需授权保存目录：请在下载卡片点「保存到设备」选择目录', '去下载', () => { this.jumpToDownloads(); });
    }
  }

  handleDownloadTapped(p: BridgeParams, sourceKind: string, skipDoneConfirm: boolean = false): void {
    const tweetId = p.tweetId ?? '';
    let tweetUrl = p.tweetUrl ?? '';
    try { if (tweetUrl.length > 0) tweetUrl = TweetUrlNormalizer.normalize(tweetUrl)[0]; } catch (e) {}
    if (tweetUrl.length === 0 && tweetId.length > 0) tweetUrl = `https://x.com/i/status/${tweetId}`;
    const videoDomCount = p.videoDomCount ?? 0;
    const domItems = p.items ?? [];
    const originTab = p.context !== undefined && p.context.originTab !== undefined ? p.context.originTab : 'home';

    DiagnosticsKit.shared().log('download', `下载按钮点击 tweetId=${tweetId} domItems=${domItems.length} videoDom=${videoDomCount} autoDownload=${SettingsStore.shared().settings.autoDownload}`);

    // Explicit tap on a tweet's download button resumes paused/failed tasks immediately (manual start per AC-24)
    const allTasks = DownloadDao.shared().fetchAll();
    const pausedIds: string[] = [];
    for (let i = 0; i < allTasks.length; i++) {
      if (allTasks[i].tweetId === tweetId && (allTasks[i].status === TaskStatus.Paused || allTasks[i].status === TaskStatus.Failed)) {
        pausedIds.push(allTasks[i].id);
      }
    }
    let resumedCount = 0;
    if (pausedIds.length > 0) {
      DownloadScheduler.shared().resumeManual(pausedIds, true);
      resumedCount = pausedIds.length;
      DiagnosticsKit.shared().log('download', `手动恢复暂停/失败任务 count=${resumedCount} tweetId=${tweetId}`);
    }
    if (resumedCount === 0) {
      const paIds: string[] = [];
      for (let i = 0; i < allTasks.length; i++) {
        if (allTasks[i].tweetId === tweetId && (allTasks[i].status === TaskStatus.PendingAuth || allTasks[i].pendingSave)) {
          paIds.push(allTasks[i].id);
        }
      }
      if (paIds.length > 0) {
        this.exportPendingAuthForTweet(paIds, tweetId);
        return;
      }
    }

    // Re-downloading a link that has already completed downloading: notify user + two-step confirmation,
    // NEVER hard-block continuing to download.
    if (!skipDoneConfirm && resumedCount === 0) {
      let doneCount = 0;
      for (let i = 0; i < allTasks.length; i++) {
        if (allTasks[i].tweetId === tweetId && allTasks[i].status === TaskStatus.Completed) doneCount++;
      }
      if (doneCount > 0) {
        this.dismissToast();
        DiagnosticsKit.shared().log('download', `已下载完成的链接再次被点击，弹出二次确认 tweetId=${tweetId} completedCount=${doneCount}`);
        this.showConfirm(
          '该媒体已下载过',
          `此链接已有 ${doneCount} 个下载完成的文件（可在「下载 → 已下载」中查看或播放）。\n\n如需再下载一份新的文件，点击「继续下载」即可开始（会自动重命名，不覆盖已下载文件）。`,
          '继续下载',
          false,
          false,
          (_c: boolean) => { this.handleDownloadTapped(p, sourceKind, true); }
        );
        return;
      }
    }

    if (domItems.length === 0 && videoDomCount === 0) {
      if (resumedCount > 0) {
        this.showToast(`已重新开始下载 ${resumedCount} 个暂停任务`, '去查看', () => { this.jumpToDownloads(); });
      } else {
        this.showToast('该推文没有可下载的图片或视频');
      }
      return;
    }

    let hasVideo = videoDomCount > 0;
    for (let i = 0; i < domItems.length; i++) {
      if (domItems[i].type === 'video') { hasVideo = true; break; }
    }
    this.setTweetParsingBadge(tweetId, true);
    this.showDownloadHud(hasVideo ? '正在解析视频直链…' : '正在加入下载队列…');

    const doAssemble = (bundle?: ParseBundle, failureMsg?: string): void => {
      this.setTweetParsingBadge(tweetId, false);
      this.hideDownloadHud();
      const activeKeys = DownloadDao.shared().activeDedupeKeys();
      const doneKeys = DownloadDao.shared().downloadedDedupeKeys();
      let items: UnifiedMediaItem[] = [];
      try {
        const outcome = MediaAssembler.build(
          tweetId, tweetUrl, domItems, videoDomCount, originTab,
          SettingsStore.shared().settings.defaultQuality,
          activeKeys, doneKeys, bundle, failureMsg
        );
        items = outcome.items;
      } catch (e) {
        const msg = e instanceof Error ? e.message : String(e);
        DiagnosticsKit.shared().log('download', `媒体列表组装异常: ${msg}`);
        this.showToast('解析结果整理失败，请重试');
        return;
      }
      let selectableCount = 0;
      let retryableFailedCount = 0;
      for (let i = 0; i < items.length; i++) {
        if (isItemSelectable(items[i])) selectableCount++;
        else if (items[i].isFailed) retryableFailedCount++;
      }

      if (selectableCount === 0 && retryableFailedCount === 0) {
        if (resumedCount > 0) this.showToast(`已重新开始下载 ${resumedCount} 个暂停任务`, '去查看', () => { this.jumpToDownloads(); });
        else this.showToast('该推文的媒体已在下载队列中', '去查看', () => { this.jumpToDownloads(); });
        return;
      }
      if (items.length === 1 && isItemSelectable(items[0])) {
        DownloadScheduler.shared().enqueueItems([items[0]], false).then((r) => {
          this.setTweetParsingBadge(tweetId, false);
          this.hideDownloadHud();
          if (r.addedTasks.length === 0) {
            if (resumedCount > 0) this.showToast(`已重新开始下载 ${resumedCount} 个暂停任务`, '去查看', () => { this.jumpToDownloads(); });
            else this.showToast('该媒体已在下载队列中', '去查看', () => { this.jumpToDownloads(); });
          } else if (r.autoDownloadApplied) {
            this.showToast('已开始下载该媒体', '查看', () => { this.jumpToDownloads(); });
          } else {
            this.showToast('已加入队列（暂停中），可在下载页手动开始', '去下载', () => { this.jumpToDownloads(); });
          }
        }).catch((e: Error) => {
          const msg = e instanceof Error ? e.message : String(e);
          DiagnosticsKit.shared().log('download', `enqueueItems 失败: ${msg}`);
          this.setTweetParsingBadge(tweetId, false);
          this.hideDownloadHud();
          this.showToast(`加入下载队列失败：${msg}`);
        });
        return;
      }
      const checked: string[] = [];
      for (let i = 0; i < items.length; i++) {
        if (items[i].defaultChecked && isItemSelectable(items[i])) checked.push(items[i].id);
      }
      const draft: MediaPickerDraftModel = {
        id: makeUuid(),
        tweetId: tweetId,
        tweetUrl: tweetUrl,
        items: items,
        domItems: domItems,
        videoDomCount: videoDomCount,
        originTab: originTab,
        checkedIds: checked
      };
        this.mediaPickerDraft = draft;
      this.notify();
    };

    if (hasVideo) {
      ParseEngine.shared().parse(tweetUrl, false).then((bundle) => {
        doAssemble(bundle, undefined);
      }).catch((e: Error) => {
        const msg = e instanceof ParseError ? e.message : (e instanceof Error ? e.message : '内置解析失败');
        DiagnosticsKit.shared().log('parse', `内置解析失败: ${msg}`);
        doAssemble(undefined, msg);
      });
    } else {
      doAssemble(undefined, undefined); // Pure image path: ZERO parse calls
    }
  }

  handleVideoTapped(p: BridgeParams, sourceKind: string): void {
    const tweetId = p.tweetId ?? '';
    const tweetUrl = p.tweetUrl ?? (tweetId.length > 0 ? `https://x.com/i/status/${tweetId}` : '');
    const videoIndex = p.videoIndex ?? 1;
    const domW = p.domWidth ?? 0;
    const domH = p.domHeight ?? 0;

    const allTasks = DownloadDao.shared().fetchAll();
    let localTask: DownloadTask | undefined = undefined;
    for (let i = 0; i < allTasks.length; i++) {
      const t = allTasks[i];
      if (t.isCompleted() && t.tweetId === tweetId && taskIsVideo(t.kind) &&
          (t.videoIndex === videoIndex || (t.videoIndex === undefined && videoIndex === 1))) {
        localTask = t; break;
      }
    }

    const item = new PlayerItem(
      makeUuid(), '推文视频', videoIndex, domW, domH, p.posterUrl,
      localTask, undefined, undefined,
      SettingsStore.shared().settings.defaultQuality, tweetId, tweetUrl,
      p.context !== undefined && p.context.originTab !== undefined ? p.context.originTab : 'home'
    );
    this.openPlayer([item], videoIndex); // Open native overlay immediately (<100ms)
  }

  handleImageTapped(p: BridgeParams, sourceKind: string): void {
    const rawImgs = p.images ?? [];
    const list: ImageSequenceItem[] = [];
    for (let i = 0; i < rawImgs.length; i++) {
      const d = rawImgs[i];
      const orig = d.urlOrig ?? '';
      if (orig.length === 0) continue;
      const large = d.urlLarge !== undefined && d.urlLarge.length > 0 ? d.urlLarge : orig;
      const preview = d.previewUrl !== undefined && d.previewUrl.length > 0 ? d.previewUrl : large;
      const urls = RangeSupport.pbsUrls(orig);
      list.push({
        urlOrig: orig, urlLarge: large, previewUrl: preview,
        imageMediaKey: urls[0],
        imageIndex: d.imageIndex ?? (i + 1),
        mediaOrder: d.mediaOrder ?? (i + 1),
        localUri: undefined
      });
    }
    this.openImageViewer(
      list, p.tappedIndex ?? 0, p.tweetId ?? '',
      p.tweetUrl ?? ''
    );
  }

  handleRouteChanged(p: BridgeParams, sourceKind: string): void {
    let slot: WebSlot | undefined = undefined;
    if (sourceKind === 'home' || sourceKind === 'search') {
      slot = WebRegistry.shared().slots.get(sourceKind);
    } else {
      // Auxiliary notification or login container
      WebRegistry.shared().slots.forEach((s: WebSlot) => {
        if (s.kind === sourceKind || (sourceKind === 'home' && p.contextKey === 'notifications')) slot = s;
      });
    }
    const url = p.url ?? '';
    if (slot !== undefined) {
      if (slot.pendingColdReplaySpa && url.indexOf('/notifications') >= 0) return;
      if (url.length > 0) slot.currentUrl = url;
      if (p.contextKey !== undefined && p.contextKey.length > 0 && slot.kind !== 'notifications' && slot.kind !== 'login') {
        slot.contextKey = p.contextKey;
        const ckEsc = p.contextKey.split('\\').join('').split("'").join('');
        if (slot.isReplayMode) {
          slot.runJs(ScriptLoader.enableSnapshotReplayJS(slot.contextKey));
        } else {
          slot.runJs(`window.__XDL__ && window.__XDL__.setSnapshotReplay && window.__XDL__.setSnapshotReplay(false, '${ckEsc}');`);
        }
      }
      if (p.originTab !== undefined) slot.originTab = p.originTab;
      if (p.title !== undefined) slot.pageTitle = p.title;
      slot.persistSessionState(SessionManager.shared().currentUserId);
    }
    if (url.length > 0) {
      SessionManager.shared().noteAccountHandleFromUrl(url);
      SessionManager.shared().refreshFromWebCookies();
      if (sourceKind === 'login') this.checkLoginCompletion();
    }
    this.notify();
  }

  handleOpenExternal(url: string, sourceKind: string): void {
    this.pushExternalPage(url);
  }

  handleExternalProtocol(url: string, sourceKind: string): void {
    if (this.context === undefined) return;
    const low = url.toLowerCase();
    if (!low.startsWith('mailto:') && !low.startsWith('tel:') && !low.startsWith('sms:')) return;
    try {
      const want: Want = { action: 'ohos.want.action.viewData', uri: url };
      this.context.startAbility(want).catch(() => {
        this.showToast('未找到可处理该链接的系统应用');
      });
    } catch (e) {
      this.showToast('无法打开外部协议链接');
    }
  }

  handleSessionSuspect(reason: string, sourceKind: string): void {
    DiagnosticsKit.shared().log('session', `会话疑似失效 (${sourceKind}): ${reason}`);
    SessionManager.shared().refreshFromWebCookies();
    if (!SessionManager.shared().isLoggedIn) {
      this.showToast('登录状态已失效，请重新登录', '去登录', () => { this.requestReLoginForCurrent(); });
    }
  }

  handleAnchorReport(p: BridgeParams, sourceKind: string): void {
    const slot = WebRegistry.shared().slots.get(sourceKind);
    if (slot === undefined) return;
    // 只接收时间线（首页/探索/搜索）的位置上报，忽略详情页、通知页等污染来源
    if (!isTimelineContextKey(p.contextKey ?? '')) return;

    // 弹窗锁滚动且未复用缓存时出现的 scrollTop=0 不能覆盖已有的非零位置
    const lockedZero = p.scrollLocked === true && p.reusedLastGood !== true && (p.scrollTop ?? 0) <= 0;
    if (p.anchorTweetId !== undefined && p.anchorTweetId.length > 0) {
      slot.anchorTweetId = p.anchorTweetId;
      if (p.anchorOffsetY !== undefined) slot.anchorOffsetY = p.anchorOffsetY;
    }
    if (!lockedZero && p.scrollTop !== undefined) {
      slot.scrollTop = p.scrollTop;
    }
    const now = Date.now();
    if (now - this.lastAnchorPersistMs >= AppConstants.anchorRecordThrottleMs) {
      this.lastAnchorPersistMs = now;
      slot.persistSessionState(SessionManager.shared().currentUserId);
    }
  }

  handleFirstScreenReady(p: BridgeParams, sourceKind: string): void {
    const slot = WebRegistry.shared().slots.get(sourceKind);
    if (slot !== undefined && slot.pendingColdReplaySpa) {
      slot.cancelColdReplaySpa();
      slot.currentUrl = slot.coldReplaySpaTarget.length > 0 ? slot.coldReplaySpaTarget : AppConstants.homeRoot;
      slot.persistSessionState(SessionManager.shared().currentUserId);
      this.notify();
    }
    if (slot === undefined || !slot.isReplayMode || slot.replayAnchorRestored) return;
    this.restoreAnchorInSlot(slot);
    this.showToast('已恢复上次浏览内容');
    if (slot.replayContextKey.length > 0) {
      slot.runJs(ScriptLoader.enableSnapshotReplayJS(slot.replayContextKey));
    }
  }

  private restoreAnchorInSlot(slot: WebSlot): void {
    slot.replayAnchorRestored = true;
    slot.runJs(ScriptLoader.restoreAnchorJS(slot.anchorTweetId, slot.anchorOffsetY, slot.scrollTop));
  }

  handleFullscreenBlocked(p: BridgeParams, sourceKind: string): void {
    // Already logged by BridgeGateway; native player handles video fullscreen instead.
  }

  // === Lifecycle (foreground / background) ===

  onAppForeground(): void {
    SessionManager.shared().refreshFromWebCookies();
    DownloadScheduler.shared().onAppBecameActive();
    if (this.loginPresentation !== undefined) this.checkLoginCompletion();
    this.notify();
  }

  onAppBackground(): void {
    const slots = WebRegistry.shared().businessSlots();
    const now = Date.now();
    // 1. 先同步落库已有内存位置，防止系统几毫秒内冻结进程导致异步 JS 结果丢失
    for (let i = 0; i < slots.length; i++) {
      try { slots[i].persistSessionState(SessionManager.shared().currentUserId); } catch (e) {}
    }
    // 2. 1.5s 去重执行异步 JS 抓最新锚点；锁滚动/空锚点不覆盖已有非零位置
    if (now - this.lastBackgroundCaptureMs < 1500) return;
    this.lastBackgroundCaptureMs = now;
    for (let i = 0; i < slots.length; i++) {
      const s = slots[i];
      try {
        s.controller.runJavaScript('JSON.stringify(' + ScriptLoader.captureAnchorJS + ')').then((res: string) => {
          const info = parseAnchorJson(res);
          if (info !== undefined) {
            const lockedZero = info.scrollLocked === true && info.reusedLastGood !== true && (info.scrollTop ?? 0) <= 0;
            if (info.anchorTweetId !== undefined && info.anchorTweetId.length > 0) {
              s.anchorTweetId = info.anchorTweetId;
              if (info.anchorOffsetY !== undefined) s.anchorOffsetY = info.anchorOffsetY;
            }
            if (!lockedZero && info.scrollTop !== undefined && (info.scrollTop > 0 || s.scrollTop === 0)) {
              s.scrollTop = info.scrollTop;
            }
          }
          s.persistSessionState(SessionManager.shared().currentUserId);
        }).catch(() => {
          s.persistSessionState(SessionManager.shared().currentUserId);
        });
      } catch (e) {
        s.persistSessionState(SessionManager.shared().currentUserId);
      }
    }
    SessionManager.shared().refreshFromWebCookies();
    DownloadScheduler.shared().onAppBackground();
  }
}

function taskIsVideo(k: MediaKind): boolean {
  return k === MediaKind.Video || k === MediaKind.Gif;
}

function parseAnchorJson(raw: string): AnchorCaptureShape | undefined {
  try {
    let parsed: string = raw;
    const once = JSON.parse(parsed) as AnchorCaptureShape | string;
    if (typeof once === 'string') {
      parsed = once;
      return JSON.parse(parsed) as AnchorCaptureShape;
    }
    return once;
  } catch (e) {
    return undefined;
  }
}
