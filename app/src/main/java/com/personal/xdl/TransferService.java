package com.personal.xdl;

import android.app.*;
import android.content.Intent;
import android.os.IBinder;

/** Keeps the in-process queue alive while files are being transferred. */
public final class TransferService extends Service {
    @Override
    public int onStartCommand(Intent intent, int flags, int id) {
        NotificationManager nm = getSystemService(NotificationManager.class);
        nm.createNotificationChannel(
                new NotificationChannel("queue", "媒体下载", NotificationManager.IMPORTANCE_LOW));
        PendingIntent open =
                PendingIntent.getActivity(
                        this,
                        0,
                        new Intent(this, MainActivity.class)
                                .setAction("downloads")
                                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                        PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        startForeground(
                10,
                new Notification.Builder(this, "queue")
                        .setContentTitle("XDL 正在下载媒体")
                        .setContentText("点按管理下载任务")
                        .setContentIntent(open)
                        .setSmallIcon(android.R.drawable.stat_sys_download)
                        .setOngoing(true)
                        .build());
        return START_NOT_STICKY;
    }

    @Override
    public void onTimeout(int startId, int type) {
        Downloads.get(this).pause(Downloads.get(this).list(false));
        stopSelf();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
