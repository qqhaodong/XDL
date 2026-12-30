package com.personal.xdl;

import static org.junit.Assert.*;

import java.nio.charset.StandardCharsets;
import java.io.*;
import java.net.*;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import org.junit.*;

public class RangeTransferTest {
    private static final int MIB = 1024 * 1024;
    private final byte[] media = new byte[9 * MIB + 37];
    private final ExecutorService serverPool = Executors.newCachedThreadPool();
    private final ExecutorService requests = Executors.newFixedThreadPool(RangeTransfer.MAX_REQUESTS);
    private final ExecutorService workers = Executors.newFixedThreadPool(RangeTransfer.MAX_TASKS);
    private final AtomicInteger active = new AtomicInteger(), peak = new AtomicInteger();
    private final AtomicInteger heads = new AtomicInteger(), gets = new AtomicInteger();
    private final CountDownLatch saturated = new CountDownLatch(32);
    private ServerSocket server;
    private String base;
    private File file;

    @Before
    public void start() throws Exception {
        new Random(42).nextBytes(media);
        file = File.createTempFile("xdl", ".part");
        server = new ServerSocket(0, 64, InetAddress.getByName("127.0.0.1"));
        serverPool.execute(() -> {
            while (!server.isClosed()) {
                try {
                    Socket socket = server.accept();
                    serverPool.execute(() -> serve(socket));
                } catch (IOException e) { return; }
            }
        });
        base = "http://127.0.0.1:" + server.getLocalPort();
    }

    @After
    public void stop() throws IOException {
        server.close();
        serverPool.shutdownNow();
        requests.shutdownNow();
        workers.shutdownNow();
        file.delete();
    }

    private void serve(Socket socket) {
        try (Socket client = socket) {
            BufferedReader input = new BufferedReader(new InputStreamReader(client.getInputStream(), StandardCharsets.US_ASCII));
            OutputStream output = client.getOutputStream();
            String line = input.readLine();
            if (line == null) return;
            String path = line.split(" ")[1];
            boolean head = line.startsWith("HEAD ");
            String range = null;
            while ((line = input.readLine()) != null && !line.isEmpty()) {
                if (line.startsWith("Range: ")) range = line.substring(7);
            }
            String ok = "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: " + media.length + "\r\n\r\n";
            if (head) {
                heads.incrementAndGet();
                if (path.equals("/nohead")) output.write("HTTP/1.1 405 Not Allowed\r\nConnection: close\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
                else output.write(ok.getBytes(StandardCharsets.US_ASCII));
                return;
            }
            gets.incrementAndGet();
            if (range == null || path.equals("/ignore")) {
                output.write(ok.getBytes(StandardCharsets.US_ASCII));
                output.write(media);
                return;
            }
            String[] parts = range.substring(6).split("-");
            int start = Integer.parseInt(parts[0]);
            int end = Math.min(media.length - 1, Integer.parseInt(parts[1]));
            if (start > 0 && path.equals("/saturate")) {
                peak.accumulateAndGet(active.incrementAndGet(), Math::max);
                saturated.countDown();
                try { saturated.await(5, TimeUnit.SECONDS); }
                finally { active.decrementAndGet(); }
            }
            if (start == MIB / 4) Thread.sleep(90); // Force out-of-order completion.
            int reportedStart = path.equals("/wrong") && start > 0 ? 0 : start;
            String headers = "HTTP/1.1 206 Partial Content\r\nConnection: close\r\nContent-Range: bytes "
                    + reportedStart + "-" + end + "/" + media.length + "\r\nContent-Length: " + (end - start + 1) + "\r\n\r\n";
            output.write(headers.getBytes(StandardCharsets.US_ASCII));
            output.write(media, start, end - start + 1);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (IOException ignored) { // Client cancelled a request.
        }
    }

    private void transfer(String path, File target, int choice) throws Exception {
        new RangeTransfer(requests, new URL(base + path), target, choice, () -> true,
                (done, total) -> assertTrue(done <= total)).run();
        assertArrayEquals(media, Files.readAllBytes(target.toPath()));
    }

    @Test
    public void defaultsAndBoundaries() {
        assertEquals(5, RangeTransfer.MAX_TASKS);
        assertEquals(32, RangeTransfer.MAX_REQUESTS);
        assertEquals(1, RangeTransfer.width(8, -1));
        assertEquals(1, RangeTransfer.width(0, 2 * MIB - 1));
        assertEquals(2, RangeTransfer.width(0, 2 * MIB));
        assertEquals(4, RangeTransfer.width(0, 10 * MIB));
        assertEquals(8, RangeTransfer.width(0, 50 * MIB));
        assertEquals(1, RangeTransfer.width(1, 100 * MIB));
    }

    @Test
    public void metadataDoesNotStartTransfer() throws Exception {
        assertEquals(media.length, RangeTransfer.probeSize(new URL(base + "/head")));
        assertEquals(0, gets.get());
        assertEquals(media.length, RangeTransfer.probeSize(new URL(base + "/nohead")));
        assertEquals(2, heads.get());
        assertEquals(1, gets.get());
        assertEquals(0, file.length());
    }

    @Test
    public void fiveJobsShareThirtyTwoSlots() throws Exception {
        List<Future<Void>> jobs = new ArrayList<>();
        for (int i = 0; i < 5; i++) {
            jobs.add(workers.submit(() -> {
                File target = File.createTempFile("xdl", ".part");
                try { transfer("/saturate", target, 8); }
                finally { target.delete(); }
                return null;
            }));
        }
        for (Future<Void> job : jobs) job.get(20, TimeUnit.SECONDS);
        assertEquals(32, peak.get());
    }

    @Test
    public void pauseThenResumeOnlyContiguousBytes() throws Exception {
        AtomicBoolean running = new AtomicBoolean(true);
        try {
            new RangeTransfer(requests, new URL(base + "/range"), file, 8, running::get,
                    (done, total) -> { if (done > MIB) running.set(false); }).run();
            fail("expected pause");
        } catch (InterruptedIOException expected) {}
        assertTrue(file.length() > 0 && file.length() < media.length);
        assertArrayEquals(Arrays.copyOf(media, (int) file.length()), Files.readAllBytes(file.toPath()));
        transfer("/range", file, 4);
    }

    @Test
    public void ignoredOrMisalignedRangeStartsOver() throws Exception {
        Files.write(file.toPath(), new byte[1711]);
        transfer("/ignore", file, 8);
        Files.write(file.toPath(), new byte[0]);
        transfer("/wrong", file, 4);
    }
}
