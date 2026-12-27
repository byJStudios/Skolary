package de.julian.schulmanager.schul_manager_2;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.os.Build;
import android.util.Log;

/** Runs in the new package. Never launches UI from a background broadcast. */
public final class OtaReplacement extends BroadcastReceiver {
    private static final String CHANNEL = "skolary_updates";
    private static final int NOTICE = 11101;
    private static final String TAG = "SkolaryOTA";

    @SuppressWarnings("deprecation")
    private static long installed(Context context) throws Exception {
        PackageInfo info = context.getPackageManager().getPackageInfo(context.getPackageName(), 0);
        return Build.VERSION.SDK_INT >= 28 ? info.getLongVersionCode() : info.versionCode;
    }

    public static void onVisible(Context context) {
        try {
            long build = installed(context);
            context.getSharedPreferences(CHANNEL, 0).edit().putLong("visible", build).apply();
            context.getSystemService(NotificationManager.class).cancel(NOTICE);
            Log.i(TAG, "activity_visible build=" + build);
        } catch (Exception ignored) {
            Log.w(TAG, "notice_cleanup_unavailable");
        }
    }

    @Override public void onReceive(Context context, Intent intent) {
        if (!Intent.ACTION_MY_PACKAGE_REPLACED.equals(intent.getAction())) return;
        try {
            long build = installed(context);
            Log.i(TAG, "package_replaced build=" + build);
            if (context.getSharedPreferences(CHANNEL, 0).getLong("visible", -1) == build) return;
            NotificationManager manager = context.getSystemService(NotificationManager.class);
            if (!manager.areNotificationsEnabled()) {
                Log.i(TAG, "launcher_only");
                return;
            }
            Intent launch = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
            if (launch == null) return;
            PendingIntent open = PendingIntent.getActivity(context, NOTICE, launch,
                    PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
            boolean de = context.getResources().getConfiguration().getLocales().get(0)
                    .getLanguage().equals("de");
            if (Build.VERSION.SDK_INT >= 26) {
                manager.createNotificationChannel(new NotificationChannel(
                        CHANNEL, "Updates", NotificationManager.IMPORTANCE_DEFAULT));
                if (manager.getNotificationChannel(CHANNEL).getImportance() == 0) return;
            }
            Notification.Builder notice = Build.VERSION.SDK_INT >= 26
                    ? new Notification.Builder(context, CHANNEL) : new Notification.Builder(context);
            manager.notify(NOTICE, notice.setSmallIcon(context.getApplicationInfo().icon)
                    .setContentTitle(de ? "Skolary öffnen" : "Open Skolary")
                    .setContentText(de ? "Android hat Skolary aktualisiert." : "Android updated Skolary.")
                    .setAutoCancel(true).setContentIntent(open).build());
            Log.i(TAG, "open_notice_posted");
        } catch (Exception ignored) {
            Log.w(TAG, "launcher_only");
        }
    }
}
