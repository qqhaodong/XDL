export enum PlanAction {
  Append = 'append',
  OverwriteTruncate = 'overwriteTruncate'
}

export class TransferPlan {
  action: PlanAction;
  writeOffset: number;
  totalBytes: number; // -1 unknown
  note: string;

  constructor(action: PlanAction, writeOffset: number, totalBytes: number, note: string) {
    this.action = action;
    this.writeOffset = writeOffset;
    this.totalBytes = totalBytes;
    this.note = note;
  }
}

export interface ContentRangeInfo {
  start: number;
  end: number;
  total: number | undefined;
}

export class RangeSupport {
  static width(choice: number, total: number): number {
    if (total <= 0) return 1;
    if (choice === 1 || choice === 2 || choice === 4 || choice === 8) return choice;
    const mib = 1024 * 1024;
    if (total < 2 * mib) return 1;
    if (total < 10 * mib) return 2;
    return total < 50 * mib ? 4 : 8;
  }

  static probeLength(status: number, length: string, range: string): number {
    if (status === 206) {
      const cr = RangeSupport.parseContentRange(range);
      if (cr && cr.start === 0 && cr.total !== undefined && cr.total > cr.end) return cr.total;
    }
    const size = Number(length);
    return status === 200 && Number.isSafeInteger(size) && size > 0 ? size : -1;
  }

  static parseContentRange(header: string | undefined): ContentRangeInfo | undefined {
    if (!header) return undefined;
    const m = /^bytes\s+(\d+)-(\d+)\/(\d+|\*)$/i.exec(header.trim());
    if (!m) return undefined;
    const start = parseInt(m[1], 10);
    const end = parseInt(m[2], 10);
    const total = m[3] === '*' ? undefined : parseInt(m[3], 10);
    return { start: start, end: end, total: total };
  }

  static parseUnsatisfiedContentRangeTotal(header: string | undefined): number | undefined {
    if (!header) return undefined;
    const m = /^bytes\s+\*\/(\d+)$/i.exec(header.trim());
    if (!m) return undefined;
    return parseInt(m[1], 10);
  }

  static makePlan(statusCode: number, localBytes: number, contentLength: string | undefined, contentRange: string | undefined): TransferPlan {
    if (statusCode === 206) {
      const cr = RangeSupport.parseContentRange(contentRange);
      if (!cr || cr.start !== localBytes) {
        throw new Error(`RANGE_MISMATCH: server start=${cr ? cr.start : -1}, local=${localBytes}`);
      }
      let total = -1;
      if (cr.total !== undefined && cr.total > 0) {
        total = cr.total; // Denominator, NEVER Content-Length chunk length!
      }
      return new TransferPlan(PlanAction.Append, localBytes, total, '206 断点续传');
    }
    if (statusCode === 200) {
      const total = contentLength !== undefined && contentLength.length > 0 ? parseInt(contentLength, 10) : -1;
      return new TransferPlan(PlanAction.OverwriteTruncate, 0, isNaN(total) ? -1 : total, localBytes > 0 ? '200 忽略 Range 清空重下' : '200 全新下载');
    }
    return new TransferPlan(PlanAction.OverwriteTruncate, 0, -1, `HTTP ${statusCode}`);
  }

  static pbsUrls(src: string): string[] {
    let noQuery = src.split('?')[0];
    const fmtM = /[?&]format=([A-Za-z]+)/i.exec(src);
    const fmtClean = fmtM !== null ? fmtM[1].toLowerCase() : '';
    noQuery = noQuery.replace(/:(small|medium|large|orig|4096x4096)$/, '');
    let ext = fmtClean.length > 0 ? fmtClean : 'jpg';
    if (ext === 'jpeg') ext = 'jpg';
    let stem = noQuery;
    const m = /\.(jpg|jpeg|png|webp)$/i.exec(noQuery);
    if (m) {
      const rawExt = m[1].toLowerCase();
      if (fmtM === null) ext = rawExt === 'jpeg' ? 'jpg' : rawExt;
      stem = noQuery.substring(0, noQuery.length - m[0].length);
    }
    const parts = stem.split('/');
    const id = parts.length > 0 ? parts[parts.length - 1] : '';
    const base = `https://pbs.twimg.com/media/${id}`;
    return [
      id,
      noQuery,
      `${base}?format=${ext}&name=orig`,
      `${base}?format=${ext}&name=large`,
      `${base}?format=${ext}&name=small`
    ];
  }

  static imageFallbackLadder(url: string): string[] {
    const u = RangeSupport.pbsUrls(url);
    if (u[1].indexOf('pbs.twimg.com/media/') < 0) return [url];
    const stem = u[2].split('?')[0];
    const fmtParts = u[2].split('format=');
    const ext = fmtParts[fmtParts.length - 1].split('&')[0];
    return [
      `${stem}?format=${ext}&name=orig`,
      `${stem}?format=${ext}&name=4096x4096`,
      `${stem}?format=${ext}&name=large`
    ];
  }
}
