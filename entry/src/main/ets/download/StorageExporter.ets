import { fileIo } from '@kit.CoreFileKit';
import { fileShare } from '@kit.CoreFileKit';
import { picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { AppConstants } from '../core/AppConstants';
import { DownloadTask } from '../core/Models';
import { FileNamer } from '../core/FileNamer';
import { DownloadDao } from '../persistence/DownloadDao';
import { SettingsStore } from '../persistence/SettingsStore';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';

export interface ExportSuccessResult {
  destRef: string;
  fileSize: number;
  finalFileName: string;
  displayDirLabel: string;
}

export interface DirProbeResult {
  ok: boolean;
  usedDir: string;
  err: string;
}

/**
 * Stage B HarmonyOS file exporter.
 * Exports sandbox `.part` into user-authorized Download directory + subdir `X download` (D1).
 * D1 degradation: if subdir creation fails, write to root of chosen directory and update label honestly.
 * Red lines: DB commit BEFORE deleting `.part`; `pendingAuth` export reuses complete `.part` (0 network traffic).
 */
export class StorageExporter {
  private static instance: StorageExporter = new StorageExporter();
  static shared(): StorageExporter { return StorageExporter.instance; }

  private context: common.UIAbilityContext | undefined = undefined;

  init(context: common.UIAbilityContext): void {
    this.context = context;
    // Verify/repair persisted folder permission with a real write probe on cold start
    setTimeout(() => {
      this.verifyAndRepairConfiguredDir().catch(() => {});
    }, 800);
  }

  private dirWriteProbe(dirUri: string): DirProbeResult {
    const variants = this.uriVariants(dirUri);
    let lastErr = '';
    for (let i = 0; i < variants.length; i++) {
      const probePath = `${this.trimSlash(variants[i])}/.xdl_perm_probe_${Date.now()}.tmp`;
      let f: fileIo.File | undefined = undefined;
      try {
        f = fileIo.openSync(probePath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
        const buf = new Uint8Array([1, 2, 3, 4]).buffer;
        fileIo.writeSync(f.fd, buf);
        fileIo.closeSync(f);
        f = undefined;
        try { fileIo.unlinkSync(probePath); } catch (e2) {}
        return { ok: true, usedDir: variants[i], err: '' };
      } catch (e) {
        if (f !== undefined) { try { fileIo.closeSync(f); } catch (e3) {} }
        try { fileIo.unlinkSync(probePath); } catch (e4) {}
        lastErr = this.errText(e);
      }
    }
    return { ok: false, usedDir: dirUri, err: lastErr };
  }

  async verifyAndRepairConfiguredDir(): Promise<string> {
    const s = SettingsStore.shared();
    const cur = s.settings.harmonyRootDirUri;
    if (cur.length === 0) { this.sessionOnlyDir = false; return 'no_root'; }
    const ok1 = await this.persistDirPermission(cur);
    const usingSub1 = this.canUseSubDir(cur);
    const t1 = usingSub1 ? this.joinSubDirUri(cur) : cur;
    const probe1 = this.dirWriteProbe(t1);
    if (probe1.ok) {
      this.sessionOnlyDir = !ok1;
      if (s.settings.harmonyUsingSubDir !== usingSub1) s.setHarmonyRootDir(cur, usingSub1);
      DiagnosticsKit.shared().log('export', `目录写入验证通过（持久化=${ok1}，会话授权=${this.sessionOnlyDir}）`);
      return ok1 ? 'ok_cur' : 'session_ok';
    }
    // Write probe failed -> session expired after restart on non-persistable folder (e.g. Download): clear honestly
    this.sessionOnlyDir = false;
    s.setHarmonyRootDir('', false);
    DiagnosticsKit.shared().log('export', `原目录重启后会话授权已失效（持久化=${ok1} 写入错误=${probe1.err}），恢复未选择状态；完成文件将静默存入应用内导出目录`);
    return 'cleared_invalid';
  }

  restoreConfiguredDirPermission(): void {
    this.verifyAndRepairConfiguredDir().catch(() => {});
  }

  private errText(e: Object): string {
    try {
      const s = JSON.stringify(e);
      if (s !== '{}' && s.length > 2) return s.substring(0, 220);
    } catch (_) {}
    try { return String((e as Error).message); } catch (_) { return String(e); }
  }

  private uriVariants(p: string): string[] {
    const out: string[] = [p];
    try {
      const dec = decodeURIComponent(p);
      if (dec !== p) out.push(dec);
    } catch (e) {}
    return out;
  }

  /** Activate persisted folder permission (best effort; session-scoped fallback still applies in current process). */
  private async activateDirPermission(dirUri: string): Promise<boolean> {
    if (dirUri.length === 0) return false;
    const policies: fileShare.PolicyInfo[] = [{ uri: dirUri, operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE }];
    try {
      await fileShare.activatePermission(policies);
      return true;
    } catch (e) {
      DiagnosticsKit.shared().log('export', `目录权限激活失败: ${this.errText(e)}`);
      return false;
    }
  }

  async persistDirPermission(dirUri: string): Promise<boolean> {
    const policies: fileShare.PolicyInfo[] = [{ uri: dirUri, operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE }];
    let persisted = false;
    try {
      await fileShare.persistPermission(policies);
      persisted = true;
      DiagnosticsKit.shared().log('export', '目录权限持久化成功（FILE_ACCESS_PERSIST 已授予）');
    } catch (e) {
      DiagnosticsKit.shared().log('export', `持久化目录权限失败: ${this.errText(e)}`);
    }
    const activated = await this.activateDirPermission(dirUri);
    return persisted && activated;
  }

  /** Let user choose a download root folder once via DocumentViewPicker (FOLDER / DOWNLOAD mode). */
  sessionOnlyDir: boolean = false;

  private joinSubDirUri(parentUri: string): string {
    const base = this.trimSlash(parentUri);
    if (base.indexOf('://') >= 0) return `${base}/${encodeURIComponent(AppConstants.harmonySubDirName)}`;
    return `${base}/${AppConstants.harmonySubDirName}`;
  }

  async pickRootDirectory(): Promise<string | undefined> {
    if (this.context === undefined) return undefined;
    try {
      const docPicker = new picker.DocumentViewPicker(this.context);
      const opts = new picker.DocumentSelectOptions();
      opts.selectMode = picker.DocumentSelectMode.FOLDER;
      opts.defaultFilePathUri = 'file://docs/storage/Users/currentUser/Download';
      const uris = await docPicker.select(opts);
      if (uris.length === 0) return undefined;
      const rootUri = uris[0];
      const persisted = await this.persistDirPermission(rootUri);
      this.sessionOnlyDir = !persisted;
      // Verify real folder write (with properly %20-encoded subdir name) before declaring auth effective
      const usingSub = this.canUseSubDir(rootUri);
      const targetDir = usingSub ? this.joinSubDirUri(rootUri) : rootUri;
      const probe = this.dirWriteProbe(targetDir);
      if (!probe.ok) {
        DiagnosticsKit.shared().log('export', `目录选择后真实写入验证失败（会话授权也可能不可用）: ${probe.err}`);
        return undefined;
      }
      SettingsStore.shared().setHarmonyRootDir(rootUri, usingSub);
      DiagnosticsKit.shared().log('export', `目录授权已生效并通过真实写入验证：持久化=${persisted} 子目录=${usingSub} uri=${rootUri.substring(0, 90)}`);
      return rootUri;
    } catch (e) {
      DiagnosticsKit.shared().log('export', '选择下载目录被取消或失败');
      return undefined;
    }
  }

  hasConfiguredRoot(): boolean {
    return SettingsStore.shared().settings.harmonyRootDirUri.length > 0;
  }

  private canUseSubDir(rootUri: string): boolean {
    const subUri = this.joinSubDirUri(rootUri);
    const variants = this.uriVariants(subUri);
    for (let i = 0; i < variants.length; i++) {
      try {
        if (!fileIo.accessSync(variants[i])) fileIo.mkdirSync(variants[i], true);
        if (fileIo.accessSync(variants[i])) return true;
      } catch (e) {
        DiagnosticsKit.shared().log('export', `子目录创建尝试失败: ${this.errText(e)}`);
      }
    }
    return false;
  }

  private trimSlash(u: string): string {
    return u.endsWith('/') ? u.substring(0, u.length - 1) : u;
  }

  displayDirLabel(): string {
    const s = SettingsStore.shared().settings;
    if (s.harmonyRootDirUri.length === 0) {
      return `未选择（下载完成自动存入应用内导出目录）`;
    }
    const tail = this.readableTail(s.harmonyRootDirUri);
    const base = s.harmonyUsingSubDir ? `${tail}/${AppConstants.harmonySubDirName}` : `${tail}（子目录不可用，已降级保存到根目录）`;
    return this.sessionOnlyDir ? `${base}（会话授权，重启需重选）` : base;
  }

  private readableTail(uri: string): string {
    let clean = uri.split('?')[0];
    try { clean = decodeURIComponent(clean); } catch (e) {}
    const parts = clean.split('/').filter((p: string) => p.length > 0);
    const idxDownload = parts.map((p: string) => p.toLowerCase()).lastIndexOf('download');
    if (idxDownload >= 0) return parts.slice(idxDownload).join('/');
    return parts.slice(Math.max(0, parts.length - 2)).join('/');
  }

  private joinChild(dir: string, name: string): string {
    if (dir.indexOf('://') < 0) return `${this.trimSlash(dir)}/${name}`;
    return `${this.trimSlash(dir)}/${encodeURIComponent(name).replace(/%2F/g, '')}`;
  }

  private existsInDir(dirUri: string, name: string): boolean {
    try {
      const p = this.joinChild(dirUri, name);
      if (fileIo.accessSync(p)) return true;
      // Also check raw non-encoded form in case directory listing returns unencoded names
      const raw = `${this.trimSlash(dirUri)}/${name}`;
      if (fileIo.accessSync(raw)) return true;
    } catch (e) {}
    return false;
  }

  private lastWrittenPath: string = '';

  private async copyPartToDest(partPath: string, partBytes: number, destPath: string): Promise<number> {
    const src = fileIo.openSync(partPath, fileIo.OpenMode.READ_ONLY);
    const variants = this.uriVariants(destPath);
    let dst: fileIo.File | undefined = undefined;
    let lastErrMsg = '';
    let usedPath = destPath;
    for (let i = 0; i < variants.length; i++) {
      try {
        dst = fileIo.openSync(variants[i], fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
        usedPath = variants[i];
        break;
      } catch (e) {
        lastErrMsg = this.errText(e);
      }
    }
    if (dst === undefined) {
      try { fileIo.closeSync(src); } catch (e) {}
      throw new Error(lastErrMsg.length > 0 ? lastErrMsg : '打开目标文件失败');
    }
    this.lastWrittenPath = usedPath;
    try {
      fileIo.truncateSync(dst.fd, 0);
      fileIo.lseek(dst.fd, 0);
      const chunkSize = AppConstants.exportCopyChunkSizeBytes;
      const buf = new ArrayBuffer(chunkSize);
      let offset = 0;
      while (offset < partBytes) {
        fileIo.lseek(src.fd, offset);
        const want = Math.min(chunkSize, partBytes - offset);
        const readN = fileIo.readSync(src.fd, buf, { length: want, offset: 0 });
        if (readN <= 0) throw new Error('导出读取提前结束');
        fileIo.lseek(dst.fd, offset);
        // Write exact slice from buffer start: create exact-sized view slice
        const exact = buf.slice(0, readN);
        let wTotal = 0;
        while (wTotal < exact.byteLength) {
          const n = fileIo.writeSync(dst.fd, exact.slice(wTotal), { length: exact.byteLength - wTotal, offset: 0 });
          if (n <= 0) throw new Error('导出写入返回 0');
          wTotal += n;
        }
        offset += readN;
      }
      fileIo.truncateSync(dst.fd, partBytes);
      const outStat = fileIo.statSync(dst.fd);
      if (outStat.size !== partBytes) {
        throw new Error(`导出字节数不一致 (${outStat.size} != ${partBytes})`);
      }
      return outStat.size;
    } finally {
      try { fileIo.closeSync(src); } catch (e) {}
      try { fileIo.closeSync(dst); } catch (e) {}
    }
  }

  /** Export `.part` to user storage. allowPicker=false guarantees ZERO system picker dialogs (background auto-save). */
  async exportTaskToFile(task: DownloadTask, allowPicker: boolean = true): Promise<ExportSuccessResult> {
    const dao = DownloadDao.shared();
    const partPath = dao.partialFilePath(task.id);
    const partBytes = dao.partialBytes(task.id);
    if (partBytes <= 0 || !fileIo.accessSync(partPath)) {
      throw new Error('PART_MISSING: 沙箱临时文件不存在或为空');
    }

    const s = SettingsStore.shared();
    let rootUri = s.settings.harmonyRootDirUri;
    if (rootUri.length > 0) {
      try { await this.activateDirPermission(rootUri); } catch (e) {}
    }

    // Only explicit user actions may open the system folder picker. Background downloads NEVER pop a picker over UI.
    if (rootUri.length === 0 && allowPicker) {
      const picked = await this.pickRootDirectory();
      if (picked !== undefined) rootUri = picked;
    }
    let sandboxFallback = rootUri.length === 0;
    if (sandboxFallback) {
      rootUri = `${this.context?.filesDir ?? ''}/exports`;
      try { if (!fileIo.accessSync(rootUri)) fileIo.mkdirSync(rootUri, true); } catch (e) {}
      DiagnosticsKit.shared().log('export', '未配置默认保存目录，静默保存到应用内导出目录（不弹系统选择器）');
    }

    // D1: `X download` subdir for user-chosen folder; direct exports dir for sandbox fallback
    let targetDir = rootUri;
    let usingSub = false;
    if (!sandboxFallback) {
      const subDirUri = this.joinSubDirUri(rootUri);
      const variants = this.uriVariants(subDirUri);
      for (let i = 0; i < variants.length; i++) {
        try {
          if (!fileIo.accessSync(variants[i])) fileIo.mkdirSync(variants[i], true);
          if (fileIo.accessSync(variants[i])) {
            targetDir = variants[i];
            usingSub = true;
            break;
          }
        } catch (e) {
          DiagnosticsKit.shared().log('export', `子目录写入探测失败: ${this.errText(e)}`);
        }
      }
      if (s.settings.harmonyUsingSubDir !== usingSub) {
        s.setHarmonyRootDir(rootUri, usingSub);
      }
    }

    const finalName = FileNamer.uniquified(task.fileName, (n: string): boolean => this.existsInDir(targetDir, n));
    let destRef = this.joinChild(targetDir, finalName);
    let copiedSize = 0;
    let directOk = false;

    try {
      copiedSize = await this.copyPartToDest(partPath, partBytes, destRef);
      destRef = this.lastWrittenPath;
      directOk = true;
    } catch (e) {
      DiagnosticsKit.shared().log('export', `目标目录直接写入失败: ${this.errText(e)}`);
    }

    // Auto-fallback to app sandbox exports if chosen directory is not writable (never leave complete download stuck in pendingAuth)
    if (!directOk && !sandboxFallback) {
      const sbDir = `${this.context?.filesDir ?? ''}/exports`;
      try {
        if (!fileIo.accessSync(sbDir)) fileIo.mkdirSync(sbDir, true);
        const sbName = FileNamer.uniquified(task.fileName, (n: string): boolean => this.existsInDir(sbDir, n));
        const sbDest = `${this.trimSlash(sbDir)}/${sbName}`;
        copiedSize = await this.copyPartToDest(partPath, partBytes, sbDest);
        destRef = this.lastWrittenPath;
        sandboxFallback = true;
        usingSub = false;
        rootUri = sbDir;
        directOk = true;
        DiagnosticsKit.shared().log('export', `已自动降级保存到应用内导出目录: ${destRef}`);
      } catch (e2) {
        DiagnosticsKit.shared().log('export', `沙箱导出目录写入也失败: ${this.errText(e2)}`);
      }
    }

    if (!directOk) {
      if (!allowPicker) {
        throw new Error('保存文件写入失败，请重试');
      }
      if (this.context === undefined) throw new Error('上下文不可用，无法发起保存授权');
      const docPicker = new picker.DocumentViewPicker(this.context);
      const saveOpts = new picker.DocumentSaveOptions();
      saveOpts.newFileNames = [finalName];
      const savedUris = await docPicker.save(saveOpts);
      if (savedUris.length === 0) throw new Error('保存被取消');
      destRef = savedUris[0];
      copiedSize = await this.copyPartToDest(partPath, partBytes, destRef);
      destRef = this.lastWrittenPath;
    }

    if (copiedSize !== partBytes) {
      throw new Error('导出校验字节数不一致');
    }

    // RED LINE: Commit DB FIRST, then remove `.part` sandbox partial file.
    await dao.markCompleted(task.id, Date.now(), 'harmonyFile', destRef, copiedSize, finalName);
    dao.removePartialFile(task.id);

    DiagnosticsKit.shared().log('export', `已导出文件 (${usingSub ? AppConstants.harmonySubDirName : '根目录降级'}): ${finalName}`);
    const tail = this.readableTail(rootUri);
    const label = sandboxFallback ? '应用内导出目录（设置里可选默认保存目录）' : (usingSub ? `${tail}/${AppConstants.harmonySubDirName}` : tail);
    return { destRef: destRef, fileSize: copiedSize, finalFileName: finalName, displayDirLabel: label };
  }

  destExists(task: DownloadTask): boolean {
    if (!task.isCompleted() || task.destRef === undefined || task.destRef.length === 0) return false;
    try { return fileIo.accessSync(task.destRef); } catch (e) { return false; }
  }

  /** Local playable URI for IjkMediaPlayer (local-first playback without re-downloading). */
  playableUri(task: DownloadTask): string | undefined {
    if (!this.destExists(task)) return undefined;
    const ref = task.destRef ?? '';
    if (ref.indexOf('://') >= 0) return ref.replace(/ /g, '%20');
    return `file://${ref}`;
  }

  deleteExportedFile(task: DownloadTask): boolean {
    if (!task.isCompleted() || task.destRef === undefined || task.destRef.length === 0) return false;
    try {
      if (fileIo.accessSync(task.destRef)) {
        fileIo.unlinkSync(task.destRef);
        return true;
      }
      return true; // Already gone on user side -> consistent
    } catch (e) {
      DiagnosticsKit.shared().log('export', '删除原文件失败（权限可能已失效）');
      return false;
    }
  }

  /** Share / open exported file URI with system picker (via Want action.viewData if user wants external app). */
  buildOpenFileUri(task: DownloadTask): string | undefined {
    return task.destRef;
  }
}
