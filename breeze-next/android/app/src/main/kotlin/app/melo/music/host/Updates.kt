package app.melo.music.host

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.SystemClock
import android.util.Log
import androidx.core.content.FileProvider
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.ForegroundInfo
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import app.melo.music.BuildConfig
import app.melo.music.MainActivity
import app.melo.music.R
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.TimeUnit

/**
 * Updates, downloaded by Android itself so they finish while Breeze is minimized or closed. What was
 * asked for is kept in preferences, so a restarted app shows the same progress and the finished file.
 */
object Updates {
    const val INSTALL = "app.melo.music.INSTALL_UPDATE"
    private const val PREFS = "breeze-update"
    private const val WORK = "breeze-update"
    private const val CHANNEL = "breeze-updates"
    const val PROGRESS_ID = 4103
    private const val READY_ID = 4104

    /** Hears every change while the app is open. */
    @Volatile var onChange: (() -> Unit)? = null

    /** Android only lets a visible app open the installer; otherwise a notification waits. */
    @Volatile var visible = false
    @Volatile private var bytes = 0L

    fun dir(context: Context) = File(context.cacheDir, "updates")
    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun asset(context: Context): UpdateAsset? {
        val p = prefs(context)
        return UpdateAsset(
            p.getString("version", null) ?: return null, p.getInt("code", 0),
            p.getString("url", "")!!, p.getString("sha256", "")!!, p.getLong("size", 0),
        )
    }

    /** Whether the download was started by Breeze itself, with automatic updates on. */
    fun quiet(context: Context) = prefs(context).getBoolean("quiet", false)

    /** `phase` is one of idle, waiting, downloading, ready, damaged and failed. */
    fun state(context: Context): Map<String, Any?> {
        val asset = asset(context)
        if (asset == null) {
            // A download cancelled in its last moment can leave its file.
            UpdateTransfer.keepOnly(dir(context), null)
            return mapOf("phase" to "idle")
        }
        val phase = prefs(context).getString("phase", "waiting")
        // Installed meanwhile, or Android cleared the cache.
        if (!asset.allowed(BuildConfig.VERSION_CODE) || (phase == "ready" && !UpdateTransfer.target(dir(context), asset).exists())) {
            clear(context)
            return mapOf("phase" to "idle")
        }
        return mapOf("phase" to phase, "version" to asset.version, "progress" to bytes.toDouble() / asset.size, "quiet" to quiet(context))
    }

    fun set(context: Context, phase: String) {
        prefs(context).edit().putString("phase", phase).commit()
        onChange?.invoke()
    }

    /** Held by the running download, so that one started in its place does not write the same file with it. */
    val writing = Any()

    /**
     * A [quiet] download shows no progress outside Breeze and never opens the installer by itself. It waits for a
     * [network]: `wifi`, which a cable counts as too, `mobile`, or `any`.
     */
    fun start(context: Context, asset: UpdateAsset, quiet: Boolean, network: String) {
        require(asset.allowed(BuildConfig.VERSION_CODE)) { "This is not a newer Breeze." }
        bytes = 0
        context.getSystemService(NotificationManager::class.java).cancel(READY_ID)
        prefs(context).edit().putString("version", asset.version).putInt("code", asset.code).putString("url", asset.url)
            .putString("sha256", asset.sha256).putLong("size", asset.size).putBoolean("quiet", quiet).commit()
        UpdateTransfer.keepOnly(dir(context), asset)
        set(context, "waiting")
        val request = OneTimeWorkRequest.Builder(UpdateWorker::class.java)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(network(quiet, network)).build())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 15, TimeUnit.SECONDS).build()
        WorkManager.getInstance(context).enqueueUniqueWork(WORK, ExistingWorkPolicy.REPLACE, request)
    }

    fun network(quiet: Boolean, name: String) = when {
        !quiet -> NetworkType.CONNECTED
        name == "wifi" -> NetworkType.UNMETERED
        name == "mobile" -> NetworkType.METERED
        // Abroad, only what was asked for.
        else -> NetworkType.NOT_ROAMING
    }

    fun cancel(context: Context) {
        WorkManager.getInstance(context).cancelUniqueWork(WORK)
        clear(context)
        onChange?.invoke()
    }

    /** Forgets a quiet download that failed, so that Breeze offers the update as if it had not been tried. */
    fun drop(context: Context) { clear(context); onChange?.invoke() }

    private fun clear(context: Context) {
        prefs(context).edit().clear().commit()
        context.getSystemService(NotificationManager::class.java).cancel(READY_ID)
        UpdateTransfer.keepOnly(dir(context), null)
    }

    fun progress(value: Long) { bytes = value; onChange?.invoke() }

    /** Checks the finished file once more, then hands it to Android's own installer, which checks the signature. */
    fun install(context: Context) {
        val asset = checkNotNull(asset(context)) { "There is no update to install." }
        val file = UpdateTransfer.target(dir(context), asset)
        if (!asset.allowed(BuildConfig.VERSION_CODE) || !isThisApp(context, file, asset) || !UpdateTransfer.matches(file, asset)) {
            file.delete()
            set(context, "damaged")
            throw UpdateTransfer.Damaged()
        }
        context.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(FileProvider.getUriForFile(context, "${context.packageName}.files", file), "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION),
        )
    }

    fun isThisApp(context: Context, file: File, asset: UpdateAsset): Boolean {
        @Suppress("DEPRECATION")
        val info = context.packageManager.getPackageArchiveInfo(file.path, PackageManager.GET_META_DATA) ?: return false
        return info.packageName == BuildConfig.APPLICATION_ID && info.longVersionCode == asset.code.toLong()
    }

    // ---- Notifications ----
    private fun builder(context: Context): Notification.Builder {
        context.getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, BreezeLocale.localized(context).getString(R.string.updates_channel), NotificationManager.IMPORTANCE_LOW),
        )
        return Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_breeze_notification).setOnlyAlertOnce(true)
    }

    fun progressNotification(context: Context, asset: UpdateAsset, value: Long): Notification {
        val text = BreezeLocale.localized(context)
        val percent = (value * 100 / asset.size).toInt()
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = PendingIntent.getActivity(context, 0, HomeWidgets.openAppIntent(context), flags)
        val cancel = PendingIntent.getBroadcast(context, 0, Intent(context, UpdateCancelReceiver::class.java), flags)
        return builder(context).setContentTitle(text.getString(R.string.update_downloading, asset.version)).setContentText("$percent%")
            .setProgress(100, percent, value == 0L).setOngoing(true).setContentIntent(open)
            .addAction(Notification.Action.Builder(null, text.getString(R.string.update_cancel), cancel).build()).build()
    }

    fun notifyReady(context: Context, asset: UpdateAsset) {
        val text = BreezeLocale.localized(context)
        val install = PendingIntent.getActivity(
            context, 1, Intent(context, MainActivity::class.java).setAction(INSTALL).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        context.getSystemService(NotificationManager::class.java).notify(
            READY_ID,
            builder(context).setContentTitle(text.getString(R.string.update_ready, asset.version))
                .setContentText(text.getString(R.string.update_ready_hint)).setAutoCancel(true).setContentIntent(install).build(),
        )
    }
}

class UpdateCancelReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Updates.cancel(context.applicationContext)
}

/** Breeze was just updated: the installed file is deleted right away, not only when Breeze is opened. */
class UpdateInstalledReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) Updates.state(context.applicationContext)
    }
}

class UpdateWorker(context: Context, parameters: WorkerParameters) : Worker(context, parameters) {
    @Volatile private var connection: HttpURLConnection? = null
    private var shownAt = 0L
    private val quiet = Updates.quiet(context)

    override fun doWork(): Result = synchronized(Updates.writing) { if (isStopped) Result.failure() else download() }

    private fun download(): Result {
        val context = applicationContext
        val asset = Updates.asset(context)?.takeIf { it.allowed(BuildConfig.VERSION_CODE) } ?: return Result.failure()
        show(asset, UpdateTransfer.part(Updates.dir(context), asset).length())
        Updates.set(context, "downloading")
        return try {
            val file = UpdateTransfer.fetch(asset, Updates.dir(context), { open(asset, it) }, ::isStopped) { bytes ->
                val now = SystemClock.elapsedRealtime()
                if (now - shownAt >= 500) { shownAt = now; Updates.progress(bytes); show(asset, bytes) }
            }
            if (!Updates.isThisApp(context, file, asset)) { file.delete(); throw UpdateTransfer.Damaged() }
            if (isStopped) return Result.retry()
            Updates.progress(asset.size)
            Updates.set(context, "ready")
            // On screen, Breeze itself tells that a quiet download is ready.
            if (!Updates.visible || !quiet && runCatching { Updates.install(context) }.isFailure) Updates.notifyReady(context, asset)
            Result.success()
        } catch (failure: UpdateTransfer.Damaged) {
            fail("damaged")
        } catch (failure: UpdateTransfer.Missing) {
            fail("failed")
        } catch (failure: IOException) {
            Log.w("BreezeUpdates", "download stopped: ${failure.javaClass.simpleName}")
            // The part file stays, so the next run continues where this one ended.
            when {
                // Android stopped it, for example when the connection went away.
                isStopped -> { if (Updates.asset(context) != null) Updates.set(context, "waiting"); Result.retry() }
                runAttemptCount >= 6 -> fail("failed")
                else -> { Updates.set(context, "waiting"); Result.retry() }
            }
        }
    }

    private fun fail(phase: String): Result {
        if (!isStopped) { if (quiet) Updates.drop(applicationContext) else Updates.set(applicationContext, phase) }
        return Result.failure()
    }

    private fun open(asset: UpdateAsset, from: Long): UpdateTransfer.Reply {
        val http = (URL(asset.url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 20_000
            readTimeout = 30_000
            setRequestProperty("Accept-Encoding", "identity")
            if (from > 0) setRequestProperty("Range", "bytes=$from-")
        }
        connection = http
        val status = http.responseCode
        val start = http.getHeaderField("Content-Range")?.let { Regex("""bytes (\d+)-""").find(it) }?.groupValues?.get(1)?.toLongOrNull()
        return UpdateTransfer.Reply(status, start ?: 0, if (status < 400) http.inputStream else http.errorStream ?: ByteArray(0).inputStream())
    }

    /** Needs no notification permission to download; without it the progress shows only in Breeze. */
    private fun show(asset: UpdateAsset, bytes: Long) {
        if (isStopped || quiet) return
        val notification = Updates.progressNotification(applicationContext, asset, bytes)
        setForegroundAsync(
            if (Build.VERSION.SDK_INT >= 29) ForegroundInfo(Updates.PROGRESS_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            else ForegroundInfo(Updates.PROGRESS_ID, notification),
        )
    }

    override fun onStopped() { connection?.let { Thread(it::disconnect).start() } }
}
