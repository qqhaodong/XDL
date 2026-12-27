CREATE TABLE IF NOT EXISTS download_tasks (
    id                   TEXT PRIMARY KEY,                -- 模型 id：UUID 字符串（小写连字符标准格式）
    dedupe_key           TEXT NOT NULL,                    -- 模型 dedupeKey：tweetId|kind|v<videoIndex> 或 img_<imageMediaKey>|quality
    tweet_id             TEXT NOT NULL,                    -- 模型 tweetId：外层被下载推文的数字 ID（字符串防 64 位溢出比较问题）
    tweet_url            TEXT NOT NULL,                    -- 模型 tweetUrl：规范化 https://x.com/<user|i>/status/<id>（重解析 refresh=true 必用）
    kind                 TEXT NOT NULL,                    -- 模型 kind：video / gif / image（gif 落盘也是 .mp4）
    video_index          INTEGER,                         -- 模型 videoIndex：1..N，只数视频，对应后端 media_index；图片为 NULL
    image_media_key      TEXT,                            -- 模型 imageMediaKey：pbs.twimg.com/media/<id> 的 <id>；视频为 NULL
    media_order          INTEGER NOT NULL DEFAULT 1,      -- 模型 mediaOrder：批次内展示视觉序号 1..N
    file_name            TEXT NOT NULL,                   -- 模型 fileName：O5 含 yyyyMMdd_HHmmss 的完整文件名，重试/续传不改名
    quality              TEXT NOT NULL,                   -- 模型 quality：视频如 "1920x1080"，图片固定 "orig"（用于 dedupeKey 与兜底参数）
    quality_label        TEXT NOT NULL,                   -- 模型 qualityLabel：UI 展示标签，如 "1920×1080" / "1080P" / "原图"
    format               TEXT NOT NULL,                   -- 模型 format：mp4 / jpg / png / webp（实际文件扩展名，不带点）
    width                INTEGER,                         -- 模型 width：像素宽（O6 播放方向首选预估尺寸；图片解码后可回填）
    height               INTEGER,                         -- 模型 height：像素高（同上）
    remote_url           TEXT NOT NULL,                   -- 模型 remoteUrl：当前 CDN 直链（403 过期后经 refresh=true 更新此列）
    source_kind          TEXT NOT NULL DEFAULT 'self',    -- 模型 sourceKind：self（自身媒体）/ quoted（O3 引用兜底媒体）
    origin_tab           TEXT NOT NULL DEFAULT 'home',    -- 模型 originTab：home / explore / search / detail / notifications / viewer / downloaded
    thumb_local_path     TEXT,                            -- 模型 thumbLocalPath：本地缩略图相对缓存键/路径（相对路径，见下方路径规范）
    thumb_remote_url     TEXT,                            -- 模型 thumbRemoteUrl：远端封面图 URL（无本地缩略图时网络加载并落缓存）
    total_bytes          INTEGER NOT NULL DEFAULT -1,     -- 模型 totalBytes：文件总字节数，未知或尚未拿到响应头为 -1
    downloaded_bytes     INTEGER NOT NULL DEFAULT 0,      -- 模型 downloadedBytes：已完成字节数（以 .part 文件真实字节为准对账）
    status               TEXT NOT NULL,                   -- 模型 status：9 状态枚举（§8.2），不在 DB 写死 CHECK 以便后续平滑扩展
    pause_reason         TEXT,                            -- 模型 pauseReason：user / autoStartOff / wifi / network / system / systemRestart；运行中为 NULL
    pending_save         INTEGER NOT NULL DEFAULT 0,      -- 模型 pendingSave：Bool，1 表示字节已 100% 但未成功导出，继续时直接走导出（0 流量）
    error_code           TEXT,                            -- 模型 errorCode：如 no_video / upstream_error / http_403 / ENOSPC / album_denied
    error_message        TEXT,                            -- 模型 errorMessage：用户可读简述（不得写入 Cookie、API Key、完整带 token URL）
    created_at           INTEGER NOT NULL,                -- 模型 createdAt：入队时间 epochMs（「正在下载」展示与稳定排序）
    completed_at         INTEGER,                         -- 模型 completedAt：成功导出到目标位置的时间 epochMs（「已下载」展示与排序）
    dest_type            TEXT,                            -- 模型 destType：iosPhotos / harmonyFile；未完成导出为 NULL
    dest_ref             TEXT,                            -- 模型 destRef：iOS PHAsset.localIdentifier 或鸿蒙目标文件 URI；未完成导出为 NULL
    file_size_saved      INTEGER,                         -- 模型 fileSizeSaved：最终导出文件大小（字节），未完成导出为 NULL
    last_play_position_ms INTEGER NOT NULL DEFAULT 0,     -- 模型 lastPlayPositionMs：已下载视频上次播放进度（默认 0）
    batch_id             TEXT NOT NULL,                   -- 模型 batchId：一次点击/一次 M-01 确认产生同一批次 UUID（O5 编号与时间共享依据）
    origin_user_id       TEXT NOT NULL DEFAULT ''         -- 扩展实现字段：入队时本机 X accountUserId（仅诊断用，不参与去重；未登录为 ''）
);

-- 常用查询索引（均为普通索引，刻意不给 dedupe_key 加全局 UNIQUE，原因见下）
CREATE INDEX IF NOT EXISTS idx_dl_status_created ON download_tasks(status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_dl_completed      ON download_tasks(status, completed_at DESC);
CREATE INDEX IF NOT EXISTS idx_dl_dedupe         ON download_tasks(dedupe_key);
CREATE INDEX IF NOT EXISTS idx_dl_tweet          ON download_tasks(tweet_id);
CREATE INDEX IF NOT EXISTS idx_dl_batch          ON download_tasks(batch_id);

CREATE TABLE IF NOT EXISTS snapshot_index (
    key_hash              TEXT PRIMARY KEY,               -- SnapshotKey = SHA256_HEX(schemaVersion|contextKey|operationName|bizParamsCanonical|cursor)
    owner_user_id         TEXT NOT NULL,                  -- 绑定的 X 账号 ID（twid 的 u= 值）；强制由原生写入，防跨账号串看时间线
    context_key           TEXT NOT NULL,                  -- home:foryou / home:following / explore:default / search:<type>:<query> / detail:<tweetId> 等
    operation_name        TEXT NOT NULL,                  -- HomeTimeline / HomeLatestTimeline / ExplorePage / SearchTimeline / TweetDetail / UserTweets
    biz_params_canonical  TEXT NOT NULL,                  -- 规范化紧凑 JSON（key 字典序，§6.2.2），如 {"product":"Top","rawQuery":"星空"}
    cursor                TEXT NOT NULL DEFAULT '',       -- 首屏固定 ''，翻页为该页请求的游标字符串
    next_cursor           TEXT,                           -- 从该页 JSON 用 BFS 提取的 bottom cursor（cursor-bottom-*），供游标链 manifest 使用
    file_name             TEXT NOT NULL,                  -- 快照文件相对文件名 <keyHash>.json（绝对目录由运行时按 owner_user_id 拼出）
    byte_size             INTEGER NOT NULL,               -- 文件字节数，用于 200MB 配额统计与 LRU
    fetched_at            INTEGER NOT NULL,               -- 真实网络捕获该响应的时间 epochMs（UI 提示「已恢复 HH:mm 的浏览内容」取链首屏的此值）
    last_accessed_at      INTEGER NOT NULL,               -- 最近一次录制或回放读取的时间 epochMs（LRU 淘汰排序键）
    schema_version        INTEGER NOT NULL DEFAULT 1,     -- 快照结构/序列化协议版本，升级不兼容结构时递增使旧快照自然失效
    protected_until       INTEGER NOT NULL DEFAULT 0      -- 保护截止时间 epochMs：当前正在回放链上的页设 now+30min，防回放中途被 LRU 删除
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_snapshot_lookup
    ON snapshot_index(owner_user_id, context_key, operation_name, biz_params_canonical, cursor);
CREATE INDEX IF NOT EXISTS idx_snapshot_lru
    ON snapshot_index(owner_user_id, last_accessed_at ASC);
CREATE INDEX IF NOT EXISTS idx_snapshot_cursor_chain
    ON snapshot_index(owner_user_id, context_key, next_cursor);

CREATE TABLE IF NOT EXISTS web_session_state (
    tab_id                TEXT PRIMARY KEY,               -- 'home'（推文）/ 'explore'（搜索）；P-07 通知/P-08 外链为非保活临时页不入此表
    last_url              TEXT NOT NULL,                  -- 模型 lastUrl：退出或隐藏前最后停留 URL（如 https://x.com/status/xxx 详情或 /home）
    last_non_root_back_url TEXT,                          -- 模型 lastNonRootBackUrl：返回目标 URL（用于原生顶栏返回提示与恢复兜底）
    anchor_tweet_id       TEXT,                           -- 模型 anchorTweetId：离开/隐藏时视口顶部第一条稳定推文 ID（§6.6）
    anchor_offset_y       REAL,                           -- 模型 anchorOffsetY：该元素相对视口顶部的 CSS px 偏移
    scroll_top            REAL NOT NULL DEFAULT 0,        -- 模型 scrollTop：兜底 window.scrollY
    snapshot_context_key  TEXT,                           -- 模型 snapshotContextKey：如 home:foryou、search:Top:xxx
    context_chain_json    TEXT,                           -- 活跃游标链 manifest 备份 JSON（数组存连续 key_hash），供手动刷新失败回滚（§6.7）
    owner_user_id         TEXT NOT NULL DEFAULT '',       -- 该会话归属的账号 userId（切号时直接清空全表）
    updated_at            INTEGER NOT NULL                -- 最后写入时间 epochMs
);

CREATE TABLE IF NOT EXISTS app_kv (
    k          TEXT PRIMARY KEY,
    v          TEXT NOT NULL,
    updated_at INTEGER NOT NULL
);
