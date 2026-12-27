import { asset } from '@kit.AssetStoreKit';
import { utf8Encode, utf8Decode } from '../core/Utf8';

export interface VaultCookie {
  name: string;
  value: string;
  domain: string;
  path: string;
  secure: boolean;
}

export interface VaultBlob {
  version: number;
  savedAt: number;
  cookies: VaultCookie[];
}

const ALIAS_STR = 'xdl_session_cookie_vault_v1';
const META_ALIAS = 'xdl_session_cookie_vault_v2_meta';
const CHUNK_ALIAS_PREFIX = 'xdl_session_cookie_vault_v2_part_';
const CHUNK_SIZE = 800; // HarmonyOS asset.Tag.SECRET hard limit is 1024 bytes; 800-byte chunks never overflow

/**
 * Cookie encrypted store via HarmonyOS Asset Store Kit (@kit.AssetStoreKit).
 * Large cookie blobs are chunked into <=800B SECRET parts so they never exceed the 1024-byte system limit.
 */
export class CookieVault {
  private static instance: CookieVault = new CookieVault();
  static shared(): CookieVault { return CookieVault.instance; }

  private putSecret(alias: string, secret: Uint8Array): void {
    const attrs: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    attrs.set(asset.Tag.ALIAS, utf8Encode(alias));
    attrs.set(asset.Tag.SECRET, secret);
    attrs.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    try {
      asset.addSync(attrs);
    } catch (e) {
      try {
        const q: asset.AssetMap = new Map<asset.Tag, asset.Value>();
        q.set(asset.Tag.ALIAS, utf8Encode(alias));
        asset.removeSync(q);
        asset.addSync(attrs);
      } catch (e2) {}
    }
  }

  private removeAlias(alias: string): void {
    try {
      const q: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      q.set(asset.Tag.ALIAS, utf8Encode(alias));
      asset.removeSync(q);
    } catch (e) {}
  }

  private readSecret(alias: string): Uint8Array | undefined {
    try {
      const q: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      q.set(asset.Tag.ALIAS, utf8Encode(alias));
      const found = asset.querySync(q);
      if (found.length === 0) return undefined;
      const rawVal = found[0].get(asset.Tag.SECRET);
      if (rawVal === undefined || !(rawVal instanceof Uint8Array)) return undefined;
      return rawVal;
    } catch (e) {
      return undefined;
    }
  }

  private readCount(): number {
    const m = this.readSecret(META_ALIAS);
    if (!m) return 0;
    try {
      const n = parseInt(utf8Decode(m).replace(/[^0-9]/g, ''), 10);
      return isNaN(n) ? 0 : Math.max(0, Math.min(64, n));
    } catch (e) {
      return 0;
    }
  }

  saveCookies(cookies: VaultCookie[]): void {
    if (cookies.length === 0) return;
    try {
      const blob: VaultBlob = { version: 1, savedAt: Date.now(), cookies: cookies };
      const secret = utf8Encode(JSON.stringify(blob));
      const count = Math.max(1, Math.ceil(secret.length / CHUNK_SIZE));
      const prevCount = this.readCount();
      for (let i = 0; i < count; i++) {
        const end = Math.min(secret.length, (i + 1) * CHUNK_SIZE);
        const part = new Uint8Array(end - i * CHUNK_SIZE);
        part.set(secret.subarray(i * CHUNK_SIZE, end), 0);
        this.putSecret(`${CHUNK_ALIAS_PREFIX}${i}`, part);
      }
      for (let j = count; j < Math.max(prevCount, 64); j++) {
        this.removeAlias(`${CHUNK_ALIAS_PREFIX}${j}`);
        if (j >= 32 && j >= prevCount) break; // bounded cleanup
      }
      this.putSecret(META_ALIAS, utf8Encode(`${count}`));
    } catch (e) {
      // Never let asset store failures throw into bridge handlers
    }
  }

  loadCookies(): VaultCookie[] {
    try {
      const count = this.readCount();
      if (count === 0) return [];
      const parts: Uint8Array[] = [];
      let total = 0;
      for (let i = 0; i < count; i++) {
        const p = this.readSecret(`${CHUNK_ALIAS_PREFIX}${i}`);
        if (!p) return [];
        parts.push(p);
        total += p.length;
      }
      const full = new Uint8Array(total);
      let off = 0;
      for (let k = 0; k < parts.length; k++) {
        full.set(parts[k], off);
        off += parts[k].length;
      }
      const text = utf8Decode(full);
      const blob = JSON.parse(text) as VaultBlob;
      if (blob.cookies === undefined || !Array.isArray(blob.cookies)) return [];
      return blob.cookies;
    } catch (e) {
      return [];
    }
  }

  clear(): void {
    this.removeAlias(META_ALIAS);
    this.removeAlias(ALIAS_STR);
    for (let i = 0; i < 64; i++) this.removeAlias(`${CHUNK_ALIAS_PREFIX}${i}`);
  }
}
