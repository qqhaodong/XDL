import { http } from '@kit.NetworkKit';
import { fileIo } from '@kit.CoreFileKit';
import { AppConstants } from '../core/AppConstants';
import { RangeSupport, PlanAction, TransferPlan } from '../core/RangeSupport';
import { DownloadDao } from '../persistence/DownloadDao';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';

export enum WorkerOutcomeKind {
  Finished = 'finished',
  CancelledByPause = 'cancelledByPause',
  HttpError = 'httpError',
  NeedUrlRefresh = 'needUrlRefresh',       // 403 video direct link expired
  NeedImageFallback = 'needImageFallback', // image 403/404 -> next tier
  RangeMismatch = 'rangeMismatch',         // 206 start mismatch -> reset once from 0
  TransientError = 'transientError'
}

export interface TransferOutcome {
  kind: WorkerOutcomeKind;
  httpStatus: number;
  message: string;
  nextImageUrl: string;
  nextImageTier: number;
}

export interface TransferProgress {
  downloadedBytes: number;
  totalBytes: number;
  speedBytesPerSec: number;
}

function headerString(headers: Object | undefined, key: string): string {
  if (headers === undefined) return '';
  try {
    const rec = headers as Record<string, string>;
    const keys = Object.keys(rec);
    for (let i = 0; i < keys.length; i++) {
      if (keys[i].toLowerCase() === key.toLowerCase()) return String(rec[keys[i]]);
    }
    const parsed = JSON.parse(JSON.stringify(headers)) as Record<string, string>;
    const k2 = Object.keys(parsed);
    for (let i = 0; i < k2.length; i++) {
      if (k2[i].toLowerCase() === key.toLowerCase()) return String(parsed[k2[i]]);
    }
  } catch (e) {}
  return '';
}

/**
 * Chunked Range download worker using @kit.NetworkKit http.request (ARRAY_BUFFER) + fileIo.
 * Why not http.requestInStream: on ArkWeb/HarmonyOS the requestInStream Promise resolves at EOF (not headers),
 * which delayed file creation until the whole stream was buffered in RAM. Fixed 2 MiB Range chunks via http.request
 * give immediate status codes per chunk, bounded memory (<=2 MiB body per chunk), real-time progress and instant cancel.
 * Never sends cross-site Referer and never sends X cookies.
 */
export class TransferWorker {
  private static readonly CHUNK_BYTES: number = 2 * 1024 * 1024; // 2 MiB per request (fewer connection setups per MB)
  private static readonly HTTP_MAX_LIMIT: number = 32 * 1024 * 1024;

  private taskId: string;
  private partPath: string;
  private imageFallbackList: string[];
  private imageTierIndex: number;
  private currentUrl: string;

  private req: http.HttpRequest | undefined = undefined;
  private cancelRequested: boolean = false;
  private delivered: boolean = false;
  private writeOffset: number = 0;
  private plan: TransferPlan = new TransferPlan(PlanAction.OverwriteTruncate, 0, -1, 'init');
  private fileOpened: boolean = false;
  private fd: number = -1;
  private windowStartMs: number = Date.now();
  private windowStartBytes: number = 0;
  private finishFn: ((o: TransferOutcome) => void) | undefined = undefined;
  private onProgress: (p: TransferProgress) => void;

  constructor(
    taskId: string,
    remoteUrl: string,
    imageFallbackUrls: string[],
    startTier: number,
    onProgress: (p: TransferProgress) => void
  ) {
    this.taskId = taskId;
    this.partPath = DownloadDao.shared().partialFilePath(taskId);
    this.currentUrl = remoteUrl;
    this.imageFallbackList = imageFallbackUrls.length > 0 ? imageFallbackUrls : [remoteUrl];
    this.imageTierIndex = Math.max(0, Math.min(startTier, this.imageFallbackList.length - 1));
    this.onProgress = onProgress;
    // Preserve previously known totalBytes immediately on resume so UI never falls back to "unknown size / 获取大小…"
    const existing = DownloadDao.shared().fetchById(taskId);
    if (existing !== undefined && existing.totalBytes > 0) {
      this.plan = new TransferPlan(PlanAction.Append, DownloadDao.shared().partialBytes(taskId), existing.totalBytes, 'resume-known-total');
    }
  }

  requestCancel(): void {
    this.cancelRequested = true;
    try {
      if (this.req !== undefined) this.req.destroy();
    } catch (e) {}
    // Safety: resolve cancellation within 1.2s even if native request never rejects after destroy()
    setTimeout(() => {
      if (this.delivered) return;
      this.closeFd();
      this.deliver({
        kind: WorkerOutcomeKind.CancelledByPause, httpStatus: 0, message: '已暂停',
        nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
      });
    }, 1200);
  }

  private closeFd(): void {
    if (this.fd >= 0) {
      try { fileIo.closeSync(this.fd); } catch (e) {}
      this.fd = -1;
    }
  }

  private deliver(o: TransferOutcome): void {
    if (this.delivered) return;
    this.delivered = true;
    this.closeFd();
    try { if (this.req !== undefined) this.req.destroy(); } catch (e) {}
    this.req = undefined;
    if (this.finishFn !== undefined) this.finishFn(o);
  }

  run(): Promise<TransferOutcome> {
    return new Promise<TransferOutcome>((resolve: (o: TransferOutcome) => void) => {
      this.finishFn = resolve;
      this.executeChunks().catch((e: Error) => {
        const msg = e instanceof Error ? e.message : '下载循环异常';
        DiagnosticsKit.shared().log('download', `下载循环未捕获异常 task=${this.taskId.substring(0, 8)} msg=${msg}`);
        DownloadDao.shared().updateProgress(this.taskId, DownloadDao.shared().partialBytes(this.taskId), this.plan.totalBytes);
        this.deliver({
          kind: WorkerOutcomeKind.TransientError, httpStatus: 0, message: msg,
          nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
        });
      });
    });
  }

  private advanceImageTier(): boolean {
    if (this.imageTierIndex + 1 >= this.imageFallbackList.length) return false;
    this.imageTierIndex++;
    this.closeFd();
    DownloadDao.shared().removePartialFile(this.taskId); // Switching image content tier MUST restart from 0
    this.fileOpened = false;
    this.currentUrl = this.imageFallbackList[this.imageTierIndex];
    this.deliver({
      kind: WorkerOutcomeKind.NeedImageFallback, httpStatus: 0, message: '切换清晰度档位',
      nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
    });
    return true;
  }

  private deliverCancelled(): void {
    this.closeFd();
    const actual = DownloadDao.shared().partialBytes(this.taskId);
    DownloadDao.shared().updateProgress(this.taskId, actual, this.plan.totalBytes);
    this.deliver({
      kind: WorkerOutcomeKind.CancelledByPause, httpStatus: 0, message: '已暂停',
      nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
    });
  }

  private ensureFileOpen(status: number, curOffset: number): boolean {
    const contentLength = headerString(this.respHeader, 'content-length');
    const contentRange = headerString(this.respHeader, 'content-range');
    let plan: TransferPlan;
    try {
      plan = RangeSupport.makePlan(status, curOffset, contentLength, contentRange);
    } catch (e) {
      this.closeFd();
      this.deliver({
        kind: WorkerOutcomeKind.RangeMismatch, httpStatus: status, message: 'Range 起点不匹配',
        nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
      });
      return false;
    }
    const partDir = DownloadDao.shared().partialDir();
    try { if (!fileIo.accessSync(partDir)) fileIo.mkdirSync(partDir, true); } catch (e) {}
    try {
      if (plan.action === PlanAction.Append) {
        if (this.fd < 0) {
          const f = fileIo.openSync(this.partPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE);
          this.fd = f.fd;
          this.writeOffset = plan.writeOffset;
          fileIo.lseek(this.fd, this.writeOffset);
        }
        this.fileOpened = true;
        this.plan = plan;
        return true;
      }
      if (this.fd >= 0) this.closeFd();
      if (plan.action === PlanAction.OverwriteTruncate) {
        if (plan.action === PlanAction.OverwriteTruncate && curOffset > 0) {
          DiagnosticsKit.shared().log('download', `服务端返回 200 忽略 Range，已清空重下 task=${this.taskId.substring(0, 8)}`);
        }
        const f = fileIo.openSync(this.partPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
        this.fd = f.fd;
        fileIo.truncateSync(this.fd, 0);
        this.writeOffset = 0;
      }
      fileIo.lseek(this.fd, this.writeOffset);
      this.plan = plan;
      this.fileOpened = true;
      this.windowStartMs = Date.now();
      this.windowStartBytes = this.writeOffset;
      this.onProgress({ downloadedBytes: this.writeOffset, totalBytes: plan.totalBytes, speedBytesPerSec: 0 });
      DiagnosticsKit.shared().log('download', `分块文件已就绪 task=${this.taskId.substring(0, 8)} status=${status} 起点=${this.writeOffset} 预期总大小=${plan.totalBytes}`);
      return true;
    } catch (e) {
      this.closeFd();
      this.deliver({
        kind: WorkerOutcomeKind.TransientError, httpStatus: status, message: '打开临时文件失败',
        nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
      });
      return false;
    }
  }

  private respHeader: Object | undefined = undefined;

  private writeBuf(buf: ArrayBuffer): boolean {
    if (this.cancelRequested || this.delivered) return false;
    if (this.fd < 0 || buf.byteLength === 0) return true;
    try {
      fileIo.lseek(this.fd, this.writeOffset);
      let writtenTotal = 0;
      while (writtenTotal < buf.byteLength) {
        const slice = buf.slice(writtenTotal, buf.byteLength);
        const n = fileIo.writeSync(this.fd, slice);
        if (n <= 0) throw new Error('writeSync returned 0');
        writtenTotal += n;
      }
      this.writeOffset += buf.byteLength;
      return true;
    } catch (e) {
      DownloadDao.shared().updateProgress(this.taskId, DownloadDao.shared().partialBytes(this.taskId), this.plan.totalBytes);
      this.deliver({
        kind: WorkerOutcomeKind.TransientError, httpStatus: 0, message: '写入沙箱临时文件失败',
        nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
      });
      return false;
    }
  }

  private reportProgress(): void {
    const now = Date.now();
    const elapsedSec = (now - this.windowStartMs) / 1000.0;
    let speed = 0;
    if (elapsedSec >= 0.4) {
      speed = (this.writeOffset - this.windowStartBytes) / Math.max(0.1, elapsedSec);
      this.windowStartMs = now;
      this.windowStartBytes = this.writeOffset;
    }
    DownloadDao.shared().updateProgress(this.taskId, this.writeOffset, this.plan.totalBytes);
    this.onProgress({ downloadedBytes: this.writeOffset, totalBytes: this.plan.totalBytes, speedBytesPerSec: speed });
  }

  private finishSuccess(): void {
    this.closeFd();
    const finalTotal = this.plan.totalBytes > 0 ? Math.max(this.plan.totalBytes, this.writeOffset) : this.writeOffset;
    if (this.writeOffset >= finalTotal || finalTotal <= 0) {
      // exact or unknown-total EOF: mark completed size = writeOffset
      DownloadDao.shared().updateProgress(this.taskId, this.writeOffset, this.writeOffset);
    } else {
      DownloadDao.shared().updateProgress(this.taskId, this.writeOffset, finalTotal);
    }
    DiagnosticsKit.shared().log('download', `CDN分块下载完成 task=${this.taskId.substring(0, 8)} 总字节=${this.writeOffset}`);
    this.deliver({
      kind: WorkerOutcomeKind.Finished, httpStatus: 200, message: '',
      nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
    });
  }

  private async executeChunks(): Promise<void> {
    const shortId = this.taskId.substring(0, 8);
    const backoffs: number[] = [2000, 4000, 8000, 15000];
    let firstLogged = false;
    while (!this.cancelRequested && !this.delivered) {
      let curOffset = DownloadDao.shared().partialBytes(this.taskId);
      if (this.fileOpened) curOffset = this.writeOffset;

      if (this.plan.totalBytes > 0 && curOffset >= this.plan.totalBytes) {
        this.finishSuccess();
        return;
      }

      const start = curOffset;
      let end = curOffset + TransferWorker.CHUNK_BYTES - 1;
      if (this.plan.totalBytes > 0 && end >= this.plan.totalBytes) end = this.plan.totalBytes - 1;
      const expectedLen = end - start + 1;

      const headers: Record<string, string> = {
        'User-Agent': AppConstants.userAgent,
        'Accept': AppConstants.acceptHeaderValue,
        'Range': `bytes=${start}-${end}`
      };
      const opt: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: headers,
        usingCache: false,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        maxLimit: TransferWorker.HTTP_MAX_LIMIT,
        connectTimeout: 12000,
        readTimeout: 30000
      };

      let chunkDone = false;
      let lastMsg = '';
      for (let attempt = 0; attempt < 5 && !this.cancelRequested && !this.delivered; attempt++) {
        // Official contract: one HttpRequest instance per request, destroy after use (never reuse a HttpRequest object).
        const activeReq = http.createHttp();
        this.req = activeReq;
        try {
          if (!firstLogged) {
            firstLogged = true;
            DiagnosticsKit.shared().log('download', `发起CDN分块请求 task=${shortId} bytes=${start}-${end} url=${this.currentUrl.substring(0, 80)}`);
          }
          const resp = await activeReq.request(this.currentUrl, opt);
          try { activeReq.destroy(); } catch (e) {}
          if (this.req === activeReq) this.req = undefined;

          if (this.cancelRequested || this.delivered) {
            this.deliverCancelled();
            return;
          }

          const status = Number(resp.responseCode);
          this.respHeader = resp.header;
          if (status === 416 && this.plan.totalBytes <= 0) {
            const total = RangeSupport.parseUnsatisfiedContentRangeTotal(headerString(resp.header, 'content-range'));
            if (total !== undefined && total === start) {
              this.writeOffset = start;
              this.plan = new TransferPlan(PlanAction.Append, start, total, '416 确认未知总长度下载完成');
              this.finishSuccess();
              return;
            }
          }
          if (status === 403) {
            this.closeFd();
            if (this.imageFallbackList.length > 1 && this.imageTierIndex < this.imageFallbackList.length - 1) {
              this.advanceImageTier();
            } else {
              DownloadDao.shared().updateProgress(this.taskId, this.fileOpened ? this.writeOffset : DownloadDao.shared().partialBytes(this.taskId), this.plan.totalBytes);
              this.deliver({
                kind: WorkerOutcomeKind.NeedUrlRefresh, httpStatus: 403, message: '直链已过期（403）',
                nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
              });
            }
            return;
          }
          if (status === 404 && this.imageFallbackList.length > 1 && this.imageTierIndex < this.imageFallbackList.length - 1) {
            this.advanceImageTier();
            return;
          }
          if (status !== 200 && status !== 206) {
            this.closeFd();
            DownloadDao.shared().updateProgress(this.taskId, this.fileOpened ? this.writeOffset : DownloadDao.shared().partialBytes(this.taskId), this.plan.totalBytes);
            this.deliver({
              kind: WorkerOutcomeKind.HttpError, httpStatus: status, message: `HTTP ${status}`,
              nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
            });
            return;
          }

          if (!this.ensureFileOpen(status, start)) {
            if (!this.delivered) {
              this.deliver({
                kind: WorkerOutcomeKind.RangeMismatch, httpStatus: status, message: 'Range 状态异常',
                nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
              });
            }
            return;
          }

          const buf = resp.result as ArrayBuffer;
          const blen = (buf !== undefined && buf !== null && typeof buf.byteLength === 'number') ? buf.byteLength : 0;
          if (blen === 0) {
            this.closeFd();
            DownloadDao.shared().updateProgress(this.taskId, this.writeOffset, this.plan.totalBytes);
            if (this.plan.totalBytes <= 0) {
              this.finishSuccess();
            } else {
              this.deliver({
                kind: WorkerOutcomeKind.TransientError, httpStatus: status, message: '服务端返回空数据分片',
                nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
              });
            }
            return;
          }

          if (!this.writeBuf(buf)) return;
          this.reportProgress();

          if (status === 200) {
            this.finishSuccess();
            return;
          }
          if (this.plan.totalBytes > 0 && this.writeOffset >= this.plan.totalBytes) {
            this.finishSuccess();
            return;
          }
          if (blen < expectedLen) {
            this.plan.totalBytes = this.writeOffset;
            this.finishSuccess();
            return;
          }
          chunkDone = true;
          break;
        } catch (e) {
          // Drop broken/timed-out connection so the next retry opens a clean connection instead of reusing a dead one
          try { activeReq.destroy(); } catch (e2) {}
          if (this.req === activeReq) this.req = undefined;
          if (this.cancelRequested || this.delivered) {
            if (!this.delivered) this.deliverCancelled();
            return;
          }
          let msg = '';
          try { msg = JSON.stringify(e); } catch (_) {}
          if (msg.length === 0 || msg === '{}') msg = e instanceof Error ? e.message : '网络请求失败';
          lastMsg = msg;
          DownloadDao.shared().updateProgress(this.taskId, this.fileOpened ? this.writeOffset : DownloadDao.shared().partialBytes(this.taskId), this.plan.totalBytes);
          if (attempt < 4) {
            const delay = backoffs[attempt];
            DownloadDao.shared().updateProgress(this.taskId, this.fileOpened ? this.writeOffset : DownloadDao.shared().partialBytes(this.taskId), this.plan.totalBytes);
            DiagnosticsKit.shared().log('download', `分块超时/中断，退避重连(${attempt + 1}/4 等${delay}ms) task=${shortId} offset=${start} err=${msg.substring(0, 120)}`);
            // Notify UI waiting state via speed callback = -1 (reconnect backoff indicator)
            this.onProgress({ downloadedBytes: this.fileOpened ? this.writeOffset : DownloadDao.shared().partialBytes(this.taskId), totalBytes: this.plan.totalBytes, speedBytesPerSec: -1 });
            await new Promise<void>((resolve: () => void) => { setTimeout(resolve, delay); });
            if (this.cancelRequested || this.delivered) {
              if (!this.delivered) this.deliverCancelled();
              return;
            }
            this.onProgress({ downloadedBytes: this.fileOpened ? this.writeOffset : DownloadDao.shared().partialBytes(this.taskId), totalBytes: this.plan.totalBytes, speedBytesPerSec: 0 });
          } else {
            DiagnosticsKit.shared().log('download', `分块5次尝试均失败 task=${shortId} offset=${start} err=${msg.substring(0, 160)}`);
          }
        }
      }

      if (this.cancelRequested) {
        this.deliverCancelled();
        return;
      }
      if (this.delivered) return;
      if (!chunkDone) {
        this.closeFd();
        this.deliver({
          kind: WorkerOutcomeKind.TransientError, httpStatus: 0, message: `网络超时（已自动重试）：${lastMsg.substring(0, 100)}`,
          nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex
        });
        return;
      }
    }
    if (!this.delivered) {
      this.deliverCancelled();
    }
  }
}
