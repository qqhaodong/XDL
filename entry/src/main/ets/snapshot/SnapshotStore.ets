import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { common } from '@kit.AbilityKit';
import { AppConstants } from '../core/AppConstants';
import { utf8Encode, utf8Decode } from '../core/Utf8';
import { RdbDatabase, strVal, numVal } from '../persistence/RdbDatabase';
import { SessionManager } from '../session/SessionManager';
import { SnapshotMeta } from '../core/Models';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';

export function sha256Hex(text: string): string {
  try {
    const md = cryptoFramework.createMd('SHA256');
    md.updateSync({ data: utf8Encode(text) });
    const out = md.digestSync();
    const u8 = new Uint8Array(out.data);
    const hexChars = '0123456789abcdef';
    let s = '';
    for (let i = 0; i < u8.length; i++) {
      const b = u8[i];
      s += hexChars.charAt((b >> 4) & 0xF) + hexChars.charAt(b & 0xF);
    }
    return s;
  } catch (e) {
    // Deterministic non-crypto fallback only if native MD engine unavailable (still collision-resistant enough for key index with FNV mix)
    let h1 = 0x811c9dc5;
    let h2 = 0x01000193;
    const bytes = utf8Encode(text);
    for (let i = 0; i < bytes.length; i++) {
      h1 = Math.imul(h1 ^ bytes[i], 0x01000193) >>> 0;
      h2 = Math.imul(h2 ^ bytes[i], 0x85ebca6b) >>> 0;
    }
    let s = '';
    for (let r = 0; r < 8; r++) {
      const a = (h1 + r * 0x9e3779b9) >>> 0;
      const b = (h2 ^ (r * 0x85ebca6b)) >>> 0;
      s += a.toString(16).padStart(8, '0') + b.toString(16).padStart(8, '0');
    }
    return s;
  }
}

/** Pure JSON string-token extractor (no recursive any/Object traversal — ArkTS strict compliant). */
export function extractStringTokens(json: string): string[] {
  const out: string[] = [];
  let i = 0;
  const n = json.length;
  while (i < n) {
    if (json.charAt(i) !== '"') { i++; continue; }
    i++;
    let buf = '';
    while (i < n) {
      const ch = json.charAt(i);
      if (ch === '\\' && i + 1 < n) {
        const nxt = json.charAt(i + 1);
        if (nxt === 'u' && i + 5 < n) {
          const hex = json.substring(i + 2, i + 6);
          const code = parseInt(hex, 16);
          if (!isNaN(code)) buf += String.fromCharCode(code);
          i += 6;
          continue;
        }
        if (nxt === 'n') buf += '\n';
        else if (nxt === 't') buf += '\t';
        else if (nxt === 'r') buf += '\r';
        else if (nxt === 'b') buf += '\b';
        else if (nxt === 'f') buf += '\f';
        else buf += nxt;
        i += 2;
        continue;
      }
      if (ch === '"') { i++; break; }
      buf += ch;
      i++;
    }
    out.push(buf);
  }
  return out;
}

export function extractNextCursor(body: string): string | undefined {
  try {
    const tokens = extractStringTokens(body);
    let fallback: string | undefined = undefined;
    for (let i = 0; i < tokens.length; i++) {
      const t = tokens[i];
      if (t.indexOf('cursor-bottom-') >= 0) {
        // In GraphQL cursors "value" token follows "cursorType": "Bottom" or "cursorType":"Bottom" precedes value;
        // Any token containing cursor-bottom- is itself a bottom cursor.
        return t;
      }
    }
    // Fallback: scan string tokens for bottom cursorType followed shortly by cursor value
    for (let i = 0; i < tokens.length; i++) {
      if (tokens[i].toLowerCase() === 'bottom') {
        for (let j = i + 1; j < Math.min(tokens.length, i + 8); j++) {
          if (tokens[j].length >= 8 && tokens[j].indexOf('cursor-') === 0) {
            if (fallback === undefined) fallback = tokens[j];
          }
        }
      }
    }
    return fallback;
  } catch (e) {
    return undefined;
  }
}

/** Split by Unicode code point so UTF-16 surrogate pairs never split across chunks. */
export function safeStringChunks(text: string, maxUnits: number): string[] {
  const limit = maxUnits > 0 ? maxUnits : 1;
  const parts: string[] = [];
  let cur = '';
  let curUnits = 0;
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    let ch = text.charAt(i);
    let u = 1;
    if (code >= 0xD800 && code <= 0xDBFF && i + 1 < text.length) {
      const low = text.charCodeAt(i + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        ch = text.charAt(i) + text.charAt(i + 1);
        u = 2;
        i++;
      }
    }
    if (curUnits > 0 && curUnits + u > limit) {
      parts.push(cur);
      cur = '';
      curUnits = 0;
    }
    cur += ch;
    curUnits += u;
  }
  if (cur.length > 0) parts.push(cur);
  return parts;
}

export interface LookupPayload {
  hit: boolean;
  body?: string;
  transferId?: string;
  chunkCount?: number;
  totalBytes?: number;
  fetchedAt?: number;
  nextCursor?: string;
}

export interface ReadChunkPayload {
  bodyChunk: string;
  seq: number;
}

interface InflightRecord {
  chunks: Map<number, string>;
  totalChunks: number;
  contextKey: string;
  op: string;
  biz: string;
  cursor: string;
  createdAt: number;
}

interface ReadHandleRecord {
  parts: string[];
  createdAt: number;
  readIndices: Map<number, boolean>;
}

/**
 * GraphQL snapshot recorder & replayer (D8).
 * Uses synchronous RDB + fileIo so HarmonyOS javaScriptProxy sync bridge returns results immediately.
 */
export class SnapshotStore {
  private static instance: SnapshotStore = new SnapshotStore();
  static shared(): SnapshotStore { return SnapshotStore.instance; }

  private filesDir: string = '';
  private inflight: Map<string, InflightRecord> = new Map<string, InflightRecord>();
  private handles: Map<string, ReadHandleRecord> = new Map<string, ReadHandleRecord>();

  init(context: common.UIAbilityContext): void {
    this.filesDir = context.filesDir;
  }

  static keyHash(contextKey: string, operationName: string, bizParams: string, cursor: string): string {
    const raw = `${AppConstants.snapshotSchemaVersion}|${contextKey}|${operationName}|${bizParams}|${cursor}`;
    return sha256Hex(raw);
  }

  private rootDir(): string {
    const dir = `${this.filesDir}/snapshots`;
    try { if (!fileIo.accessSync(dir)) fileIo.mkdirSync(dir, true); } catch (e) {}
    return dir;
  }

  private ownerDir(owner: string): string {
    const safe = (owner.length > 0 ? owner : 'unknown').replace(/[^A-Za-z0-9]/g, '');
    const dir = `${this.rootDir()}/${safe}`;
    try { if (!fileIo.accessSync(dir)) fileIo.mkdirSync(dir, true); } catch (e) {}
    return dir;
  }

  private currentOwner(): string {
    const u = SessionManager.shared().currentUserId;
    return u.length > 0 ? u : 'local_account'; // Never silently drop snapshots due to empty uid
  }

  recordChunk(meta: SnapshotMeta, transferId: string, seq: number, totalChunks: number, bodyChunk: string): void {
    if (bodyChunk.length > AppConstants.recordChunkSchemaMaxChars) {
      DiagnosticsKit.shared().log('snapshot', `丢弃超大分片: ${bodyChunk.length}`);
      return;
    }
    if (totalChunks < 1 || totalChunks > AppConstants.maxChunksPerTransfer || seq < 0 || seq >= totalChunks) return;

    const now = Date.now();
    // Clean stale inflight transfers
    this.inflight.forEach((v: InflightRecord, k: string) => {
      if (now - v.createdAt > AppConstants.transferHandleTtlSec * 1000) this.inflight.delete(k);
    });
    if (this.inflight.size >= AppConstants.maxActiveTransferHandles && !this.inflight.has(transferId)) {
      let oldestKey = '';
      let oldestTime = Number.MAX_VALUE;
      this.inflight.forEach((v: InflightRecord, k: string) => {
        if (v.createdAt < oldestTime) { oldestTime = v.createdAt; oldestKey = k; }
      });
      if (oldestKey.length > 0) this.inflight.delete(oldestKey);
    }

    const contextKey = meta.contextKey ?? 'home:foryou';
    const op = meta.operationName ?? '';
    const biz = meta.bizParamsCanonical ?? '{}';
    const cursor = meta.cursor ?? '';

    let entry = this.inflight.get(transferId);
    if (entry === undefined) {
      entry = { chunks: new Map<number, string>(), totalChunks: totalChunks, contextKey: contextKey, op: op, biz: biz, cursor: cursor, createdAt: now };
    }
    entry.chunks.set(seq, bodyChunk);
    if (entry.chunks.size === totalChunks) {
      const pieces: string[] = [];
      let complete = true;
      for (let i = 0; i < totalChunks; i++) {
        const p = entry.chunks.get(i);
        if (p === undefined) { complete = false; break; }
        pieces.push(p);
      }
      this.inflight.delete(transferId);
      if (complete) {
        const body = pieces.join('');
        if (utf8Encode(body).length <= AppConstants.maxRecordBodyBytes) {
          this.persistSnapshot(contextKey, op, biz, cursor, body);
        }
      }
    } else {
      this.inflight.set(transferId, entry);
    }
  }

  private persistSnapshot(contextKey: string, op: string, biz: string, cursor: string, body: string): void {
    const owner = this.currentOwner(); // NEVER from JS self-report
    if (owner.length === 0) return;
    const kh = SnapshotStore.keyHash(contextKey, op, biz, cursor);
    const fileName = `${kh}.json`;
    const dir = this.ownerDir(owner);
    const filePath = `${dir}/${fileName}`;
    const bytes = utf8Encode(body);
    try {
      const f = fileIo.openSync(filePath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try { fileIo.writeSync(f.fd, bytes.buffer); } finally { fileIo.closeSync(f); }
    } catch (e) {
      DiagnosticsKit.shared().log('snapshot', '快照写文件失败');
      return;
    }
    const nowMs = Date.now();
    const nextCursor = extractNextCursor(body) ?? '';
    RdbDatabase.shared().execute(
      `INSERT OR REPLACE INTO snapshot_index
       (key_hash, owner_user_id, context_key, operation_name, biz_params_canonical, cursor, next_cursor, file_name, byte_size, fetched_at, last_accessed_at, schema_version, protected_until)
       VALUES (?,?,?,?,?,?,?,?,?,?,?,?, COALESCE((SELECT protected_until FROM snapshot_index WHERE key_hash=?), 0))`,
      [kh, owner, contextKey, op, biz, cursor, nextCursor, fileName, bytes.length, nowMs, nowMs, AppConstants.snapshotSchemaVersion, kh]
    ).then(() => {
      DiagnosticsKit.shared().log('snapshot', `快照索引落库成功 ck=${contextKey} op=${op} cursorLen=${cursor.length} bytes=${bytes.length} owner=${owner}`);
      this.enforceLruQuota(owner);
    }).catch((e: Error) => {
      DiagnosticsKit.shared().log('snapshot', `快照索引写入失败: ${e.message}`);
    });
  }

  debugRows(): string[] {
    try {
      const rows = RdbDatabase.shared().queryDetailed('SELECT context_key, operation_name, cursor, byte_size, owner_user_id, fetched_at FROM snapshot_index ORDER BY fetched_at DESC LIMIT 20');
      return rows.map((m) => `${strVal(m, 'context_key')}|${strVal(m, 'operation_name')}|curLen=${strVal(m, 'cursor').length}|bytes=${numVal(m, 'byte_size', 0)}|owner=${strVal(m, 'owner_user_id')}`);
    } catch (e) {
      return ['queryErr'];
    }
  }

  private enforceLruQuota(owner: string): void {
    const nowMs = Date.now();
    const rows = RdbDatabase.shared().queryDetailed(
      'SELECT key_hash, file_name, byte_size FROM snapshot_index WHERE owner_user_id=? AND protected_until < ? ORDER BY last_accessed_at ASC',
      [owner, nowMs]
    );
    let total = 0;
    for (let i = 0; i < rows.length; i++) total += numVal(rows[i], 'byte_size', 0);
    const dir = this.ownerDir(owner);
    for (let i = 0; i < rows.length; i++) {
      if (total <= AppConstants.snapshotDefaultMaxBytes) break;
      const kh = strVal(rows[i], 'key_hash');
      const fn = strVal(rows[i], 'file_name');
      const sz = numVal(rows[i], 'byte_size', 0);
      try { fileIo.unlinkSync(`${dir}/${fn}`); } catch (e) {}
      RdbDatabase.shared().execute('DELETE FROM snapshot_index WHERE key_hash=?', [kh]).catch(() => {});
      total -= sz;
    }
  }

  private readFileUtf8(path: string): string | undefined {
    try {
      if (!fileIo.accessSync(path)) return undefined;
      const size = fileIo.statSync(path).size;
      if (size <= 0) return '';
      const f = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      try {
        const buf = new ArrayBuffer(size);
        let totalRead = 0;
        while (totalRead < size) {
          const n = fileIo.readSync(f.fd, buf, { offset: totalRead, length: size - totalRead });
          if (n <= 0) break;
          totalRead += n;
        }
        return utf8Decode(new Uint8Array(buf, 0, totalRead));
      } finally {
        fileIo.closeSync(f);
      }
    } catch (e) {
      return undefined;
    }
  }

  lookup(contextKey: string, operationName: string, bizParamsCanonical: string, cursor: string): LookupPayload {
    const owner = this.currentOwner();
    if (owner.length === 0) return { hit: false };
    const kh = SnapshotStore.keyHash(contextKey, operationName, bizParamsCanonical, cursor);
    const rows = RdbDatabase.shared().queryDetailed('SELECT * FROM snapshot_index WHERE key_hash=?', [kh]);
    if (rows.length === 0) return { hit: false };
    const m = rows[0];
    const rowOwner = strVal(m, 'owner_user_id');
    const ver = numVal(m, 'schema_version', 0);
    if (rowOwner !== owner || ver !== AppConstants.snapshotSchemaVersion) return { hit: false };

    const fileName = strVal(m, 'file_name');
    const body = this.readFileUtf8(`${this.ownerDir(owner)}/${fileName}`);
    if (body === undefined) return { hit: false };

    const nowMs = Date.now();
    RdbDatabase.shared().execute('UPDATE snapshot_index SET last_accessed_at=? WHERE key_hash=?', [nowMs, kh]).catch(() => {});
    const byteSize = numVal(m, 'byte_size', 0);
    const fetchedAt = numVal(m, 'fetched_at', 0);
    const nextCursor = strVal(m, 'next_cursor');

    if (utf8Encode(body).length <= AppConstants.bridgeInlineMaxBytes) {
      const res: LookupPayload = { hit: true, body: body, totalBytes: byteSize, fetchedAt: fetchedAt };
      if (nextCursor.length > 0) res.nextCursor = nextCursor;
      return res;
    }

    const parts = safeStringChunks(body, AppConstants.readChunkChars);
    const handleId = `rd_${sha256Hex(`${Date.now()}_${Math.random()}`).substring(0, 24)}`;
    this.handles.forEach((v: ReadHandleRecord, k: string) => {
      if (nowMs - v.createdAt > AppConstants.transferHandleTtlSec * 1000) this.handles.delete(k);
    });
    while (this.handles.size >= AppConstants.maxActiveTransferHandles) {
      let oldestKey = '';
      let oldestTime = Number.MAX_VALUE;
      this.handles.forEach((v: ReadHandleRecord, k: string) => {
        if (v.createdAt < oldestTime) { oldestTime = v.createdAt; oldestKey = k; }
      });
      if (oldestKey.length === 0) break;
      this.handles.delete(oldestKey);
    }
    const rh: ReadHandleRecord = { parts: parts, createdAt: nowMs, readIndices: new Map<number, boolean>() };
    this.handles.set(handleId, rh);
    const res: LookupPayload = {
      hit: true, transferId: handleId, chunkCount: parts.length, totalBytes: byteSize, fetchedAt: fetchedAt
    };
    if (nextCursor.length > 0) res.nextCursor = nextCursor;
    return res;
  }

  readChunk(transferId: string, seq: number): ReadChunkPayload | undefined {
    const now = Date.now();
    this.handles.forEach((v: ReadHandleRecord, k: string) => {
      if (now - v.createdAt > AppConstants.transferHandleTtlSec * 1000) this.handles.delete(k);
    });
    const h = this.handles.get(transferId);
    if (h === undefined || seq < 0 || seq >= h.parts.length) return undefined;
    const chunk = h.parts[seq];
    h.readIndices.set(seq, true);
    if (h.readIndices.size === h.parts.length) {
      this.handles.delete(transferId);
    }
    return { bodyChunk: chunk, seq: seq };
  }

  pageReplayed(contextKey: string, operationName: string, cursor: string): void {
    const nowMs = Date.now();
    const protectUntil = nowMs + AppConstants.protectedChainTtlSec * 1000;
    RdbDatabase.shared().execute(
      'UPDATE snapshot_index SET last_accessed_at=?, protected_until=? WHERE owner_user_id=? AND context_key=? AND operation_name=? AND (cursor=? OR next_cursor=?)',
      [nowMs, protectUntil, this.currentOwner(), contextKey, operationName, cursor, cursor]
    ).catch(() => {});
  }

  clearProtectedLocks(): void {
    RdbDatabase.shared().execute('UPDATE snapshot_index SET protected_until=0').catch(() => {});
  }

  clearAllSnapshots(): void {
    try {
      const root = this.rootDir();
      if (fileIo.accessSync(root)) {
        const owners = fileIo.listFileSync(root);
        for (let i = 0; i < owners.length; i++) {
          const sub = `${root}/${owners[i]}`;
          try {
            if (fileIo.statSync(sub).isDirectory()) {
              const files = fileIo.listFileSync(sub);
              for (let j = 0; j < files.length; j++) fileIo.unlinkSync(`${sub}/${files[j]}`);
            }
          } catch (e) {}
        }
      }
    } catch (e) {}
    RdbDatabase.shared().execute('DELETE FROM snapshot_index').catch(() => {});
    this.inflight.clear();
    this.handles.clear();
  }

  storageBytes(): number {
    let total = 0;
    try {
      const root = this.rootDir();
      if (!fileIo.accessSync(root)) return 0;
      const owners = fileIo.listFileSync(root);
      for (let i = 0; i < owners.length; i++) {
        const sub = `${root}/${owners[i]}`;
        try {
          if (fileIo.statSync(sub).isDirectory()) {
            const files = fileIo.listFileSync(sub);
            for (let j = 0; j < files.length; j++) {
              try { total += fileIo.statSync(`${sub}/${files[j]}`).size; } catch (e) {}
            }
          }
        } catch (e) {}
      }
    } catch (e) {}
    return total;
  }
}
