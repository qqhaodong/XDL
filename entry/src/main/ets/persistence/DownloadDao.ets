import { fileIo } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { AppConstants } from '../core/AppConstants';
import {
  DownloadTask, MediaKind, SourceKind, TaskStatus, PauseReason,
  UnifiedMediaItem, isItemSelectable, itemDedupeKey, PauseReason as PR
} from '../core/Models';
import { FileNamer } from '../core/FileNamer';
import { RdbDatabase, RdbScalar, strVal, numVal, optStrVal, optNumVal } from './RdbDatabase';

export interface BatchEnqueueResult {
  addedTasks: DownloadTask[];
  skippedCount: number;
  autoDownloadApplied: boolean;
}

export interface BatchSummary {
  totalSelected: number;
  actionableCount: number;
  skippedCount: number;
}

const SELECT_COLS: string =
  'id, dedupe_key, tweet_id, tweet_url, kind, video_index, image_media_key, media_order, ' +
  'file_name, quality, quality_label, format, width, height, remote_url, source_kind, origin_tab, ' +
  'thumb_local_path, thumb_remote_url, total_bytes, downloaded_bytes, status, pause_reason, ' +
  'pending_save, error_code, error_message, created_at, completed_at, dest_type, dest_ref, ' +
  'file_size_saved, last_play_position_ms, batch_id, origin_user_id';

function genUuid(): string {
  const hex = '0123456789abcdef';
  let s = '';
  for (let i = 0; i < 36; i++) {
    if (i === 8 || i === 13 || i === 18 || i === 23) {
      s += '-';
    } else if (i === 14) {
      s += '4';
    } else if (i === 19) {
      s += hex.charAt(8 + Math.floor(Math.random() * 4));
    } else {
      s += hex.charAt(Math.floor(Math.random() * 16));
    }
  }
  return s;
}

export function makeUuid(): string { return genUuid(); }

function parseKind(s: string): MediaKind {
  if (s === MediaKind.Gif) return MediaKind.Gif;
  if (s === MediaKind.Image) return MediaKind.Image;
  return MediaKind.Video;
}

function parseSourceKind(s: string): SourceKind {
  return s === SourceKind.Quoted ? SourceKind.Quoted : SourceKind.SelfMedia;
}

function parseStatus(s: string): TaskStatus {
  switch (s) {
    case TaskStatus.Queued: return TaskStatus.Queued;
    case TaskStatus.Downloading: return TaskStatus.Downloading;
    case TaskStatus.Paused: return TaskStatus.Paused;
    case TaskStatus.WaitingWifi: return TaskStatus.WaitingWifi;
    case TaskStatus.Preparing: return TaskStatus.Preparing;
    case TaskStatus.Saving: return TaskStatus.Saving;
    case TaskStatus.PendingAuth: return TaskStatus.PendingAuth;
    case TaskStatus.Failed: return TaskStatus.Failed;
    default: return TaskStatus.Completed;
  }
}

function parsePauseReason(s: string | undefined): PauseReason | undefined {
  switch (s) {
    case PR.User: return PR.User;
    case PR.AutoStartOff: return PR.AutoStartOff;
    case PR.Wifi: return PR.Wifi;
    case PR.Network: return PR.Network;
    case PR.System: return PR.System;
    case PR.SystemRestart: return PR.SystemRestart;
    default: return undefined;
  }
}

export class DownloadDao {
  private static instance: DownloadDao = new DownloadDao();
  static shared(): DownloadDao { return DownloadDao.instance; }

  private filesDir: string = '';
  private activeSQLList: string = "'queued','downloading','paused','waitingWifi','preparing','saving','pendingAuth'";
  // Serial write chain so BEGIN/COMMIT never interleave across concurrent callers
  private writeChain: Promise<void> = Promise.resolve();

  private runExclusive<T>(fn: () => Promise<T>): Promise<T> {
    const next: Promise<T> = this.writeChain.then(fn, fn);
    this.writeChain = next.then(() => {}, () => {});
    return next;
  }

  init(context: common.UIAbilityContext): void {
    this.filesDir = context.filesDir;
    try {
      const dir = this.partialDir();
      if (!fileIo.accessSync(dir)) fileIo.mkdirSync(dir, true);
    } catch (e) {
      // Ignore directory creation failure until write time
    }
  }

  partialDir(): string {
    return `${this.filesDir}/${AppConstants.harmonyPartialRelativeDir}`;
  }

  partialFilePath(taskId: string): string {
    const safe = taskId.replace(/[^A-Za-z0-9_-]/g, '');
    return `${this.partialDir()}/${safe}${AppConstants.partialFileSuffix}`;
  }

  removePartialFile(taskId: string): void {
    try {
      const p = this.partialFilePath(taskId);
      if (fileIo.accessSync(p)) fileIo.unlinkSync(p);
    } catch (e) {}
  }

  partialBytes(taskId: string): number {
    try {
      const p = this.partialFilePath(taskId);
      if (!fileIo.accessSync(p)) return 0;
      return fileIo.statSync(p).size;
    } catch (e) {
      return 0;
    }
  }

  partialStorageBytes(): number {
    let total = 0;
    try {
      const dir = this.partialDir();
      if (!fileIo.accessSync(dir)) return 0;
      const names = fileIo.listFileSync(dir);
      for (let i = 0; i < names.length; i++) {
        try { total += fileIo.statSync(`${dir}/${names[i]}`).size; } catch (e) {}
      }
    } catch (e) {}
    return total;
  }

  private rowToTask(m: Map<string, string | number | undefined>): DownloadTask {
    const t = new DownloadTask();
    t.id = strVal(m, 'id');
    t.dedupeKey = strVal(m, 'dedupe_key');
    t.tweetId = strVal(m, 'tweet_id');
    t.tweetUrl = strVal(m, 'tweet_url');
    t.kind = parseKind(strVal(m, 'kind', 'video'));
    t.videoIndex = optNumVal(m, 'video_index');
    t.imageMediaKey = optStrVal(m, 'image_media_key');
    t.mediaOrder = numVal(m, 'media_order', 1);
    t.fileName = strVal(m, 'file_name');
    t.quality = strVal(m, 'quality');
    t.qualityLabel = strVal(m, 'quality_label');
    t.format = strVal(m, 'format', 'mp4');
    t.width = optNumVal(m, 'width');
    t.height = optNumVal(m, 'height');
    t.remoteUrl = strVal(m, 'remote_url');
    t.sourceKind = parseSourceKind(strVal(m, 'source_kind', 'self'));
    t.originTab = strVal(m, 'origin_tab', 'home');
    t.thumbLocalPath = optStrVal(m, 'thumb_local_path');
    t.thumbRemoteUrl = optStrVal(m, 'thumb_remote_url');
    t.totalBytes = numVal(m, 'total_bytes', -1);
    t.downloadedBytes = numVal(m, 'downloaded_bytes', 0);
    t.status = parseStatus(strVal(m, 'status', 'paused'));
    t.pauseReason = parsePauseReason(optStrVal(m, 'pause_reason'));
    t.pendingSave = numVal(m, 'pending_save', 0) === 1;
    t.errorCode = optStrVal(m, 'error_code');
    t.errorMessage = optStrVal(m, 'error_message');
    t.createdAt = numVal(m, 'created_at', 0);
    t.completedAt = optNumVal(m, 'completed_at');
    t.destType = optStrVal(m, 'dest_type');
    t.destRef = optStrVal(m, 'dest_ref');
    t.fileSizeSaved = optNumVal(m, 'file_size_saved');
    t.lastPlayPositionMs = numVal(m, 'last_play_position_ms', 0);
    t.batchId = strVal(m, 'batch_id');
    t.originUserId = strVal(m, 'origin_user_id');
    return t;
  }

  fetchAll(): DownloadTask[] {
    const db = RdbDatabase.shared();
    const rows = db.queryDetailed(`SELECT ${SELECT_COLS} FROM download_tasks`);
    const list = rows.map((r: Map<string, string | number | undefined>) => this.rowToTask(r));
    const active = list.filter((t: DownloadTask) => !t.isCompleted).sort((a: DownloadTask, b: DownloadTask) => b.createdAt - a.createdAt);
    const done = list.filter((t: DownloadTask) => t.isCompleted).sort((a: DownloadTask, b: DownloadTask) => (b.completedAt ?? 0) - (a.completedAt ?? 0));
    return active.concat(done);
  }

  fetchById(id: string): DownloadTask | undefined {
    const rows = RdbDatabase.shared().queryDetailed(`SELECT ${SELECT_COLS} FROM download_tasks WHERE id = ?`, [id]);
    if (rows.length === 0) return undefined;
    return this.rowToTask(rows[0]);
  }

  activeDedupeKeys(): Map<string, boolean> {
    const out: Map<string, boolean> = new Map<string, boolean>();
    const rows = RdbDatabase.shared().queryDetailed(`SELECT dedupe_key FROM download_tasks WHERE status IN (${this.activeSQLList})`);
    for (let i = 0; i < rows.length; i++) out.set(strVal(rows[i], 'dedupe_key'), true);
    return out;
  }

  downloadedDedupeKeys(): Map<string, boolean> {
    const out: Map<string, boolean> = new Map<string, boolean>();
    const rows = RdbDatabase.shared().queryDetailed("SELECT DISTINCT dedupe_key FROM download_tasks WHERE status = 'completed'");
    for (let i = 0; i < rows.length; i++) out.set(strVal(rows[i], 'dedupe_key'), true);
    return out;
  }

  activeCount(): number {
    if (!RdbDatabase.shared().isReady()) return 0;
    const rows = RdbDatabase.shared().queryDetailed(`SELECT COUNT(*) AS c FROM download_tasks WHERE status IN (${this.activeSQLList})`);
    return rows.length > 0 ? numVal(rows[0], 'c', 0) : 0;
  }

  nonCompletedTweetIds(): string[] {
    const rows = RdbDatabase.shared().queryDetailed("SELECT DISTINCT tweet_id FROM download_tasks WHERE status != 'completed'");
    return rows.map((r: Map<string, string | number | undefined>) => strVal(r, 'tweet_id'));
  }

  /** D6 red line: autoDownload is read ONLY here at enqueue time. Flipping the setting never touches existing rows. */
  enqueueBatch(items: UnifiedMediaItem[], createdAt: Date, autoDownload: boolean, originUserId: string): Promise<BatchEnqueueResult> {
    return this.runExclusive(async (): Promise<BatchEnqueueResult> => {
      const db = RdbDatabase.shared();
      db.beginTransaction();
      try {
        const existRows = db.queryDetailed(`SELECT dedupe_key FROM download_tasks WHERE status IN (${this.activeSQLList})`);
        const existingKeys: Map<string, boolean> = new Map<string, boolean>();
        for (let i = 0; i < existRows.length; i++) existingKeys.set(strVal(existRows[i], 'dedupe_key'), true);
        const seenInBatch: Map<string, boolean> = new Map<string, boolean>();
        const selected: UnifiedMediaItem[] = [];
        for (let i = 0; i < items.length; i++) {
          const it = items[i];
          if (!isItemSelectable(it)) continue;
          const dk = itemDedupeKey(it);
          if (existingKeys.has(dk) || seenInBatch.has(dk)) continue;
          seenInBatch.set(dk, true);
          selected.push(it);
        }
        if (selected.length === 0) {
          db.commit();
          return { addedTasks: [], skippedCount: items.length, autoDownloadApplied: autoDownload };
        }

        const batchId = genUuid();
        const createdMs = createdAt.getTime();
        const nameRows = db.queryDetailed("SELECT file_name FROM download_tasks WHERE status != 'completed'");
        const existingNames: Map<string, boolean> = new Map<string, boolean>();
        for (let i = 0; i < nameRows.length; i++) existingNames.set(strVal(nameRows[i], 'file_name'), true);

        const out: DownloadTask[] = [];
        const qmarks: string = '?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?';
        for (let idx = 0; idx < selected.length; idx++) {
          const u = selected[idx];
          const rawName = FileNamer.makeFileName(u, selected, createdAt);
          const finalName = FileNamer.uniquified(rawName, (n: string): boolean => existingNames.has(n));
          existingNames.set(finalName, true);
          const st: TaskStatus = autoDownload ? TaskStatus.Queued : TaskStatus.Paused;
          const pr: string | null = autoDownload ? null : PR.AutoStartOff;
          const id = genUuid();
          const w = u.width > 0 ? u.width : null;
          const h = u.height > 0 ? u.height : null;
          const args: RdbScalar[] = [
            id, itemDedupeKey(u), u.tweetId, u.tweetUrl, u.kind, u.videoIndex ?? null, u.imageMediaKey ?? null,
            u.mediaOrder, finalName, u.quality, u.qualityLabel, u.format, w, h,
            u.remoteUrl, u.sourceKind, u.originTab, null, u.thumbRemoteUrl ?? null,
            -1, 0, st, pr, 0, null, null, createdMs, null, null, null, null, 0, batchId, originUserId
          ];
          await db.execute(`INSERT INTO download_tasks (${SELECT_COLS}) VALUES (${qmarks})`, args);

          const t = new DownloadTask();
          t.id = id;
          t.dedupeKey = itemDedupeKey(u);
          t.tweetId = u.tweetId;
          t.tweetUrl = u.tweetUrl;
          t.kind = u.kind;
          t.videoIndex = u.videoIndex;
          t.imageMediaKey = u.imageMediaKey;
          t.mediaOrder = u.mediaOrder;
          t.fileName = finalName;
          t.quality = u.quality;
          t.qualityLabel = u.qualityLabel;
          t.format = u.format;
          t.width = u.width;
          t.height = u.height;
          t.remoteUrl = u.remoteUrl;
          t.sourceKind = u.sourceKind;
          t.originTab = u.originTab;
          t.thumbRemoteUrl = u.thumbRemoteUrl;
          t.totalBytes = -1;
          t.downloadedBytes = 0;
          t.status = st;
          t.pauseReason = autoDownload ? undefined : PR.AutoStartOff;
          t.pendingSave = false;
          t.createdAt = createdMs;
          t.batchId = batchId;
          t.originUserId = originUserId;
          out.push(t);
        }
        db.commit();
        return { addedTasks: out, skippedCount: items.length - out.length, autoDownloadApplied: autoDownload };
      } catch (e) {
        db.rollBack();
        if (e instanceof Error) throw e;
        throw new Error(String(e));
      }
    });
  }

  updateStatus(
    id: string,
    status: TaskStatus,
    pauseReason?: PauseReason,
    errorCode?: string,
    errorMessage?: string,
    pendingSave?: boolean
  ): Promise<void> {
    // Execute IMMEDIATELY on the caller stack: fetchAll/fetchById use querySqlSync on the same thread and
    // DownloadScheduler calls updateStatus(...) without await right before kick()/fetchById().
    const pVal: RdbScalar = pendingSave === undefined ? null : (pendingSave ? 1 : 0);
    try {
      RdbDatabase.shared().executeSync(
        'UPDATE download_tasks SET status=?, pause_reason=?, error_code=?, error_message=?, pending_save=COALESCE(?, pending_save) WHERE id=?',
        [status, pauseReason ?? null, errorCode ?? null, errorMessage ?? null, pVal, id]
      );
    } catch (e) {
      console.error('XDL updateStatus failed: ' + (e instanceof Error ? e.message : String(e)));
    }
    return Promise.resolve();
  }

  updateProgress(id: string, downloadedBytes: number, totalBytes: number): void {
    try {
      // Never overwrite a known positive total_bytes with -1 while probing/retrying the next chunk
      RdbDatabase.shared().executeSync(
        'UPDATE download_tasks SET downloaded_bytes=?, total_bytes=CASE WHEN ? > 0 THEN ? ELSE total_bytes END WHERE id=?',
        [downloadedBytes, totalBytes, totalBytes, id]
      );
    } catch (e) {}
  }

  updateRemoteUrl(id: string, remoteUrl: string): void {
    try {
      RdbDatabase.shared().executeSync('UPDATE download_tasks SET remote_url=? WHERE id=?', [remoteUrl, id]);
    } catch (e) {}
  }

  markCompleted(id: string, completedAtMs: number, destType: string, destRef: string, fileSizeSaved: number, finalFileName?: string): Promise<void> {
    return this.runExclusive(async (): Promise<void> => {
      if (finalFileName !== undefined) {
        await RdbDatabase.shared().execute(
          "UPDATE download_tasks SET status='completed', pause_reason=NULL, error_code=NULL, error_message=NULL, pending_save=0, completed_at=?, dest_type=?, dest_ref=?, file_size_saved=?, file_name=?, downloaded_bytes=? WHERE id=?",
          [completedAtMs, destType, destRef, fileSizeSaved, finalFileName, fileSizeSaved, id]
        );
      } else {
        await RdbDatabase.shared().execute(
          "UPDATE download_tasks SET status='completed', pause_reason=NULL, error_code=NULL, error_message=NULL, pending_save=0, completed_at=?, dest_type=?, dest_ref=?, file_size_saved=?, downloaded_bytes=? WHERE id=?",
          [completedAtMs, destType, destRef, fileSizeSaved, fileSizeSaved, id]
        );
      }
      const persisted = this.fetchById(id);
      if (persisted === undefined || persisted.status !== TaskStatus.Completed) {
        throw new Error('无法更新下载完成状态：任务记录不存在');
      }
    });
  }

  updatePlayPosition(id: string, ms: number): void {
    RdbDatabase.shared().execute('UPDATE download_tasks SET last_play_position_ms=? WHERE id=?', [ms, id]).catch(() => {});
  }

  deleteRecords(ids: string[], removePartial: boolean = true): Promise<void> {
    return this.runExclusive(async (): Promise<void> => {
      for (let i = 0; i < ids.length; i++) {
        await RdbDatabase.shared().execute('DELETE FROM download_tasks WHERE id=?', [ids[i]]);
        if (removePartial) this.removePartialFile(ids[i]);
      }
    });
  }

  reconcileOnLaunch(autoDownload: boolean, wifiSatisfied: boolean): void {
    const all = this.fetchAll().filter((t: DownloadTask) => !t.isCompleted);
    for (let i = 0; i < all.length; i++) {
      const t = all[i];
      const bytes = this.partialBytes(t.id);
      if (bytes !== t.downloadedBytes) {
        this.updateProgress(t.id, bytes, t.totalBytes);
      }
      const totalDone = (t.totalBytes > 0 && bytes === t.totalBytes) || t.pendingSave;
      if (totalDone) {
        this.updateStatus(t.id, TaskStatus.PendingAuth, undefined, undefined, undefined, true);
        continue;
      }
      if (t.status === TaskStatus.Paused && (t.pauseReason === PR.User || t.pauseReason === PR.AutoStartOff)) {
        continue; // Preserve manual pause
      }
      if (t.status === TaskStatus.Queued || t.status === TaskStatus.Downloading ||
          t.status === TaskStatus.Preparing || t.status === TaskStatus.Saving ||
          t.status === TaskStatus.WaitingWifi || t.status === TaskStatus.Paused) {
        if (autoDownload && wifiSatisfied) {
          this.updateStatus(t.id, TaskStatus.Queued, undefined);
        } else {
          this.updateStatus(t.id, TaskStatus.Paused, PR.SystemRestart);
        }
      }
    }
  }
}

export interface WebSessionStateRow {
  tabId: string;
  lastUrl: string;
  lastNonRootBackUrl: string;
  anchorTweetId: string;
  anchorOffsetY: number;
  scrollTop: number;
  snapshotContextKey: string;
  contextChainJson: string;
  ownerUserId: string;
  updatedAt: number;
}

export class SessionStateStore {
  static saveState(s: WebSessionStateRow): void {
    RdbDatabase.shared().execute(
      'INSERT OR REPLACE INTO web_session_state (tab_id, last_url, last_non_root_back_url, anchor_tweet_id, anchor_offset_y, scroll_top, snapshot_context_key, context_chain_json, owner_user_id, updated_at) VALUES (?,?,?,?,?,?,?,?,?,?)',
      [s.tabId, s.lastUrl, s.lastNonRootBackUrl.length > 0 ? s.lastNonRootBackUrl : null,
       s.anchorTweetId.length > 0 ? s.anchorTweetId : null, s.anchorOffsetY, s.scrollTop,
       s.snapshotContextKey.length > 0 ? s.snapshotContextKey : null,
       s.contextChainJson.length > 0 ? s.contextChainJson : null, s.ownerUserId, Date.now()]
    ).catch(() => {});
  }

  static loadState(tabId: string): WebSessionStateRow | undefined {
    const rows = RdbDatabase.shared().queryDetailed('SELECT * FROM web_session_state WHERE tab_id = ?', [tabId]);
    if (rows.length === 0) return undefined;
    const m = rows[0];
    return {
      tabId: strVal(m, 'tab_id', tabId),
      lastUrl: strVal(m, 'last_url'),
      lastNonRootBackUrl: optStrVal(m, 'last_non_root_back_url') ?? '',
      anchorTweetId: optStrVal(m, 'anchor_tweet_id') ?? '',
      anchorOffsetY: numVal(m, 'anchor_offset_y', 0),
      scrollTop: numVal(m, 'scroll_top', 0),
      snapshotContextKey: optStrVal(m, 'snapshot_context_key') ?? '',
      contextChainJson: optStrVal(m, 'context_chain_json') ?? '',
      ownerUserId: strVal(m, 'owner_user_id'),
      updatedAt: numVal(m, 'updated_at', 0)
    };
  }

  static clearAll(): void {
    RdbDatabase.shared().execute('DELETE FROM web_session_state').catch(() => {});
  }

  static kvSet(k: string, v: string): void {
    RdbDatabase.shared().execute('INSERT OR REPLACE INTO app_kv (k, v, updated_at) VALUES (?,?,?)', [k, v, Date.now()]).catch(() => {});
  }

  static kvGet(k: string): string {
    const rows = RdbDatabase.shared().queryDetailed('SELECT v FROM app_kv WHERE k = ?', [k]);
    return rows.length > 0 ? strVal(rows[0], 'v') : '';
  }
}
