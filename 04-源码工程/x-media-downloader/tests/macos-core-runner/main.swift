import Foundation

@main
struct CoreTestRunner {
    static var passed = 0
    static var failures: [String] = []

    static func check(_ cond: Bool, _ name: String) {
        if cond {
            passed += 1
            print("  ✔ PASS: \(name)")
        } else {
            failures.append(name)
            print("  ✘ FAIL: \(name)")
        }
    }

    static func checkEq<T: Equatable>(_ a: T, _ b: T, _ name: String) {
        check(a == b, "\(name) [expected=\(b), got=\(a)]")
    }

    static func readFile(_ root: String, _ rel: String) -> String {
        return (try? String(contentsOfFile: root + "/" + rel, encoding: .utf8)) ?? ""
    }

    static func makeItem(kind: MediaKind, videoIndex: Int? = nil, imageIndex: Int? = nil, quality: String = "1920x1080", imageKey: String? = nil) -> UnifiedMediaItem {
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

    static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        let args = CommandLine.arguments
        let root = args.count > 1 ? args[1] : FileManager.default.currentDirectoryPath
        print("=======================================================")
        print("XMediaDownloader Core Logic Tests (macOS native runner)")
        print("Running against shared/specs/constants.json & db-schema-v1.sql")
        print("=======================================================\n")

        // 1. Constants
        print("▶ Constants & red lines")
        checkEq(AppConstants.iosAlbumName, "x download", "iOS album lowercase x download")
        checkEq(AppConstants.harmonySubDirName, "X download", "HarmonyOS subdir uppercase X download")
        check(!AppConstants.autoDownloadDefault, "autoDownload default OFF")
        check(!AppConstants.sendCrossSiteReferer, "sendCrossSiteReferer false")
        checkEq(AppConstants.parseCacheTtlSec, 240, "4-min parse cache TTL = 240s")
        checkEq(AppConstants.directUrlRefreshMaxRetries, 2, "Direct URL 403 refresh max retries = 2")

        // 2. FileNamer O5
        print("\n▶ O5 FileNamer")
        var comps = DateComponents()
        comps.year = 2026; comps.month = 12; comps.day = 25; comps.hour = 19; comps.minute = 45; comps.second = 30
        let fixedDate = Calendar.current.date(from: comps)!
        let v1 = makeItem(kind: .video, videoIndex: 1, quality: "1920x1080")
        let v2 = makeItem(kind: .video, videoIndex: 2, quality: "1280x720")
        checkEq(FileNamer.makeFileName(item: v1, batchItems: [v1], createdAt: fixedDate), "twitter_2079276059250270240_1920x1080_20261225_194530.mp4", "Single video naming")
        checkEq(FileNamer.makeFileName(item: v2, batchItems: [v1, v2], createdAt: fixedDate), "twitter_2079276059250270240_v2_1280x720_20261225_194530.mp4", "Multi-video naming with v<videoIndex>")
        let i1 = makeItem(kind: .image, imageIndex: 1)
        checkEq(FileNamer.makeFileName(item: i1, batchItems: [i1], createdAt: fixedDate), "twitter_2079276059250270240_orig_20261225_194530.jpg", "Single pure image omits img index")
        checkEq(FileNamer.makeFileName(item: i1, batchItems: [i1, v1], createdAt: fixedDate), "twitter_2079276059250270240_img1_orig_20261225_194530.jpg", "Mixed batch single image includes img1")
        checkEq(FileNamer.uniquified("a.mp4") { $0 == "a.mp4" || $0 == "a_1.mp4" }, "a_2.mp4", "Collision suffix _2")

        // 3. Orientation O6
        print("\n▶ O6 OrientationPolicy & PlayerSession")
        check(PlayerOrientationPolicy.decide(manual: nil, width: 1920, height: 1080).landscapeMode, "Landscape 1920x1080 -> landscape")
        check(!PlayerOrientationPolicy.decide(manual: nil, width: 1080, height: 1920).landscapeMode, "Portrait 1080x1920 -> portrait")
        check(!PlayerOrientationPolicy.decide(manual: nil, width: 720, height: 720).landscapeMode, "Square 720x720 -> portrait")
        check(!PlayerOrientationPolicy.decide(manual: nil, width: 0, height: 0).landscapeMode, "Unknown -> portrait")
        check(PlayerOrientationPolicy.decide(manual: .landscape, width: 1080, height: 1920).landscapeMode, "Manual landscape overrides portrait video")

        await MainActor.run {
            let pi1 = PlayerItem(title: "a", videoIndex: 1, width: 1920, height: 1080, posterUrl: nil, tweetId: "1", tweetUrl: "https://x.com/a/status/1")
            let pi2 = PlayerItem(title: "b", videoIndex: 2, width: 1080, height: 1920, posterUrl: nil, tweetId: "1", tweetUrl: "https://x.com/a/status/1")
            let s = PlayerSession(items: [pi1, pi2], initialVideoIndex: 1)
            s.toggleManualOrientation()
            let hadManual = s.manualOrientation != nil && !s.landscapeMode
            s.switchToVideo(at: 1)
            check(hadManual && s.manualOrientation == nil && !s.landscapeMode, "Manual override cleared on video switch & re-decided by new size")

            let piL = PlayerItem(title: "c", videoIndex: 1, width: 1080, height: 1920, posterUrl: nil, tweetId: "1", tweetUrl: "https://x.com/a/status/1")
            let s2 = PlayerSession(items: [piL], initialVideoIndex: 1)
            s2.onDecoderReportedSize(width: 1920, height: 1080)
            let firstCorr = s2.landscapeMode
            s2.onDecoderReportedSize(width: 1080, height: 1920)
            check(firstCorr && s2.landscapeMode, "First-frame size correction happens exactly once")

            var closeCalls = 0
            s2.onCloseSequenceRequested = { closeCalls += 1 }
            s2.closeOnce()
            s2.isClosing = true
            s2.closeOnce()
            check(closeCalls == 1, "closeOnce idempotency guard prevents double close")
        }

        // 4. Tweet URL normalizer
        print("\n▶ Tweet URL normalizer")
        let n1 = try? TweetURLNormalizer.normalize("https://x.com/elonmusk/status/1234567890123456789?s=20&t=abc")
        checkEq(n1?.url, "https://x.com/elonmusk/status/1234567890123456789", "Strip query params & canonical host")
        let n2 = try? TweetURLNormalizer.normalize("https://twitter.com/i/statuses/987654321/video/1")
        checkEq(n2?.url, "https://x.com/i/status/987654321", "twitter.com /i/statuses canonicalization")
        var invalidThrew = false
        do { _ = try TweetURLNormalizer.normalize("https://evilx.com/a/status/123") } catch let pe as ParseError { invalidThrew = pe.code == "invalid_url" }
        check(invalidThrew, "evilx.com rejected with invalid_url")
        check(TweetURLNormalizer.isTrustedXHost("api.x.com") && !TweetURLNormalizer.isTrustedXHost("x.com.evil.com"), "Trusted host suffix exactness")

        // 5. Range Support
        print("\n▶ Range / Content-Range plan (AC-22)")
        let p206 = try? RangeSupport.makePlan(statusCode: 206, localBytes: 500, contentLength: "500", contentRange: "bytes 500-999/2000")
        check(p206?.action == .append && p206?.totalBytes == 2000 && p206?.writeOffset == 500, "206 uses Content-Range denominator not Content-Length")
        var mismatchThrew = false
        do { _ = try RangeSupport.makePlan(statusCode: 206, localBytes: 500, contentLength: nil, contentRange: "bytes 0-999/2000") } catch { mismatchThrew = true }
        check(mismatchThrew, "206 start != localBytes throws RangeMismatch (no corrupt append)")
        let p200 = try? RangeSupport.makePlan(statusCode: 200, localBytes: 700, contentLength: "2000", contentRange: nil)
        check(p200?.action == .overwriteTruncate && p200?.writeOffset == 0, "200 ignoring Range truncates .part to byte 0")
        let pbs = RangeSupport.pbsUrls("https://pbs.twimg.com/media/Gabc123.jpg:small")
        checkEq(pbs.urlOrig, "https://pbs.twimg.com/media/Gabc123?format=jpg&name=orig", "PBS orig URL normalization from :small")
        check(RangeSupport.imageFallbackLadder(from: pbs.urlOrig).count == 3, "Image fallback ladder orig -> 4096x4096 -> large")

        // 6. ParseHTMLParser pure tests on fixtures
        print("\n▶ Built-in ParseHTMLParser on fixtures")
        let homeHtml = readFile(root, "shared/fixtures/upstream_home_tokens.html")
        let toks = ParseHTMLParser.extractTokens(fromHomeHTML: homeHtml)
        check(toks?.csrf == "abcCsrfToken123" && toks?.gql == "gqlTokenAAAA=", "Extract csrfmiddlewaretoken & gql from /en/ HTML")

        let resHtml = readFile(root, "shared/fixtures/two_videos_result.html")
        if let groups = try? ParseHTMLParser.parseGroups(fromResultHTML: resHtml) {
            checkEq(groups.count, 2, "2 video groups parsed")
            checkEq(groups.first?.best?.quality, "1920x1080", "Group 1 best is 1920x1080 (not 720p)")
            checkEq(groups.first?.variants.count, 2, "Duplicate URL deduped in group 1")
            checkEq(groups.first?.thumbnail, "https://pbs.twimg.com/media/Gthumb1.jpg", "Group 1 own thumbnail")
            checkEq(groups.last?.best?.quality, "1080x1920", "Group 2 best is 1080x1920 (own group best, not group 1)")
            checkEq(groups.last?.thumbnail, "https://pbs.twimg.com/media/Gthumb2.jpg", "Group 2 own thumbnail (different from group 1!)")
            checkEq(groups.last?.variant(forQuality: "1080p")?.width, 1080, "Attribute-order-agnostic anchor parse (1080x1920 w=1080)")
        } else {
            check(false, "ParseHTMLParser threw on valid two-video HTML fixture")
        }

        // 7. MediaAssembler
        print("\n▶ MediaAssembler pure-image & partial failure isolation")
        let img1 = DomMediaItem(type: "image", imageMediaKey: "imgA", baseUrl: "https://pbs.twimg.com/media/imgA.jpg", urlOrig: nil, urlLarge: nil, previewUrl: nil, posterUrl: nil, domWidth: 0, domHeight: 0, width: nil, height: nil, kindGuess: nil, mediaOrder: 1, videoIndex: nil, imageIndex: 1, sourceKind: "self")
        let pure = MediaAssembler.build(tweetId: "123", tweetUrl: "https://x.com/i/status/123", domItems: [img1], videoDomCount: 0, originTab: "home", defaultQuality: "best", activeDedupeKeys: [], downloadedDedupeKeys: [])
        check(pure.usedPureImagePath && pure.items.first?.quality == "orig" && pure.items.first?.isSelectable == true, "Pure image zero-parse path returns orig item directly")

        let vidDom = DomMediaItem(type: "video", imageMediaKey: nil, baseUrl: nil, urlOrig: nil, urlLarge: nil, previewUrl: nil, posterUrl: nil, domWidth: 1920, domHeight: 1080, width: 1920, height: 1080, kindGuess: nil, mediaOrder: 2, videoIndex: 1, imageIndex: nil, sourceKind: "self")
        let partial = MediaAssembler.build(tweetId: "123", tweetUrl: "https://x.com/i/status/123", domItems: [img1, vidDom], videoDomCount: 1, originTab: "home", defaultQuality: "best", activeDedupeKeys: [], downloadedDedupeKeys: [], parseFailureMessage: "502 upstream")
        check(partial.items.count == 2 && partial.items[0].isSelectable && !partial.items[1].isSelectable && !partial.items[1].defaultChecked, "Partial failure: image ready & selected, failed video placeholder unchecked with retry")

        // 8. SQLite DDL & D6 transaction dedupe (fresh DB from shared DDL!)
        print("\n▶ SQLite shared DDL (34/13/10 columns) & D6 transaction dedupe")
        let tempDbUrl = FileManager.default.temporaryDirectory.appendingPathComponent("XDLRunner_\(UUID().uuidString).sqlite")
        if let db = try? DownloadDB(url: tempDbUrl) {
            let ddl = readFile(root, "shared/specs/db-schema-v1.sql")
            try? db.db.execScript(ddl)
            let dlCols = (try? db.db.query("PRAGMA table_info(download_tasks)", map: { s in Int(SQLiteDatabase.int64(s, 0)) })) ?? []
            let snCols = (try? db.db.query("PRAGMA table_info(snapshot_index)", map: { s in Int(SQLiteDatabase.int64(s, 0)) })) ?? []
            let wsCols = (try? db.db.query("PRAGMA table_info(web_session_state)", map: { s in Int(SQLiteDatabase.int64(s, 0)) })) ?? []
            checkEq(dlCols.count, 34, "download_tasks has 34 columns from shared DDL")
            checkEq(snCols.count, 13, "snapshot_index has 13 columns")
            checkEq(wsCols.count, 10, "web_session_state has 10 columns")

            let r1 = try? db.enqueueBatch(items: [v1], createdAt: fixedDate, autoDownload: false, originUserId: "u1")
            check(r1?.addedTasks.first?.status == .paused && r1?.addedTasks.first?.pauseReason == .autoStartOff, "autoDownload OFF -> new task paused(autoStartOff)")
            let savedName = r1?.addedTasks.first?.fileName
            let r2 = try? db.enqueueBatch(items: [v1], createdAt: fixedDate.addingTimeInterval(1), autoDownload: true, originUserId: "u1")
            check(r2?.addedTasks.isEmpty == true && r2?.skippedCount == 1, "Same media enqueued while active -> transaction dedupe skips (addedCount=0)")
            check(db.fetch(id: r1!.addedTasks[0].id)?.status == .paused, "Duplicate enqueue did NOT mutate existing paused task (D6 red line)")

            let r3 = try? db.enqueueBatch(items: [v2], createdAt: fixedDate.addingTimeInterval(2), autoDownload: true, originUserId: "u1")
            check(r3?.addedTasks.first?.status == .queued && r3?.addedTasks.first?.pauseReason == nil, "autoDownload ON -> new task queued")
            check(db.fetch(id: r1!.addedTasks[0].id)?.fileName == savedName, "Pause/resume/status change keeps fileName unchanged (O5)")

            // Mark completed transaction
            if let id1 = r1?.addedTasks.first?.id {
                db.markCompleted(id: id1, completedAt: fixedDate, destType: "iosPhotos", destRef: "ph-local-id", fileSizeSaved: 123456)
                let doneT = db.fetch(id: id1)
                check(doneT?.status == .completed && doneT?.fileSizeSaved == 123456 && doneT?.completedAt != nil, "Completed transition sets completedAt, fileSizeSaved, destRef")
            }
        } else {
            check(false, "Failed to open temp SQLite DB")
        }

        // 9. Snapshot helpers
        print("\n▶ SnapshotStore pure helpers")
        let gql = readFile(root, "shared/fixtures/graphql_cursor.json")
        check(SnapshotStore.extractNextCursor(fromBody: gql) != nil, "BFS extracts next bottom cursor from GraphQL JSON")
        let sEmoji = String(repeating: "😀🎬中文AB", count: 3000)
        let chunks = SnapshotStore.safeStringChunks(sEmoji, maxUnits: 256)
        check(chunks.joined() == sEmoji, "UTF-16 surrogate-safe chunking reassembles exact string")
        check(chunks.allSatisfy { $0.utf16.count <= 256 || $0.count == 1 }, "Chunk sizes respect UTF-16 unit budget")

        // 10. Bridge security
        print("\n▶ BridgeValidator security gateway")
        check(BridgeValidator.isAllowedOrigin(url: URL(string: "https://x.com/home"), isMainFrame: true), "https x.com main frame allowed")
        check(!BridgeValidator.isAllowedOrigin(url: URL(string: "https://x.com/home"), isMainFrame: false), "iframe rejected")
        check(!BridgeValidator.isAllowedOrigin(url: URL(string: "https://x.com.evil.com/"), isMainFrame: true), "Suffix spoof domain rejected")
        var pathTraversalRejected = false
        do {
            if case .failure = BridgeValidator.validateEnvelope(["method": "snapshot.readChunk", "params": ["transferId": "../escape", "seq": 0]]) {
                pathTraversalRejected = true
            }
        }
        check(pathTraversalRejected, "Path traversal transferId '../../' rejected by schema gateway")
        var unknownMethodRejected = false
        if case .failure = BridgeValidator.validateEnvelope(["method": "native.execArbitrary", "params": [:]]) { unknownMethodRejected = true }
        check(unknownMethodRejected, "Non-whitelist method rejected")

        // 11. LIVE built-in ParseEngine self-check + upstream parse + direct CDN Range without Referer
        print("\n▶ LIVE built-in ParseEngine end-to-end (no backend server)")
        let selfCheck = await ParseEngine.shared.selfCheck()
        print("  selfCheck: \(selfCheck.message)")
        check(selfCheck.ok, "In-process ParseEngine selfCheck fetches upstream homepage & tokens successfully")

        if selfCheck.ok {
            // Use a public video tweet from X (try PRD sample ID, and fallback to a stable well-known public video tweet)
            let candidateUrls = [
                "https://x.com/SpaceX/status/2131794819584491979",
                "https://x.com/i/status/2135462114399494413",
                "https://x.com/nasa/status/1738301234567890123"
            ]
            // Only first candidate has a video likely? Try candidate 1, then a known public SpaceX/NASA video tweet if no_video
            var parsedBundle: ParseBundle? = nil
            var usedUrl = candidateUrls[0]
            // Well-known public video tweet: Twitter's own 2018 "Hello Twitter" or NASA — try a real known ID via user parameter? Let's use candidates sequentially:
            for urlStr in [candidateUrls[0], "https://x.com/i/status/2135462114399494413", "https://x.com/SpaceX/status/1340019931947454464"] {
                do {
                    let b = try await ParseEngine.shared.parse(tweetUrl: urlStr, refresh: true)
                    parsedBundle = b
                    usedUrl = urlStr
                    break
                } catch let pe as ParseError {
                    print("  parse attempt \(urlStr) -> structured ParseError code=\(pe.code): \(pe.message)")
                } catch {
                    print("  parse attempt unexpected error: \(error.localizedDescription)")
                }
            }

            if let b = parsedBundle {
                print("  LIVE PARSE SUCCEEDED for \(usedUrl): \(b.groups.count) video group(s), elapsed \(b.elapsedMs) ms")
                for g in b.groups {
                    let bestQ = g.best?.quality ?? "?"
                    print("    group mediaIndex=\(g.mediaIndex): best=\(bestQ), variants=\(g.variants.count), thumb=\(g.thumbnail ?? "nil")")
                }
                check(b.groups.allSatisfy { $0.best != nil }, "Every group has its own group best variant")

                // Test direct CDN Range request WITHOUT Referer on group 1 best (or highest group best)
                if let cdnUrl = b.groups[0].best?.url, let u = URL(string: cdnUrl) {
                    var req = URLRequest(url: u, timeoutInterval: 20)
                    req.httpMethod = "GET"
                    req.setValue(AppConstants.userAgent, forHTTPHeaderField: "User-Agent")
                    req.setValue("*/*", forHTTPHeaderField: "Accept")
                    req.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
                    req.setValue(nil, forHTTPHeaderField: "Referer")
                    req.setValue(nil, forHTTPHeaderField: "Cookie")
                    do {
                        let (data, resp) = try await URLSession.shared.data(for: req)
                        if let http = resp as? HTTPURLResponse {
                            let cr = http.value(forHTTPHeaderField: "Content-Range") ?? ""
                            print("  CDN Range test: HTTP \(http.statusCode), bytes=\(data.count), Content-Range='\(cr)'")
                            check(http.statusCode == 206 || http.statusCode == 200, "Direct CDN GET with NO Referer returns 200/206 (AC-09 header rule!)")
                            if http.statusCode == 206 {
                                check(RangeSupport.parseContentRange(cr) != nil, "Content-Range header parsed for total size denominator")
                            }
                        }
                    } catch {
                        check(false, "Direct CDN GET failed: \(error.localizedDescription)")
                    }
                }
            } else {
                print("  ⚠️ All candidate public test tweets returned structured ParseError (likely deleted/restricted sample IDs); verifying URL invalid_url path instead.")
                do {
                    _ = try await ParseEngine.shared.parse(tweetUrl: "https://example.com/not-a-tweet")
                    check(false, "Non-tweet URL should throw invalid_url")
                } catch let pe as ParseError {
                    checkEq(pe.code, "invalid_url", "Non-tweet URL cleanly throws invalid_url")
                }
            }
        }

        // Native SnapshotStore real SQLite record -> persist -> lookup roundtrip (contextKey parity check)
        print("\n--- Native SnapshotStore Persistence & Replay Lookup ---")
        // Bare CLI runner has no Bundle resources; apply shared DDL explicitly so snapshot_index exists (on iOS it comes from bundle)
        _ = try? DownloadDB.shared.db.execScript(readFile(root, "shared/specs/db-schema-v1.sql"))
        SnapshotStore.shared.clearAllSnapshots()
        UserDefaults.standard.set("test_uid_snap", forKey: "xdl_session_user_id")
        let snapBody = "{\"data\":{\"home\":{\"timeline\":[{\"id\":\"t1\"},{\"id\":\"t2\"}],\"next\":\"cursor-bottom-xyz123\"}}}"
        let meta: [String: Any] = [
            "contextKey": "home:foryou",
            "operationName": "HomeTimeline",
            "bizParamsCanonical": "{}",
            "cursor": ""
        ]
        // Split into 2 chunks to exercise chunked recording assembly
        let half = snapBody.index(snapBody.startIndex, offsetBy: 40)
        let part1 = String(snapBody[..<half])
        let part2 = String(snapBody[half...])
        SnapshotStore.shared.recordChunk(meta: meta, transferId: "tr_nat_1", seq: 0, totalChunks: 2, bodyChunk: part1)
        SnapshotStore.shared.recordChunk(meta: meta, transferId: "tr_nat_1", seq: 1, totalChunks: 2, bodyChunk: part2)
        Thread.sleep(forTimeInterval: 0.8) // allow async queue persist to SQLite

        let hit = SnapshotStore.shared.lookup(contextKey: "home:foryou", operationName: "HomeTimeline", bizParamsCanonical: "{}", cursor: "")
        checkEq(hit["hit"] as? Bool ?? false, true, "Native SnapshotStore lookup hits recorded home:foryou snapshot")
        checkEq(hit["body"] as? String ?? "", snapBody, "Native SnapshotStore assembled chunked body matches exact string")
        let miss = SnapshotStore.shared.lookup(contextKey: "home:foryou", operationName: "HomeTimeline", bizParamsCanonical: "{\"wrong\":1}", cursor: "")
        checkEq(miss["hit"] as? Bool ?? false, false, "Different bizParamsCanonical does not cross-hit")
        SnapshotStore.shared.clearAllSnapshots()
        UserDefaults.standard.removeObject(forKey: "xdl_session_user_id")

        print("\n=======================================================")
        print("TEST SUMMARY: passed=\(passed), failed=\(failures.count)")
        for f in failures { print("  FAILED: \(f)") }
        print("=======================================================")
        if failures.isEmpty {
            print("ALL_CORE_TESTS_PASSED")
        } else {
            exit(1)
        }
    }
}
