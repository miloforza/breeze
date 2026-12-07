package app.melo.music;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import org.json.JSONObject;

/** Explicit, non-exported alarm recipient; it never starts or resumes audio. */
public final class SleepTimerReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) {
        long deadline = context.getSharedPreferences("playback", Context.MODE_PRIVATE).getLong("deadline", 0);
        if (deadline <= 0 || System.currentTimeMillis() + 500 < deadline) return;
        PlaybackService service = PlaybackService.instance;
        if (service != null) service.expireTimer();
        else {
            SleepTimer.schedule(context, 0);
            try {
                JSONObject snapshot = new JSONObject(PlaybackService.latestSnapshot);
                snapshot.put("playing", false).put("loading", false).put("deadline", 0).put("timerDeadline", 0);
                PlaybackService.latestSnapshot = snapshot.toString();
                PlaybackService.latestSnapshotAt = System.currentTimeMillis();
            } catch (Exception ignored) { }
            MainActivity.emitEvent(PlaybackService.object("type", "timerExpired", "expired", true));
        }
    }
}
