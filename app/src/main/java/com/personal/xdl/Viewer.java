package com.personal.xdl;

import static com.personal.xdl.Ui.*;

import android.graphics.Color;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.view.*;
import android.view.accessibility.AccessibilityManager;
import android.widget.*;

import org.videolan.libvlc.*;
import org.videolan.libvlc.util.VLCVideoLayout;

import java.io.*;
import java.text.NumberFormat;
import java.util.*;

final class Viewer {
    private final MainActivity a;
    private final FrameLayout root;
    private final LinearLayout top, bottom;
    private final TextView title, play, time, rate, mute, quality;
    private final ImageView image;
    private final View touch;
    private final SeekBar seek;
    private final List<MediaItem> items;
    private final List<List<MediaItem>> choices;
    private final List<Job> local;
    private final boolean video;
    private final float[] rates = {1f, 1.25f, 1.5f, 2f, 0.75f};
    private LibVLC vlc;
    private MediaPlayer player;
    private ParcelFileDescriptor fd;
    private int index, rateIndex;
    private boolean visible = true, drag, muted, claimed, closed;
    private float zoom = 1f;
    private long resumeAt;
    private final Runnable hide = this::hideIfIdle;
    private final Runnable tick =
            new Runnable() {
                @Override
                public void run() {
                    if (closed || player == null) return;
                    long pos = Math.max(0, player.getTime()),
                            length = Math.max(0, player.getLength());
                    if (!drag && length > 0) seek.setProgress((int) (pos * 1000 / length));
                    time.setText(
                            a.getString(
                                    R.string.playback_time,
                                    pos / 60000,
                                    pos / 1000 % 60,
                                    length / 60000,
                                    length / 1000 % 60));
                    play.setText(player.isPlaying() ? "暂停" : "播放");
                    root.postDelayed(this, 500);
                }
            };

    Viewer(
            MainActivity a,
            List<MediaItem> items,
            int index,
            List<List<MediaItem>> choices,
            List<Job> local) {
        this.a = a;
        this.items = items;
        this.index = index;
        this.choices = choices;
        this.local = local;
        video = items.get(index).video;
        root = new FrameLayout(a);
        root.setBackgroundColor(Color.BLACK);
        a.canvas.addView(root, MATCH, MATCH);
        image = new ImageView(a);
        image.setScaleType(ImageView.ScaleType.FIT_CENTER);
        if (video) {
            VLCVideoLayout surface = new VLCVideoLayout(a);
            root.addView(surface, MATCH, MATCH);
            vlc =
                    new LibVLC(
                            a,
                            new ArrayList<>(
                                    Arrays.asList(
                                            "--no-video-title-show", "--network-caching=1300")));
            player = new MediaPlayer(vlc);
            player.attachViews(surface, null, false, false);
        } else root.addView(image, MATCH, MATCH);
        touch = new View(a);
        root.addView(touch, MATCH, MATCH);
        gestures(touch);
        top = row(a);
        top.setBackgroundColor(0x99000000);
        pad(top, 10, 8);
        root.addView(top, frame(MATCH, WRAP, Gravity.TOP));
        ImageView back = icon(a, R.drawable.ic_back, WHITE);
        clickable(back, 0x66000000, 22, a.media::close);
        back.setContentDescription("返回");
        pad(back, 10, 10);
        top.addView(back, dp(a, 42), dp(a, 42));
        title = text(a, "", 15, WHITE, true);
        title.setGravity(Gravity.CENTER);
        top.addView(title, wide());
        if (local == null)
            top.addView(
                    action(
                            a,
                            "↓ 下载",
                            WHITE,
                            BLUE,
                            () -> {
                                a.media.enqueue(
                                        Collections.singletonList(items.get(this.index)), true);
                                controls(true);
                            }));

        bottom = col(a);
        bottom.setBackgroundColor(0xa0000000);
        pad(bottom, 12, 10);
        root.addView(bottom, frame(MATCH, WRAP, Gravity.BOTTOM));
        LinearLayout progress = row(a);
        time = text(a, a.getString(R.string.playback_time, 0, 0, 0, 0), 12, WHITE, false);
        seek = new SeekBar(a);
        seek.setMax(1000);
        seek.setOnSeekBarChangeListener(
                new SeekBar.OnSeekBarChangeListener() {
                    @Override
                    public void onStartTrackingTouch(SeekBar b) {
                        drag = true;
                    }

                    @Override
                    public void onProgressChanged(SeekBar b, int p, boolean user) {}

                    @Override
                    public void onStopTrackingTouch(SeekBar b) {
                        drag = false;
                        if (player != null && player.getLength() > 0)
                            player.setTime(player.getLength() * b.getProgress() / 1000);
                        controls(true);
                    }
                });
        progress.addView(seek, wide());
        progress.addView(time);
        if (video) bottom.addView(progress, MATCH, dp(a, 44));
        LinearLayout tools = row(a);
        play =
                button(
                        "播放",
                        () -> {
                            if (player.isPlaying()) player.pause();
                            else player.play();
                        });
        rate = button(rateLabel(), this::nextRate);
        mute = button("静音", this::toggleMute);
        quality = button("画质", this::chooseQuality);
        if (video) {
            tools.addView(play, wide());
            tools.addView(rate, wide());
            tools.addView(mute, wide());
            if (local == null) tools.addView(quality, new LinearLayout.LayoutParams(0, WRAP, 1.4f));
            tools.addView(button("旋转", a::rotateVideo), wide());
            bottom.addView(tools, MATCH, dp(a, 44));
            player.setEventListener(
                    event -> {
                        if (closed) return;
                        if (event.type == MediaPlayer.Event.Playing) {
                            if (resumeAt > 0) {
                                player.setTime(resumeAt);
                                resumeAt = 0;
                            }
                            player.setRate(rates[rateIndex]);
                            player.setVolume(muted ? 0 : 100);
                            controls(true);
                        } else if (event.type == MediaPlayer.Event.EndReached) {
                            resumeAt = 0;
                            if (local != null)
                                a.prefs.edit().remove("pos." + local.get(this.index).id).apply();
                            controls(true);
                        } else if (event.type == MediaPlayer.Event.EncounteredError) {
                            a.toast("视频播放失败，请重试");
                            controls(true);
                        }
                    });
        }
        if (items.size() > 1) {
            LinearLayout nav = row(a);
            nav.addView(button("上一项", () -> move(-1)), wide());
            nav.addView(button("下一项", () -> move(1)), wide());
            bottom.addView(nav);
        }
        show(0);
        if (video) tick.run();
    }

    private TextView button(String s, Runnable action) {
        TextView btn =
                action(
                        a,
                        s,
                        WHITE,
                        0,
                        () -> {
                            action.run();
                            controls(true);
                        });
        pad(btn, 0, 4);
        btn.setTextSize(13);
        return btn;
    }

    private void show(long at) {
        MediaItem item = items.get(index);
        title.setText(
                a.getString(
                        video ? R.string.video_position : R.string.image_position,
                        index + 1,
                        items.size()));
        String url = local == null ? item.url : local.get(index).uri;
        if (!video) {
            resetZoom();
            image.setImageDrawable(null);
            a.media.image(image, url, false);
            return;
        }
        player.stop();
        closeFd();
        resumeAt = local == null ? at : a.prefs.getLong("pos." + local.get(index).id, 0L);
        quality.setText(a.getString(R.string.video_quality, Resolver.height(item)));
        try {
            Media m;
            if (local != null) {
                fd = a.getContentResolver().openFileDescriptor(Uri.parse(url), "r");
                if (fd == null) throw new IOException();
                m = new Media(vlc, fd.getFileDescriptor());
            } else m = new Media(vlc, Uri.parse(url));
            m.setHWDecoderEnabled(true, false);
            player.setMedia(m);
            m.release();
            player.play();
        } catch (IOException | RuntimeException e) {
            a.toast("文件无法打开，请检查原文件是否还在");
        }
    }

    private void chooseQuality() {
        if (items.get(index).index > choices.size()) return;
        List<MediaItem> group = choices.get(items.get(index).index - 1);
        String[] labels = new String[group.size()];
        for (int i = 0; i < labels.length; i++) labels[i] = group.get(i).quality;
        new android.app.AlertDialog.Builder(a)
                .setTitle("选择清晰度")
                .setItems(
                        labels,
                        (d, i) -> {
                            if (closed) return;
                            items.set(index, group.get(i));
                            show(player.getTime());
                        })
                .show();
    }

    private void nextRate() {
        rateIndex = (rateIndex + 1) % rates.length;
        player.setRate(rates[rateIndex]);
        rate.setText(rateLabel());
    }

    private void toggleMute() {
        muted = !muted;
        player.setVolume(muted ? 0 : 100);
        mute.setText(muted ? "开声音" : "静音");
    }

    private void move(int step) {
        if (index + step < 0 || index + step >= items.size()) return;
        savePosition();
        index += step;
        show(0);
    }

    private String rateLabel() {
        Locale locale = a.getResources().getConfiguration().getLocales().get(0);
        return a.getString(
                R.string.playback_rate, NumberFormat.getInstance(locale).format(rates[rateIndex]));
    }

    private void hideIfIdle() {
        if (player != null
                && player.isPlaying()
                && !drag
                && !a.getSystemService(AccessibilityManager.class).isTouchExplorationEnabled()) {
            controls(false);
        }
    }

    private void controls(boolean show) {
        visible = show;
        touch.setContentDescription(
                a.getString(show ? R.string.hide_controls : R.string.show_controls));
        top.setVisibility(show ? View.VISIBLE : View.GONE);
        bottom.setVisibility(show && (video || items.size() > 1) ? View.VISIBLE : View.GONE);
        root.removeCallbacks(hide);
        if (show && video) root.postDelayed(hide, 3500);
    }

    private void resetZoom() {
        zoom = 1;
        image.setScaleX(1);
        image.setScaleY(1);
        image.setTranslationX(0);
        image.setTranslationY(0);
    }

    private void gestures(View layer) {
        layer.setFocusable(true);
        layer.setContentDescription(a.getString(R.string.hide_controls));
        layer.setOnClickListener(
                v -> {
                    if (!closed) controls(!visible);
                });
        ScaleGestureDetector scale =
                new ScaleGestureDetector(
                        a,
                        new ScaleGestureDetector.SimpleOnScaleGestureListener() {
                            @Override
                            public boolean onScale(ScaleGestureDetector d) {
                                if (video) return false;
                                zoom = Math.max(1, Math.min(5, zoom * d.getScaleFactor()));
                                image.setScaleX(zoom);
                                image.setScaleY(zoom);
                                if (zoom == 1) resetZoom();
                                return true;
                            }
                        });
        GestureDetector taps =
                new GestureDetector(
                        a,
                        new GestureDetector.SimpleOnGestureListener() {
                            @Override
                            public boolean onDown(android.view.MotionEvent e) {
                                return true;
                            }

                            @Override
                            public boolean onSingleTapConfirmed(MotionEvent e) {
                                if (!claimed && !closed) layer.performClick();
                                return true;
                            }

                            @Override
                            public boolean onDoubleTap(MotionEvent e) {
                                if (claimed || closed) return true;
                                if (video) {
                                    long offset = e.getX() < layer.getWidth() / 2f ? -10000 : 10000;
                                    player.setTime(
                                            Math.max(
                                                    0,
                                                    Math.min(
                                                            player.getLength(),
                                                            player.getTime() + offset)));
                                    controls(true);
                                } else if (zoom > 1) resetZoom();
                                else {
                                    zoom = 2.5f;
                                    image.setScaleX(zoom);
                                    image.setScaleY(zoom);
                                }
                                return true;
                            }

                            @Override
                            public boolean onScroll(
                                    MotionEvent e1, MotionEvent e2, float dx, float dy) {
                                if (!video && zoom > 1 && !scale.isInProgress()) {
                                    image.setTranslationX(image.getTranslationX() - dx);
                                    image.setTranslationY(image.getTranslationY() - dy);
                                }
                                return true;
                            }

                            @Override
                            public boolean onFling(
                                    MotionEvent from, MotionEvent to, float vx, float vy) {
                                if (closed
                                        || from == null
                                        || zoom > 1
                                        || Math.abs(vx) < Math.abs(vy)) return false;
                                float dx = to.getX() - from.getX();
                                if (dx > dp(a, 80) && from.getX() < dp(a, 30))
                                    return a.media.close();
                                if (Math.abs(dx) > dp(a, 70)) move(dx < 0 ? 1 : -1);
                                return true;
                            }
                        });
        layer.setOnTouchListener(
                (v, e) -> {
                    if (e.getActionMasked() == MotionEvent.ACTION_DOWN) {
                        if (!visible) {
                            // Claim the whole tap sequence so waking controls never seeks.
                            claimed = true;
                            v.performClick();
                        }
                        if (claimed) {
                            v.removeCallbacks(releaseClaim);
                            v.postDelayed(
                                    releaseClaim, ViewConfiguration.getDoubleTapTimeout() + 60);
                        }
                    }
                    if (!video) scale.onTouchEvent(e);
                    taps.onTouchEvent(e);
                    return true;
                });
    }

    private final Runnable releaseClaim = () -> claimed = false;

    private void savePosition() {
        if (player == null || local == null) return;
        long t = player.getTime();
        if (t > 0)
            a.prefs
                    .edit()
                    .putLong("pos." + local.get(index).id, player.getLength() - t > 2000 ? t : 0)
                    .apply();
    }

    private void closeFd() {
        if (fd != null)
            try {
                fd.close();
            } catch (IOException ignored) {
            }
        fd = null;
    }

    void pause() {
        if (player != null && player.isPlaying()) {
            savePosition();
            player.pause();
        }
    }

    void dispose() {
        closed = true;
        root.removeCallbacks(hide);
        root.removeCallbacks(tick);
        touch.removeCallbacks(releaseClaim);
        if (video) {
            savePosition();
            player.setEventListener(null);
            player.stop();
            player.detachViews();
            player.release();
            vlc.release();
            closeFd();
        }
        a.canvas.removeView(root);
        if (video) a.restoreBrowsingOrientation();
    }
}
