import Foundation

public struct AssembleOutcome {
    public var items: [UnifiedMediaItem]
    /// True when pure image tweet and zero ParseEngine calls were made (AC-04).
    public var usedPureImagePath: Bool
    public var parseErrorMessage: String?
}

public enum MediaAssembler {

    /// Build UnifiedMediaItem list from DOM snapshot.
    /// Rules:
    /// - Pure images (videoDomCount == 0 and no video items): NEVER call ParseEngine; build orig URLs locally.
    /// - With video(s): call in-process ParseEngine; images remain immediately ready (partial failure isolation),
    ///   each video takes its own group's quality (mediaIndex / videoIndex 1-based), never another group's best.
    public static func build(
        tweetId: String,
        tweetUrl: String,
        domItems: [DomMediaItem],
        videoDomCount: Int,
        originTab: String,
        defaultQuality: String,
        activeDedupeKeys: Set<String>,
        downloadedDedupeKeys: Set<String>,
        parseBundle: ParseBundle? = nil,
        parseFailureMessage: String? = nil
    ) -> AssembleOutcome {
        let hasVideoDom = domItems.contains { $0.type == "video" } || videoDomCount > 0

        func decorate(_ item: inout UnifiedMediaItem) {
            item.inActiveQueue = activeDedupeKeys.contains(item.dedupeKey)
            item.downloadedBefore = downloadedDedupeKeys.contains(item.dedupeKey)
            if !item.isSelectable {
                item.defaultChecked = false
            } else if item.downloadedBefore {
                // Downloaded before -> tagged, still checked & allowed to re-download with _1 naming
                item.defaultChecked = true
            }
        }

        if !hasVideoDom {
            var list: [UnifiedMediaItem] = []
            for (idx, d) in domItems.filter({ $0.type == "image" }).enumerated() {
                let urls = RangeSupport.pbsUrls(d.urlOrig ?? d.baseUrl ?? d.previewUrl ?? "")
                let ext = urls.urlOrig.components(separatedBy: "format=").last?.components(separatedBy: "&").first ?? "jpg"
                var item = UnifiedMediaItem(
                    id: UUID().uuidString,
                    tweetId: tweetId,
                    tweetUrl: tweetUrl,
                    kind: .image,
                    videoIndex: nil,
                    imageIndex: d.imageIndex ?? (idx + 1),
                    imageMediaKey: d.imageMediaKey ?? (urls.id.isEmpty ? nil : urls.id),
                    mediaOrder: d.mediaOrder ?? (idx + 1),
                    quality: "orig",
                    qualityLabel: "原图",
                    format: ext,
                    width: d.width ?? 0,
                    height: d.height ?? 0,
                    remoteUrl: urls.urlOrig,
                    thumbRemoteUrl: d.previewUrl ?? urls.previewUrl,
                    previewUrl: d.previewUrl ?? urls.previewUrl,
                    urlLarge: d.urlLarge ?? urls.urlLarge,
                    sourceKind: SourceKind(rawValue: d.sourceKind ?? "self") ?? .selfMedia,
                    originTab: originTab,
                    durationSec: nil,
                    buildState: .ready,
                    inActiveQueue: false,
                    downloadedBefore: false,
                    defaultChecked: true
                )
                decorate(&item)
                list.append(item)
            }
            return AssembleOutcome(items: list, usedPureImagePath: true, parseErrorMessage: nil)
        }

        // Video(s) present -> use ParseBundle (provided by caller from ParseEngine, or error placeholder)
        var list: [UnifiedMediaItem] = []
        var imgSeq = 0
        var videoSeq = 0
        let sortedDom = domItems.sorted { ($0.mediaOrder ?? 0) < ($1.mediaOrder ?? 0) }

        for d in sortedDom {
            if d.type == "image" {
                imgSeq += 1
                let urls = RangeSupport.pbsUrls(d.urlOrig ?? d.baseUrl ?? d.previewUrl ?? "")
                let ext = urls.urlOrig.components(separatedBy: "format=").last?.components(separatedBy: "&").first ?? "jpg"
                var item = UnifiedMediaItem(
                    id: UUID().uuidString,
                    tweetId: tweetId,
                    tweetUrl: tweetUrl,
                    kind: .image,
                    videoIndex: nil,
                    imageIndex: d.imageIndex ?? imgSeq,
                    imageMediaKey: d.imageMediaKey ?? (urls.id.isEmpty ? nil : urls.id),
                    mediaOrder: d.mediaOrder ?? list.count + 1,
                    quality: "orig",
                    qualityLabel: "原图",
                    format: ext,
                    width: d.width ?? 0,
                    height: d.height ?? 0,
                    remoteUrl: urls.urlOrig,
                    thumbRemoteUrl: d.previewUrl ?? urls.previewUrl,
                    previewUrl: d.previewUrl ?? urls.previewUrl,
                    urlLarge: d.urlLarge ?? urls.urlLarge,
                    sourceKind: SourceKind(rawValue: d.sourceKind ?? "self") ?? .selfMedia,
                    originTab: originTab,
                    durationSec: nil,
                    buildState: .ready,
                    inActiveQueue: false,
                    downloadedBefore: false,
                    defaultChecked: true
                )
                decorate(&item)
                list.append(item)
            } else {
                videoSeq += 1
                let vi = d.videoIndex ?? videoSeq
                let group: VideoGroup? = parseBundle?.group(forMediaIndex: vi) ??
                    ((parseBundle?.groups.indices.contains(videoSeq - 1) == true) ? parseBundle?.groups[videoSeq - 1] : nil)
                let fallbackPoster = (d.posterUrl?.isEmpty == false) ? d.posterUrl : nil

                if let g = group, let chosen = g.variant(forQuality: defaultQuality) ?? g.best {
                    let srcKind = SourceKind(rawValue: d.sourceKind ?? "self") ?? .selfMedia
                    let kind: MediaKind = (d.kindGuess == "gif" || g.variants.count == 1 && d.kindGuess == "gif") ? .gif : .video
                    var item = UnifiedMediaItem(
                        id: UUID().uuidString,
                        tweetId: tweetId,
                        tweetUrl: tweetUrl,
                        kind: kind,
                        videoIndex: vi,
                        imageIndex: nil,
                        imageMediaKey: nil,
                        mediaOrder: d.mediaOrder ?? list.count + 1,
                        quality: chosen.quality,
                        qualityLabel: chosen.qualityDisplay,
                        format: "mp4",
                        width: chosen.width ?? (d.width ?? d.domWidth ?? 0),
                        height: chosen.height ?? (d.height ?? d.domHeight ?? 0),
                        remoteUrl: chosen.url,
                        thumbRemoteUrl: (g.thumbnail?.isEmpty == false ? g.thumbnail : fallbackPoster),
                        previewUrl: (g.thumbnail?.isEmpty == false ? g.thumbnail : fallbackPoster),
                        urlLarge: nil,
                        sourceKind: srcKind,
                        originTab: originTab,
                        durationSec: nil,
                        buildState: .ready,
                        inActiveQueue: false,
                        downloadedBefore: false,
                        defaultChecked: true
                    )
                    decorate(&item)
                    list.append(item)
                } else {
                    // Failed video slot (partial failure isolation): placeholder with retry, images unaffected.
                    let msg = parseFailureMessage ?? "视频暂时无法解析"
                    var item = UnifiedMediaItem(
                        id: UUID().uuidString,
                        tweetId: tweetId,
                        tweetUrl: tweetUrl,
                        kind: .video,
                        videoIndex: vi,
                        imageIndex: nil,
                        imageMediaKey: nil,
                        mediaOrder: d.mediaOrder ?? list.count + 1,
                        quality: "failed",
                        qualityLabel: "解析失败",
                        format: "mp4",
                        width: d.width ?? d.domWidth ?? 0,
                        height: d.height ?? d.domHeight ?? 0,
                        remoteUrl: "",
                        thumbRemoteUrl: fallbackPoster,
                        previewUrl: fallbackPoster,
                        urlLarge: nil,
                        sourceKind: SourceKind(rawValue: d.sourceKind ?? "self") ?? .selfMedia,
                        originTab: originTab,
                        durationSec: nil,
                        buildState: .failed(msg),
                        inActiveQueue: false,
                        downloadedBefore: false,
                        defaultChecked: false
                    )
                    decorate(&item)
                    item.defaultChecked = false
                    list.append(item)
                }
            }
        }
        return AssembleOutcome(items: list, usedPureImagePath: false, parseErrorMessage: parseFailureMessage)
    }
}
