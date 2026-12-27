#!/usr/bin/env python3
"""Generate AppConstants.swift and AppConstants.ets from shared/specs/constants.json.

Single source of truth for cross-platform constants (album names, TTLs, limits).
Never edit generated files by hand; edit shared/specs/constants.json and rerun.
"""
from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = ROOT / "shared" / "specs" / "constants.json"
IOS_OUT = ROOT / "apps/ios/XMediaDownloader/Core/AppConstants.swift"
HARMONY_OUT = ROOT / "apps/harmony/entry/src/main/ets/core/AppConstants.ets"


def flatten(obj: dict, prefix: str = "") -> dict:
    out = {}
    for k, v in obj.items():
        key = k if not prefix else f"{prefix}{k[0].upper()}{k[1:]}"
        if isinstance(v, dict):
            out.update(flatten(v, key))
        else:
            out[key] = v
    return out


# Explicit clean name map so constants read naturally (AppConstants.iosAlbumName etc.)
NAME_MAP = {
    "urlsHomeRoot": "homeRoot",
    "urlsExploreRoot": "exploreRoot",
    "urlsNotifications": "notificationsUrl",
    "urlsUpstreamParseBaseUrl": "upstreamParseBaseUrl",
    "urlsUpstreamHomePath": "upstreamHomePath",
    "urlsUpstreamDownloadPath": "upstreamDownloadPath",
    "storageIosAlbumName": "iosAlbumName",
    "storageHarmonySubDirName": "harmonySubDirName",
    "storageHarmonyPickerMode": "harmonyPickerMode",
    "storagePartialFileSuffix": "partialFileSuffix",
    "storageIosPartialRelativeDir": "iosPartialRelativeDir",
    "storageHarmonyPartialRelativeDir": "harmonyPartialRelativeDir",
    "storageIosPlaybackTempRelativeDir": "iosPlaybackTempRelativeDir",
    "networkUserAgent": "userAgent",
    "networkParseUpstreamUserAgent": "parseUpstreamUserAgent",
    "networkAcceptHeaderValue": "acceptHeaderValue",
    "networkSendCrossSiteReferer": "sendCrossSiteReferer",
    "networkParseTimeoutSec": "parseTimeoutSec",
    "networkParseConnectTimeoutSec": "parseConnectTimeoutSec",
    "networkParseCacheTtlSec": "parseCacheTtlSec",
    "networkUpstreamSessionTtlSec": "upstreamSessionTtlSec",
    "networkParseMinIntervalMs": "parseMinIntervalMs",
    "networkHttpRetryBackoffMs": "httpRetryBackoffMs",
    "networkHttpRetryMaxCount": "httpRetryMaxCount",
    "networkHttp429DefaultBackoffMs": "http429DefaultBackoffMs",
    "networkDirectUrlRefreshMaxRetries": "directUrlRefreshMaxRetries",
    "networkDownloadChunkSizeBytes": "downloadChunkSizeBytes",
    "networkExportCopyChunkSizeBytes": "exportCopyChunkSizeBytes",
    "downloadAutoDownloadDefault": "autoDownloadDefault",
    "downloadDefaultQualityDefault": "defaultQualityDefault",
    "downloadDefaultQualityOptions": "defaultQualityOptions",
    "downloadMaxConcurrentDownloadsDefault": "maxConcurrentDownloadsDefault",
    "downloadMaxConcurrentDownloadsOptions": "maxConcurrentDownloadsOptions",
    "downloadWifiOnlyDefault": "wifiOnlyDefault",
    "downloadProgressUiThrottleMs": "progressUiThrottleMs",
    "downloadProgressDbFlushMs": "progressDbFlushMs",
    "downloadActiveStatuses": "activeStatuses",
    "downloadAllStatuses": "allStatuses",
    "snapshotSnapshotSchemaVersion": "snapshotSchemaVersion",
    "snapshotSnapshotDefaultMaxBytes": "snapshotDefaultMaxBytes",
    "snapshotSnapshotMaxOptionsMb": "snapshotMaxOptionsMb",
    "snapshotBridgeInlineMaxBytes": "bridgeInlineMaxBytes",
    "snapshotRecordChunkChars": "recordChunkChars",
    "snapshotReadChunkChars": "readChunkChars",
    "snapshotLookupTimeoutMs": "lookupTimeoutMs",
    "snapshotReadChunkTotalTimeoutMs": "readChunkTotalTimeoutMs",
    "snapshotMaxChunksPerTransfer": "maxChunksPerTransfer",
    "snapshotMaxActiveTransferHandles": "maxActiveTransferHandles",
    "snapshotTransferHandleTtlSec": "transferHandleTtlSec",
    "snapshotMemoryLruMaxPages": "memoryLruMaxPages",
    "snapshotMemoryLruMaxBytes": "memoryLruMaxBytes",
    "snapshotProtectedChainTtlSec": "protectedChainTtlSec",
    "snapshotMaxRecordBodyBytes": "maxRecordBodyBytes",
    "timingAnchorRestoreTimeoutMs": "anchorRestoreTimeoutMs",
    "timingAnchorLockExtraMs": "anchorLockExtraMs",
    "timingAnchorRecordThrottleMs": "anchorRecordThrottleMs",
    "timingAnchorNotifyDelayMs": "anchorNotifyDelayMs",
    "timingManualRefreshTimeoutMs": "manualRefreshTimeoutMs",
    "timingCookieBackupThrottleMs": "cookieBackupThrottleMs",
    "timingBackgroundAnchorJsTimeoutMs": "backgroundAnchorJsTimeoutMs",
    "playerContainerOpenTargetMs": "containerOpenTargetMs",
    "playerFirstFrameTargetMs": "firstFrameTargetMs",
    "playerNetworkCachingMs": "networkCachingMs",
    "playerScrollOffsetTolerancePx": "scrollOffsetTolerancePx",
    "playerIosEngineName": "iosEngineName",
    "playerHarmonyEngineName": "harmonyEngineName",
    "playerSquareDefaultOrientation": "squareDefaultOrientation",
    "performanceTabSwitchTargetMs": "tabSwitchTargetMs",
    "performanceColdSnapshotFirstScreenTargetMs": "coldSnapshotFirstScreenTargetMs",
    "performanceImageViewerDecodeTargetLongSide": "imageViewerDecodeTargetLongSide",
    "performanceThumbnailMemoryCacheBytes": "thumbnailMemoryCacheBytes",
    "performanceThumbnailMaxDimensionPx": "thumbnailMaxDimensionPx",
    "bridgeProtocolVersion": "bridgeProtocolVersion",
    "bridgeHandlerName": "bridgeHandlerName",
    "bridgeRecordChunkSchemaMaxChars": "recordChunkSchemaMaxChars",
    "bridgeTweetUrlMaxChars": "tweetUrlMaxChars",
    "bridgeTweetIdMaxDigits": "tweetIdMaxDigits",
    "bridgeItemsArrayMaxCount": "itemsArrayMaxCount",
    "bridgeDownloadTappedRatePerSec": "downloadTappedRatePerSec",
    "bridgeMediaTapDedupeWindowMs": "mediaTapDedupeWindowMs",
    "diagnosticsAndSigningDiagnosticLogRingSize": "diagnosticLogRingSize",
    "diagnosticsAndSigningDiagnosticLogMaxFileBytes": "diagnosticLogMaxFileBytes",
    "diagnosticsAndSigningDiagnosticSingleMessageMaxChars": "diagnosticSingleMessageMaxChars",
    "diagnosticsAndSigningSigningWarnAheadDays": "signingWarnAheadDays",
    "diagnosticsAndSigningFreeAppleIdSigningDays": "freeAppleIdSigningDays",
    "diagnosticsAndSigningSigningReminderIdentifiers": "signingReminderIdentifiers",
    "platformIosMinimumVersion": "iosMinimumVersion",
    "platformHarmonyMinApiVersion": "harmonyMinApiVersion",
    "appBundleIdExample": "bundleIdExample",
    "appIosDeploymentTarget": "iosDeploymentTarget",
    "appHarmonyCompatibleSdk": "harmonyCompatibleSdk",
    "appDisplayName": "displayName",
}


def swift_literal(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, str):
        return json.dumps(v, ensure_ascii=False)
    if isinstance(v, (int, float)):
        return str(v)
    if isinstance(v, list):
        if not v:
            return "[]"
        first = v[0]
        elems = ", ".join(swift_literal(x) for x in v)
        return "[" + elems + "]"
    raise ValueError(f"Unsupported literal: {v!r}")


def swift_type(v):
    if isinstance(v, bool):
        return "Bool"
    if isinstance(v, str):
        return "String"
    if isinstance(v, int):
        return "Int"
    if isinstance(v, float):
        return "Double"
    if isinstance(v, list):
        if v and isinstance(v[0], str):
            return "[String]"
        return "[Int]"
    raise ValueError(v)


def ets_literal(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, str):
        return "'" + v.replace("\\", "\\\\").replace("'", "\\'") + "'"
    if isinstance(v, (int, float)):
        return str(v)
    if isinstance(v, list):
        return "[" + ", ".join(ets_literal(x) for x in v) + "]"
    raise ValueError(f"Unsupported literal: {v!r}")


def ets_type(v):
    if isinstance(v, bool):
        return "boolean"
    if isinstance(v, str):
        return "string"
    if isinstance(v, (int, float)):
        return "number"
    if isinstance(v, list):
        if v and isinstance(v[0], str):
            return "string[]"
        return "number[]"
    raise ValueError(v)


def main():
    spec = json.loads(SPEC.read_text(encoding="utf-8"))
    flat = flatten(spec)
    ordered = []
    for k in sorted(flat.keys(), key=lambda x: (list(NAME_MAP.keys()).index(x) if x in NAME_MAP else 999, x)):
        name = NAME_MAP.get(k)
        if name:
            ordered.append((name, flat[k]))

    swift_lines = [
        "// AUTO-GENERATED by scripts/gen_constants.py from shared/specs/constants.json — DO NOT EDIT.",
        "import Foundation",
        "",
        "public enum AppConstants {",
        f'    public static let constantsVersion = "{spec["constantsVersion"]}"',
    ]
    for name, val in ordered:
        swift_lines.append(f"    public static let {name}: {swift_type(val)} = {swift_literal(val)}")

    ets_lines = [
        "// AUTO-GENERATED by scripts/gen_constants.py from shared/specs/constants.json — DO NOT EDIT.",
        "export class AppConstants {",
        f"  static readonly constantsVersion: string = '{spec['constantsVersion']}';",
    ]
    for name, val in ordered:
        ets_lines.append(f"  static readonly {name}: {ets_type(val)} = {ets_literal(val)};")
    ets_lines.append("}")

    IOS_OUT.parent.mkdir(parents=True, exist_ok=True)
    HARMONY_OUT.parent.mkdir(parents=True, exist_ok=True)
    IOS_OUT.write_text("\n".join(swift_lines) + "\n}\n", encoding="utf-8")
    # fix swift closing brace placement: first write list then append single closing brace
    swift_text = "\n".join(swift_lines + ["}"]) + "\n"
    IOS_OUT.write_text(swift_text, encoding="utf-8")
    HARMONY_OUT.write_text("\n".join(ets_lines) + "\n", encoding="utf-8")
    print(f"Generated {len(ordered)} constants -> {IOS_OUT.name}, {HARMONY_OUT.name}")


if __name__ == "__main__":
    main()
