package app.melo.music.host

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.ForegroundInfo
import androidx.work.ListenableWorker
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import app.melo.music.R
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import java.util.concurrent.TimeUnit

/**
 * Keeps downloads running outside the app and restarts them after process death or a reboot. Android
 * enforces the Wi-Fi rule through the work constraint; the shared Dart `DownloadManager` does the
 * transfer (resolve, resume, verify) and re-checks the rule itself.
 */
class DownloadWorker(context: Context, parameters: WorkerParameters) : ListenableWorker(context, parameters) {
    private var bridge: HostBridge? = null

    override fun startWork(): ListenableFuture<Result> {
        val done = SettableFuture.create<Result>()
        Handler(Looper.getMainLooper()).post {
            try {
                setForegroundAsync(info(applicationContext, "", -1))
                active = this
                val b = BreezeEngine.forDownloads(applicationContext)
                bridge = b
                b.drainDownloads { pending ->
                    if (active === this) active = null
                    BreezeEngine.finishHeadless()
                    done.set(if (pending) Result.retry() else Result.success())
                }
            } catch (failure: Throwable) {
                Log.w("BreezeDownloads", "worker failed: ${failure.javaClass.simpleName}")
                done.set(Result.retry())
            }
        }
        return done
    }

    /** Wi-Fi was lost, or Android needs the slot back. Partial files stay for the next run. */
    override fun onStopped() {
        Handler(Looper.getMainLooper()).post {
            if (active === this) active = null
            bridge?.pauseDownloads()
        }
    }

    companion object {
        private const val WORK = "breeze-downloads"
        private const val CHANNEL = "breeze-downloads"
        private const val ID = 4102
        private var active: DownloadWorker? = null

        /** [restart] replaces waiting work so a changed Wi-Fi rule applies at once. */
        fun schedule(context: Context, wifiOnly: Boolean, restart: Boolean) {
            val request = OneTimeWorkRequest.Builder(DownloadWorker::class.java)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(if (wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 15, TimeUnit.SECONDS).build()
            // Appending (not KEEP) means a song added while a run is just finishing is never missed.
            WorkManager.getInstance(context).enqueueUniqueWork(
                WORK, if (restart) ExistingWorkPolicy.REPLACE else ExistingWorkPolicy.APPEND_OR_REPLACE, request,
            )
        }

        fun cancel(context: Context) = WorkManager.getInstance(context).cancelUniqueWork(WORK)

        fun progress(title: String, percent: Int) {
            val worker = active ?: return
            worker.setForegroundAsync(info(worker.applicationContext, title, percent))
        }

        private fun info(context: Context, title: String, percent: Int): ForegroundInfo {
            val text = BreezeLocale.localized(context)
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, text.getString(R.string.downloads_channel), NotificationManager.IMPORTANCE_LOW),
            )
            val open = PendingIntent.getActivity(context, 0, HomeWidgets.openAppIntent(context), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val notification = Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_breeze_notification)
                .setContentTitle(title.ifEmpty { text.getString(R.string.saving_audio) })
                .setContentText(
                    if (percent < 0) text.getString(R.string.preparing_offline_audio)
                    else text.getString(R.string.saving_offline_progress, percent),
                )
                .setProgress(100, maxOf(0, percent), percent < 0).setOngoing(true).setOnlyAlertOnce(true).setContentIntent(open).build()
            return if (Build.VERSION.SDK_INT >= 29) ForegroundInfo(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            else ForegroundInfo(ID, notification)
        }
    }
}
