package com.personal.xdl;

import static org.junit.Assert.*;

import org.jsoup.Jsoup;
import org.junit.Test;

import java.io.InputStream;
import java.util.List;

public class CoreTest {
    @Test
    public void startAndPauseAreDisjoint() {
        for (Job.State state : Job.State.values()) {
            assertEquals(state == Job.State.PAUSED || state == Job.State.FAILED, state.canStart());
            assertEquals(state == Job.State.QUEUED || state == Job.State.RUNNING, state.canPause());
        }
    }

    @Test
    public void mixedQueueKeepsProgressAndSkipsCompletedWifiAndSavingJobs() throws Exception {
        MediaItem item =
                new MediaItem(
                        "123",
                        1,
                        "orig",
                        "https://pbs.twimg.com/media/a?format=png&name=orig",
                        "",
                        false,
                        false);
        java.util.EnumMap<Job.State, Job> jobs = new java.util.EnumMap<>(Job.State.class);
        for (Job.State state : Job.State.values()) {
            Job job = new Job(item, false);
            job.done = 1024;
            job.state = state;
            jobs.put(state, job);
        }
        List<Job> moved = Job.actionable(jobs.values(), false);
        assertEquals(List.of(jobs.get(Job.State.QUEUED), jobs.get(Job.State.RUNNING)), moved);
        for (Job job : moved) job.state = Job.State.PAUSED;
        assertTrue(Job.actionable(jobs.values(), false).isEmpty());
        assertEquals(
                List.of(
                        jobs.get(Job.State.QUEUED),
                        jobs.get(Job.State.RUNNING),
                        jobs.get(Job.State.PAUSED),
                        jobs.get(Job.State.FAILED)),
                Job.actionable(jobs.values(), true));
        for (Job job : moved) {
            Job restored = new Job(job.json());
            assertEquals(Job.State.PAUSED, restored.state);
            assertEquals(1024, restored.done);
        }
    }

    @Test
    public void completedFileAndPartialProgressSurviveRestart() throws Exception {
        MediaItem item =
                new MediaItem(
                        "123",
                        1,
                        "orig",
                        "https://pbs.twimg.com/media/one?format=png&name=orig",
                        "",
                        false,
                        false);
        Job first = new Job(item, false);
        first.done = 1024;
        first.total = 4096;
        first.state = Job.State.RUNNING;
        Job restored = new Job(first.json());
        assertEquals(Job.State.QUEUED, restored.state);
        assertEquals(25, restored.percent());
        first.state = Job.State.DONE;
        first.uri = "content://media/images/1";
        Job copy = new Job(first.json());
        assertEquals(first.uri, copy.uri);
        assertEquals(item.key(), copy.item.key());
        assertNotEquals(first.id, new Job(item, true).id);
    }

    @Test
    public void imageFormatAndIdentity() {
        MediaItem a =
                new MediaItem(
                        "123",
                        1,
                        "orig",
                        "https://pbs.twimg.com/media/a?format=png&name=orig",
                        "",
                        false,
                        false);
        MediaItem b =
                new MediaItem(
                        "123",
                        1,
                        "orig",
                        "https://pbs.twimg.com/media/b?format=png&name=orig",
                        "",
                        false,
                        false);
        assertTrue(a.valid());
        assertEquals("png", a.ext());
        assertNotEquals(a.key(), b.key());
    }

    @Test
    public void videoVariantsRespectPortraitQualityAndDeduplicate() throws Exception {
        try (InputStream html = getClass().getResourceAsStream("/two_videos_result.html")) {
            List<List<MediaItem>> groups =
                    Resolver.parse("123", Jsoup.parse(html, "UTF-8", ""), false);
            assertEquals(2, groups.size());
            assertEquals(2, groups.get(0).size());
            assertEquals("1920x1080", Resolver.choose(groups.get(0), "best").quality);
            assertEquals("720x1280", Resolver.choose(groups.get(1), "720p").quality);
            assertEquals(2, Resolver.choose(groups.get(1), "best").index);
            assertNotEquals(groups.get(1).get(0).key(), groups.get(1).get(1).key());
        }
    }

    @Test
    public void sizeAndProgressAreStable() {
        assertEquals("1.00 MB", Job.bytes(1048576));
        assertEquals("0 B", Job.bytes(0));
    }
}
