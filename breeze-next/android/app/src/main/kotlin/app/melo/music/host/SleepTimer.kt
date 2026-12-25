package app.melo.music.host

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * Dart's own countdown pauses on time: playing music keeps the phone awake. This alarm only backs it
 * up, so from Android 12 it may come a little late instead of needing "Alarms & reminders".
 */
object SleepTimer {
    private const val PREFS = "breeze-host"

    private fun pending(context: Context) = PendingIntent.getBroadcast(
        context, 902, Intent(context, SleepTimerReceiver::class.java).setAction("${context.packageName}.SLEEP_TIMER"),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun alarms(context: Context) = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager

    fun deadline(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getLong("deadline", 0)

    fun schedule(context: Context, deadline: Long) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putLong("deadline", maxOf(0, deadline)).apply()
        val operation = pending(context)
        when {
            deadline <= 0 -> alarms(context).cancel(operation)
            Build.VERSION.SDK_INT < 31 -> alarms(context).setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, deadline, operation)
            else -> alarms(context).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, deadline, operation)
        }
    }
}

/** Explicit, non-exported recipient. It only ever pauses. */
class SleepTimerReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val deadline = SleepTimer.deadline(context)
        if (deadline <= 0 || System.currentTimeMillis() + 500 < deadline) return
        SleepTimer.schedule(context, 0)
        PlaybackHub.command("sleepExpired")
    }
}
