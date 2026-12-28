import { ParseError } from './Models';
import { url } from '@kit.ArkTS';

export class TweetUrlNormalizer {
  private static allowedHosts: string[] = [
    'x.com', 'www.x.com', 'mobile.x.com',
    'twitter.com', 'www.twitter.com', 'mobile.twitter.com', 'm.twitter.com',
    'vxtwitter.com', 'fxtwitter.com', 'fixupx.com', 'fixvx.com'
  ];

  static normalize(raw: string): string[] {
    let s = (raw || '').trim();
    if (s.length === 0) throw new ParseError('invalid_url', '推文链接不能为空');
    const parsed = TweetUrlNormalizer.parseHttpUrl(s);
    if (parsed === undefined) throw new ParseError('invalid_url', '推文链接格式无效');

    const host = parsed.hostname.toLowerCase();
    if (host === 't.co') throw new ParseError('invalid_url', 't.co 短链需先展开后再规范化');
    if (TweetUrlNormalizer.allowedHosts.indexOf(host) < 0) {
      throw new ParseError('invalid_url', `不支持的链接域名: ${host || '(空)'}`);
    }

    const path = parsed.pathname;
    const m = /^\/(?:i\/web\/|([A-Za-z0-9_]{1,30})\/)?(?:status|statuses)\/(\d{1,25})(?:\/|$)/.exec(path);
    if (!m || m.length < 3) {
      throw new ParseError('invalid_url', '无法从链接中识别推文 ID，格式应类似 https://x.com/<用户名>/status/<ID>');
    }
    const user = m[1] !== undefined && m[1].length > 0 ? m[1] : 'i';
    const tweetId = m[2];
    return [`https://x.com/${user}/status/${tweetId}`, tweetId, user];
  }

  static isAllowedShortLink(raw: string): boolean {
    const parsed = TweetUrlNormalizer.parseHttpUrl(raw);
    return parsed !== undefined && parsed.hostname.toLowerCase() === 't.co';
  }

  static isTrustedXHost(host: string): boolean {
    const h = (host || '').toLowerCase();
    return h === 'x.com' || h.endsWith('.x.com') || h === 'twitter.com' || h.endsWith('.twitter.com');
  }

  static extractHost(urlStr: string): string {
    const parsed = TweetUrlNormalizer.parseHttpUrl(urlStr);
    return parsed === undefined ? '' : parsed.hostname.toLowerCase();
  }

  static extractPath(urlStr: string): string {
    const parsed = TweetUrlNormalizer.parseHttpUrl(urlStr);
    return parsed === undefined ? '/' : parsed.pathname;
  }

  static isSameHttpOrigin(a: string, b: string): boolean {
    const parsedA = TweetUrlNormalizer.parseHttpUrl(a);
    const parsedB = TweetUrlNormalizer.parseHttpUrl(b);
    if (parsedA === undefined || parsedB === undefined ||
      parsedA.protocol !== parsedB.protocol || parsedA.hostname !== parsedB.hostname) return false;
    const defaultPort = parsedA.protocol === 'https:' ? '443' : '80';
    const portA = parsedA.port.length > 0 ? parsedA.port : defaultPort;
    const portB = parsedB.port.length > 0 ? parsedB.port : defaultPort;
    return portA === portB;
  }

  private static parseHttpUrl(raw: string): url.URL | undefined {
    let s = (raw || '').trim();
    if (s.length === 0) return undefined;
    if (s.indexOf('://') < 0) s = 'https://' + s;
    try {
      const parsed = url.URL.parseURL(s);
      if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return undefined;
      return parsed;
    } catch (e) {
      return undefined;
    }
  }
}
