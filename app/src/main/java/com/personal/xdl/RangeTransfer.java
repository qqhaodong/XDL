package com.personal.xdl;

import java.io.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.BooleanSupplier;
import java.util.regex.*;

/** A rolling window of bounded ranges. Only the contiguous prefix is committed to .part. */
final class RangeTransfer {
    static final int MAX_TASKS = 5, MAX_REQUESTS = 32;
    private static final int MIB = 1024 * 1024, PROBE = MIB / 4;
    private static final Pattern RANGE =
            Pattern.compile("(?i)bytes\\s+(\\d+)-(\\d+)/(\\d+|\\*)");

    static int width(int choice, long total) {
        if (total <= 0) return 1;
        if (choice == 1 || choice == 2 || choice == 4 || choice == 8) return choice;
        if (total < 2 * MIB) return 1;
        if (total < 10 * MIB) return 2;
        return total < 50 * MIB ? 4 : 8;
    }

    /** Metadata only. Never open the body, even if a server ignores the one-byte Range. */
    static long probeSize(URL url) {
        for (boolean head : new boolean[] {true, false}) {
            HttpURLConnection c = null;
            try {
                c = (HttpURLConnection) url.openConnection();
                c.setInstanceFollowRedirects(false);
                c.setRequestProperty("Accept-Encoding", "identity");
                c.setConnectTimeout(6000);
                c.setReadTimeout(6000);
                if (head) c.setRequestMethod("HEAD");
                else c.setRequestProperty("Range", "bytes=0-0");
                int status = c.getResponseCode();
                if (c.getContentType() != null && c.getContentType().contains("text/html")) continue;
                if (status == 200 && c.getContentLengthLong() > 0) return c.getContentLengthLong();
                String header = c.getHeaderField("Content-Range");
                if (status == 206 && header != null) {
                    Matcher m = RANGE.matcher(header.trim());
                    if (m.matches() && "0".equals(m.group(1)) && !"*".equals(m.group(3))) {
                        long total = Long.parseLong(m.group(3));
                        if (total > Long.parseLong(m.group(2))) return total;
                    }
                }
            } catch (IOException | NumberFormatException ignored) {
                // Optional lookup. A later download can still establish the length.
            } finally {
                if (c != null) c.disconnect();
            }
        }
        return 0;
    }

    interface Progress {
        void update(long done, long total);
    }

    static final class HttpError extends IOException {
        final int status;

        HttpError(int status) {
            super("请求失败 HTTP " + status);
            this.status = status;
        }
    }

    private static final class Restart extends IOException {}

    private static final class Chunk {
        final byte[] data;
        final long total;
        final String validator;

        Chunk(byte[] data, long total, String validator) {
            this.data = data;
            this.total = total;
            this.validator = validator;
        }
    }

    private final ExecutorService requests;
    private final URL url;
    private final File file;
    private final int choice;
    private final BooleanSupplier running;
    private final Progress progress;
    private final Set<HttpURLConnection> connections = ConcurrentHashMap.newKeySet();
    private volatile boolean stopped;

    RangeTransfer(ExecutorService requests, URL url, File file, int choice,
                  BooleanSupplier running, Progress progress) {
        this.requests = requests;
        this.url = url;
        this.file = file;
        this.choice = choice;
        this.running = running;
        this.progress = progress;
    }

    void cancel() {
        stopped = true;
        for (HttpURLConnection c : connections) c.disconnect();
    }

    void requestCancel() {
        stopped = true;
        requests.execute(this::cancel);
    }

    private void checkActive() throws InterruptedIOException {
        if (stopped || !running.getAsBoolean()) throw new InterruptedIOException("已暂停");
    }

    void run() throws IOException, InterruptedException {
        try {
            try {
                download();
            } catch (Restart ignored) {
                // The server changed representation or ignored a later range. Only a full GET is safe.
                checkActive();
                await(requests.submit(() -> fetch(0, -1, 0, null, true)));
            }
        } finally {
            cancel();
        }
    }

    private void download() throws IOException, InterruptedException {
        long offset = file.length();
        long probeEnd = choice == 1 && offset == 0 ? -1 : offset + PROBE - 1;
        Chunk first = await(requests.submit(() -> fetch(offset, probeEnd, 0, null, true)));
        if (first == null) return; // Complete 200 response, or 416 at EOF.
        int limit = width(choice, first.total);
        long done = offset;
        Deque<Future<Chunk>> pending = new ArrayDeque<>();
        try (OutputStream out = new FileOutputStream(file, offset > 0)) {
            Chunk part = first;
            long next = offset + first.data.length;
            long total = first.total;
            while (true) {
                checkActive();
                out.write(part.data);
                done += part.data.length;
                if (part.total > 0) total = part.total;
                progress.update(done, total);
                if (total == done) return;
                while (pending.size() < limit && (total <= 0 || next < total)) {
                    long start = next;
                    long known = total;
                    long end = known > 0 ? Math.min(known - 1, start + MIB - 1) : start + MIB - 1;
                    pending.add(requests.submit(() -> fetchRange(start, end, known, first.validator)));
                    next = end + 1;
                }
                part = await(pending.removeFirst());
                if (part == null) return;
                if (total <= 0) next = done + part.data.length;
            }
        } finally {
            for (Future<Chunk> future : pending) future.cancel(true);
        }
    }

    // Preserve the other completed ranges on a transient socket failure.
    private Chunk fetchRange(long start, long end, long total, String validator)
            throws IOException, InterruptedException {
        try {
            return fetch(start, end, total, validator, false);
        } catch (Restart | HttpError e) {
            throw e;
        } catch (IOException e) {
            checkActive();
            Thread.sleep(250);
            return fetch(start, end, total, validator, false);
        }
    }

    private static Chunk await(Future<Chunk> f) throws IOException, InterruptedException {
        try {
            return f.get();
        } catch (ExecutionException e) {
            Throwable cause = e.getCause();
            if (cause instanceof IOException) throw (IOException) cause;
            throw new IOException(cause);
        }
    }

    private Chunk fetch(long start, long end, long known, String validator, boolean initial) throws IOException {
        checkActive();
        HttpURLConnection c = (HttpURLConnection) url.openConnection();
        connections.add(c);
        try {
            checkActive();
            c.setInstanceFollowRedirects(false);
            c.setRequestProperty("Accept-Encoding", "identity");
            if (end >= 0) c.setRequestProperty("Range", "bytes=" + start + "-" + end);
            if (validator != null) c.setRequestProperty("If-Range", validator);
            c.setConnectTimeout(12000);
            c.setReadTimeout(30000);
            int status = c.getResponseCode();
            String header = c.getHeaderField("Content-Range");
            if (status == 416 && known <= 0 && start > 0 && ("bytes */" + start).equals(header)) {
                progress.update(start, start);
                return null;
            }
            if (end >= 0 && (status == 416 || status == 400)) throw new Restart();
            if (status != 200 && status != 206) throw new HttpError(status);
            if (c.getContentType() != null && c.getContentType().contains("text/html"))
                throw new IOException("未返回媒体文件");
            long length = c.getContentLengthLong();
            if (status == 200) {
                if (!initial) throw new Restart();
                stream(c, length);
                return null;
            }
            Matcher range = RANGE.matcher(header == null ? "" : header.trim());
            if (end < 0) throw new IOException("完整下载返回了分片");
            if (!range.matches() || Long.parseLong(range.group(1)) != start)
                throw new Restart();
            long last = Long.parseLong(range.group(2));
            long total = "*".equals(range.group(3)) ? 0 : Long.parseLong(range.group(3));
            if (last < start || last > end || (total > 0 && last != Math.min(total - 1, end))
                    || (known > 0 && total != known)) throw new Restart();
            String tag = c.getHeaderField("ETag");
            if (tag != null && tag.startsWith("W/")) tag = null;
            if (validator != null && tag != null && !tag.equals(validator)) throw new Restart();
            int size = (int) (last - start + 1);
            if (length >= 0 && length != size) throw new IOException("分片长度不匹配");
            byte[] bytes = new byte[size];
            try (InputStream in = c.getInputStream()) {
                for (int pos = 0; pos < size; ) {
                    checkActive();
                    int n = in.read(bytes, pos, size - pos);
                    if (n < 0) throw new EOFException("分片提前中断");
                    pos += n;
                }
                if (in.read() != -1) throw new IOException("分片长度超出范围");
            }
            return new Chunk(bytes, total, tag);
        } finally {
            connections.remove(c);
            c.disconnect();
        }
    }

    private void stream(HttpURLConnection c, long length) throws IOException {
        checkActive();
        long done = 0;
        try (InputStream in = c.getInputStream();
                OutputStream out = new FileOutputStream(file)) {
            progress.update(0, Math.max(0, length));
            byte[] buf = new byte[131072];
            int n;
            while ((n = in.read(buf)) != -1) {
                checkActive();
                out.write(buf, 0, n);
                done += n;
                progress.update(done, Math.max(0, length));
            }
        }
        if (done == 0 || (length >= 0 && done != length)) throw new IOException("文件不完整，请重试");
    }
}
