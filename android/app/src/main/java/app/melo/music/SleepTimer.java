package app.melo.music;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.os.Build;

/** An OS wakeup alarm owns the deadline independently of the screen/WebView/Handler. */
public final class SleepTimer {
    private SleepTimer() { }
    private static PendingIntent pending(Context context) {
        return PendingIntent.getBroadcast(context, 902,
                new Intent(context, SleepTimerReceiver.class).setAction(context.getPackageName() + ".SLEEP_TIMER"),
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }
    public static boolean allowed(Context context) {
        AlarmManager alarms = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
        return Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms();
    }
    public static void schedule(Context context, long deadline) {
        AlarmManager alarms = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
        if (deadline > 0 && !allowed(context)) {
            throw new IllegalStateException("Allow Alarms & reminders for Breeze to use a precise screen-off sleep timer. Open Sleep timer to grant access.");
        }
        PendingIntent operation = pending(context);
        if (deadline > 0) {
            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, deadline, operation);
        } else {
            alarms.cancel(operation);
        }
        context.getSharedPreferences("playback", Context.MODE_PRIVATE).edit().putLong("deadline", Math.max(0, deadline)).apply();
    }
}
