import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { utf8Decode } from '../core/Utf8';

export type RdbScalar = relationalStore.ValueType;
export type RowMap = Map<string, RdbScalar>;

/**
 * Shared RDB wrapper (encrypted RDB + shared DDL baseline from db-schema-v1.sql).
 * Reads via querySqlSync, writes via async executeSql with positional bindArgs (strict ArkTS types).
 */
export class RdbDatabase {
  private static instance: RdbDatabase = new RdbDatabase();
  static shared(): RdbDatabase { return RdbDatabase.instance; }

  store: relationalStore.RdbStore | undefined = undefined;
  private initPromise: Promise<void> | undefined = undefined;

  init(context: common.UIAbilityContext): Promise<void> {
    if (this.initPromise !== undefined) return this.initPromise;
    this.initPromise = this.doInit(context);
    return this.initPromise;
  }

  private async doInit(context: common.UIAbilityContext): Promise<void> {
    const cfg: relationalStore.StoreConfig = {
      name: 'XDLDatabase.db',
      securityLevel: relationalStore.SecurityLevel.S3,
      encrypt: true
    };
    this.store = await relationalStore.getRdbStore(context, cfg);

    // Load shared DDL from rawfile
    const bytes = context.resourceManager.getRawFileContentSync('db-schema-v1.sql');
    const rawSql = utf8Decode(bytes);
    // Strip `-- ...` comments per line so inline comments never swallow trailing commas
    const lines = rawSql.split('\n');
    const cleanLines: string[] = [];
    for (let i = 0; i < lines.length; i++) {
      const cIdx = lines[i].indexOf('--');
      cleanLines.push(cIdx >= 0 ? lines[i].substring(0, cIdx) : lines[i]);
    }
    const cleanSql = cleanLines.join('\n');
    const statements = cleanSql.split(';');
    for (let i = 0; i < statements.length; i++) {
      const stmt = statements[i].trim();
      if (stmt.length > 0) {
        await this.store.executeSql(stmt);
      }
    }
  }

  isReady(): boolean {
    return this.store !== undefined;
  }

  getStore(): relationalStore.RdbStore {
    if (this.store === undefined) {
      throw new Error('RdbDatabase not initialized');
    }
    return this.store;
  }

  /**
   * Execute write synchronously inside the async wrapper so callers awaiting it AND callers sharing a
   * synchronous transaction never run ahead of an in-flight async executeSql, and so immediate
   * querySqlSync reads on the same thread always observe the committed row change.
   */
  async execute(sql: string, bindArgs?: RdbScalar[]): Promise<void> {
    this.executeSync(sql, bindArgs);
  }

  executeSync(sql: string, bindArgs?: RdbScalar[]): void {
    const s = this.getStore();
    if (bindArgs !== undefined) {
      s.executeSync(sql, bindArgs);
    } else {
      s.executeSync(sql);
    }
  }

  query(sql: string, bindArgs?: RdbScalar[]): RowMap[] {
    const s = this.getStore();
    let rs: relationalStore.ResultSet;
    if (bindArgs !== undefined) {
      rs = s.querySqlSync(sql, bindArgs);
    } else {
      rs = s.querySqlSync(sql);
    }
    const out: RowMap[] = [];
    try {
      const colCount = rs.columnCount;
      if (rs.goToFirstRow()) {
        do {
          const row: RowMap = new Map<string, RdbScalar>();
          for (let c = 0; c < colCount; c++) {
            const name = rs.getColumnName(c);
            if (rs.isColumnNull(c)) {
              // Use string sentinel only via separate null handling; store '' and caller knows optional columns via isNull
              row.set(name, '');
            } else {
              // Store by type using ValueType (string/number). Use getLong/getString carefully by typeof check via getString safe fallback:
              // Query column type via getValueType when available; simplest use rs.getString for TEXT and numeric as string -> parse helpers handle both.
              row.set(name, rs.getString(c));
            }
          }
          out.push(row);
        } while (rs.goToNextRow());
      }
    } finally {
      rs.close();
    }
    return out;
  }

  /** Query preserving null info in parallel map of null flags. */
  queryDetailed(sql: string, bindArgs?: RdbScalar[]): Map<string, string | number | undefined>[] {
    const s = this.getStore();
    const rs = bindArgs !== undefined ? s.querySqlSync(sql, bindArgs) : s.querySqlSync(sql);
    const out: Map<string, string | number | undefined>[] = [];
    try {
      const colCount = rs.columnCount;
      if (rs.goToFirstRow()) {
        do {
          const row = new Map<string, string | number | undefined>();
          for (let c = 0; c < colCount; c++) {
            const name = rs.getColumnName(c);
            if (rs.isColumnNull(c)) {
              row.set(name, undefined);
            } else {
              row.set(name, rs.getString(c));
            }
          }
          out.push(row);
        } while (rs.goToNextRow());
      }
    } finally {
      rs.close();
    }
    return out;
  }

  beginTransaction(): void { this.getStore().beginTransaction(); }
  commit(): void { this.getStore().commit(); }
  rollBack(): void { this.getStore().rollBack(); }
}

export function strVal(m: Map<string, string | number | undefined>, key: string, defVal: string = ''): string {
  const v = m.get(key);
  if (v === undefined) return defVal;
  return String(v);
}

export function numVal(m: Map<string, string | number | undefined>, key: string, defVal: number = 0): number {
  const v = m.get(key);
  if (v === undefined) return defVal;
  const n = Number(v);
  return isNaN(n) ? defVal : n;
}

export function optStrVal(m: Map<string, string | number | undefined>, key: string): string | undefined {
  const v = m.get(key);
  return v === undefined ? undefined : String(v);
}

export function optNumVal(m: Map<string, string | number | undefined>, key: string): number | undefined {
  const v = m.get(key);
  if (v === undefined) return undefined;
  const n = Number(v);
  return isNaN(n) ? undefined : n;
}
