import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppConstants } from '../core/AppConstants';
import { utf8Decode } from '../core/Utf8';

export class DiagnosticsKit {
  private static instance: DiagnosticsKit = new DiagnosticsKit();
  static shared(): DiagnosticsKit { return DiagnosticsKit.instance; }

  private entries: string[] = [];
  private filesDir: string = '';

  initDir(filesDir: string): void {
    this.filesDir = filesDir;
    this.loadFromDisk();
  }

  private redact(text: string): string {
    let s = text;
    const re1 = new RegExp('(auth_token|ct0|csrftoken|authorization|cookie|password)([\\s:=\\"\\\']+)([^\\"\\\'\\s,;]{4,})', 'gi');
    s = s.replace(re1, '$1$2****');
    const re2 = new RegExp('(token|signature|sig|expires|key-pair-id)(=)([^&\\s]{4,})', 'gi');
    s = s.replace(re2, '$1$2****');
    if (s.length > AppConstants.diagnosticSingleMessageMaxChars) {
      s = s.substring(0, AppConstants.diagnosticSingleMessageMaxChars) + '…';
    }
    return s;
  }

  private logFilePath(): string {
    return this.filesDir.length > 0 ? `${this.filesDir}/xdl_diagnostics.log` : '';
  }

  private loadFromDisk(): void {
    try {
      const p = this.logFilePath();
      if (p.length === 0 || !fileIo.accessSync(p)) return;
      const f = fileIo.openSync(p, fileIo.OpenMode.READ_ONLY);
      try {
        const st = fileIo.statSync(f.fd);
        if (st.size > 0) {
          const buf = new ArrayBuffer(st.size);
          const n = fileIo.readSync(f.fd, buf);
          const text = utf8Decode(new Uint8Array(buf, 0, Math.min(n, st.size)));
          this.entries = text.split('\n').filter((l: string) => l.length > 0).slice(-AppConstants.diagnosticLogRingSize);
        }
      } finally {
        fileIo.closeSync(f);
      }
    } catch (e) {
      // Ignore log load errors
    }
  }

  log(category: string, message: string): void {
    const now = new Date();
    const hh = now.getHours() < 10 ? `0${now.getHours()}` : `${now.getHours()}`;
    const mm = now.getMinutes() < 10 ? `0${now.getMinutes()}` : `${now.getMinutes()}`;
    const ss = now.getSeconds() < 10 ? `0${now.getSeconds()}` : `${now.getSeconds()}`;
    const line = `${now.getFullYear()}-${now.getMonth() + 1}-${now.getDate()} ${hh}:${mm}:${ss} [${category}] ${this.redact(message)}`;
    hilog.warn(0x0001, 'XDL', '%{public}s', line);
    this.entries.push(line);
    if (this.entries.length > AppConstants.diagnosticLogRingSize) {
      this.entries.splice(0, this.entries.length - AppConstants.diagnosticLogRingSize);
    }
    // Persist asynchronously (best effort, never block main flow)
    setTimeout(() => { this.flushToDisk(); }, 0);
  }

  private flushToDisk(): void {
    try {
      const p = this.logFilePath();
      if (p.length === 0) return;
      const f = fileIo.openSync(p, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(f.fd, this.entries.join('\n'));
      } finally {
        fileIo.closeSync(f);
      }
    } catch (e) {
      // Ignore disk write errors
    }
  }

  recentEntries(): string[] {
    return this.entries.slice();
  }

  exportFile(): string {
    const dir = this.filesDir + '/export_logs';
    try { fileIo.mkdirSync(dir, true); } catch (e) {}
    const p = `${dir}/XDL-diagnostics-${Date.now()}.log`;
    const f = fileIo.openSync(p, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(f.fd, this.entries.join('\n'));
    } finally {
      fileIo.closeSync(f);
    }
    return p;
  }

  static shouldWarnExpiry(expirationMs: number, nowMs: number): boolean {
    const diff = expirationMs - nowMs;
    return diff > -86400000 && diff <= AppConstants.signingWarnAheadDays * 86400000;
  }
}
