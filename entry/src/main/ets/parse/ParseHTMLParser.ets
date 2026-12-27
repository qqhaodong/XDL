import { VideoVariant, VideoGroup, ParseError, higherVariant } from '../core/Models';

export class ParseHTMLParser {
  private static firstCapture(pattern: string, text: string): string | undefined {
    try {
      const re = new RegExp(pattern, 'i');
      const m = re.exec(text);
      if (m && m.length >= 2) return m[1];
      return undefined;
    } catch (e) {
      return undefined;
    }
  }

  private static decodeEntities(s: string): string {
    return s.split('&amp;').join('&')
      .split('&#38;').join('&')
      .split('&quot;').join('"')
      .split('&#39;').join("'");
  }

  private static extractAttr(attr: string, tag: string): string | undefined {
    const pattern = '\\b' + attr + '\\s*=\\s*"([^"]+)"';
    return ParseHTMLParser.firstCapture(pattern, tag);
  }

  static extractTokens(fromHomeHTML: string): string[] {
    const csrf = ParseHTMLParser.firstCapture('name="csrfmiddlewaretoken"\\s+value="([^"]+)"', fromHomeHTML);
    const gql = ParseHTMLParser.firstCapture('name="gql"\\s+value="([^"]+)"', fromHomeHTML);
    if (csrf === undefined || gql === undefined || csrf.length === 0 || gql.length === 0) {
      return [];
    }
    return [csrf, gql];
  }

  private static buildVariant(url: string, rawLabel: string, mediaIndex: number): VideoVariant {
    const label = rawLabel.trim().split(/\s+/).join(' ');
    const v = new VideoVariant();
    v.mediaIndex = mediaIndex;
    v.label = label;
    v.url = url;
    v.isBest = false;

    const m = /^\s*(\d+)\s*[x×]\s*(\d+)\s*:\s*([A-Za-z0-9]+)\s*$/.exec(label);
    if (m) {
      const w = parseInt(m[1], 10);
      const h = parseInt(m[2], 10);
      v.width = w;
      v.height = h;
      v.format = m[3].toLowerCase();
      v.quality = `${w}x${h}`;
    } else {
      v.width = undefined;
      v.height = undefined;
      v.format = 'mp4';
      v.quality = label;
    }
    return v;
  }

  static parseGroups(fromResultHTML: string): VideoGroup[] {
    let section = fromResultHTML;
    const marker = 'id="download-section"';
    const pos = section.indexOf(marker);
    if (pos >= 0) {
      section = section.substring(pos);
    }

    const cardMarker = '<div class="card-header">';
    const rawSplit = section.split(cardMarker);
    const chunks: string[] = [];
    if (rawSplit.length > 1) {
      for (let i = 1; i < rawSplit.length; i++) chunks.push(rawSplit[i]);
    } else {
      chunks.push(section);
    }

    const groups: VideoGroup[] = [];
    const tagRe = new RegExp('<a\\b[^>]*>', 'gi');

    for (let c = 0; c < chunks.length; c++) {
      const chunk = chunks[c];
      const variants: VideoVariant[] = [];
      const seenUrls: Map<string, boolean> = new Map<string, boolean>();
      let m: RegExpExecArray | null;
      const localRe = new RegExp(tagRe.source, 'gi');
      m = localRe.exec(chunk);
      while (m !== null) {
        const tag = m[0];
        const hrefMatch = /href="(https:\/\/video\.twimg\.com[^"]*)"/i.exec(tag);
        const labelMatch = /data-filename="([^"]*)"/i.exec(tag);
        if (hrefMatch && labelMatch) {
          const href = ParseHTMLParser.decodeEntities(hrefMatch[1]);
          const label = ParseHTMLParser.decodeEntities(labelMatch[1]);
          if (!seenUrls.has(href)) {
            seenUrls.set(href, true);
            variants.push(ParseHTMLParser.buildVariant(href, label, groups.length + 1));
          }
        }
        m = localRe.exec(chunk);
      }

      if (variants.length === 0) continue;

      const sorted = variants.slice().sort((a: VideoVariant, b: VideoVariant) => {
        if (higherVariant(a, b)) return -1;
        if (higherVariant(b, a)) return 1;
        return a.url < b.url ? -1 : 1;
      });
      const best = sorted[0];
      for (let i = 0; i < sorted.length; i++) {
        sorted[i].isBest = sorted[i].url === best.url;
      }

      let thumb: string | undefined = undefined;
      const tMatch = /<img\s+src="(https:\/\/pbs\.twimg\.com\/[^"]+)"/i.exec(chunk);
      if (tMatch) {
        thumb = ParseHTMLParser.decodeEntities(tMatch[1]);
      } else {
        const imgRe = new RegExp('<img\\b[^>]*>', 'gi');
        const im = imgRe.exec(chunk);
        if (im) {
          const s = ParseHTMLParser.extractAttr('src', im[0]);
          if (s !== undefined && s.indexOf('https://pbs.twimg.com/') === 0) {
            thumb = ParseHTMLParser.decodeEntities(s);
          }
        }
      }

      const g = new VideoGroup();
      g.mediaIndex = groups.length + 1;
      g.thumbnail = thumb;
      g.variants = sorted;
      groups.push(g);
    }

    if (groups.length === 0) {
      throw new ParseError('no_video', '解析结果页未找到视频直链：该推文可能不含视频/动图、已删除或上游页面结构已调整');
    }
    return groups;
  }

  static pickVariant(variants: VideoVariant[], quality?: string): VideoVariant {
    if (variants.length === 0) throw new ParseError('no_video', '该推文没有可下载的视频');
    const q = (quality ?? 'best').trim().toLowerCase();
    const sorted = variants.slice().sort((a: VideoVariant, b: VideoVariant) => higherVariant(a, b) ? -1 : 1);
    if (q === 'best' || q === 'highest' || q === 'max' || q === 'source') return sorted[0];
    if (q === 'worst' || q === 'lowest' || q === 'min') return sorted[sorted.length - 1];
    for (let i = 0; i < variants.length; i++) {
      const v = variants[i];
      if (q === v.label.toLowerCase() || q === v.quality.toLowerCase()) return v;
    }
    if (/^\d{3,4}p?$/.test(q)) {
      const target = parseInt(q.replace('p', ''), 10);
      const exact = variants.filter((v: VideoVariant) => v.height === target || v.width === target);
      if (exact.length > 0) {
        return exact.slice().sort((a: VideoVariant, b: VideoVariant) => higherVariant(a, b) ? -1 : 1)[0];
      }
      const notTaller = variants.filter((v: VideoVariant) => (v.height ?? 0) <= target);
      if (notTaller.length > 0) {
        return notTaller.slice().sort((a: VideoVariant, b: VideoVariant) => higherVariant(a, b) ? -1 : 1)[0];
      }
      return sorted[sorted.length - 1];
    }
    const avail = variants.map((v: VideoVariant) => v.quality).join('、');
    throw new ParseError('quality_not_found', `不支持的清晰度 '${quality ?? ''}'，可用清晰度: ${avail}`);
  }
}
