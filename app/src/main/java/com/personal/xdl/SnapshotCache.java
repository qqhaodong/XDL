package com.personal.xdl;

import android.content.Context;

import org.json.*;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.*;

/** App-private timeline pages. Only the business WebViews use this cache. */
final class SnapshotCache {
    private final File dir;
    private final Map<String, StringBuilder> received = new HashMap<>();
    private final ExecutorService disk = Executors.newSingleThreadExecutor();
    private final Downloads downloads;

    SnapshotCache(Context app) {
        dir = new File(app.getCacheDir(), "timeline");
        dir.mkdirs();
        downloads = Downloads.get(app);
    }

    private File page(JSONObject meta) {
        String key =
                meta.optString("contextKey")
                        + "\n"
                        + meta.optString("operationName")
                        + "\n"
                        + meta.optString("bizParamsCanonical")
                        + "\n"
                        + meta.optString("cursor");
        return new File(
                dir, UUID.nameUUIDFromBytes(key.getBytes(StandardCharsets.UTF_8)).toString());
    }

    void record(JSONObject p) {
        String id = p.optString("transferId");
        int seq = p.optInt("seq"), total = p.optInt("totalChunks");
        if (total < 1 || total > 64 || seq < 0 || seq >= total || id.isEmpty()) return;
        if (seq == 0 && received.size() < 12) received.put(id, new StringBuilder());
        StringBuilder buf = received.get(id);
        if (buf == null) return;
        buf.append(p.optString("bodyChunk"));
        if (buf.length() > 8 * 1024 * 1024) {
            received.remove(id);
            return;
        }
        if (seq != total - 1) return;
        received.remove(id);
        JSONObject meta = p.optJSONObject("meta");
        if (meta == null) return;
        File path = page(meta);
        disk.execute(
                () -> {
                    try {
                        Files.write(path.toPath(), buf.toString().getBytes(StandardCharsets.UTF_8));
                        trim();
                    } catch (IOException ignored) {
                        path.delete();
                    }
                });
    }

    void lookup(JSONObject p, java.util.function.Consumer<JSONObject> callback) {
        File file = page(p);
        disk.execute(
                () -> {
                    JSONObject res = new JSONObject();
                    try {
                        if (file.exists()) {
                            String body =
                                    new String(
                                            Files.readAllBytes(file.toPath()),
                                            StandardCharsets.UTF_8);
                            res.put("hit", true).put("body", body);
                            file.setLastModified(System.currentTimeMillis());
                        } else res.put("hit", false);
                    } catch (IOException | JSONException ignored) {
                    }
                    downloads.main.post(() -> callback.accept(res));
                });
    }

    private void trim() {
        File[] files = dir.listFiles();
        if (files == null) return;
        long budget = downloads.settings.getInt("snapshotMB", 200) * 1048576L;
        Arrays.sort(files, Comparator.comparingLong(File::lastModified).reversed());
        for (File f : files) {
            budget -= f.length();
            if (budget < 0) f.delete();
        }
    }

    void close() {
        received.clear();
        disk.shutdown();
    }

    void clear() {
        received.clear();
        disk.execute(
                () -> {
                    File[] all = dir.listFiles();
                    if (all != null) for (File f : all) f.delete();
                });
    }
}
