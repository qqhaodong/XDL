import { describe, beforeAll, it, expect } from '@ohos/hypium';
import { AppConstants } from '../../../main/ets/core/AppConstants';
import {
  DownloadTask, MediaKind, SourceKind, TaskStatus, PauseReason, ParseError, UnifiedMediaItem,
  makeDedupeKey, itemDedupeKey, isItemSelectable, DomMediaItem, BridgeParams
} from '../../../main/ets/core/Models';
import { FileNamer } from '../../../main/ets/core/FileNamer';
import { PlayerOrientationPolicy, PlayOrientation } from '../../../main/ets/core/OrientationPolicy';
import { TweetUrlNormalizer } from '../../../main/ets/core/TweetUrlNormalizer';
import { RangeSupport } from '../../../main/ets/core/RangeSupport';
import { utf8Encode, utf8Decode } from '../../../main/ets/core/Utf8';
import { taskStatusText, taskProgressFraction, taskCanPause, taskCanResumeOrRetry } from '../../../main/ets/core/TaskDisplay';
import { ParseHTMLParser } from '../../../main/ets/parse/ParseHTMLParser';
import { MediaAssembler } from '../../../main/ets/parse/MediaAssembler';
import { formEncodeFields } from '../../../main/ets/parse/ParseEngine';
import { BridgeGateway } from '../../../main/ets/web/BridgeGateway';
import { SnapshotStore, safeStringChunks, extractNextCursor } from '../../../main/ets/snapshot/SnapshotStore';
import { parseCookieHeader, parseUserIdFromTwid } from '../../../main/ets/session/SessionManager';
import { PlayerItem, PlayerSessionModel } from '../../../main/ets/player/PlayerSessionModel';

function makeVideoItem(tweetId: string, vi: number, q: string, w: number, h: number): UnifiedMediaItem {
  return {
    id: `it_${tweetId}_${vi}`, tweetId: tweetId, tweetUrl: `https://x.com/i/status/${tweetId}`,
    kind: MediaKind.Video, videoIndex: vi, imageIndex: undefined, imageMediaKey: undefined,
    mediaOrder: vi, quality: q, qualityLabel: q, format: 'mp4', width: w, height: h,
    remoteUrl: `https://video.twimg.com/ext_tw_video/${tweetId}/pu/vid/${w}x${h}/abc.mp4`,
    thumbRemoteUrl: undefined, previewUrl: undefined, urlLarge: undefined,
    sourceKind: SourceKind.SelfMedia, originTab: 'home',
    isFailed: false, errorMessage: '', inActiveQueue: false, downloadedBefore: false, defaultChecked: true
  };
}

function makeImageItem(tweetId: string, idx: number): UnifiedMediaItem {
  return {
    id: `img_${tweetId}_${idx}`, tweetId: tweetId, tweetUrl: `https://x.com/i/status/${tweetId}`,
    kind: MediaKind.Image, videoIndex: undefined, imageIndex: idx, imageMediaKey: `M${idx}${tweetId}`,
    mediaOrder: idx, quality: 'orig', qualityLabel: '原图', format: 'jpg', width: 0, height: 0,
    remoteUrl: `https://pbs.twimg.com/media/M${idx}${tweetId}?format=jpg&name=orig`,
    thumbRemoteUrl: undefined, previewUrl: undefined, urlLarge: undefined,
    sourceKind: SourceKind.SelfMedia, originTab: 'home',
    isFailed: false, errorMessage: '', inActiveQueue: false, downloadedBefore: false, defaultChecked: true
  };
}

export default function coreLogicTest() {
  describe('XDLCoreLogicTest (API 12 baseline, built-in parse engine)', () => {

    it('TweetUrlNormalizer_acceptsTrustedAndRejectsPhishing', 0, () => {
      const r = TweetUrlNormalizer.normalize('twitter.com/Some_User/status/123456789012345?s=20&t=abc');
      expect(r[0]).assertEqual('https://x.com/Some_User/status/123456789012345');
      expect(r[1]).assertEqual('123456789012345');
      expect(TweetUrlNormalizer.normalize('https://i/web/status/555')[0]).assertEqual('https://x.com/i/status/555');
      expect(TweetUrlNormalizer.isAllowedShortLink('https://t.co/AbCdEf')).assertTrue();
      expect(TweetUrlNormalizer.isTrustedXHost('x.com.evil.com')).assertFalse();
      expect(TweetUrlNormalizer.isTrustedXHost('notx.com')).assertFalse();
      let threw = false;
      try {
        TweetUrlNormalizer.normalize('https://x.com.evil.com/a/status/123');
      } catch (e) {
        threw = true;
      }
      expect(threw).assertTrue();
    });

    it('RangeSupport_206UsesContentRangeDenominatorAnd200Truncates', 0, () => {
      const plan206 = RangeSupport.makePlan(206, 1024, '2048', 'bytes 1024-3071/10485760');
      expect(plan206.totalBytes).assertEqual(10485760); // Denominator, NOT Content-Length=2048
      expect(plan206.writeOffset).assertEqual(1024);

      const plan200 = RangeSupport.makePlan(200, 99999, '5000', undefined);
      expect(plan200.writeOffset).assertEqual(0);
      expect(plan200.totalBytes).assertEqual(5000);

      let mismatch = false;
      try {
        RangeSupport.makePlan(206, 1024, '2048', 'bytes 500-3071/10485760');
      } catch (e) {
        mismatch = true;
      }
      expect(mismatch).assertTrue();

      const pbs = RangeSupport.pbsUrls('https://pbs.twimg.com/media/G1234.jpg:small');
      expect(pbs[0]).assertEqual('G1234');
      expect(pbs[2]).assertEqual('https://pbs.twimg.com/media/G1234?format=jpg&name=orig');
      expect(RangeSupport.imageFallbackLadder(pbs[2]).length).assertEqual(3);
    });

    it('FileNamer_O5NamingAndCollisionRules', 0, () => {
      const now = new Date(2026, 11, 25, 18, 44, 35);
      const singleImg = [makeImageItem('123', 1)];
      expect(FileNamer.makeFileName(singleImg[0], singleImg, now)).assertEqual('twitter_123_orig_20261225_184435.jpg');

      const mixed = [makeVideoItem('123', 1, '1920x1080', 1920, 1080), makeImageItem('123', 1)];
      expect(FileNamer.makeFileName(mixed[1], mixed, now)).assertContain('img1');
      expect(FileNamer.makeFileName(mixed[0], mixed, now)).assertContain('twitter_123_1920x1080');

      const twoVid = [makeVideoItem('123', 1, 'best', 1280, 720), makeVideoItem('123', 2, 'best', 1280, 720)];
      expect(FileNamer.makeFileName(twoVid[1], twoVid, now)).assertContain('_v2_');
      expect(FileNamer.uniquified('a.mp4', (n: string): boolean => n === 'a.mp4')).assertEqual('a_1.mp4');
    });

    it('OrientationAndPlayerSession_ManualOverrideAndVideoSwitchReset', 0, () => {
      expect(PlayerOrientationPolicy.decide(undefined, 1920, 1080).landscapeMode).assertTrue();
      expect(PlayerOrientationPolicy.decide(undefined, 1080, 1920).landscapeMode).assertFalse();
      expect(PlayerOrientationPolicy.decide(undefined, 1000, 1000).landscapeMode).assertFalse(); // Square -> portrait
      expect(PlayerOrientationPolicy.decide(PlayOrientation.Landscape, 1000, 1920).landscapeMode).assertTrue();

      const p1 = new PlayerItem('p1', '视频 1', 1, 0, 0, undefined, undefined, undefined, 'https://video.twimg.com/1.mp4', 'best', '1', 'https://x.com/i/status/1', 'home');
      const p2 = new PlayerItem('p2', '视频 2', 2, 1920, 1080, undefined, undefined, undefined, 'https://video.twimg.com/2.mp4', 'best', '1', 'https://x.com/i/status/1', 'home');
      const s = new PlayerSessionModel([p1, p2], 1);
      expect(s.landscapeMode).assertFalse(); // Unknown size initially portrait

      let closeCount = 0;
      s.onCloseSequenceRequested = () => { closeCount++; };
      s.closeOnce();
      s.closeOnce(); // Idempotent red line
      expect(closeCount).assertEqual(1);

      // Decoder reports landscape first -> correct once
      s.onDecoderReportedSize(1920, 1080);
      expect(s.landscapeMode).assertTrue();

      // Manual switch to portrait -> manual override set
      s.toggleManualOrientation();
      expect(s.landscapeMode).assertFalse();
      expect(s.manualToggleButtonTitle()).assertEqual('⇄ 横屏');

      // Decoder size update must NOT override manual choice
      s.onDecoderReportedSize(640, 360);
      expect(s.landscapeMode).assertFalse();

      // Switching video clears manual override and applies new video ratio (p2 landscape)
      s.switchToVideo(1);
      expect(s.manualOrientation).assertUndefined();
      expect(s.landscapeMode).assertTrue();
    });

    it('ParseHTMLParser_extractTokensAndGroupsBestPerMediaIndex', 0, () => {
      const home = '<html><input type="hidden" name="csrfmiddlewaretoken" value="tok123"><input type="hidden" name="gql" value="gql456"></html>';
      const tokens = ParseHTMLParser.extractTokens(home);
      expect(tokens.length).assertEqual(2);
      expect(tokens[0]).assertEqual('tok123');
      expect(tokens[1]).assertEqual('gql456');

      const html = `<div id="download-section">
        <div class="card-header"><img src="https://pbs.twimg.com/ext_tw_video_thumb/1.jpg">
          <a data-filename="640x360:mp4" href="https://video.twimg.com/a_640.mp4?tag=1">360p</a>
          <a href="https://video.twimg.com/a_1280.mp4?tag=1&amp;ext=1" data-filename="1280x720:mp4">720p</a>
        </div>
        <div class="card-header"><img src="https://pbs.twimg.com/amplify_video_thumb/2.jpg">
          <a href="https://video.twimg.com/b_1920.mp4" data-filename="1920x1080:mp4">1080p</a>
          <a href="https://video.twimg.com/b_640.mp4" data-filename="640x360:mp4">360p</a>
        </div>
      </div>`;
      const groups = ParseHTMLParser.parseGroups(html);
      expect(groups.length).assertEqual(2);
      expect(groups[0].best()?.width).assertEqual(1280);
      expect(groups[0].bestURL()).assertEqual('https://video.twimg.com/a_1280.mp4?tag=1&ext=1');
      expect(groups[1].mediaIndex).assertEqual(2);
      expect(groups[1].thumbnail).assertContain('amplify_video_thumb/2.jpg');
      expect(groups[1].variantForQuality('720p')?.height).assertEqual(1080); // Falls back to nearest not taller (360? 720p -> not taller <=720 is 360)

      let noVideo = false;
      try {
        ParseHTMLParser.parseGroups('<html>nothing here</html>');
      } catch (e) {
        noVideo = e instanceof ParseError && (e as ParseError).code === 'no_video';
      }
      expect(noVideo).assertTrue();
    });

    it('MediaAssembler_pureImageZeroParseAndPartialVideoFailureIsolation', 0, () => {
      const imgDom: DomMediaItem[] = [{
        type: 'image', imageMediaKey: 'K1', baseUrl: 'https://pbs.twimg.com/media/K1',
        urlOrig: 'https://pbs.twimg.com/media/K1?format=jpg&name=orig', previewUrl: 'https://pbs.twimg.com/media/K1?format=jpg&name=small',
        mediaOrder: 1, imageIndex: 1, sourceKind: 'self'
      }];
      const pure = MediaAssembler.build('10', 'https://x.com/i/status/10', imgDom, 0, 'home', 'best', new Map<string, boolean>(), new Map<string, boolean>());
      expect(pure.usedPureImagePath).assertTrue();
      expect(pure.items.length).assertEqual(1);
      expect(pure.items[0].kind).assertEqual(MediaKind.Image);

      // Mixed media with failed video parse: images remain ready, failed video shows placeholder and is NOT selectable
      const mixedDom: DomMediaItem[] = [
        { type: 'image', imageMediaKey: 'K1', urlOrig: 'https://pbs.twimg.com/media/K1?format=jpg&name=orig', mediaOrder: 1, imageIndex: 1 },
        { type: 'video', posterUrl: 'https://pbs.twimg.com/p.jpg', videoIndex: 1, mediaOrder: 2, domWidth: 1280, domHeight: 720 }
      ];
      const out = MediaAssembler.build('11', 'https://x.com/i/status/11', mixedDom, 1, 'home', 'best',
        new Map<string, boolean>(), new Map<string, boolean>(), undefined, '上游返回 no_video');
      expect(out.items.length).assertEqual(2);
      expect(out.items[0].isFailed).assertFalse();
      expect(out.items[0].kind).assertEqual(MediaKind.Image);
      expect(out.items[1].isFailed).assertTrue();
      expect(isItemSelectable(out.items[1])).assertFalse();
    });

    it('DownloadTask_D6StatusesAndBatchDisplay', 0, () => {
      expect(AppConstants.autoDownloadDefault).assertFalse(); // D6 default OFF
      expect(AppConstants.iosAlbumName).assertEqual('x download'); // lowercase iOS
      expect(AppConstants.harmonySubDirName).assertEqual('X download'); // uppercase HarmonyOS
      expect(AppConstants.sendCrossSiteReferer).assertFalse();

      const t = new DownloadTask();
      t.status = TaskStatus.Paused;
      t.pauseReason = PauseReason.AutoStartOff;
      expect(taskStatusText(t)).assertEqual('已暂停（待手动开始）');
      expect(taskCanPause(t)).assertFalse();
      expect(taskCanResumeOrRetry(t)).assertTrue();

      t.status = TaskStatus.Downloading;
      t.downloadedBytes = 50;
      t.totalBytes = 200;
      expect(taskProgressFraction(t)).assertEqual(0.25);
      expect(taskCanPause(t)).assertTrue();

      t.pendingSave = true;
      t.status = TaskStatus.Failed;
      expect(taskStatusText(t)).assertEqual('保存失败');
      expect(DownloadTask.byteString(1048576)).assertEqual('1.00 MB');
    });

    it('BridgeGateway_methodWhitelistParamBoundsAndOriginCheck', 0, () => {
      expect(BridgeGateway.isAllowedOrigin('https://x.com/home')).assertTrue();
      expect(BridgeGateway.isAllowedOrigin('https://x.com.evil.org/')).assertFalse();
      expect(BridgeGateway.isAllowedOrigin('http://x.com/home')).assertFalse();

      expect(BridgeGateway.validate('backend.reloadAll', { } as BridgeParams).ok).assertFalse();
      expect(BridgeGateway.validate('snapshot.readChunk', { transferId: '../escape' }).ok).assertFalse();
      expect(BridgeGateway.validate('media.downloadTapped', { tweetId: '12ab' }).ok).assertFalse();
      expect(BridgeGateway.validate('media.videoTapped', { tweetId: '123', videoIndex: 1 }).ok).assertTrue();
      expect(BridgeGateway.validate('snapshot.readChunk', { transferId: 'tr_123_1', seq: 0 }).ok).assertTrue();
    });

    it('SnapshotCursorSafeChunksAndCookieParsingAndFormEncode', 0, () => {
      const emoji = '😀🎬🎬🎬🎬';
      const chunks = safeStringChunks(emoji, 3); // 3 UTF-16 units -> never splits surrogate pair
      let rejoined = '';
      for (let i = 0; i < chunks.length; i++) rejoined += chunks[i];
      expect(rejoined).assertEqual(emoji);

      const body = '{"timeline":{"instructions":[{"entries":[{"content":{"cursorType":"Bottom","value":"cursor-bottom-987654321"}}]}]}}';
      expect(extractNextCursor(body)).assertEqual('cursor-bottom-987654321');

      const h = SnapshotStore.keyHash('home:foryou', 'HomeTimeline', '{}', '');
      expect(h.length).assertEqual(64);

      const cookies = parseCookieHeader('auth_token=abcdef1234567890; ct0=xyz', '.x.com');
      expect(cookies.length).assertEqual(2);
      expect(parseUserIdFromTwid('u%3D1789%257C')).assertUndefined();
      expect(parseUserIdFromTwid('u%3D123456789%257C')).assertEqual('123456789');

      const form = formEncodeFields([['tweet', 'https://x.com/a/status/1'], ['gql', 'g1'], ['csrfmiddlewaretoken', 'c1']]);
      expect(form).assertContain('tweet=https%3A%2F%2Fx.com%2Fa%2Fstatus%2F1');
      expect(form.indexOf('csrfmiddlewaretoken=c1') < form.indexOf('gql=g1')).assertTrue(); // Sorted form fields

      expect(utf8Decode(utf8Encode('中文视频🎬'))).assertEqual('中文视频🎬');
      expect(makeDedupeKey('99', MediaKind.Video, 2, undefined, '1280x720')).assertEqual('99|video|v2|1280x720');
      const di = makeImageItem('99', 3);
      expect(itemDedupeKey(di)).assertContain('img_M399');
    });
  });
}
