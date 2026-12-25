package app.melo.music.host

import android.app.KeyguardManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Bundle
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.media3.session.CacheBitmapLoader
import androidx.media3.session.CommandButton
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionResult
import app.melo.music.R
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture

/** Foreground media service: notification, lock-screen and headset controls for the Dart-owned queue. */
class PlaybackService : MediaSessionService() {
    private lateinit var player: SessionPlayer
    private var session: MediaSession? = null
    private var buttonKey = ""
    private val update = { onSnapshot() }

    private val screen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_USER_PRESENT -> LockScreenPlayerActivity.dismiss()
                Intent.ACTION_SCREEN_ON -> openLockScreenPlayer()
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        running = true
        service = this
        player = SessionPlayer()
        setMediaNotificationProvider(
            DefaultMediaNotificationProvider.Builder(this).setChannelId("breeze-playback")
                .setChannelName(R.string.playback_channel).build().apply { setSmallIcon(R.drawable.ic_breeze_notification) },
        )
        val open = PendingIntent.getActivity(this, 0, HomeWidgets.openAppIntent(this), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        session = MediaSession.Builder(this, player).setId("breeze-beta").setSessionActivity(open).setCallback(Callback())
            .setBitmapLoader(CacheBitmapLoader(SessionArtwork())).build()
            .also { addSession(it) }
        PlaybackHub.listen(update)
        ContextCompat.registerReceiver(
            this, screen,
            IntentFilter(Intent.ACTION_SCREEN_ON).apply { addAction(Intent.ACTION_USER_PRESENT) }, ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        onSnapshot()
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Swiping Breeze away closes it, music included. The lock-screen player is a task of its own.
        if (rootIntent?.component?.className == LockScreenPlayerActivity::class.java.name) return
        BreezeEngine.close(this)
    }

    override fun onDestroy() {
        running = false
        if (service === this) service = null
        PlaybackHub.unlisten(update)
        unregisterReceiver(screen)
        LockScreenPlayerActivity.dismiss()
        HomeWidgets.onStopped(this)
        session?.release()
        player.release()
        session = null
        super.onDestroy()
    }

    private fun onSnapshot() {
        player.refresh()
        val s = PlaybackHub.snapshot
        val key = "${s.podcast}|${s.liked}|${s.mode}|${s.speed}"
        if (key != buttonKey) {
            buttonKey = key
            session?.setMediaButtonPreferences(buttons(s))
        }
    }

    private fun buttons(s: Snapshot): List<CommandButton> {
        val text = BreezeLocale.localized(this)
        fun button(icon: Int, name: String, action: String) = CommandButton.Builder(icon).setDisplayName(name)
            .setSessionCommand(SessionCommand(action, Bundle.EMPTY)).build()
        val like = button(
            if (s.liked) CommandButton.ICON_HEART_FILLED else CommandButton.ICON_HEART_UNFILLED,
            text.getString(if (s.liked) R.string.action_unlike else R.string.action_like), LIKE,
        )
        if (s.podcast) return listOf(
            CommandButton.Builder(CommandButton.ICON_SKIP_BACK_15).setDisplayName(text.getString(R.string.action_seek_back_15))
                .setPlayerCommand(androidx.media3.common.Player.COMMAND_SEEK_BACK).build(),
            CommandButton.Builder(CommandButton.ICON_SKIP_FORWARD_30).setDisplayName(text.getString(R.string.action_seek_forward_30))
                .setPlayerCommand(androidx.media3.common.Player.COMMAND_SEEK_FORWARD).build(),
            button(CommandButton.ICON_PLAYBACK_SPEED, text.getString(R.string.action_podcast_speed, speedLabel(s.speed)), SPEED),
            like,
        )
        val (icon, label) = when (s.mode) {
            "one" -> CommandButton.ICON_REPEAT_ONE to R.string.action_mode_repeat_one
            "all" -> CommandButton.ICON_REPEAT_ALL to R.string.action_mode_repeat_all
            "shuffle" -> CommandButton.ICON_SHUFFLE_ON to R.string.action_mode_shuffle
            else -> CommandButton.ICON_REPEAT_OFF to R.string.action_mode_off
        }
        return listOf(
            like, button(icon, text.getString(label), MODE),
            button(CommandButton.ICON_THUMB_DOWN_UNFILLED, text.getString(R.string.action_dislike), DISLIKE),
        )
    }

    private fun openLockScreenPlayer() {
        val s = PlaybackHub.snapshot
        if (Television.of(this) || !lockScreenEnabled(this) || !s.hasTrack || !(s.playing || s.intent)) return
        if (!(getSystemService(KEYGUARD_SERVICE) as KeyguardManager).isKeyguardLocked) return
        try {
            startActivity(
                Intent(this, LockScreenPlayerActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NO_USER_ACTION),
            )
        } catch (blocked: RuntimeException) {
            Log.w("BreezePlayback", "Lock-screen player blocked: ${blocked.javaClass.simpleName}")
        }
    }

    private inner class Callback : MediaSession.Callback {
        override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): MediaSession.ConnectionResult {
            val commands = MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS.buildUpon()
            for (name in listOf(LIKE, DISLIKE, MODE, SPEED)) commands.add(SessionCommand(name, Bundle.EMPTY))
            return MediaSession.ConnectionResult.AcceptedResultBuilder(session).setAvailableSessionCommands(commands.build())
                .setMediaButtonPreferences(buttons(PlaybackHub.snapshot)).build()
        }

        override fun onCustomCommand(session: MediaSession, controller: MediaSession.ControllerInfo, customCommand: SessionCommand, args: Bundle): ListenableFuture<SessionResult> {
            PlaybackHub.command(customCommand.customAction.removePrefix(PREFIX))
            return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
        }
    }

    companion object {
        private const val PREFIX = "breeze."
        private const val LIKE = "breeze.like"
        private const val DISLIKE = "breeze.dislikeSkip"
        private const val MODE = "breeze.cycleMode"
        private const val SPEED = "breeze.cycleSpeed"
        var running = false
            private set
        private var service: PlaybackService? = null

        fun stop() { service?.stopSelf() }

        fun speedLabel(speed: Float): String {
            val text = String.format(java.util.Locale.ROOT, "%.2f", speed).trimEnd('0')
            return (if (text.endsWith('.')) text + "0" else text) + "×"
        }

        fun lockScreenEnabled(context: Context) =
            context.getSharedPreferences("breeze-host", Context.MODE_PRIVATE).getBoolean("lockScreenPlayer", true)

        /** Called for every snapshot that wants audio; starting twice is harmless. */
        fun ensure(context: Context) {
            if (running) return
            try {
                context.startService(Intent(context, PlaybackService::class.java))
            } catch (background: IllegalStateException) {
                Log.w("BreezePlayback", "Service start deferred: ${background.javaClass.simpleName}")
            }
        }
    }
}
