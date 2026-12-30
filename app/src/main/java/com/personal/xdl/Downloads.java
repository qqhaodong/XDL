package com.personal.xdl;

import static com.personal.xdl.Job.State.*;

import android.app.Application;
import android.content.*;
import android.net.*;
import android.os.*;
import android.provider.MediaStore;
import android.widget.Toast;

import org.json.*;

import java.io.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;

/**
 * Queue transitions and scheduling are confined to the main thread. Workers own their part files.
 */
final class Downloads {
    static Downloads get(Context context) {
        return ((XdlApplication) context.getApplicationContext()).downloads();
    }

    final SharedPreferences settings;
    final Resolver resolver = new Resolver();
    final Handler main = new Handler(Looper.getMainLooper());
    private final Application app;
    private final ConnectivityManager network;
    private final LinkedList<Job> jobs = new LinkedList<>();
    private final Set<Job> workers = new HashSet<>();
    private final ExecutorService pool = Executors.newFixedThreadPool(RangeTransfer.MAX_TASKS);
    // Every media request, including probes and full-body fallbacks, shares this FIFO pool.
    private final ExecutorService requests = Executors.newFixedThreadPool(RangeTransfer.MAX_REQUESTS);
    private final Map<Job, RangeTransfer> transfers = new ConcurrentHashMap<>();
    private final Set<Job> probed = new HashSet<>();
    private int probing;
    private final SharedPreferences history;
    private boolean foreground;
    private final Set<Runnable> listeners = new LinkedHashSet<>();

    Downloads(Application app) {
        this.app = app;
        settings = app.getSharedPreferences("settings", 0);
        history = app.getSharedPreferences("transfers", 0);
        network = app.getSystemService(ConnectivityManager.class);
        for (Object raw : history.getAll().values()) {
            try {
                Job j = new Job(new JSONObject(raw.toString()));
                if (!j.item.valid()) continue;
                if (j.state != DONE) j.done = part(j).length();
                jobs.add(j);
            } catch (JSONException | IllegalArgumentException ignored) {
            }
        }
        jobs.sort(Comparator.comparingLong((Job j) -> j.created).reversed());
        network.registerDefaultNetworkCallback(
                new ConnectivityManager.NetworkCallback() {
                    @Override
                    public void onCapabilitiesChanged(Network n, NetworkCapabilities c) {
                        main.post(Downloads.this::networkChanged);
                    }

                    @Override
                    public void onLost(Network n) {
                        main.post(Downloads.this::networkChanged);
                    }
                });
        main.post(this::networkChanged);
    }

    List<Job> list(boolean completed) {
        List<Job> rows = new ArrayList<>();
        for (Job j : jobs) if ((j.state == DONE) == completed) rows.add(j);
        if (completed) rows.sort(Comparator.comparingLong((Job j) -> j.completed).reversed());
        return rows;
    }

    Job find(MediaItem item, boolean completed) {
        for (Job j : jobs)
            if ((j.state == DONE) == completed && j.item.key().equals(item.key())) return j;
        return null;
    }

    boolean wifi() {
        NetworkCapabilities nc = network.getNetworkCapabilities(network.getActiveNetwork());
        return nc != null && nc.hasTransport(NetworkCapabilities.TRANSPORT_WIFI);
    }

    boolean needsWifi() {
        return settings.getBoolean("wifi", false) && !wifi();
    }

    void networkChanged() {
        boolean restrict = needsWifi();
        for (Job j : jobs) {
            if (restrict && j.state.canPause() && !j.allowCellular) update(j, WIFI);
            else if (j.state == WIFI && !restrict) update(j, QUEUED);
        }
        schedule();
    }

    void add(List<MediaItem> items, boolean start, boolean allowCellular) {
        for (MediaItem m : items) {
            if (!m.valid() || find(m, false) != null) continue;
            Job j = new Job(m, start);
            j.allowCellular = allowCellular;
            jobs.addFirst(j);
            save(j);
        }
        schedule();
    }

    void pause(List<Job> selected) {
        for (Job j : selected) if (j.state.canPause()) update(j, PAUSED);
        schedule();
    }

    void resume(List<Job> selected, boolean allowCellular) {
        for (Job j : selected) {
            if (!jobs.contains(j) || (!j.state.canStart() && j.state != WIFI)) continue;
            j.allowCellular = allowCellular;
            j.error = "";
            update(j, QUEUED);
        }
        schedule();
    }

    void retrySave(Job j) {
        if (j.state != SAVE_FAILED || workers.contains(j)) return;
        if (!part(j).isFile()) {
            j.error = "临时文件已清理，请重试下载";
            update(j, FAILED);
            changed();
            return;
        }
        update(j, SAVING);
        startWorker(j, true);
        schedule();
    }

    void delete(List<Job> selection, boolean originals) {
        for (Job j : selection) {
            if (j.state == SAVING) continue;
            if (originals && !j.uri.isEmpty()) {
                try {
                    app.getContentResolver().delete(Uri.parse(j.uri), null, null);
                } catch (RuntimeException e) {
                    toast("没有删除原文件的权限，已保留记录");
                    continue;
                }
            }
            j.state = PAUSED;
            stopTransfer(j);
            jobs.remove(j);
            probed.remove(j);
            history.edit().remove(j.id).apply();
            if (!workers.contains(j)) part(j).delete();
        }
        schedule();
    }

    private void save(Job j) {
        try {
            history.edit().putString(j.id, j.json().toString()).apply();
        } catch (JSONException e) {
            toast("无法保存下载记录");
        }
    }

    private void stopTransfer(Job job) {
        RangeTransfer transfer = transfers.get(job);
        if (transfer != null) transfer.requestCancel();
    }

    private void update(Job j, Job.State state) {
        j.state = state;
        if (state != RUNNING) {
            stopTransfer(j);
            j.speed = 0;
        }
        save(j);
    }

    void addListener(Runnable listener) {
        listeners.add(listener);
    }

    void removeListener(Runnable listener) {
        listeners.remove(listener);
    }

    private void changed() {
        for (Runnable listener : listeners) listener.run();
    }

    private void toast(String message) {
        Toast.makeText(app, message, Toast.LENGTH_SHORT).show();
    }

    private File part(Job j) {
        return new File(app.getFilesDir(), j.id + ".part");
    }

    private boolean needsSize(Job job) {
        return (job.state == PAUSED || job.state == QUEUED) && job.done == 0 && job.total <= 0;
    }

    private void probeSizes() {
        if (probing >= 2 || needsWifi() || network.getActiveNetwork() == null) return;
        for (Job j : jobs) {
            if (probing >= 2) break;
            if (!needsSize(j) || !probed.add(j)) continue;
            probing++;
            MediaItem item = j.item;
            requests.execute(() -> {
                long size = 0;
                if (needsSize(j) && !needsWifi()) {
                    try {
                        size = RangeTransfer.probeSize(new URL(item.url));
                    } catch (MalformedURLException ignored) {}
                }
                long total = size;
                main.post(() -> {
                    probing--;
                    if (total > 0 && jobs.contains(j) && j.item == item && needsSize(j)) {
                        j.total = total;
                        save(j);
                        changed();
                    }
                    probeSizes();
                });
            });
        }
    }

    private void schedule() {
        boolean restrict = needsWifi();
        int max = Math.max(1, Math.min(RangeTransfer.MAX_TASKS, settings.getInt("concurrency", 2)));
        Iterator<Job> it = jobs.descendingIterator();
        while (it.hasNext() && workers.size() < max) {
            Job j = it.next();
            if (j.state != QUEUED || workers.contains(j)) continue;
            if (restrict && !j.allowCellular) {
                update(j, WIFI);
                continue;
            }
            if (network.getActiveNetwork() == null) break;
            update(j, RUNNING);
            startWorker(j, false);
        }
        probeSizes();
        if (foreground != !workers.isEmpty()) {
            Intent service = new Intent(app, TransferService.class);
            try {
                if (workers.isEmpty()) app.stopService(service);
                else app.startForegroundService(service);
                foreground = !workers.isEmpty();
            } catch (IllegalStateException e) {
                foreground = false;
            }
        }
        changed();
    }

    private void startWorker(Job job, boolean exportOnly) {
        workers.add(job);
        pool.execute(
                () -> {
                    if (exportOnly) {
                        export(job);
                        return;
                    }
                    String error = "";
                    for (int attempt = 0; attempt < 3 && job.state == RUNNING; attempt++) {
                        try {
                            if (attempt > 0) Thread.sleep(attempt == 1 ? 2000 : 5000);
                            if (job.state != RUNNING) break;
                            transfer(job);
                            main.post(
                                    () -> {
                                        if (job.state != RUNNING) {
                                            finish(job);
                                            return;
                                        }
                                        update(job, SAVING);
                                        changed();
                                        pool.execute(() -> export(job));
                                    });
                            return;
                        } catch (InterruptedException e) {
                            Thread.currentThread().interrupt();
                            break;
                        } catch (Exception e) {
                            error = e.getMessage();
                        }
                    }
                    final String reason = error;
                    main.post(
                            () -> {
                                if (job.state == RUNNING) {
                                    job.error =
                                            reason == null || reason.isEmpty()
                                                    ? "下载中断，请重试"
                                                    : reason;
                                    update(job, FAILED);
                                }
                                finish(job);
                            });
                });
    }

    private void finish(Job j) {
        workers.remove(j);
        if (!jobs.contains(j)) part(j).delete();
        schedule();
    }

    private void transfer(Job j) throws IOException, InterruptedException {
        File file = part(j);
        RangeTransfer transfer =
                new RangeTransfer(
                        requests, new URL(j.item.url), file, settings.getInt("downloadThreads", 0),
                        () -> j.state == RUNNING,
                        new RangeTransfer.Progress() {
                            long last = SystemClock.elapsedRealtime(), previous = file.length();

                            @Override
                            public void update(long done, long total) {
                                j.done = done;
                                j.total = total;
                                long now = SystemClock.elapsedRealtime();
                                if (done < previous) previous = 0;
                                if (now - last >= 800 && j.state == RUNNING) {
                                    j.speed = (done - previous) * 1000 / (now - last);
                                    previous = done;
                                    last = now;
                                }
                            }
                        });
        transfers.put(j, transfer);
        try {
            transfer.run();
        } catch (RangeTransfer.HttpError e) {
            if (e.status != 403 || !j.item.video || j.state != RUNNING) throw e;
            MediaItem m = j.item;
            List<List<MediaItem>> videos = resolver.videos(m.post, m.quoted, true);
            if (videos.size() >= m.index) {
                MediaItem refreshed = Resolver.choose(videos.get(m.index - 1), m.quality);
                if (m.key().equals(refreshed.key())) j.item = refreshed;
            }
            throw new IOException("视频地址已过期");
        } finally {
            transfers.remove(j);
        }
    }

    private void export(Job j) {
        ContentResolver store = app.getContentResolver();
        File file = part(j);
        Uri dest = null;
        try {
            boolean video = j.item.video;
            ContentValues cv = new ContentValues();
            cv.put(MediaStore.MediaColumns.DISPLAY_NAME, j.name);
            String ext = j.item.ext();
            cv.put(
                    MediaStore.MediaColumns.MIME_TYPE,
                    video ? "video/mp4" : "image/" + ("jpg".equals(ext) ? "jpeg" : ext));
            cv.put(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    (video ? Environment.DIRECTORY_MOVIES : Environment.DIRECTORY_PICTURES)
                            + "/x download");
            cv.put(MediaStore.MediaColumns.IS_PENDING, 1);
            dest =
                    store.insert(
                            video
                                    ? MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                                    : MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                            cv);
            if (dest == null) throw new IOException();
            try (InputStream in = new FileInputStream(file);
                    OutputStream out = store.openOutputStream(dest)) {
                if (out == null) throw new IOException();
                byte[] buf = new byte[262144];
                int n;
                while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            }
            cv.clear();
            cv.put(MediaStore.MediaColumns.IS_PENDING, 0);
            if (store.update(dest, cv, null, null) != 1) throw new IOException();
            String target = dest.toString();
            long size = file.length();
            main.post(
                    () -> {
                        j.done = j.total = size;
                        j.uri = target;
                        j.completed = System.currentTimeMillis();
                        j.error = "";
                        update(j, DONE);
                        file.delete();
                        finish(j);
                    });
        } catch (Exception e) {
            if (dest != null)
                try {
                    store.delete(dest, null, null);
                } catch (RuntimeException ignored) {
                }
            main.post(
                    () -> {
                        j.error = "保存失败，已保留下载文件";
                        update(j, SAVE_FAILED);
                        finish(j);
                    });
        }
    }
}
