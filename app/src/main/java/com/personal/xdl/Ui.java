package com.personal.xdl;

import static android.view.ViewGroup.LayoutParams.*;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.*;
import android.graphics.drawable.*;
import android.view.*;
import android.widget.*;

final class Ui {
    static final int BLUE = 0xff007aff,
            INK = 0xff1c1c1e,
            DIM = 0xff767680,
            BG = 0xfff2f2f7,
            LINE = 0xffe5e5ea,
            WHITE = Color.WHITE,
            RED = 0xffd92d37,
            PALE = 0xffeaf3ff;
    static final int MATCH = MATCH_PARENT, WRAP = WRAP_CONTENT;

    static int dp(Context c, int n) {
        return Math.round(n * c.getResources().getDisplayMetrics().density);
    }

    static LinearLayout row(Context c) {
        LinearLayout v = new LinearLayout(c);
        v.setGravity(Gravity.CENTER_VERTICAL);
        return v;
    }

    static LinearLayout col(Context c) {
        LinearLayout v = new LinearLayout(c);
        v.setOrientation(LinearLayout.VERTICAL);
        return v;
    }

    static LinearLayout.LayoutParams wide() {
        return new LinearLayout.LayoutParams(0, WRAP, 1);
    }

    static LinearLayout.LayoutParams tall() {
        return new LinearLayout.LayoutParams(MATCH, 0, 1);
    }

    static void pad(View v, int x, int y) {
        int a = dp(v.getContext(), x), b = dp(v.getContext(), y);
        v.setPadding(a, b, a, b);
    }

    static View gap(Context c, int width, int height) {
        View v = new View(c);
        v.setLayoutParams(new LinearLayout.LayoutParams(dp(c, width), dp(c, height)));
        return v;
    }

    static void line(LinearLayout p) {
        View v = new View(p.getContext());
        v.setBackgroundColor(LINE);
        p.addView(v, MATCH, Math.max(1, dp(p.getContext(), 1) / 2));
    }

    static GradientDrawable round(Context c, int bg, int r) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(bg);
        d.setCornerRadius(dp(c, r));
        return d;
    }

    static void clickable(View v, int bg, int radius, Runnable click) {
        Context c = v.getContext();
        v.setBackground(
                new RippleDrawable(
                        ColorStateList.valueOf(0x24007aff),
                        round(c, bg, radius),
                        round(c, WHITE, radius)));
        v.setOnClickListener(x -> click.run());
        v.setFocusable(true);
    }

    static TextView text(Context c, String s, int size, int color, boolean bold) {
        TextView v = new TextView(c);
        v.setText(s);
        v.setTextColor(color);
        v.setTextSize(size);
        v.setIncludeFontPadding(false);
        v.setGravity(Gravity.CENTER_VERTICAL);
        if (bold) v.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        return v;
    }

    static TextView action(Context c, String s, int fg, int bg, Runnable run) {
        TextView v = text(c, s, 14, fg, true);
        v.setGravity(Gravity.CENTER);
        v.setSingleLine();
        v.setMinHeight(dp(c, 36));
        pad(v, 11, 6);
        clickable(v, bg, 10, run);
        return v;
    }

    static void enable(View v, boolean enabled) {
        v.setEnabled(enabled);
        v.setAlpha(enabled ? 1f : .38f);
    }

    static ImageView icon(Context c, int res, int color) {
        ImageView v = new ImageView(c);
        v.setImageResource(res);
        v.setColorFilter(color);
        return v;
    }

    static FrameLayout.LayoutParams frame(int w, int h, int gravity) {
        return new FrameLayout.LayoutParams(w, h, gravity);
    }

    static void confirm(Context c, String title, String detail, String ok, Runnable action) {
        new android.app.AlertDialog.Builder(c)
                .setTitle(title)
                .setMessage(detail)
                .setNegativeButton("取消", null)
                .setPositiveButton(ok, (d, b) -> action.run())
                .show();
    }
}
