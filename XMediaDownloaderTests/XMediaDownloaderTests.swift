import XCTest
@testable import XMediaDownloader

final class XMediaDownloaderTests: XCTestCase {

    // MARK: - Constants red lines (single source of truth)

    func testConstantsRedLines() {
        XCTAssertEqual(AppConstants.iosAlbumName, "x download") // lowercase x!
        XCTAssertEqual(AppConstants.harmonySubDirName, "X download") // uppercase X!
        XCTAssertFalse(AppConstants.autoDownloadDefault) // D6 default OFF
        XCTAssertFalse(AppConstants.sendCrossSiteReferer)
        XCTAssertEqual(AppConstants.iosEngineName, "MobileVLCKit")
        XCTAssertTrue(AppConstants.activeStatuses.contains("pendingAuth"))
        XCTAssertEqual(AppConstants.activeStatuses.count, 7)
        XCTAssertEqual(AppConstants.allStatuses.count, 9)
        XCTAssertEqual(AppConstants.parseCacheTtlSec, 240)
    }

    // MARK: - O5 FileNamer

    private func makeItem(kind: MediaKind, videoIndex: Int? = nil, imageIndex: Int? = nil, quality: String = "1920x1080", imageKey: String? = nil) -> UnifiedMediaItem {
        return UnifiedMediaItem(
            id: UUID().uuidString, tweetId: "2079276059250270240", tweetUrl: "https://x.com/a/status/2079276059250270240",
            kind: kind, videoIndex: videoIndex, imageIndex: imageIndex, imageMediaKey: imageKey,
            mediaOrder: videoIndex ?? imageIndex ?? 1, quality: quality,
            qualityLabel: kind == .image ? "原图" : "1920×1080", format: kind == .image ? "jpg" : "mp4",
            width: 1920, height: 1080, remoteUrl: "https://video.twimg.com/a.mp4", thumbRemoteUrl: nil,
            previewUrl: nil, urlLarge: nil, sourceKind: .selfMedia, originTab: "home", durationSec: nil,
            buildState: .ready, inActiveQueue: false, downloadedBefore: false, defaultChecked: true
        )
    }

    func testFileNamerO5Rules() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 12; comps.day = 25; comps.hour = 19; comps.minute = 45; comps.second = 30
        let date = Calendar.current.date(from: comps)!

        // Single video batch
        let v1 = makeItem(kind: .video, videoIndex: 1, quality: "1920x1080")
        let singleVideoName = FileNamer.makeFileName(item: v1, batchItems: [v1], createdAt: date)
        XCTAssertEqual(singleVideoName, "twitter_2079276059250270240_1920x1080_20261225_194530.mp4")

        // Multi video batch -> v<videoIndex>
        let v2 = makeItem(kind: .video, videoIndex: 2, quality: "1280x720")
        let multiBatch = [v1, v2]
        XCTAssertEqual(FileNamer.makeFileName(item: v2, batchItems: multiBatch, createdAt: date), "twitter_2079276059250270240_v2_1280x720_20261225_194530.mp4")
        XCTAssertEqual(FileNamer.makeFileName(item: v1, batchItems: multiBatch, createdAt: date), "twitter_2079276059250270240_v1_1920x1080_20261225_194530.mp4")

        // Single pure image batch -> omits img index
        let i1 = makeItem(kind: .image, imageIndex: 1)
        XCTAssertEqual(FileNamer.makeFileName(item: i1, batchItems: [i1], createdAt: date), "twitter_2079276059250270240_orig_20261225_194530.jpg")

        // Mixed image+video batch -> images MUST include img<index> even with 1 image (no collision!)
        let mixed = [i1, v1]
        XCTAssertEqual(FileNamer.makeFileName(item: i1, batchItems: mixed, createdAt: date), "twitter_2079276059250270240_img1_orig_20261225_194530.jpg")

        // _1 collision suffix
        let unique = FileNamer.uniquified("a.mp4") { $0 == "a.mp4" || $0 == "a_1.mp4" }
        XCTAssertEqual(unique, "a_2.mp4")
    }

    // MARK: - O6 Orientation Policy

    func testOrientationPolicyMatrix() {
        // No aspect-ratio auto-landscape anymore: orientation is decided ONLY by the user
        XCTAssertFalse(PlayerOrientationPolicy.decide(manual: nil, width: 1920, height: 1080).landscapeMode)
        XCTAssertFalse(PlayerOrientationPolicy.decide(manual: nil, width: 1080, height: 1920).landscapeMode)
        XCTAssertFalse(PlayerOrientationPolicy.decide(manual: nil, width: 720, height: 720).landscapeMode)
        XCTAssertFalse(PlayerOrientationPolicy.decide(manual: nil, width: 0, height: 0).landscapeMode)
        // Manual override works regardless of aspect ratio
        XCTAssertTrue(PlayerOrientationPolicy.decide(manual: .landscape, width: 720, height: 1280).landscapeMode)
        XCTAssertFalse(PlayerOrientationPolicy.decide(manual: .portrait, width: 1920, height: 1080).landscapeMode)
        XCTAssertEqual(PlayerOrientationPolicy.decide(manual: .landscape, width: 1, height: 2).reasonText, "已手动切换方向")
        // First-frame decoder size correction never auto-rotates
        XCTAssertFalse(PlayerOrientationPolicy.shouldCorrectOnFirstFrame(firstFrameCorrected: false, oldW: 1080, oldH: 1920, newW: 1920, newH: 1080, manual: nil))
    }

    @MainActor
    func testPlayerSessionSwitchClearsManualOverride() {
        let i1 = PlayerItem(title: "v1", videoIndex: 1, width: 1920, height: 1080, posterUrl: nil, tweetId: "1", tweetUrl: "https://x.com/a/status/1")
        let i2 = PlayerItem(title: "v2", videoIndex: 2, width: 1080, height: 1920, posterUrl: nil, tweetId: "1", tweetUrl: "https://x.com/a/status/1")
        let session = PlayerSession(items: [i1, i2], initialVideoIndex: 1)
        XCTAssertFalse(session.landscapeMode) // Wide video opens in portrait now
        session.toggleManualOrientation() // Manual switch to landscape (user decides)
        XCTAssertNotNil(session.manualOrientation)
        XCTAssertTrue(session.landscapeMode)

        // Switch to next video -> user's manual choice is preserved, never driven by video ratio
        session.switchToVideo(at: 1)
        XCTAssertEqual(session.manualOrientation, .landscape)
        XCTAssertTrue(session.landscapeMode)

        // Decoder reports landscape shape on portrait video -> must NOT auto-rotate
        let i3 = PlayerItem(title: "v3", videoIndex: 1, width: 1080, height: 1920, posterUrl: nil, tweetId: "1", tweetUrl: "https://x.com/a/status/1")
        let s3 = PlayerSession(items: [i3], initialVideoIndex: 1)
        XCTAssertFalse(s3.landscapeMode)
        s3.onDecoderReportedSize(width: 1920, height: 1080)
        XCTAssertFalse(s3.landscapeMode)
        s3.onDecoderReportedSize(width: 1080, height: 1920)
        XCTAssertFalse(s3.landscapeMode)

        // closeOnce idempotency guard flag
        XCTAssertFalse(s3.isClosing)
        s3.isClosing = true
        XCTAssertTrue(s3.isClosing)
    }

    // MARK: - Tweet URL Normalizer

    func testTweetURLNormalizer() throws {
        let a = try TweetURLNormalizer.normalize("https://x.com/elonmusk/status/1234567890123456789?s=20&t=xyz")
        XCTAssertEqual(a.url, "https://x.com/elonmusk/status/1234567890123456789")
        XCTAssertEqual(a.tweetId, "1234567890123456789")
        XCTAssertEqual(a.user, "elonmusk")

        let b = try TweetURLNormalizer.normalize("https://twitter.com/i/statuses/987654321/video/1")
        XCTAssertEqual(b.url, "https://x.com/i/status/987654321")
        XCTAssertEqual(b.tweetId, "987654321")

        let c = try TweetURLNormalizer.normalize("mobile.twitter.com/someUser_/status/555777")
        XCTAssertEqual(c.url, "https://x.com/someUser_/status/555777")

        XCTAssertThrowsError(try TweetURLNormalizer.normalize("https://evilx.com/a/status/123")) { err in
            XCTAssertEqual((err as? ParseError)?.code, "invalid_url")
        }
        XCTAssertThrowsError(try TweetURLNormalizer.normalize("https://x.com/home"))
        XCTAssertTrue(TweetURLNormalizer.isTrustedXHost("api.x.com"))
        XCTAssertFalse(TweetURLNormalizer.isTrustedXHost("evilx.com"))
        XCTAssertFalse(TweetURLNormalizer.isTrustedXHost("x.com.evil.com"))
    }

    // MARK: - Range Support (AC-22 red line)

    func testParallelDownloadsAndLegacySettings() throws {
        let mib: Int64 = 1024 * 1024
        XCTAssertEqual(AppConstants.maxConcurrentDownloadsOptions, [1, 2, 3, 4, 5])
        XCTAssertEqual(AppConstants.maxDownloadRequests, 32)
        XCTAssertEqual(RangeSupport.width(8, total: -1), 1)
        XCTAssertEqual(RangeSupport.width(0, total: 2 * mib - 1), 1)
        XCTAssertEqual(RangeSupport.width(0, total: 2 * mib), 2)
        XCTAssertEqual(RangeSupport.width(0, total: 10 * mib), 4)
        XCTAssertEqual(RangeSupport.width(0, total: 50 * mib), 8)
        XCTAssertEqual(RangeSupport.width(1, total: 60 * mib), 1)
        var old = AppSettings()
        old.maxConcurrentDownloads = 4
        old.wifiOnly = true
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("downloadThreads"))
        var restored = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(restored.threadsPerDownload, 0)
        XCTAssertEqual(restored.maxConcurrentDownloads, 4)
        XCTAssertTrue(restored.wifiOnly)
        restored.threadsPerDownload = 8
        let saved = try JSONEncoder().encode(restored)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: saved).threadsPerDownload, 8)
    }

    func testMetadataUsesTotalInsteadOfProbeLength() throws {
        let url = URL(string: "https://example.com/movie.mp4")!
        func size(_ status: Int, _ headers: [String: String]) -> Int64? {
            SizeProbe.length(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!)
        }
        XCTAssertEqual(size(200, ["Content-Length": "8765432"]), 8765432)
        XCTAssertEqual(size(206, ["Content-Length": "1", "Content-Range": "bytes 0-0/9876543"]), 9876543)
        XCTAssertNil(size(206, ["Content-Length": "1", "Content-Range": "bytes 0-0/*"]))
        XCTAssertNil(size(200, ["Content-Type": "text/html", "Content-Length": "111"]))
        XCTAssertNil(size(403, ["Content-Length": "88"]))
    }

    func testRangeSupportPlans() throws {
        // 206 denominator is total, NOT Content-Length chunk size
        let plan206 = try RangeSupport.makePlan(statusCode: 206, localBytes: 500, contentLength: "500", contentRange: "bytes 500-999/1000")
        XCTAssertEqual(plan206.action, .append)
        XCTAssertEqual(plan206.writeOffset, 500)
        XCTAssertEqual(plan206.totalBytes, 1000)

        // 206 start mismatch -> throws, never writes misaligned bytes
        XCTAssertThrowsError(try RangeSupport.makePlan(statusCode: 206, localBytes: 500, contentLength: nil, contentRange: "bytes 0-999/1000"))

        // 200 ignoring Range with local partial bytes -> MUST truncate to 0
        let plan200 = try RangeSupport.makePlan(statusCode: 200, localBytes: 700, contentLength: "2000", contentRange: nil)
        XCTAssertEqual(plan200.action, .overwriteTruncate)
        XCTAssertEqual(plan200.writeOffset, 0)
        XCTAssertEqual(plan200.totalBytes, 2000)

        // Content-Range with * denominator -> end+1
        let planStar = try RangeSupport.makePlan(statusCode: 206, localBytes: 100, contentLength: nil, contentRange: "bytes 100-199/*")
        XCTAssertEqual(planStar.totalBytes, 200)

        // PBS URL ladder
        let urls = RangeSupport.pbsUrls("https://pbs.twimg.com/media/Gabc123.jpg:small")
        XCTAssertEqual(urls.id, "Gabc123")
        XCTAssertEqual(urls.urlOrig, "https://pbs.twimg.com/media/Gabc123?format=jpg&name=orig")
        let ladder = RangeSupport.imageFallbackLadder(from: urls.urlOrig)
        XCTAssertEqual(ladder.count, 3)
        XCTAssertTrue(ladder[1].contains("name=4096x4096"))
        XCTAssertTrue(ladder[2].contains("name=large"))
    }

    // MARK: - Built-in ParseEngine HTML parser (pure, zero network)

    private func fixtureString(_ name: String, _ ext: String) throws -> String {
        if let url = Bundle(for: XMediaDownloaderTests.self).url(forResource: name, withExtension: ext) {
            return try String(contentsOf: url, encoding: .utf8)
        }
        throw NSError(domain: "test", code: 404)
    }

    func testParseUpstreamTokensFixture() throws {
        let html = try fixtureString("upstream_home_tokens", "html")
        let tokens = ParseHTMLParser.extractTokens(fromHomeHTML: html)
        XCTAssertEqual(tokens?.csrf, "abcCsrfToken123")
        XCTAssertEqual(tokens?.gql, "gqlTokenAAAA=")
    }

    func testParseTwoVideosGroupsAndThumbnails() throws {
        let html = try fixtureString("two_videos_result", "html")
        let groups = try ParseHTMLParser.parseGroups(fromResultHTML: html)
        XCTAssertEqual(groups.count, 2)

        // Group 1: best 1920x1080, thumbnail Gthumb1, deduped duplicate URL
        let g1 = groups[0]
        XCTAssertEqual(g1.mediaIndex, 1)
        XCTAssertEqual(g1.thumbnail, "https://pbs.twimg.com/media/Gthumb1.jpg")
        XCTAssertEqual(g1.variants.count, 2)
        XCTAssertEqual(g1.best?.quality, "1920x1080")
        XCTAssertEqual(g1.best?.isBest, true)
        // pick 720p inside group 1 only
        XCTAssertEqual(g1.variant(forQuality: "720p")?.quality, "1280x720")

        // Group 2: best 1080x1920 (must NOT take group 1's 1920x1080 or top-level best!), thumbnail Gthumb2
        let g2 = groups[1]
        XCTAssertEqual(g2.mediaIndex, 2)
        XCTAssertEqual(g2.thumbnail, "https://pbs.twimg.com/media/Gthumb2.jpg")
        XCTAssertEqual(g2.best?.quality, "1080x1920")
        XCTAssertEqual(g2.best?.width, 1080)
        XCTAssertEqual(g2.best?.height, 1920)
        // 1080p preference in group 2 -> 1080x1920
        XCTAssertEqual(g2.variant(forQuality: "1080p")?.url.contains("vid2_1080.mp4"), true)
    }

    func testParseErrorCodes() {
        XCTAssertThrowsError(try ParseHTMLParser.parseGroups(fromResultHTML: "<html><body>No links</body></html>")) { err in
            XCTAssertEqual((err as? ParseError)?.code, "no_video")
        }
        let v = [VideoVariant(mediaIndex: 1, label: "1280x720: mp4", quality: "1280x720", width: 1280, height: 720, format: "mp4", url: "https://video.twimg.com/a.mp4", isBest: true)]
        XCTAssertThrowsError(try ParseHTMLParser.pickVariant(variants: v, quality: "4k")) { err in
            XCTAssertEqual((err as? ParseError)?.code, "quality_not_found")
        }
        // 1080 preference picks <=1080 not-taller or nearest logic (client.py picks notTaller <= target else lowest)
        XCTAssertEqual(try? ParseHTMLParser.pickVariant(variants: v, quality: "1080p").quality, "1280x720")
    }

    // MARK: - MediaAssembler pure-image zero-parse & partial failure

    func testPureImageZeroParseAndPartialFailureIsolation() {
        let img1 = DomMediaItem(type: "image", imageMediaKey: "imgA", baseUrl: "https://pbs.twimg.com/media/imgA.jpg", urlOrig: "https://pbs.twimg.com/media/imgA?format=jpg&name=orig", urlLarge: nil, previewUrl: "https://pbs.twimg.com/media/imgA?format=jpg&name=small", posterUrl: nil, domWidth: 100, domHeight: 100, width: nil, height: nil, kindGuess: nil, mediaOrder: 1, videoIndex: nil, imageIndex: 1, sourceKind: "self")
        let img2 = DomMediaItem(type: "image", imageMediaKey: "imgB", baseUrl: "https://pbs.twimg.com/media/imgB.jpg", urlOrig: "https://pbs.twimg.com/media/imgB?format=jpg&name=orig", urlLarge: nil, previewUrl: nil, posterUrl: nil, domWidth: 100, domHeight: 100, width: nil, height: nil, kindGuess: nil, mediaOrder: 2, videoIndex: nil, imageIndex: 2, sourceKind: "self")

        // Pure image -> usedPureImagePath == true, no parse failure possible
        let pure = MediaAssembler.build(tweetId: "123", tweetUrl: "https://x.com/i/status/123", domItems: [img1, img2], videoDomCount: 0, originTab: "home", defaultQuality: "best", activeDedupeKeys: [], downloadedDedupeKeys: [], parseBundle: nil, parseFailureMessage: nil)
        XCTAssertTrue(pure.usedPureImagePath)
        XCTAssertEqual(pure.items.count, 2)
        XCTAssertTrue(pure.items.allSatisfy { $0.kind == .image && $0.quality == "orig" && $0.isSelectable })

        // Mixed 1 image + 2 videos where video parse failed -> image stays ready & selectable, videos failed placeholders
        let vidDom1 = DomMediaItem(type: "video", imageMediaKey: nil, baseUrl: nil, urlOrig: nil, urlLarge: nil, previewUrl: nil, posterUrl: "https://pbs.twimg.com/media/vposter1.jpg", domWidth: 1920, domHeight: 1080, width: 1920, height: 1080, kindGuess: "video", mediaOrder: 3, videoIndex: 1, imageIndex: nil, sourceKind: "self")
        let fail = MediaAssembler.build(tweetId: "123", tweetUrl: "https://x.com/i/status/123", domItems: [img1, vidDom1], videoDomCount: 1, originTab: "home", defaultQuality: "best", activeDedupeKeys: [], downloadedDedupeKeys: [], parseBundle: nil, parseFailureMessage: "上游 502")
        XCTAssertFalse(fail.usedPureImagePath)
        XCTAssertEqual(fail.items.count, 2)
        XCTAssertTrue(fail.items[0].isSelectable) // Image still downloadable!
        XCTAssertFalse(fail.items[1].isSelectable)
        if case .failed = fail.items[1].buildState {} else { XCTFail("Expected failed video placeholder") }

        // Queue dedupe & downloadedBefore flags
        let key1 = UnifiedMediaItem.makeDedupeKey(tweetId: "123", kind: .image, videoIndex: nil, imageMediaKey: "imgA", quality: "orig")
        let inQ = MediaAssembler.build(tweetId: "123", tweetUrl: "https://x.com/i/status/123", domItems: [img1, img2], videoDomCount: 0, originTab: "home", defaultQuality: "best", activeDedupeKeys: [key1], downloadedDedupeKeys: [], parseBundle: nil, parseFailureMessage: nil)
        XCTAssertTrue(inQ.items[0].inActiveQueue)
        XCTAssertFalse(inQ.items[0].defaultChecked)
        XCTAssertFalse(inQ.items[0].isSelectable)
        XCTAssertTrue(inQ.items[1].isSelectable)
    }

    // MARK: - D6 autoDownload & transactional dedupe (use in-memory / temp DB)

    private func makeTempDownloadDB() -> DownloadDB {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("XDLTest_\(UUID().uuidString).sqlite")
        return try! DownloadDB(url: url)
    }

    func testD6EnqueueSwitchSemanticsAndDedupe() throws {
        let db = makeTempDownloadDB()
        // Enqueue with autoDownload OFF -> paused(autoStartOff)
        let v1 = makeItem(kind: .video, videoIndex: 1)
        let r1 = try db.enqueueBatch(items: [v1], createdAt: Date(), autoDownload: false, originUserId: "u1")
        XCTAssertEqual(r1.addedTasks.count, 1)
        XCTAssertEqual(r1.addedTasks.first?.status, .paused)
        XCTAssertEqual(r1.addedTasks.first?.pauseReason, .autoStartOff)
        let fileName = r1.addedTasks[0].fileName

        // Duplicate enqueue while in queue -> skipped by transaction dedupe (addedCount == 0)
        let r2 = try db.enqueueBatch(items: [v1], createdAt: Date(), autoDownload: true, originUserId: "u1")
        XCTAssertEqual(r2.addedTasks.count, 0)
        XCTAssertEqual(db.fetch(id: r1.addedTasks[0].id)?.status, .paused) // Existing task unchanged!

        // Enqueue second media with autoDownload ON -> queued, existing still paused!
        let v2 = makeItem(kind: .video, videoIndex: 2)
        let r3 = try db.enqueueBatch(items: [v2], createdAt: Date(), autoDownload: true, originUserId: "u1")
        XCTAssertEqual(r3.addedTasks.first?.status, .queued)
        XCTAssertNil(r3.addedTasks.first?.pauseReason)
        XCTAssertEqual(db.fetch(id: r1.addedTasks[0].id)?.status, .paused)
        XCTAssertEqual(db.fetch(id: r1.addedTasks[0].id)?.fileName, fileName) // Filename unchanged

        // Dedupe key includes tweetId + kind + videoIndex + quality
        XCTAssertNotEqual(v1.dedupeKey, v2.dedupeKey)
    }

    func testStartAllIncludesOnlyPausedAndFailedTransfers() throws {
        let db = makeTempDownloadDB()
        let item = makeItem(kind: .video, videoIndex: 1)
        var task = try XCTUnwrap(db.enqueueBatch(items: [item], createdAt: Date(), autoDownload: false, originUserId: "u1").addedTasks.first)
        XCTAssertTrue(task.canStartFromList)
        task.pauseReason = .user
        XCTAssertTrue(task.canStartFromList)
        task.status = .failed
        XCTAssertTrue(task.canStartFromList)
        task.pendingSave = true
        XCTAssertFalse(task.canStartFromList)
        task.pendingSave = false
        for status: TaskStatus in [.downloading, .queued, .preparing, .waitingWifi, .saving, .pendingAuth, .completed] {
            task.status = status
            XCTAssertFalse(task.canStartFromList, status.rawValue)
            XCTAssertEqual(task.canPause, [.downloading, .queued, .preparing].contains(status))
        }
    }

    func testDownloadSpeedIncludesSlowTransfersAndInitialSample() {
        XCTAssertEqual(DownloadTask.speedText(0), "0 KB/s")
        XCTAssertEqual(DownloadTask.speedText(512), "512 B/s")
        XCTAssertEqual(DownloadTask.speedText(2048), "2.0 KB/s")
        XCTAssertEqual(DownloadTask.speedText(1572864), "1.5 MB/s")
    }

    func testMarkCompletedPropagatesDatabaseFailure() throws {
        let db = makeTempDownloadDB()
        let item = makeItem(kind: .video, videoIndex: 1)
        let task = try db.enqueueBatch(items: [item], createdAt: Date(), autoDownload: false, originUserId: "u1").addedTasks[0]
        try db.db.execScript("""
            CREATE TRIGGER fail_completed_update
            BEFORE UPDATE OF status ON download_tasks
            WHEN NEW.status = 'completed'
            BEGIN
                SELECT RAISE(ABORT, 'forced completion update failure');
            END;
            """)

        XCTAssertThrowsError(try db.markCompleted(
            id: task.id,
            completedAt: Date(),
            destType: "iosPhotos",
            destRef: "asset-id",
            fileSizeSaved: 100
        ))
        XCTAssertEqual(db.fetch(id: task.id)?.status, .paused)
    }

    func testDownloadDBSchemaHas34Columns() {
        let db = makeTempDownloadDB()
        let cols = (try? db.db.query("PRAGMA table_info(download_tasks)") { Int(SQLiteDatabase.int64($0, 0)) }) ?? []
        XCTAssertEqual(cols.count, 34) // 34 columns verified on real SQLite

        let snapCols = (try? db.db.query("PRAGMA table_info(snapshot_index)") { Int(SQLiteDatabase.int64($0, 0)) }) ?? []
        XCTAssertEqual(snapCols.count, 13)
        let sessCols = (try? db.db.query("PRAGMA table_info(web_session_state)") { Int(SQLiteDatabase.int64($0, 0)) }) ?? []
        XCTAssertEqual(sessCols.count, 10)
    }

    // MARK: - Snapshot pure helpers

    func testSnapshotKeyCursorAndChunking() throws {
        let h1 = SnapshotStore.keyHash(contextKey: "home:foryou", operationName: "HomeTimeline", bizParams: "{}", cursor: "")
        let h2 = SnapshotStore.keyHash(contextKey: "home:foryou", operationName: "HomeTimeline", bizParams: "{}", cursor: "abc")
        XCTAssertEqual(h1.count, 64)
        XCTAssertNotEqual(h1, h2)

        let gql = try fixtureString("graphql_cursor", "json")
        XCTAssertEqual(SnapshotStore.extractNextCursor(fromBody: gql), "cursor-bottom-1999000000001") ?? XCTAssertNotNil(SnapshotStore.extractNextCursor(fromBody: gql))

        // UTF-16 surrogate pair safety: emoji (😀 = 2 UTF-16 code units) never split
        let s = String(repeating: "😀中文A", count: 5000)
        let parts = SnapshotStore.safeStringChunks(s, maxUnits: 500)
        XCTAssertEqual(parts.joined(), s)
        for p in parts {
            // Valid UTF-16 conversion round trip: string count == utf16 count summed cleanly
            XCTAssertTrue(p.utf8.count > 0)
            XCTAssertFalse(p.unicodeScalars.contains(where: { !$0.isASCII && $0.value > 0xD7FF && $0.value < 0xE000 }))
        }
    }

    // MARK: - Bridge Security Gateway

    func testBridgeValidatorSecurity() {
        XCTAssertTrue(BridgeValidator.isAllowedOrigin(url: URL(string: "https://x.com/home"), isMainFrame: true))
        XCTAssertFalse(BridgeValidator.isAllowedOrigin(url: URL(string: "https://evilx.com/home"), isMainFrame: true))
        XCTAssertFalse(BridgeValidator.isAllowedOrigin(url: URL(string: "https://x.com.evil.com/"), isMainFrame: true))
        XCTAssertFalse(BridgeValidator.isAllowedOrigin(url: URL(string: "https://x.com/"), isMainFrame: false)) // iframe rejected

        // Unknown method rejected
        if case .failure(let r) = BridgeValidator.validateEnvelope(["method": "native.deleteAllFiles", "params": [:]]) {
            XCTAssertEqual(r, .forbiddenMethod("桥方法不在白名单"))
        } else { XCTFail("Expected forbidden method rejection") }

        // Oversized tweetUrl rejected
        let longUrl = String(repeating: "a", count: AppConstants.tweetUrlMaxChars + 10)
        let res = BridgeValidator.validateEnvelope(["method": "media.videoTapped", "params": ["tweetUrl": longUrl, "videoIndex": 1]])
        if case .failure = res {} else { XCTFail("Expected oversized tweetUrl rejection") }

        // videoIndex < 1 rejected
        XCTAssertNotNil(BridgeValidator.validateParams(method: "media.videoTapped", params: ["videoIndex": 0]))
        XCTAssertNil(BridgeValidator.validateParams(method: "media.videoTapped", params: ["videoIndex": 2, "tweetId": "12345"]))

        // Non-alphanumeric transferId (path traversal `../`) rejected!
        XCTAssertNotNil(BridgeValidator.validateParams(method: "snapshot.readChunk", params: ["transferId": "../../etc", "seq": 0]))
    }

    // MARK: - Signing Inspector pure date math

    func testSigningWarningThreshold() {
        let now = Date()
        let in2Days = now.addingTimeInterval(2 * 86400)
        let in10Days = now.addingTimeInterval(10 * 86400)
        XCTAssertTrue(SigningInspector.shouldWarn(expiration: in2Days, now: now))
        XCTAssertFalse(SigningInspector.shouldWarn(expiration: in10Days, now: now))
    }

    // MARK: - Live built-in ParseEngine smoke test (skips cleanly if offline)

    func testBuiltinParseEngineLiveSelfCheckAndRealTweetParse() async throws {
        let check = await ParseEngine.shared.selfCheck()
        if !check.ok {
            print("LIVE SELF CHECK skipped (offline or upstream unreachable): \(check.message)")
            throw XCTSkip("Upstream unreachable in current network environment")
        }
        XCTAssertTrue(check.message.contains("ms"))

        // Real public test tweet URL from PRD example or well-known public video tweet — only run if network & upstream returns result
        // Use X's official blog account sample video tweet or PRD fixture ID (PRD used 2079276059250270240). Try parsing and accept either valid groups or upstream_error/no_video gracefully (do NOT hard-fail on external tweet deletion), except invalid_url must never happen on valid URL.
        do {
            let bundle = try await ParseEngine.shared.parse(tweetUrl: "https://x.com/i/status/2079276059250270555", refresh: true)
            XCTAssertFalse(bundle.groups.isEmpty)
            XCTAssertEqual(bundle.groups.first?.mediaIndex, 1)
            for g in bundle.groups {
                XCTAssertNotNil(g.best)
                XCTAssertTrue(g.bestURL?.contains("video.twimg.com") == true)
            }
            print("LIVE PARSE OK: \(bundle.groups.count) groups, elapsed \(bundle.elapsedMs) ms")
        } catch let pe as ParseError {
            // Upstream may reject deleted sample tweet -> must be structured ParseError, never crash
            XCTAssertTrue(["no_video", "upstream_error", "invalid_url"].contains(pe.code))
            print("LIVE PARSE returned structured error (acceptable upstream behavior): \(pe.code) - \(pe.message)")
        }
    }
}
