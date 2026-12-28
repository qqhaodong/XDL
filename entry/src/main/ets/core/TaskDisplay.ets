import { DownloadTask, MediaKind, TaskStatus, PauseReason, SourceKind } from './Models';
import { AppConstants } from './AppConstants';

/**
 * Pure standalone display helpers reading plain fields of DownloadTask.
 * Used by UI components with @Prop so values never depend on prototype method survival across deep copies.
 */
export function taskByteString(bytes: number): string {
  if (bytes < 0) return '--';
  if (bytes < 1024) return `${bytes} B`;
  const kb = bytes / 1024.0;
  if (kb < 1024) return `${kb.toFixed(2)} KB`;
  const mb = kb / 1024.0;
  if (mb < 1024) return `${mb.toFixed(2)} MB`;
  return `${(mb / 1024.0).toFixed(2)} GB`;
}

export function taskMinuteTime(epochMs: number | undefined): string {
  if (epochMs === undefined || epochMs <= 0) return '--';
  const d = new Date(epochMs);
  const pad = (n: number): string => n < 10 ? `0${n}` : `${n}`;
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export function taskIsVideoKind(k: MediaKind): boolean {
  return k === MediaKind.Video || k === MediaKind.Gif;
}

export function taskKindBadge(k: MediaKind): string {
  if (k === MediaKind.Video) return '视频';
  if (k === MediaKind.Gif) return '动图';
  return '图片';
}

export function taskProgressFraction(t: DownloadTask): number {
  if (t.totalBytes <= 0) return 0;
  return Math.min(1, Math.max(0, t.downloadedBytes / t.totalBytes));
}

export function taskProgressPercentText(t: DownloadTask): string {
  return `${Math.floor(taskProgressFraction(t) * 100)}%`;
}

export function taskSizeText(t: DownloadTask): string {
  const total = t.totalBytes > 0 ? taskByteString(t.totalBytes) : '--';
  return `${taskByteString(t.downloadedBytes)} / ${total}`;
}

export function taskStatusText(t: DownloadTask): string {
  switch (t.status) {
    case TaskStatus.Queued: return '排队中';
    case TaskStatus.Downloading: return '下载中';
    case TaskStatus.Preparing: return '准备中';
    case TaskStatus.Saving: return '保存中…';
    case TaskStatus.PendingAuth: return '待保存授权';
    case TaskStatus.WaitingWifi: return '等待 Wi-Fi';
    case TaskStatus.Paused: return t.pauseReason === PauseReason.AutoStartOff ? '已暂停（待手动开始）' : '已暂停';
    case TaskStatus.Failed: return t.pendingSave ? '保存失败' : '下载失败';
    default: return '已完成';
  }
}

export function taskCanPause(t: DownloadTask): boolean {
  return t.status === TaskStatus.Queued || t.status === TaskStatus.Downloading || t.status === TaskStatus.Preparing;
}

export function taskCanResumeOrRetry(t: DownloadTask): boolean {
  return t.status === TaskStatus.Paused || t.status === TaskStatus.WaitingWifi || t.status === TaskStatus.Failed;
}

export function taskCanStartFromList(t: DownloadTask): boolean {
  return !t.pendingSave && (t.status === TaskStatus.Paused || t.status === TaskStatus.Failed);
}

export function taskIsCompleted(t: DownloadTask): boolean {
  return t.status === TaskStatus.Completed;
}
