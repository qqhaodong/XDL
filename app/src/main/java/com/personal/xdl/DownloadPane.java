package com.personal.xdl;

import static com.personal.xdl.Job.State.*;
import static com.personal.xdl.Ui.*;

import android.app.AlertDialog;
import android.view.*;
import android.widget.*;

import java.text.SimpleDateFormat;
import java.util.*;

final class DownloadPane {
    final LinearLayout page;
    final MainActivity a;
    private final LinearLayout header, segments, foot, empty;
    private final ListView list;
    private final Set<Job> selected = new LinkedHashSet<>();
    private boolean completed, batch;
    private List<Job> rows = Collections.emptyList();
    private final int[] first = {0, 0}, top = {0, 0};

    private final Runnable tick =
            new Runnable() {
                @Override
                public void run() {
                    if (page.getVisibility() == View.VISIBLE && !completed) {
                        for (int i = 0; i < list.getChildCount(); i++) {
                            Object tag = list.getChildAt(i).getTag();
                            if (tag instanceof Card) ((Card) tag).progress();
                        }
                    }
                    page.postDelayed(this, 500);
                }
            };

    DownloadPane(MainActivity a) {
        this.a = a;
        page = col(a);
        page.setBackgroundColor(BG);
        header = row(a);
        pad(header, 14, 0);
        header.setBackgroundColor(WHITE);
        page.addView(header, MATCH, dp(a, 54));
        LinearLayout tabs = col(a);
        tabs.setBackgroundColor(WHITE);
        pad(tabs, 14, 8);
        segments = row(a);
        segments.setBackground(round(a, BG, 11));
        pad(segments, 4, 4);
        tabs.addView(segments, MATCH, dp(a, 42));
        page.addView(tabs);
        line(page);
        empty = col(a);
        empty.setGravity(Gravity.CENTER);
        page.addView(empty, tall());
        list = new ListView(a);
        list.setDivider(null);
        list.setSelector(android.R.color.transparent);
        list.setAdapter(
                new BaseAdapter() {
                    @Override
                    public int getCount() {
                        return rows.size();
                    }

                    @Override
                    public Job getItem(int i) {
                        return rows.get(i);
                    }

                    @Override
                    public long getItemId(int i) {
                        return rows.get(i).id.hashCode();
                    }

                    @Override
                    public View getView(int i, View old, ViewGroup parent) {
                        Job j = getItem(i);
                        if (old != null && old.getTag() instanceof Card) {
                            Card card = (Card) old.getTag();
                            if (card.same(j)) {
                                card.progress();
                                return old;
                            }
                        }
                        return new Card(j).container;
                    }
                });
        page.addView(list, tall());
        foot = row(a);
        foot.setBackgroundColor(WHITE);
        pad(foot, 12, 10);
        page.addView(foot);
        completed = a.prefs.getBoolean("completed", false);
        page.postDelayed(tick, 500);
    }

    void dispose() {
        page.removeCallbacks(tick);
    }

    private void resume(List<Job> jobs) {
        if (jobs.isEmpty()) return;
        a.withWifiCheck(
                allow -> {
                    exitBatch();
                    a.downloads.resume(jobs, allow);
                });
    }

    private void remove(List<Job> jobs) {
        CheckBox originals = new CheckBox(a);
        originals.setText("同时删除相册中的原文件");
        AlertDialog.Builder dialog =
                new AlertDialog.Builder(a)
                        .setTitle("删除 " + jobs.size() + " 项？")
                        .setMessage(completed ? "默认仅删除下载记录，保留已保存的文件。" : "下载任务及临时文件将删除，正在保存的任务会跳过。");
        if (completed) dialog.setView(originals);
        dialog.setNegativeButton("取消", null)
                .setPositiveButton(
                        "删除",
                        (d, b) -> {
                            exitBatch();
                            a.downloads.delete(jobs, originals.isChecked());
                        })
                .show();
    }

    boolean exitBatch() {
        if (!batch) return false;
        batch = false;
        selected.clear();
        render();
        return true;
    }

    void render() {
        List<Job> active = a.downloads.list(false), done = a.downloads.list(true);
        rows = completed ? done : active;
        selected.retainAll(rows);
        if (rows.isEmpty()) batch = false;
        header.removeAllViews();
        segments.removeAllViews();
        foot.removeAllViews();
        foot.setVisibility(batch ? View.VISIBLE : View.GONE);
        if (batch) {
            header.addView(action(a, "取消", BLUE, 0, this::exitBatch));
            TextView selectedTitle = text(a, "已选 " + selected.size() + " 项", 17, INK, true);
            selectedTitle.setGravity(Gravity.CENTER);
            header.addView(selectedTitle, wide());
            boolean all = selected.size() == rows.size();
            header.addView(
                    action(
                            a,
                            all ? "取消全选" : "全选",
                            BLUE,
                            0,
                            () -> {
                                if (all) selected.clear();
                                else selected.addAll(rows);
                                render();
                            }));
            if (!completed) {
                batchButton(
                        "批量暂停",
                        INK,
                        BG,
                        () -> {
                            List<Job> jobs = Job.actionable(selected, false);
                            confirm(
                                    a,
                                    "暂停下载？",
                                    "将暂停所选的 " + jobs.size() + " 项并保留进度。",
                                    "暂停",
                                    () -> {
                                        exitBatch();
                                        a.downloads.pause(jobs);
                                    });
                        });
                batchButton(
                        "批量下载",
                        WHITE,
                        BLUE,
                        () -> {
                            List<Job> jobs = Job.actionable(selected, true);
                            for (Job j : selected) if (j.state == WIFI) jobs.add(j);
                            if (jobs.isEmpty()) {
                                a.toast("所选任务无需下载");
                                return;
                            }
                            confirm(
                                    a,
                                    "批量开始下载",
                                    "本次将开始 " + jobs.size() + " 项下载。",
                                    "确认开始",
                                    () -> resume(jobs));
                        });
            }
            batchButton("批量删除", RED, 0xffffeeee, () -> remove(new ArrayList<>(selected)));
        } else {
            header.addView(text(a, "下载", 22, INK, true), wide());
            if (!rows.isEmpty())
                header.addView(
                        action(
                                a,
                                "管理",
                                BLUE,
                                0,
                                () -> {
                                    batch = true;
                                    render();
                                }));
            if (!completed) {
                List<Job> pausable = Job.actionable(active, false),
                        startable = Job.actionable(active, true);
                TextView pause = action(a, "全部暂停", BLUE, PALE, () -> a.downloads.pause(pausable));
                TextView start = action(a, "开始下载", WHITE, BLUE, () -> resume(startable));
                enable(pause, !pausable.isEmpty());
                enable(start, !startable.isEmpty());
                header.addView(pause);
                header.addView(gap(a, 8, 1));
                header.addView(start);
            }
        }
        segment("正在下载 (" + active.size() + ")", false);
        segment("已下载 (" + done.size() + ")", true);
        empty.setVisibility(rows.isEmpty() ? View.VISIBLE : View.GONE);
        list.setVisibility(rows.isEmpty() ? View.GONE : View.VISIBLE);
        if (rows.isEmpty()) {
            empty.removeAllViews();
            empty.addView(
                    icon(a, completed ? R.drawable.ic_picture : R.drawable.ic_download, 0xffb9b9c4),
                    dp(a, 46),
                    dp(a, 46));
            TextView title = text(a, completed ? "还没有已下载完成的文件" : "暂无进行中的下载任务", 15, DIM, false);
            pad(title, 0, 12);
            empty.addView(title, WRAP, WRAP);
            TextView detail =
                    text(
                            a,
                            completed ? "下载完成的文件会导出到系统相册「x download」" : "在推文页点击媒体下载按钮即可添加任务",
                            12,
                            DIM,
                            false);
            detail.setGravity(Gravity.CENTER);
            empty.addView(detail);
        }
        ((BaseAdapter) list.getAdapter()).notifyDataSetChanged();
    }

    private void batchButton(String label, int fg, int bg, Runnable act) {
        if (foot.getChildCount() > 0) foot.addView(gap(a, 8, 1));
        TextView btn = action(a, label, fg, bg, act);
        enable(btn, !selected.isEmpty());
        foot.addView(btn, wide());
    }

    private void segment(String title, boolean next) {
        TextView b =
                action(
                        a,
                        title,
                        next == completed ? INK : DIM,
                        next == completed ? WHITE : 0,
                        () -> {
                            if (next == completed) return;
                            int index = completed ? 1 : 0;
                            first[index] = list.getFirstVisiblePosition();
                            top[index] = list.getChildCount() > 0 ? list.getChildAt(0).getTop() : 0;
                            completed = next;
                            batch = false;
                            selected.clear();
                            a.prefs.edit().putBoolean("completed", next).apply();
                            render();
                            list.setSelectionFromTop(first[1 - index], top[1 - index]);
                        });
        segments.addView(b, new LinearLayout.LayoutParams(0, MATCH, 1));
    }

    private final class Card {
        final LinearLayout container = col(a);
        final Job j;
        final Job.State state;
        final boolean selecting = batch, checked;
        final TextView size = text(a, "", 11, DIM, false),
                speed = text(a, "", 11, BLUE, false),
                percent = text(a, "", 11, BLUE, true);
        final ProgressBar bar = new ProgressBar(a, null, android.R.attr.progressBarStyleHorizontal);

        boolean same(Job task) {
            return task == j
                    && state == task.state
                    && selecting == batch
                    && checked == selected.contains(task);
        }

        Card(Job task) {
            j = task;
            checked = selected.contains(j);
            state = j.state;
            container.setTag(this);
            container.setPadding(dp(a, 12), dp(a, 10), dp(a, 12), 0);
            LinearLayout card = col(a);
            pad(card, 12, 12);
            container.addView(card, MATCH, WRAP);
            clickable(
                    card,
                    WHITE,
                    14,
                    () -> {
                        if (batch) {
                            if (!selected.add(j)) selected.remove(j);
                            render();
                        } else if (j.state == DONE) a.media.openLocal(j);
                    });
            LinearLayout summary = row(a);
            card.addView(summary);
            if (batch) {
                CheckBox box = new CheckBox(a);
                box.setChecked(checked);
                box.setClickable(false);
                box.setFocusable(false);
                summary.addView(box);
            }
            FrameLayout thumb = new FrameLayout(a);
            thumb.setBackground(round(a, BG, 9));
            thumb.setClipToOutline(true);
            ImageView photo = new ImageView(a);
            photo.setScaleType(ImageView.ScaleType.CENTER_CROP);
            thumb.addView(photo, MATCH, MATCH);
            a.media.image(photo, completed ? j.uri : j.item.thumb, true);
            ImageView kind =
                    icon(a, j.item.video ? R.drawable.ic_play : R.drawable.ic_picture, WHITE);
            kind.setBackground(round(a, 0x77000000, 6));
            pad(kind, 3, 3);
            thumb.addView(kind, frame(dp(a, 21), dp(a, 21), Gravity.END | Gravity.BOTTOM));
            summary.addView(thumb, dp(a, 66), dp(a, 66));
            summary.addView(gap(a, 10, 1));
            LinearLayout info = col(a);
            summary.addView(info, wide());
            TextView name = text(a, j.name, 13, INK, true);
            name.setMaxLines(2);
            name.setEllipsize(android.text.TextUtils.TruncateAt.END);
            info.addView(name);
            String when =
                    new SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.ROOT)
                            .format(new Date(completed ? j.completed : j.created));
            TextView time = text(a, when + (j.item.quoted ? "   引用媒体" : ""), 11, DIM, false);
            pad(time, 0, 4);
            info.addView(time);
            LinearLayout counts = row(a);
            info.addView(counts);
            size.setSingleLine();
            size.setAutoSizeTextTypeUniformWithConfiguration(
                    9, 11, 1, android.util.TypedValue.COMPLEX_UNIT_SP);
            counts.addView(size, new LinearLayout.LayoutParams(0, dp(a, 17), 1));
            if (state == RUNNING) {
                speed.setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
                counts.addView(speed, dp(a, 68), WRAP);
            }
            if (completed) {
                if (!batch) {
                    TextView hint = text(a, j.item.video ? "点击播放" : "点击查看大图", 11, BLUE, false);
                    hint.setGravity(Gravity.END);
                    card.addView(hint, MATCH, WRAP);
                }
            } else {
                LinearLayout line = row(a);
                bar.setMax(100);
                line.addView(bar, wide());
                percent.setGravity(Gravity.END);
                line.addView(percent, dp(a, 40), WRAP);
                card.addView(gap(a, 1, 6));
                card.addView(line);
                int color =
                        (state == FAILED || state == SAVE_FAILED)
                                ? RED
                                : state == PAUSED ? DIM : BLUE;
                TextView status = text(a, state.title, 11, color, true);
                status.setBackground(round(a, (color & 0xffffff) | 0x18000000, 6));
                pad(status, 8, 3);
                card.addView(status, WRAP, WRAP);
                if (!j.error.isEmpty()) card.addView(text(a, j.error, 11, RED, false));
                if (!batch) {
                    LinearLayout actions = row(a);
                    card.addView(gap(a, 1, 7));
                    card.addView(actions);
                    List<Job> one = Collections.singletonList(j);
                    if (state.canPause())
                        actions.addView(action(a, "暂停", INK, BG, () -> a.downloads.pause(one)));
                    if (state.canStart() || state == WIFI)
                        actions.addView(
                                action(
                                        a,
                                        state == FAILED ? "重试" : "继续",
                                        WHITE,
                                        BLUE,
                                        () -> resume(one)));
                    if (state == SAVE_FAILED)
                        actions.addView(
                                action(a, "重新保存", WHITE, BLUE, () -> a.downloads.retrySave(j)));
                    actions.addView(new View(a), wide());
                    if (state != SAVING)
                        actions.addView(action(a, "删除", RED, 0xffffeeee, () -> remove(one)));
                }
            }
            progress();
        }

        void progress() {
            String done = Job.bytes(j.done);
            size.setText(
                    state == DONE
                            ? done
                            : a.getString(
                                    R.string.download_size,
                                    done,
                                    j.total <= 0 ? "未知" : Job.bytes(j.total)));
            if (state == RUNNING)
                speed.setText(a.getString(R.string.download_speed, Job.bytes(j.speed)));
            percent.setText(a.getString(R.string.download_progress, j.percent()));
            bar.setProgress(j.percent());
        }
    }
}
