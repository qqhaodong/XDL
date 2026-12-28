package com.personal.xdl;

import org.json.*;

import java.text.SimpleDateFormat;
import java.util.*;

final class Job {
    enum State {
        QUEUED("排队中"),
        RUNNING("下载中"),
        PAUSED("已暂停"),
        FAILED("下载失败"),
        WIFI("等待 Wi-Fi"),
        SAVING("保存中"),
        SAVE_FAILED("保存失败"),
        DONE("已完成");
        final String title;

        State(String title) {
            this.title = title;
        }

        boolean canStart() {
            return this == PAUSED || this == FAILED;
        }

        boolean canPause() {
            return this == QUEUED || this == RUNNING;
        }
    }

    static List<Job> actionable(Collection<Job> candidates, boolean start) {
        List<Job> result = new ArrayList<>();
        for (Job j : candidates) if (start ? j.state.canStart() : j.state.canPause()) result.add(j);
        return result;
    }

    final String id, name;
    final long created;
    volatile MediaItem item;
    volatile State state;
    volatile String uri = "", error = "";
    volatile long done, total, speed, completed;
    boolean allowCellular;

    Job(MediaItem item, boolean start) {
        id = UUID.randomUUID().toString();
        created = System.currentTimeMillis();
        this.item = item;
        state = start ? State.QUEUED : State.PAUSED;
        String stamp =
                new SimpleDateFormat("yyyyMMdd_HHmmss", Locale.ROOT).format(new Date(created));
        name =
                "twitter_"
                        + item.post
                        + "_"
                        + (item.video ? "v" : "p")
                        + item.index
                        + "_"
                        + item.quality
                        + "_"
                        + stamp
                        + "."
                        + item.ext();
    }

    Job(JSONObject j) throws JSONException {
        id = j.getString("id");
        created = j.getLong("created");
        completed = j.optLong("completed");
        item = MediaItem.from(j.getJSONObject("item"));
        name = j.getString("name");
        uri = j.optString("uri");
        error = j.optString("error");
        done = j.optLong("done");
        total = j.optLong("total");
        state = State.valueOf(j.getString("state"));
        if (state == State.RUNNING) state = State.QUEUED;
        if (state == State.SAVING) state = State.SAVE_FAILED;
    }

    JSONObject json() throws JSONException {
        return new JSONObject()
                .put("id", id)
                .put("created", created)
                .put("completed", completed)
                .put("name", name)
                .put("item", item.json())
                .put("state", state.name())
                .put("uri", uri)
                .put("error", error)
                .put("done", done)
                .put("total", total);
    }

    static String bytes(long n) {
        if (n < 1024) return n + " B";
        if (n < 1048576) return String.format(Locale.ROOT, "%.1f KB", n / 1024d);
        if (n < 1073741824) return String.format(Locale.ROOT, "%.2f MB", n / 1048576d);
        return String.format(Locale.ROOT, "%.2f GB", n / 1073741824d);
    }

    int percent() {
        return total <= 0 ? 0 : (int) Math.min(100, done * 100.0 / total);
    }
}
