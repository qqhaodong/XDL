import { webview } from '@kit.ArkWeb';
import { AppConstants } from '../core/AppConstants';
import { BridgeEnvelope, BridgeParams, SnapshotMeta } from '../core/Models';
import { TweetUrlNormalizer } from '../core/TweetUrlNormalizer';
import { DownloadDao } from '../persistence/DownloadDao';
import { DownloadScheduler } from '../download/DownloadScheduler';
import { SnapshotStore, LookupPayload, ReadChunkPayload } from '../snapshot/SnapshotStore';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';

export interface BridgeDelegate {
  handleDownloadTapped(p: BridgeParams, sourceKind: string): void;
  handleVideoTapped(p: BridgeParams, sourceKind: string): void;
  handleImageTapped(p: BridgeParams, sourceKind: string): void;
  handleRouteChanged(p: BridgeParams, sourceKind: string): void;
  handleOpenExternal(url: string, sourceKind: string): void;
  handleExternalProtocol(url: string, sourceKind: string): void;
  handleSessionSuspect(reason: string, sourceKind: string): void;
  handleAnchorReport(p: BridgeParams, sourceKind: string): void;
  handleFirstScreenReady(p: BridgeParams, sourceKind: string): void;
  handleFullscreenBlocked(p: BridgeParams, sourceKind: string): void;
}

/** Injected by AppRouter so BridgeGateway has no circular dependency on UI/router modules. */
export class BridgeBus {
  private static instance: BridgeBus = new BridgeBus();
  static shared(): BridgeBus { return BridgeBus.instance; }
  delegate: BridgeDelegate | undefined = undefined;
  lastMediaTapMs: Map<string, number> = new Map<string, number>(); // shared across ALL WebView proxies
  lastDownloadTapMs: Map<string, number> = new Map<string, number>(); // per-tweet cross-proxy dedupe for downloadTapped
  toastHandler: ((msg: string) => void) | undefined = undefined;
  playerActionHandler: ((action: string) => string) | undefined = undefined;
  uiActionHandler: ((action: string) => string) | undefined = undefined;
}

export interface BridgeValidationResult {
  ok: boolean;
  code: string;
  message: string;
}

export class BridgeGateway {
  static readonly allowedMethods: string[] = [
    'media.downloadTapped',
    'media.downloadBtnStateRequest',
    'media.videoTapped',
    'media.imageTapped',
    'media.fullscreenBlocked',
    'nav.routeChanged',
    'nav.openExternal',
    'nav.sessionSuspect',
    'nav.externalProtocol',
    'nav.anchorReport',
    'snapshot.record',
    'snapshot.lookup',
    'snapshot.readChunk',
    'snapshot.pageReplayed',
    'snapshot.markFirstScreenReady'
  ];

  static isAllowedOrigin(url: string): boolean {
    if (!url || url.toLowerCase().indexOf('https://') !== 0) return false;
    const host = TweetUrlNormalizer.extractHost(url);
    return TweetUrlNormalizer.isTrustedXHost(host);
  }

  static validate(method: string, p: BridgeParams): BridgeValidationResult {
    if (BridgeGateway.allowedMethods.indexOf(method) < 0) {
      return { ok: false, code: 'FORBIDDEN_METHOD', message: '桥方法不在白名单' };
    }
    if (p.tweetUrl !== undefined && p.tweetUrl.length > AppConstants.tweetUrlMaxChars) {
      return { ok: false, code: 'INVALID_PARAMS', message: 'tweetUrl 超长' };
    }
    if (p.tweetId !== undefined && p.tweetId.length > 0) {
      if (p.tweetId.length > AppConstants.tweetIdMaxDigits || !/^\d+$/.test(p.tweetId)) {
        return { ok: false, code: 'INVALID_PARAMS', message: 'tweetId 格式不合法' };
      }
    }
    if (p.items !== undefined && p.items.length > AppConstants.itemsArrayMaxCount) {
      return { ok: false, code: 'INVALID_PARAMS', message: 'items 数量超限' };
    }
    if (p.images !== undefined && p.images.length > AppConstants.itemsArrayMaxCount) {
      return { ok: false, code: 'INVALID_PARAMS', message: 'images 数量超限' };
    }
    if (p.transferId !== undefined) {
      if (p.transferId.length < 3 || p.transferId.length > 80 || !/^[A-Za-z0-9_]+$/.test(p.transferId)) {
        return { ok: false, code: 'INVALID_PARAMS', message: 'transferId 含非法字符' };
      }
    }
    switch (method) {
      case 'media.videoTapped':
        if (p.videoIndex !== undefined && p.videoIndex < 1) {
          return { ok: false, code: 'INVALID_PARAMS', message: 'videoIndex 必须 >= 1' };
        }
        break;
      case 'media.imageTapped':
        if (p.tappedIndex !== undefined && p.tappedIndex < 0) {
          return { ok: false, code: 'INVALID_PARAMS', message: 'tappedIndex 必须 >= 0' };
        }
        break;
      case 'snapshot.record':
        if (p.bodyChunk === undefined || p.transferId === undefined || p.transferId.length === 0) {
          return { ok: false, code: 'INVALID_PARAMS', message: 'snapshot.record 缺少必填参数' };
        }
        if (p.bodyChunk.length > AppConstants.recordChunkSchemaMaxChars) {
          return { ok: false, code: 'INVALID_PARAMS', message: 'bodyChunk 超过长度上限' };
        }
        if (p.totalChunks === undefined || p.totalChunks < 1 || p.totalChunks > AppConstants.maxChunksPerTransfer) {
          return { ok: false, code: 'INVALID_PARAMS', message: 'totalChunks 超限' };
        }
        break;
      case 'snapshot.readChunk':
        if (p.transferId === undefined || p.transferId.length === 0 || p.seq === undefined || p.seq < 0 || p.seq >= AppConstants.maxChunksPerTransfer) {
          return { ok: false, code: 'INVALID_PARAMS', message: 'seq 或 transferId 非法' };
        }
        break;
      case 'snapshot.lookup':
        if (p.contextKey !== undefined && p.contextKey.length > 240) {
          return { ok: false, code: 'INVALID_PARAMS', message: 'contextKey 过长' };
        }
        break;
      default:
        break;
    }
    return { ok: true, code: '', message: '' };
  }
}

interface EnvelopeErrorDetail {
  code: string;
  message: string;
}

interface EnvelopeErrorOut {
  ok: boolean;
  error: EnvelopeErrorDetail;
}

interface EnvelopeOkOut<T> {
  ok: boolean;
  data: T;
}

interface QueueIdsData {
  queueActiveTweetIds: string[];
}

interface DedupedData {
  deduped: boolean;
}

interface BlockedData {
  blocked: boolean;
}

interface OkFlagData {
  ok: boolean;
}

interface OpenedData {
  opened: boolean;
}

interface ReceivedData {
  received: boolean;
}

interface AcceptedData {
  accepted: boolean;
  reason?: string;
}

function jsonOk<T>(data: T): string {
  const out: EnvelopeOkOut<T> = { ok: true, data: data };
  return JSON.stringify(out);
}

function jsonErr(code: string, message: string): string {
  const out: EnvelopeErrorOut = { ok: false, error: { code: code, message: message } };
  return JSON.stringify(out);
}

/**
 * Synchronous javaScriptProxy object registered as window.xdlBridge.postMessage(JSON string) -> JSON string.
 * Enforces native controller URL origin (never trusts JS-supplied origin string), method whitelist, param bounds, rate limits.
 */
export class XdlBridgeProxy {
  private sourceKind: string;
  private controller: webview.WebviewController;
  private downloadTapTimes: number[] = [];
  private lastMediaTapMs: Map<string, number> = new Map<string, number>();
  private snapshotLogBudget: number = 40;
  replayFirstPageHandler: ((operationName: string, bizParams: string) => LookupPayload | undefined) | undefined = undefined;

  constructor(sourceKind: string, controller: webview.WebviewController) {
    this.sourceKind = sourceKind;
    this.controller = controller;
  }

  getDiagnosticsInfo(): string {
    try {
      const logs = DiagnosticsKit.shared().recentEntries().slice(-120);
      const snapRows = SnapshotStore.shared().debugRows();
      const hasPlayer = BridgeBus.shared().playerActionHandler !== undefined;
      const tasks = DownloadDao.shared().fetchAll();
      const byStatus = new Map<string, number>();
      const recent: string[] = [];
      for (let i = 0; i < tasks.length; i++) {
        const s = tasks[i].status;
        byStatus.set(s, (byStatus.get(s) ?? 0) + 1);
        if (i < 5) recent.push(`${tasks[i].tweetId.slice(-6)}:${tasks[i].status}:${tasks[i].downloadedBytes}`);
      }
      const statusParts: string[] = [];
      byStatus.forEach((v: number, k: string) => { statusParts.push(`${k}:${v}`); });
      const swPurge: number = Number((globalThis as ESObject)['__xdlSwPurgeCount'] ?? 0);
      const urlList: string[] = [];
      for (let i = 0; i < tasks.length && urlList.length < 10; i++) {
        if (!tasks[i].isCompleted()) urlList.push(`${tasks[i].id.substring(0, 8)}|${tasks[i].status}|${tasks[i].remoteUrl}`);
      }
      return JSON.stringify({ ok: true, logs: logs, snapRows: snapRows, hasPlayerActionHandler: hasPlayer, taskSummary: statusParts.join(','), recentTasks: recent, scheduler: DownloadScheduler.shared().debugState(), swPurgeCount: swPurge, activeUrls: urlList });
    } catch (e) {
      return JSON.stringify({ ok: false, error: String(e) });
    }
  }

  playerAction(action: string): string {
    try {
      const uh = BridgeBus.shared().uiActionHandler;
      if (uh !== undefined) {
        const ur = uh(action);
        if (ur.length > 0) return JSON.stringify({ ok: true, result: ur });
      }
      const fn = BridgeBus.shared().playerActionHandler;
      if (!fn) return JSON.stringify({ ok: false, error: 'no active player' });
      const r = fn(action);
      return JSON.stringify({ ok: true, result: r });
    } catch (e) {
      return JSON.stringify({ ok: false, error: e instanceof Error ? e.message : String(e) });
    }
  }

  private unlockDownloadButtonsInWeb(): void {
    try {
      const js = `(function(){var bs=document.querySelectorAll('[data-xdl-injected="1"]');for(var i=0;i<bs.length;i++){bs[i].dataset.xdlParsing='0';bs[i].dataset.xdlParseStart='0';bs[i].style.opacity='1';}})();`;
      this.controller.runJavaScript(js).catch(() => {});
    } catch (e) {}
  }

  postMessage(rawJson: string): string {
    let methodForCatch = '';
    try {
      // Defense 1: native frame URL origin (never JS-reported `origin`)
      const curUrl = this.controller.getUrl();
      if (!BridgeGateway.isAllowedOrigin(curUrl)) {
        DiagnosticsKit.shared().log('bridge', `拦截非可信来源调用 url=${curUrl}`);
        return jsonErr('BRIDGE_FORBIDDEN_ORIGIN', 'Origin not allowed');
      }

      let env: BridgeEnvelope;
      try {
        env = JSON.parse(rawJson) as BridgeEnvelope;
      } catch (e) {
        return jsonErr('INVALID_PARAMS', '桥消息不是合法 JSON');
      }
      const method = env.method ?? '';
      methodForCatch = method;
      const p: BridgeParams = env.params ?? {};
      if (method.indexOf('media.') === 0) {
        DiagnosticsKit.shared().log('bridge', `收到桥调用 ${method} url=${curUrl.substring(0, 70)}`);
      }

      // P-05 login container only allows nav.* methods
      if (this.sourceKind === 'login' && method.indexOf('nav.') !== 0) {
        return jsonErr('FORBIDDEN_METHOD', '登录页容器仅允许导航类桥方法');
      }

      const vr = BridgeGateway.validate(method, p);
      if (!vr.ok) {
        const itemsLen = p.items !== undefined ? p.items.length : -1;
        DiagnosticsKit.shared().log('bridge', `桥参数拒绝 method=${method} code=${vr.code} msg=${vr.message} items=${itemsLen} tid=${p.tweetId ?? ''} urlLen=${p.tweetUrl !== undefined ? p.tweetUrl.length : -1}`);
        if (method === 'media.downloadTapped') {
          this.unlockDownloadButtonsInWeb();
          const th = BridgeBus.shared().toastHandler;
          if (th !== undefined) th(`下载请求未受理：${vr.message}`);
        }
        return jsonErr(vr.code, vr.message);
      }

      const delegate = BridgeBus.shared().delegate;

      switch (method) {
        case 'media.downloadTapped': {
          const now = Date.now();
          const key = (p.tweetId ?? '') + '|' + (p.tweetUrl ?? '').substring(0, 80);
          const map = BridgeBus.shared().lastDownloadTapMs;
          const last = map.get(key) ?? 0;
          if (now - last < 700) {
            DiagnosticsKit.shared().log('bridge', `忽略同推文700ms内重复触发下载 tid=${p.tweetId ?? ''}`);
            const r0: AcceptedData = { accepted: false, reason: 'deduped' };
            return jsonOk(r0);
          }
          map.set(key, now);
          try {
            if (delegate !== undefined) delegate.handleDownloadTapped(p, this.sourceKind);
          } catch (e) {
            const msg = e instanceof Error ? e.message : String(e);
            DiagnosticsKit.shared().log('download', `handleDownloadTapped 同步异常: ${msg}`);
            this.unlockDownloadButtonsInWeb();
            const th = BridgeBus.shared().toastHandler;
            if (th !== undefined) th(`下载启动异常：${msg}`);
          }
          const r: AcceptedData = { accepted: true };
          return jsonOk(r);
        }

        case 'media.downloadBtnStateRequest': {
          const requested = p.tweetIds ?? [];
          const nonCompleted = DownloadDao.shared().nonCompletedTweetIds();
          const active = requested.filter((id: string) => nonCompleted.indexOf(id) >= 0);
          const data: QueueIdsData = { queueActiveTweetIds: active };
          return jsonOk(data);
        }

        case 'media.videoTapped':
        case 'media.imageTapped': {
          const key = `${method}_${p.tweetUrl ?? ''}_${p.tweetId ?? ''}_${p.videoIndex ?? p.tappedIndex ?? 0}`;
          const now = Date.now();
          const sharedMap = BridgeBus.shared().lastMediaTapMs;
          const last = sharedMap.get(key);
          const winMs = Math.max(1200, AppConstants.mediaTapDedupeWindowMs);
          if (last !== undefined && now - last < winMs) {
            DiagnosticsKit.shared().log('bridge', `忽略窗口内重复点击 ${method} (${now - last}ms)`);
            return jsonOk<DedupedData>({ deduped: true });
          }
          sharedMap.set(key, now);
          if (delegate !== undefined) {
            if (method === 'media.videoTapped') delegate.handleVideoTapped(p, this.sourceKind);
            else delegate.handleImageTapped(p, this.sourceKind);
          }
          return jsonOk<AcceptedData>({ accepted: true });
        }

        case 'media.fullscreenBlocked': {
          DiagnosticsKit.shared().log('bridge', `已拦截网页全屏 API: ${p.method ?? ''}`);
          if (delegate !== undefined) delegate.handleFullscreenBlocked(p, this.sourceKind);
          return jsonOk<BlockedData>({ blocked: true });
        }

        case 'nav.routeChanged':
          if (delegate !== undefined) delegate.handleRouteChanged(p, this.sourceKind);
          return jsonOk<OkFlagData>({ ok: true });

        case 'nav.openExternal':
          if (delegate !== undefined && p.url !== undefined) delegate.handleOpenExternal(p.url, this.sourceKind);
          return jsonOk<OpenedData>({ opened: true });

        case 'nav.externalProtocol':
          if (delegate !== undefined && p.url !== undefined) delegate.handleExternalProtocol(p.url, this.sourceKind);
          return jsonOk<OkFlagData>({ ok: true });

        case 'nav.sessionSuspect':
          if (delegate !== undefined) delegate.handleSessionSuspect(p.reason ?? 'unknown', this.sourceKind);
          return jsonOk<OkFlagData>({ ok: true });

        case 'nav.anchorReport':
          if (delegate !== undefined) delegate.handleAnchorReport(p, this.sourceKind);
          return jsonOk<OkFlagData>({ ok: true });

        case 'snapshot.record':
          SnapshotStore.shared().recordChunk(
            p.meta ?? ({} as SnapshotMeta),
            p.transferId ?? '',
            p.seq ?? -1,
            p.totalChunks ?? 0,
            p.bodyChunk ?? ''
          );
          if (this.snapshotLogBudget > 0) {
            this.snapshotLogBudget--;
            DiagnosticsKit.shared().log('bridge', `snapshot.record op=${p.meta?.operationName ?? ''} seq=${(p.seq ?? 0) + 1}/${p.totalChunks ?? 0}`);
          }
          return jsonOk<ReceivedData>({ received: true });

        case 'snapshot.lookup': {
          if ((p.cursor ?? '').length === 0 && this.replayFirstPageHandler !== undefined) {
            try {
              const merged = this.replayFirstPageHandler(p.operationName ?? '', p.bizParamsCanonical ?? '{}');
              if (merged !== undefined) {
                if (this.snapshotLogBudget > 0) {
                  this.snapshotLogBudget--;
                  DiagnosticsKit.shared().log('bridge', `snapshot.lookup 命中多页合成首屏 op=${p.operationName ?? ''} bytes=${merged.totalBytes ?? 0}`);
                }
                return jsonOk(merged);
              }
            } catch (e) {}
          }
          const res: LookupPayload = SnapshotStore.shared().lookup(
            p.contextKey ?? 'home:foryou',
            p.operationName ?? '',
            p.bizParamsCanonical ?? '{}',
            p.cursor ?? ''
          );
          if (this.snapshotLogBudget > 0) {
            this.snapshotLogBudget--;
            DiagnosticsKit.shared().log('bridge', `snapshot.lookup op=${p.operationName ?? ''} ck=${p.contextKey ?? ''} hit=${res.hit}`);
          }
          return jsonOk(res);
        }

        case 'snapshot.readChunk': {
          const c: ReadChunkPayload | undefined = SnapshotStore.shared().readChunk(p.transferId ?? '', p.seq ?? -1);
          if (c === undefined) return jsonErr('CHUNK_NOT_FOUND', '分片句柄不存在或已过期');
          return jsonOk(c);
        }

        case 'snapshot.pageReplayed': {
          SnapshotStore.shared().pageReplayed(
            p.contextKey ?? this.contextKeyForSource(),
            p.operationName ?? '',
            p.cursor ?? ''
          );
          DiagnosticsKit.shared().log('snapshot', `快照回放命中并已消费一页 op=${p.operationName ?? ''}`);
          return jsonOk<OkFlagData>({ ok: true });
        }

        case 'snapshot.markFirstScreenReady':
          if (delegate !== undefined) delegate.handleFirstScreenReady(p, this.sourceKind);
          return jsonOk<OkFlagData>({ ok: true });

        default:
          return jsonErr('FORBIDDEN_METHOD', '未实现桥方法');
      }
    } catch (e) {
      const msg = e instanceof Error ? e.message : '桥内部异常';
      DiagnosticsKit.shared().log('bridge', `桥处理异常 method=${methodForCatch} err=${msg}`);
      if (methodForCatch === 'media.downloadTapped') {
        this.unlockDownloadButtonsInWeb();
        const th = BridgeBus.shared().toastHandler;
        if (th !== undefined) th(`下载请求异常：${msg}`);
      }
      return jsonErr('BRIDGE_EXCEPTION', msg);
    }
  }

  private contextKeyForSource(): string {
    return this.sourceKind === 'search' ? 'explore:default' : 'home:foryou';
  }
}
