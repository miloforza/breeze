package app.melo.music.host

import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import app.melo.music.R

/**
 * Keeps Breeze and its line to the Alexa skill alive with the screen off. Only the beta declares it,
 * and it runs only while an Alexa is paired. Dart owns the connection itself.
 */
class AlexaService : Service() {
    private var awake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        try {
            ServiceCompat.startForeground(
                this, NOTIFICATION, notification(),
                if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0,
            )
        } catch (refused: IllegalStateException) {
            // Android 12+ may turn down a start from the background; opening Breeze tries again.
            Log.w(TAG, "Not allowed in the background: ${refused.javaClass.simpleName}")
            stopSelf()
            return
        }
        running = true
        // Asleep, the processor would miss the pings, and an idle line is cut after a minute or two.
        awake = (getSystemService(POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "breeze:alexa").apply { setReferenceCounted(false); acquire() }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!running || !wanted(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        // After Android ended Breeze, or after a restart of the phone, there is no Dart yet.
        BreezeEngine.start(this)
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        awake?.release()
        super.onDestroy()
    }

    private fun notification() = BreezeLocale.localized(this).let { text ->
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, text.getString(R.string.alexa_channel), NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) },
        )
        NotificationCompat.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_breeze_notification)
            .setContentTitle(text.getString(R.string.alexa_ready)).setContentText(text.getString(R.string.alexa_ready_hint))
            .setOngoing(true).setSilent(true).setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(
                PendingIntent.getActivity(this, 0, HomeWidgets.openAppIntent(this), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT),
            ).build()
    }

    companion object {
        private const val TAG = "BreezePlayback"
        private const val CHANNEL = "breeze-alexa"
        private const val NOTIFICATION = 903
        private const val WANTED = "alexa"

        var running = false
            private set

        private fun prefs(context: Context) = context.getSharedPreferences("breeze-host", Context.MODE_PRIVATE)
        private fun wanted(context: Context) = prefs(context).getBoolean(WANTED, false)

        /** Dart says whether an Alexa is paired. Starting twice is harmless. */
        fun keep(context: Context, on: Boolean) {
            prefs(context).edit().putBoolean(WANTED, on).apply()
            if (on) resume(context) else context.stopService(Intent(context, AlexaService::class.java))
        }

        fun resume(context: Context) {
            if (running || !wanted(context)) return
            try {
                ContextCompat.startForegroundService(context, Intent(context, AlexaService::class.java))
            } catch (background: IllegalStateException) {
                Log.w(TAG, "Alexa start deferred: ${background.javaClass.simpleName}")
            }
        }

        // ---- What the phone allows ----
        private val xiaomi = Build.MANUFACTURER.lowercase() in setOf("xiaomi", "redmi", "poco")

        fun status(context: Context): Map<String, Any> = mapOf(
            "running" to running,
            "unrestricted" to (context.getSystemService(Context.POWER_SERVICE) as PowerManager).isIgnoringBatteryOptimizations(context.packageName),
            "xiaomi" to xiaomi,
            "exits" to exits(context),
        )

        /** Why Android says Breeze ended the last times, newest first. */
        private fun exits(context: Context): List<Map<String, Any>> {
            if (Build.VERSION.SDK_INT < 30) return emptyList()
            return (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager)
                .getHistoricalProcessExitReasons(context.packageName, 0, 8).map {
                    mapOf("at" to it.timestamp, "reason" to it.reason, "status" to it.status, "importance" to it.importance, "text" to (it.description ?: ""))
                }
        }

        /** Xiaomi documents none of its screens, so every one has the app's own settings page behind it. */
        fun openSettings(context: Context, which: String) {
            val app = Uri.parse("package:${context.packageName}")
            val wanted = when (which) {
                "battery" -> Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, app)
                "autostart" -> Intent().setComponent(
                    ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
                )
                "saver" -> Intent().setComponent(ComponentName("com.miui.powerkeeper", "com.miui.powerkeeper.ui.HiddenAppsConfigActivity"))
                    .putExtra("package_name", context.packageName).putExtra("package_label", context.getString(R.string.app_name))
                else -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app)
            }
            for (intent in listOf(wanted, Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app))) {
                try {
                    return context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                } catch (missing: RuntimeException) {
                    Log.w(TAG, "No such settings page: ${missing.javaClass.simpleName}")
                }
            }
        }
    }
}

/** The phone restarted or Breeze was updated: listens for Alexa again without being opened. */
class AlexaStartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) AlexaService.resume(context)
    }
}
