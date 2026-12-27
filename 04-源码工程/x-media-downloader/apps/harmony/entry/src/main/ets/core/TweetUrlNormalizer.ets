import { ParseError } from './Models';

export class TweetUrlNormalizer {
  private static allowedHosts: string[] = [
    'x.com', 'www.x.com', 'mobile.x.com',
    'twitter.com', 'www.twitter.com', 'mobile.twitter.com', 'm.twitter.com',
    'vxtwitter.com', 'fxtwitter.com', 'fixupx.com', 'fixvx.com'
  ];

  static normalize(raw: string): string[] {
    let s = (raw || '').trim();
    if (s.length === 0) throw new ParseError('invalid_url', '推文链接不能为空');
    if (s.indexOf('://') < 0) s = 'https://' + s;

    const withoutScheme = s.substring(s.indexOf('://') + 3);
    const hostEnd = withoutScheme.indexOf('/');
    const hostPart = (hostEnd >= 0 ? withoutScheme.substring(0, hostEnd) : withoutScheme).toLowerCase();
    const host = hostPart.split(':')[0];
    if (host === 't.co') throw new ParseError('invalid_url', 't.co 短链需先展开后再规范化');
    if (TweetUrlNormalizer.allowedHosts.indexOf(host) < 0) {
      throw new ParseError('invalid_url', `不支持的链接域名: ${host || '(空)'}`);
    }

    let path = hostEnd >= 0 ? withoutScheme.substring(hostEnd) : '/';
    const qIdx = path.indexOf('?');
    if (qIdx >= 0) path = path.substring(0, qIdx);
    const hIdx = path.indexOf('#');
    if (hIdx >= 0) path = path.substring(0, hIdx);

    const m = /^\/(?:i\/web\/|([A-Za-z0-9_]{1,30})\/)?(?:status|statuses)\/(\d{1,25})(?:\/|$)/.exec(path);
    if (!m || m.length < 3) {
      throw new ParseError('invalid_url', '无法从链接中识别推文 ID，格式应类似 https://x.com/<用户名>/status/<ID>');
    }
    const user = m[1] !== undefined && m[1].length > 0 ? m[1] : 'i';
    const tweetId = m[2];
    return [`https://x.com/${user}/status/${tweetId}`, tweetId, user];
  }

  static isAllowedShortLink(raw: string): boolean {
    let s = (raw || '').trim();
    if (s.indexOf('://') < 0) s = 'https://' + s;
    const w = s.substring(s.indexOf('://') + 3);
    const slash = w.indexOf('/');
    const host = (slash >= 0 ? w.substring(0, slash) : w).toLowerCase();
    return host === 't.co';
  }

  static isTrustedXHost(host: string): boolean {
    const h = (host || '').toLowerCase();
    return h === 'x.com' || h.endsWith('.x.com') || h === 'twitter.com' || h.endsWith('.twitter.com');
  }

  static extractHost(urlStr: string): string {
    const s = (urlStr || '').trim();
    const idx = s.indexOf('://');
    if (idx < 0) return '';
    const rest = s.substring(idx + 3);
    const end = rest.indexOf('/');
    const hp = (end >= 0 ? rest.substring(0, end) : rest).toLowerCase();
    return hp.split(':')[0];
  }

  static extractPath(urlStr: string): string {
    const s = (urlStr || '').trim();
    const idx = s.indexOf('://');
    if (idx < 0) return '/';
    const rest = s.substring(idx + 3);
    const start = rest.indexOf('/');
    if (start < 0) return '/';
    let p = rest.substring(start);
    const q = p.indexOf('?');
    if (q >= 0) p = p.substring(0, q);
    return p;
  }
}
