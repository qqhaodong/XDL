import { describe, beforeAll, it, expect } from '@ohos/hypium';
import { AppConstants } from '../../../main/ets/core/AppConstants';
import {
  DownloadTask, MediaKind, SourceKind, TaskStatus, PauseReason, ParseError, UnifiedMediaItem, SnapshotMeta,
  makeDedupeKey, itemDedupeKey, isItemSelectable, DomMediaItem, BridgeParams
} from '../../../main/ets/core/Models';
import { FileNamer } from '../../../main/ets/core/FileNamer';
import { PlayerOrientationPolicy, PlayOrientation } from '../../../main/ets/core/OrientationPolicy';
import { TweetUrlNormalizer } from '../../../main/ets/core/TweetUrlNormalizer';
import { RangeSupport } from '../../../main/ets/core/RangeSupport';
import { utf8Encode, utf8Decode } from '../../../main/ets/core/Utf8';
import { taskStatusText, taskProgressFraction, taskCanPause, taskCanResumeOrRetry, taskCanStartFromList } from '../../../main/ets/core/TaskDisplay';
import { ParseHTMLParser } from '../../../main/ets/parse/ParseHTMLParser';
import { MediaAssembler } from '../../../main/ets/parse/MediaAssembler';
import { formEncodeFields } from '../../../main/ets/parse/ParseEngine';
import { BridgeGateway } from '../../../main/ets/web/BridgeGateway';
import { SnapshotStore, safeStringChunks, extractNextCursor, extractStringTokens } from '../../../main/ets/snapshot/SnapshotStore';
import { parseCookieHeader, parseUserIdFromTwid } from '../../../main/ets/session/SessionManager';
import { PlayerItem, PlayerSessionModel } from '../../../main/ets/player/PlayerSessionModel';
import { RdbDatabase } from '../../../main/ets/persistence/RdbDatabase';
import { SessionStateStore } from '../../../main/ets/persistence/DownloadDao';
import { WebRegistry, WebSlot, isLoginLikeUrl } from '../../../main/ets/web/WebHost';
import { AppRouter } from '../../../main/ets/features/AppRouter';
import { common } from '@kit.AbilityKit';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { fileIo } from '@kit.CoreFileKit';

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

    it('ColdStartKeepsNotificationsOutOfHomeAndRestoresTheTimeline', 0, () => {
      const home = new WebSlot('home', 'home');
      home.prepareColdStartReplay({
        tabId: 'home', lastUrl: AppConstants.notificationsUrl, lastNonRootBackUrl: '',
        anchorTweetId: '1234', anchorOffsetY: 9, scrollTop: 900, snapshotContextKey: 'notifications',
        contextChainJson: '', ownerUserId: 'local_account', updatedAt: 1
      });
      expect(home.currentUrl).assertEqual('https://x.com/home');
      expect(home.replayContextKey).assertEqual('home:foryou');
      expect(home.anchorTweetId).assertEqual('1234');
      expect(home.isReplayMode).assertTrue();
      const search = new WebSlot('search', 'search');
      search.prepareColdStartReplay({
        tabId: 'search', lastUrl: AppConstants.exploreRoot, lastNonRootBackUrl: '',
        anchorTweetId: '', anchorOffsetY: 0, scrollTop: 0, snapshotContextKey: 'search:arkts',
        contextChainJson: '', ownerUserId: 'local_account', updatedAt: 1
      });
      expect(search.currentUrl).assertEqual(AppConstants.exploreRoot);
      expect(search.replayContextKey).assertEqual('search:arkts');
    });

    it('SearchResetOpensExploreWithoutReusingResultAnchor', 0, async () => {
      const appCtx = abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
      await RdbDatabase.shared().init(appCtx.createModuleContext('entry') as common.UIAbilityContext);
      const registry = WebRegistry.shared();
      const search = registry.getOrCreate('search', 'search');
      const old = SessionStateStore.loadState('search');
      let request = '';
      registry.onNavListener = (_key: string, url: string, _kind: string) => { request = url; };
      try {
        for (let i = 0; i < 80 && !search.initialLoaded; i++) {
          await new Promise<void>((done: () => void) => { setTimeout(done, 50); });
        }
        search.currentUrl = 'https://x.com/search?q=arkts&f=live';
        search.contextKey = 'search:live:arkts';
        search.isReplayMode = true;
        search.replayContextKey = search.contextKey;
        search.anchorTweetId = '1234';
        search.anchorOffsetY = 9;
        search.scrollTop = 900;
        search.persistSessionState('local_account');
        AppRouter.shared().manualRefreshBusiness('search');
        for (let i = 0; i < 80 && request.length === 0; i++) {
          await new Promise<void>((done: () => void) => { setTimeout(done, 50); });
        }
        expect(request).assertEqual('https://x.com/explore');
        expect(search.isReplayMode).assertFalse();
        expect(search.replayContextKey).assertEqual('');
        const saved = SessionStateStore.loadState('search');
        expect(saved?.lastUrl).assertEqual(AppConstants.exploreRoot);
        expect(saved?.snapshotContextKey).assertEqual('explore:default');
        expect(saved?.anchorTweetId).assertEqual('');
        expect(saved?.anchorOffsetY).assertEqual(0);
        expect(saved?.scrollTop).assertEqual(0);
      } finally {
        clearTimeout(search.refreshTimeoutTimer);
        search.isManualRefreshing = false;
        registry.onNavListener = undefined;
        if (old !== undefined) SessionStateStore.saveState(old);
        else RdbDatabase.shared().executeSync("DELETE FROM web_session_state WHERE tab_id='search'");
      }
    });

    it('StartAllIncludesOnlyPausedAndFailedTransfers', 0, () => {
      const item = new DownloadTask();
      item.status = TaskStatus.Paused;
      item.pauseReason = PauseReason.AutoStartOff;
      expect(taskCanStartFromList(item)).assertTrue();
      item.pauseReason = PauseReason.User;
      expect(taskCanStartFromList(item)).assertTrue();
      item.status = TaskStatus.Failed;
      expect(taskCanStartFromList(item)).assertTrue();
      item.pendingSave = true;
      expect(taskCanStartFromList(item)).assertFalse();
      item.pendingSave = false;
      const skipped = [TaskStatus.Downloading, TaskStatus.Queued, TaskStatus.Preparing, TaskStatus.WaitingWifi,
        TaskStatus.Saving, TaskStatus.PendingAuth, TaskStatus.Completed];
      for (let i = 0; i < skipped.length; i++) {
        item.status = skipped[i];
        expect(taskCanStartFromList(item)).assertFalse();
        expect(taskCanPause(item)).assertEqual([TaskStatus.Downloading, TaskStatus.Queued, TaskStatus.Preparing].indexOf(item.status) >= 0);
      }
    });

    it('LoginWaitsForAccountConfirmationAndVerificationPages', 0, () => {
      const paths = ['/i/flow/login', '/i/flow/signup', '/i/jf', '/i/jf/verify',
        '/account/access', '/onboarding', '/?mode=login', '/login?redirect_after_login=/home'];
      for (let i = 0; i < paths.length; i++) {
        expect(isLoginLikeUrl('https://x.com' + paths[i])).assertTrue();
      }
      expect(isLoginLikeUrl('about:blank')).assertTrue();
      expect(isLoginLikeUrl('https://x.com/home?from=/login')).assertFalse();
      expect(isLoginLikeUrl(AppConstants.exploreRoot)).assertFalse();
      expect(isLoginLikeUrl(AppConstants.notificationsUrl)).assertFalse();
    });

    it('TweetUrlNormalizer_acceptsTrustedAndRejectsPhishing', 0, () => {
      const r = TweetUrlNormalizer.normalize('twitter.com/Some_User/status/123456789012345?s=20&t=abc');
      expect(r[0]).assertEqual('https://x.com/Some_User/status/123456789012345');
      expect(r[1]).assertEqual('123456789012345');
      expect(TweetUrlNormalizer.normalize('https://x.com/i/web/status/555')[0]).assertEqual('https://x.com/i/status/555');
      expect(TweetUrlNormalizer.isAllowedShortLink('https://t.co/AbCdEf')).assertTrue();
      expect(TweetUrlNormalizer.isTrustedXHost('x.com.evil.com')).assertFalse();
      expect(TweetUrlNormalizer.isTrustedXHost('notx.com')).assertFalse();
      const userInfoSpoof = 'https://x.com:443@evil.example/i/status/123';
      expect(TweetUrlNormalizer.extractHost(userInfoSpoof)).assertEqual('evil.example');
      expect(BridgeGateway.isAllowedOrigin(userInfoSpoof)).assertFalse();
      expect(TweetUrlNormalizer.isTrustedXHost(TweetUrlNormalizer.extractHost('https://X.COM:443/home'))).assertTrue();
      expect(TweetUrlNormalizer.isTrustedXHost(TweetUrlNormalizer.extractHost('https://x.com.evil.example/home'))).assertFalse();
      expect(TweetUrlNormalizer.extractHost('file:///x.com/home')).assertEqual('');
      expect(TweetUrlNormalizer.isSameHttpOrigin('https://x.com/home', 'https://x.com:443/search')).assertTrue();
      expect(TweetUrlNormalizer.isSameHttpOrigin('https://x.com/home', 'https://www.x.com/search')).assertFalse();
      let threw = false;
      try {
        TweetUrlNormalizer.normalize('https://x.com.evil.com/a/status/123');
      } catch (e) {
        threw = true;
      }
      expect(threw).assertTrue();

      let spoofedTweetThrew = false;
      try {
        TweetUrlNormalizer.normalize(userInfoSpoof);
      } catch (e) {
        spoofedTweetThrew = true;
      }
      expect(spoofedTweetThrew).assertTrue();
    });

    it('DownloadWidthAndPausedSizeProbe', 0, () => {
      const mib = 1024 * 1024;
      expect(AppConstants.maxConcurrentDownloadsOptions.length).assertEqual(5);
      expect(AppConstants.maxDownloadRequests).assertEqual(32);
      expect(RangeSupport.width(8, -1)).assertEqual(1);
      expect(RangeSupport.width(0, 2 * mib - 1)).assertEqual(1);
      expect(RangeSupport.width(0, 2 * mib)).assertEqual(2);
      expect(RangeSupport.width(0, 10 * mib)).assertEqual(4);
      expect(RangeSupport.width(0, 50 * mib)).assertEqual(8);
      expect(RangeSupport.width(1, 60 * mib)).assertEqual(1);
      expect(RangeSupport.probeLength(200, '12345', '')).assertEqual(12345);
      expect(RangeSupport.probeLength(206, '1', 'bytes 0-0/45678')).assertEqual(45678);
      expect(RangeSupport.probeLength(206, '1', 'bytes 0-0/*')).assertEqual(-1);
      expect(RangeSupport.probeLength(403, '1', '')).assertEqual(-1);
    });

    it('RangeSupport_206UsesContentRangeDenominatorAnd200Truncates', 0, () => {
      const plan206 = RangeSupport.makePlan(206, 1024, '2048', 'bytes 1024-3071/10485760');
      expect(plan206.totalBytes).assertEqual(10485760); // Denominator, NOT Content-Length=2048
      expect(plan206.writeOffset).assertEqual(1024);

      const unknownTotal = RangeSupport.makePlan(206, 0, '2097152', 'bytes 0-2097151/*');
      expect(unknownTotal.totalBytes).assertEqual(-1); // A chunk boundary is not the total file length
      expect(RangeSupport.parseUnsatisfiedContentRangeTotal('bytes */4194304')).assertEqual(4194304);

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

    it('OrientationAndPlayerSession_ManualOnlyAndPersistsAcrossSwitch', 0, () => {
      // 默认竖屏：任何宽高比都不自动横屏
      expect(PlayerOrientationPolicy.decide(undefined, 1920, 1080).landscapeMode).assertFalse();
      expect(PlayerOrientationPolicy.decide(undefined, 1080, 1920).landscapeMode).assertFalse();
      expect(PlayerOrientationPolicy.decide(undefined, 1000, 1000).landscapeMode).assertFalse();
      expect(PlayerOrientationPolicy.decide(PlayOrientation.Landscape, 1000, 1920).landscapeMode).assertTrue();
      expect(PlayerOrientationPolicy.shouldCorrectOnFirstFrame(false, 1080, 1920, 1920, 1080)).assertFalse();

      const p1 = new PlayerItem('p1', '视频 1', 1, 1280, 720, undefined, undefined, undefined, 'https://video.twimg.com/1.mp4', 'best', '1', 'https://x.com/i/status/1', 'home');
      const p2 = new PlayerItem('p2', '视频 2', 2, 1920, 1080, undefined, undefined, undefined, 'https://video.twimg.com/2.mp4', 'best', '1', 'https://x.com/i/status/1', 'home');
      const s = new PlayerSessionModel([p1, p2], 1);
      expect(s.landscapeMode).assertFalse(); // 1280x720 宽视频打开也为竖屏

      let applyCount = 0;
      s.onApplyLandscapeOrientation = () => { applyCount++; };
      s.onDecoderReportedSize(1920, 1080);
      expect(s.landscapeMode).assertFalse(); // 解码器尺寸不改变方向
      expect(applyCount).assertEqual(0);

      // 手动切到横屏
      s.toggleManualOrientation();
      expect(s.landscapeMode).assertTrue();
      expect(s.manualToggleButtonTitle()).assertEqual('⇄ 竖屏');
      expect(applyCount).assertEqual(1);

      // 手动横屏选择跨视频保持
      s.switchToVideo(1);
      expect(s.manualOrientation).assertEqual(PlayOrientation.Landscape);
      expect(s.landscapeMode).assertTrue();
      expect(applyCount).assertEqual(1); // 未变化时不重复触发几何更新

      // 手动切回竖屏，再切到横视频也保持竖屏
      s.toggleManualOrientation();
      expect(s.landscapeMode).assertFalse();
      s.switchToVideo(0);
      expect(s.landscapeMode).assertFalse();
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
      expect(groups[1].variantForQuality('720p')?.height).assertEqual(360); // Falls back to nearest not taller (720p -> not taller <=720 is 360)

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
      // 真实 GraphQL：entryId 是 cursor-bottom-xxx，真正下一页游标在 content.value
      const realBody = '{"entries":[{"entryId":"cursor-bottom-1999000000001","content":{"__typename":"TimelineTimelineCursor","cursorType":"Bottom","value":"DAABCREALTOKEN1"}}]}';
      expect(extractNextCursor(realBody)).assertEqual('DAABCREALTOKEN1');

      const h = SnapshotStore.keyHash('home:foryou', 'HomeTimeline', '{}', '');
      expect(h.length).assertEqual(64);

      const cookies = parseCookieHeader('auth_token=abcdef1234567890; ct0=xyz', '.x.com');
      expect(cookies.length).assertEqual(2);
      expect(parseUserIdFromTwid('u%3Dnotnum%257C')).assertUndefined();
      expect(parseUserIdFromTwid('u%3D123456789%257C')).assertEqual('123456789');

      const form = formEncodeFields([['tweet', 'https://x.com/a/status/1'], ['gql', 'g1'], ['csrfmiddlewaretoken', 'c1']]);
      expect(form).assertContain('tweet=https%3A%2F%2Fx.com%2Fa%2Fstatus%2F1');
      expect(form.indexOf('csrfmiddlewaretoken=c1') < form.indexOf('gql=g1')).assertTrue(); // Sorted form fields

      expect(utf8Decode(utf8Encode('中文视频🎬'))).assertEqual('中文视频🎬');
      expect(makeDedupeKey('99', MediaKind.Video, 2, undefined, '1280x720')).assertEqual('99|video|v2|1280x720');
      const di = makeImageItem('99', 3);
      expect(itemDedupeKey(di)).assertContain('img_M399');
    });

    it('SnapshotMultiPageMergeAndSessionDBProtection', 0, async () => {
      const delegator = abilityDelegatorRegistry.getAbilityDelegator();
      const appCtx = delegator.getAppContext().getApplicationContext();
      const entryCtx = appCtx.createModuleContext('entry') as common.UIAbilityContext;
      await RdbDatabase.shared().init(entryCtx);
      SnapshotStore.shared().init(entryCtx);

      const ctx = `test:merge:${Date.now()}`;
      const op = 'HomeTimeline';
      const biz = '{}';

      const mkBody = (startId: number, nextToken: string, cursorTag: string): string => {
        const list: string[] = [];
        for (let i = 0; i < 10; i++) {
          const tid = `${startId + i}`;
          list.push(`{"entryId":"tweet-${tid}","content":{"__typename":"TimelineTimelineItem","tweet_results":{"rest_id":"${tid}"}}}`);
        }
        list.push(`{"entryId":"cursor-bottom-${cursorTag}","content":{"__typename":"TimelineTimelineCursor","cursorType":"Bottom","value":"${nextToken}"}}`);
        return `{"data":{"home":{"home_timeline_urt":{"instructions":[{"type":"TimelineAddEntries","entries":[${list.join(',')}]}]}}}}`;
      };

      const pages: string[][] = [
        ['', mkBody(1001, 'TOKEN_C1', 'C1')],
        ['TOKEN_C1', mkBody(1011, 'TOKEN_C2', 'C2')],
        ['TOKEN_C2', mkBody(1021, 'TOKEN_C3', 'C3')],
        ['TOKEN_C3', mkBody(1031, 'TOKEN_C4', 'C4')]
      ];
      for (let i = 0; i < pages.length; i++) {
        const meta: SnapshotMeta = { contextKey: ctx, operationName: op, bizParamsCanonical: biz, cursor: pages[i][0] };
        SnapshotStore.shared().recordChunk(meta, `tr_test_${i}_${Date.now()}`, 0, 1, pages[i][1]);
      }

      const p1Lookup = SnapshotStore.shared().lookup(ctx, op, biz, '');
      expect(p1Lookup.hit).assertTrue();
      expect(p1Lookup.nextCursor ?? '').assertEqual('TOKEN_C1'); // 必须是 value 游标而非 entryId

      const merged = SnapshotStore.shared().buildMergedReplayFirstPage(ctx, op, biz, '1025');
      expect(merged !== undefined).assertTrue();
      if (merged !== undefined) {
        expect(merged.nextCursor).assertEqual('TOKEN_C3'); // 第 3 页请求游标即第 4 页请求游标 TOKEN_C3
        expect(merged.body.indexOf('tweet-1025') >= 0).assertTrue();
        expect(merged.body.indexOf('tweet-1001') >= 0).assertTrue();
        expect(merged.body.indexOf('tweet-1030') >= 0).assertTrue();
        expect(merged.body.indexOf('tweet-1031') === -1).assertTrue(); // 不含第 4 页推文
        const tokens = extractStringTokens(merged.body);
        const ids = new Map<string, boolean>();
        let entryIdCount = 0;
        for (let i = 0; i < tokens.length; i++) {
          if (tokens[i] === 'entryId' && i + 1 < tokens.length) {
            entryIdCount++;
            ids.set(tokens[i + 1], true);
          }
        }
        expect(entryIdCount).assertEqual(31); // 30 条推文 + 1 个末尾 Bottom cursor，无重复
        expect(ids.size).assertEqual(31);
      }

      // === 会话位置数据库防污染验证（备份并恢复原行） ===
      const hadOldRow = RdbDatabase.shared().isReady();
      const oldRow = hadOldRow ? SessionStateStore.loadState('home') : undefined;
      const s = WebRegistry.shared().getOrCreate('home', 'home');
      s.kind = 'home';
      s.isManualRefreshing = false;
      try {
        s.contextKey = 'home:foryou';
        s.currentUrl = 'https://x.com/home';
        s.anchorTweetId = '555777';
        s.anchorOffsetY = 20;
        s.scrollTop = 6800;
        s.persistSessionState('local_account');
        const r1 = SessionStateStore.loadState('home');
        expect(r1?.anchorTweetId ?? '').assertEqual('555777');
        expect(r1?.scrollTop ?? 0).assertEqual(6800);

        // 详情页锚点上报必须被忽略
        s.anchorTweetId = '555777';
        s.anchorOffsetY = 20;
        s.scrollTop = 6800;
        AppRouter.shared().handleAnchorReport(
          { contextKey: 'detail:999999', anchorTweetId: '999999', anchorOffsetY: 5, scrollTop: 120 } as BridgeParams, 'home'
        );
        expect(s.anchorTweetId).assertEqual('555777');

        // 弹窗锁滚动 0 值不能覆盖非零 scrollTop
        AppRouter.shared().handleAnchorReport(
          { contextKey: 'home:foryou', scrollTop: 0, scrollLocked: true } as BridgeParams, 'home'
        );
        expect(s.scrollTop).assertEqual(6800);

        s.currentUrl = AppConstants.notificationsUrl + '/mentions';
        s.contextKey = 'notifications';
        s.persistSessionState('local_account');
        expect(SessionStateStore.loadState('home')?.lastUrl ?? '').assertEqual(AppConstants.homeRoot);

        // 登录页 URL + 空锚点 + 非时间线 contextKey 直接落库也不得污染原位置与上下文
        s.contextKey = 'other';
        s.currentUrl = 'https://x.com/i/flow/login';
        s.anchorTweetId = '';
        s.scrollTop = 0;
        s.persistSessionState('local_account');
        const r2 = SessionStateStore.loadState('home');
        expect(r2?.lastUrl ?? '').assertEqual('https://x.com/home');
        expect(r2?.snapshotContextKey ?? '').assertEqual('home:foryou');
        expect(r2?.anchorTweetId ?? '').assertEqual('555777');
        expect(r2?.scrollTop ?? 0).assertEqual(6800);
      } finally {
        // 清理测试快照行与文件，恢复原 web_session_state
        try {
          const rows = RdbDatabase.shared().queryDetailed('SELECT file_name FROM snapshot_index WHERE context_key=?', [ctx]);
          for (let i = 0; i < rows.length; i++) {
            const fn = rows[i]['file_name'] as string;
            if (fn !== undefined && fn.length > 0) {
              try { fileIo.unlinkSync(`${entryCtx.filesDir}/snapshots/local_account/${fn}`); } catch (e) {}
            }
          }
          RdbDatabase.shared().executeSync('DELETE FROM snapshot_index WHERE context_key=?', [ctx]);
        } catch (e) {}
        if (oldRow !== undefined) {
          SessionStateStore.saveState(oldRow);
        } else {
          try { RdbDatabase.shared().executeSync("DELETE FROM web_session_state WHERE tab_id='home'"); } catch (e) {}
        }
        s.contextKey = oldRow?.snapshotContextKey ?? '';
        s.currentUrl = oldRow?.lastUrl ?? '';
        s.anchorTweetId = oldRow?.anchorTweetId ?? '';
        s.anchorOffsetY = oldRow?.anchorOffsetY ?? 0;
        s.scrollTop = oldRow?.scrollTop ?? 0;
      }
    });
  });
}
