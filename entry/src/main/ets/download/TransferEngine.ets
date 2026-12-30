import { http } from '@kit.NetworkKit';
import { fileIo } from '@kit.CoreFileKit';
import { AppConstants } from '../core/AppConstants';
import { RangeSupport } from '../core/RangeSupport';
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

// FIFO shared by all transfers, retries and metadata probes. A request owns one slot until destroy.
export class RequestPool {
  private static active: Set<http.HttpRequest> = new Set<http.HttpRequest>();
  private static waiting: Array<() => void> = [];

  static async acquire(): Promise<http.HttpRequest> {
    if (RequestPool.active.size + RequestPool.reserved >= AppConstants.maxDownloadRequests) {
      await new Promise<void>((resolve: () => void) => { RequestPool.waiting.push(resolve); });
      RequestPool.reserved--;
    }
    const request = http.createHttp();
    RequestPool.active.add(request);
    return request;
  }

  private static reserved: number = 0;

  static release(request: http.HttpRequest): void {
    if (!RequestPool.active.delete(request)) return;
    try { request.destroy(); } catch (e) {}
    const next = RequestPool.waiting.shift();
    if (next !== undefined) {
      RequestPool.reserved++;
      next();
    }
  }
}

export async function probeSize(url: string): Promise<number> {
  for (let i = 0; i < 2; i++) {
    const request = await RequestPool.acquire();
    try {
      const headers: Record<string, string> = {
        'User-Agent': AppConstants.userAgent, 'Accept-Encoding': 'identity'
      };
      if (i === 1) headers['Range'] = 'bytes=0-0';
      const response = await request.request(url, {
        method: i === 0 ? http.RequestMethod.HEAD : http.RequestMethod.GET,
        header: headers, usingCache: false, maxLimit: 1024,
        expectDataType: http.HttpDataType.ARRAY_BUFFER, connectTimeout: 6000, readTimeout: 6000
      });
      if (headerString(response.header, 'content-type').includes('text/html')) continue;
      const length = RangeSupport.probeLength(Number(response.responseCode),
        headerString(response.header, 'content-length'), headerString(response.header, 'content-range'));
      if (length > 0) return length;
    } catch (e) {
      // A refused HEAD or missing length does not change the queue state.
    } finally {
      RequestPool.release(request);
    }
  }
  return -1;
}

class Chunk {
  start: number;
  end: number;
  response?: http.HttpResponse;
  error: string = '';
  tooLarge: boolean = false;

  constructor(start: number, end: number) {
    this.start = start;
    this.end = end;
  }
}

function writeAll(fd: number, data: ArrayBuffer): void {
  let written = 0;
  while (written < data.byteLength) {
    const n = fileIo.writeSync(fd, written === 0 ? data : data.slice(written));
    if (n <= 0) throw new Error('写入临时文件失败');
    written += n;
  }
}

// Keep only a bounded window in memory. Commit completed ranges in order so file length is a safe resume offset.
export class TransferWorker {
  private static readonly CHUNK_BYTES: number = 1024 * 1024;
  private taskId: string;
  private currentUrl: string;
  private partPath: string;
  private imageFallbackList: string[];
  private imageTierIndex: number;
  private threads: number;
  private forceFull: boolean;
  private requests: Set<http.HttpRequest> = new Set<http.HttpRequest>();
  private delivered: boolean = false;
  private offset: number;
  private total: number = -1;
  private validator: string = '';
  private fd: number = -1;
  private sampleStart: number = Date.now();
  private sampleBytes: number;
  private speed: number = 0;
  private onProgress: (p: TransferProgress) => void;
  private finishFn?: (o: TransferOutcome) => void;

  constructor(taskId: string, remoteUrl: string, imageFallbackUrls: string[], startTier: number,
    onProgress: (p: TransferProgress) => void, threads: number = 0, forceFull: boolean = false) {
    this.taskId = taskId;
    this.currentUrl = remoteUrl;
    this.partPath = DownloadDao.shared().partialFilePath(taskId);
    this.imageFallbackList = imageFallbackUrls;
    this.imageTierIndex = startTier;
    this.threads = threads;
    this.forceFull = forceFull;
    this.onProgress = onProgress;
    this.offset = DownloadDao.shared().partialBytes(taskId);
    this.sampleBytes = this.offset;
  }

  run(): Promise<TransferOutcome> {
    return new Promise<TransferOutcome>((resolve: (outcome: TransferOutcome) => void) => {
      this.finishFn = resolve;
      this.download().catch((e: Error) => {
        this.finish(WorkerOutcomeKind.TransientError, 0, e.message || '下载中断');
      });
    });
  }

  requestCancel(): void {
    this.finish(WorkerOutcomeKind.CancelledByPause, 0, '已暂停');
  }

  private closeFile(): void {
    if (this.fd < 0) return;
    try { fileIo.closeSync(this.fd); } catch (e) {}
    this.fd = -1;
  }

  private finish(kind: WorkerOutcomeKind, status: number, message: string): void {
    if (this.delivered) return;
    this.delivered = true;
    this.closeFile();
    this.requests.forEach((request: http.HttpRequest) => { RequestPool.release(request); });
    this.requests.clear();
    if (this.forceFull) {
      try { fileIo.unlinkSync(this.partPath + '.full'); } catch (e) {}
    }
    const actual = DownloadDao.shared().partialBytes(this.taskId);
    if (kind === WorkerOutcomeKind.Finished && (actual <= 0 || actual !== this.total)) {
      kind = WorkerOutcomeKind.TransientError;
      message = '文件大小不匹配';
    }
    DownloadDao.shared().updateProgress(this.taskId, actual, this.total);
    if (this.finishFn !== undefined) {
      this.finishFn({ kind: kind, httpStatus: status, message: message,
        nextImageUrl: this.currentUrl, nextImageTier: this.imageTierIndex });
    }
  }

  private httpFailure(status: number): void {
    if ((status === 403 || status === 404) && this.imageTierIndex + 1 < this.imageFallbackList.length) {
      this.closeFile();
      DownloadDao.shared().removePartialFile(this.taskId);
      this.currentUrl = this.imageFallbackList[++this.imageTierIndex];
      this.finish(WorkerOutcomeKind.NeedImageFallback, status, '切换清晰度档位');
    } else if (status === 403) {
      this.finish(WorkerOutcomeKind.NeedUrlRefresh, status, '直链已过期');
    } else {
      this.finish(WorkerOutcomeKind.HttpError, status, 'HTTP ' + status);
    }
  }

  private report(): void {
    const now = Date.now();
    if (now - this.sampleStart >= 400) {
      this.speed = (this.offset - this.sampleBytes) * 1000 / (now - this.sampleStart);
      this.sampleStart = now;
      this.sampleBytes = this.offset;
    }
    DownloadDao.shared().updateProgress(this.taskId, this.offset, this.total);
    this.onProgress({ downloadedBytes: this.offset, totalBytes: this.total, speedBytesPerSec: this.speed });
  }

  private async fetch(start: number, end: number): Promise<Chunk> {
    const chunk = new Chunk(start, end);
    const headers: Record<string, string> = {
      'User-Agent': AppConstants.userAgent, 'Accept': AppConstants.acceptHeaderValue,
      'Accept-Encoding': 'identity', 'Range': 'bytes=' + start + '-' + end
    };
    if (this.validator.length > 0) headers['If-Range'] = this.validator;
    const backoffs: number[] = [2000, 4000, 8000, 15000];
    for (let i = 0; !this.delivered && i <= backoffs.length; i++) {
      const request = await RequestPool.acquire();
      if (this.delivered) {
        RequestPool.release(request);
        return chunk;
      }
      this.requests.add(request);
      try {
        chunk.response = await request.request(this.currentUrl, {
          method: http.RequestMethod.GET, header: headers, usingCache: false,
          expectDataType: http.HttpDataType.ARRAY_BUFFER, maxLimit: TransferWorker.CHUNK_BYTES,
          connectTimeout: 12000, readTimeout: 30000
        });
        return chunk;
      } catch (e) {
        chunk.error = JSON.stringify(e) || '网络请求失败';
        if (chunk.error.includes('2300063') || (e instanceof Error && e.message.includes('Maximum file size'))) {
          chunk.tooLarge = true;
          return chunk;
        }
      } finally {
        this.requests.delete(request);
        RequestPool.release(request);
      }
      if (this.delivered || i === backoffs.length) break;
      if (start === this.offset) {
        this.onProgress({ downloadedBytes: this.offset, totalBytes: this.total, speedBytesPerSec: -1 });
      }
      DiagnosticsKit.shared().log('download', '重试分片 offset=' + start + ' delay=' + backoffs[i]);
      await new Promise<void>((resolve: () => void) => { setTimeout(resolve, backoffs[i]); });
    }
    return chunk;
  }

  private async download(): Promise<void> {
    const dir = DownloadDao.shared().partialDir();
    if (!fileIo.accessSync(dir)) fileIo.mkdirSync(dir, true);
    if (this.forceFull) {
      await this.fullDownload();
      return;
    }
    const pending: Array<Promise<Chunk>> = [];
    let next = this.offset;
    let first = true;
    while (!this.delivered) {
      const limit = RangeSupport.width(this.threads, this.total);
      while (pending.length < limit && (this.total < 0 || next < this.total)) {
        const size = first ? AppConstants.downloadChunkSizeBytes : TransferWorker.CHUNK_BYTES;
        const end = this.total > 0 ? Math.min(this.total, next + size) - 1 : next + size - 1;
        pending.push(this.fetch(next, end));
        next = end + 1;
      }
      const chunk = await pending.shift()!;
      if (this.delivered) return;
      const resp = chunk.response;
      if (resp === undefined) {
        this.finish(chunk.tooLarge ? WorkerOutcomeKind.RangeMismatch : WorkerOutcomeKind.TransientError,
          0, chunk.tooLarge ? '服务端忽略分片范围' : '分片请求失败 ' + chunk.error.substring(0, 80));
        return;
      }
      const status = Number(resp.responseCode);
      const range = headerString(resp.header, 'content-range');
      if (status === 416 && this.total < 0 && this.offset > 0 &&
          RangeSupport.parseUnsatisfiedContentRangeTotal(range) === this.offset) {
        this.total = this.offset;
        this.finish(WorkerOutcomeKind.Finished, status, '');
        return;
      }
      if (status === 416 || status === 400 || (status === 200 && !first)) {
        this.finish(WorkerOutcomeKind.RangeMismatch, status, '服务端不支持分片下载');
        return;
      }
      if (status !== 200 && status !== 206) {
        this.httpFailure(status);
        return;
      }
      const data = resp.result as ArrayBuffer;
      const len = Number(headerString(resp.header, 'content-length'));
      if (!data || !data.byteLength || (len > 0 && data.byteLength !== len) ||
          headerString(resp.header, 'content-type').includes('text/html')) {
        this.finish(WorkerOutcomeKind.TransientError, status, '服务端返回的分片无效');
        return;
      }
      if (status === 206) {
        const cr = RangeSupport.parseContentRange(range);
        const tag = headerString(resp.header, 'etag');
        if (!cr || chunk.start !== this.offset || cr.start !== chunk.start || cr.end > chunk.end ||
            cr.end - cr.start + 1 !== data.byteLength || (this.total > 0 && cr.total !== this.total) ||
            (cr.total !== undefined && cr.end !== Math.min(chunk.end, cr.total - 1)) ||
            (this.validator.length > 0 && tag.length > 0 && this.validator !== tag)) {
          this.finish(WorkerOutcomeKind.RangeMismatch, status, '分片范围不匹配');
          return;
        }
        if (first && !tag.startsWith('W/')) this.validator = tag;
        this.total = cr.total ?? -1;
      } else {
        this.offset = 0;
        this.sampleBytes = 0;
        this.total = data.byteLength;
      }
      if (first) {
        this.fd = fileIo.openSync(this.partPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE).fd;
        if (status === 200) fileIo.truncateSync(this.fd, 0);
        fileIo.lseek(this.fd, this.offset);
        first = false;
      }
      writeAll(this.fd, data);
      this.offset += data.byteLength;
      this.report();
      if (this.offset === this.total) {
        this.finish(WorkerOutcomeKind.Finished, status, '');
        return;
      }
      if (pending.length === 0) next = this.offset;
    }
  }

  // Streaming fallback for CDNs which ignore Range, including bodies larger than maxLimit.
  // Status is only final at EOF. Never let an error page become a resumable .part.
  private async fullDownload(): Promise<void> {
    const request = await RequestPool.acquire();
    if (this.delivered) {
      RequestPool.release(request);
      return;
    }
    this.requests.add(request);
    const temp = this.partPath + '.full';
    this.fd = fileIo.openSync(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC).fd;
    this.offset = 0;
    this.sampleBytes = 0;
    let headers: Object | undefined = undefined;
    let lastReport = Date.now();
    request.on('headersReceive', (header: Object) => { headers = header; });
    request.on('dataReceive', (data: ArrayBuffer) => {
      if (this.delivered) return;
      try {
        writeAll(this.fd, data);
        this.offset += data.byteLength;
        if (Date.now() - lastReport >= 400) {
          lastReport = Date.now();
          const speed = this.offset * 1000 / Math.max(1, Date.now() - this.sampleStart);
          this.onProgress({ downloadedBytes: this.offset, totalBytes: Number(headerString(headers, 'content-length')),
            speedBytesPerSec: speed });
        }
      } catch (e) {
        this.finish(WorkerOutcomeKind.TransientError, 0, '写入临时文件失败');
      }
    });
    const status = await request.requestInStream(this.currentUrl, {
      method: http.RequestMethod.GET, header: { 'User-Agent': AppConstants.userAgent, 'Accept-Encoding': 'identity' },
      usingCache: false, connectTimeout: 12000, readTimeout: 30000
    });
    if (this.delivered) return;
    this.closeFile();
    if (status !== 200) {
      this.httpFailure(status);
      return;
    }
    const size = Number(headerString(headers, 'content-length'));
    if (this.offset <= 0 || (size > 0 && size !== this.offset) || headerString(headers, 'content-type').includes('text/html')) {
      this.finish(WorkerOutcomeKind.TransientError, status, '完整下载长度不匹配');
      return;
    }
    fileIo.renameSync(temp, this.partPath);
    this.total = this.offset;
    this.finish(WorkerOutcomeKind.Finished, status, '');
  }
}
