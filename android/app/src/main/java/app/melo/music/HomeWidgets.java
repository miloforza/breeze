package app.melo.music;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.widget.RemoteViews;
import androidx.annotation.Nullable;

/**
 * 0.6.29 Phase 3C: native home screen widgets (4x1 and 4x2).
 *
 * PlaybackService reports its state here once per emit (about 1 Hz); widgets are only
 * redrawn when what they show changes (track, title, artist, play state, artwork), so the
 * playback clock never causes widget traffic. Artwork comes from ArtworkStore, the same
 * loader the lock screen uses for the current track; an idle widget never loads anything.
 */
final class HomeWidgets {
    static final String ACTION_TOGGLE = "app.melo.music.widget.TOGGLE";
    static final String ACTION_NEXT = "app.melo.music.widget.NEXT";

    static final String DOT_ACTIVE = "active";
    static final String DOT_PAUSED = "paused";
    static final String DOT_IDLE = "idle";
    static final int COLOR_ACTIVE = Color.parseColor("#92D3BB");
    static final int COLOR_PAUSED = Color.parseColor("#F27480");
    static final int COLOR_IDLE = Color.parseColor("#78A2AB");
    private static final int ART_PX = 256;

    /** What a widget shows. Immutable so it can be compared and kept across emits. */
    static final class State {
        final String trackId, title, artist, thumbnail;
        final boolean playing, loading, canNext, serviceRunning;

        State(String trackId, String title, String artist, String thumbnail,
                boolean playing, boolean loading, boolean canNext, boolean serviceRunning) {
            this.trackId = trackId == null ? "" : trackId;
            this.title = title == null ? "" : title;
            this.artist = artist == null ? "" : artist;
            this.thumbnail = thumbnail == null ? "" : thumbnail;
            this.playing = playing;
            this.loading = loading;
            this.canNext = canNext;
            this.serviceRunning = serviceRunning;
        }

        static State idle() { return new State("", "", "", "", false, false, false, false); }

        boolean hasTrack() { return serviceRunning && !trackId.isEmpty(); }

        String dot() { return dotState(hasTrack(), playing, loading); }

        String artKey() { return hasTrack() ? trackId + "|" + thumbnail : ""; }

        /** Everything visible except artwork, which arrives asynchronously. */
        String signature() {
            return dot() + "\u0001" + (hasTrack() ? trackId + "\u0001" + title + "\u0001" + artist + "\u0001" + canNext : "");
        }
    }

    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static volatile int knownWidgets = -1;
    private static State lastState = State.idle();
    private static String lastSignature = null;
    private static String artKey = "";
    @Nullable private static Bitmap art = null;
    static int renders = 0;

    private HomeWidgets() { }

    static String dotState(boolean hasTrack, boolean playing, boolean loading) {
        if (!hasTrack) return DOT_IDLE;
        return playing || loading ? DOT_ACTIVE : DOT_PAUSED;
    }

    static int dotColor(String dot) {
        return DOT_ACTIVE.equals(dot) ? COLOR_ACTIVE : DOT_PAUSED.equals(dot) ? COLOR_PAUSED : COLOR_IDLE;
    }

    /** Provider lifecycle changed: recount installed widgets on the next report. */
    static void invalidateCount() { knownWidgets = -1; }

    private static int widgetCount(Context context) {
        int known = knownWidgets;
        if (known >= 0) return known;
        int count = 0;
        try {
            AppWidgetManager manager = AppWidgetManager.getInstance(context);
            if (manager != null) {
                count += manager.getAppWidgetIds(new ComponentName(context, BreezeWidgetProvider.class)).length;
                count += manager.getAppWidgetIds(new ComponentName(context, BreezeWidgetLargeProvider.class)).length;
            }
        } catch (Exception ignored) { }
        knownWidgets = count;
        return count;
    }

    /** Called from PlaybackService.emit() on the main thread. */
    static void onPlaybackState(Context context, State state) {
        if (context == null || state == null) return;
        lastState = state;
        if (widgetCount(context) == 0) return;
        String signature = state.signature() + "\u0001" + state.artKey();
        if (signature.equals(lastSignature)) return;
        lastSignature = signature;
        render(context.getApplicationContext(), state);
    }

    /** The service is going away: show the idle state so no widget keeps a stale green dot. */
    static void onServiceStopped(Context context) {
        onPlaybackState(context, State.idle());
    }

    /** The launcher asked for an update (widget added, resized, device restarted). */
    static void refreshAll(Context context) {
        if (context == null) return;
        invalidateCount();
        State state = PlaybackService.instance == null ? State.idle() : lastState;
        lastSignature = state.signature() + "\u0001" + state.artKey();
        render(context.getApplicationContext(), state);
    }

    static State lastState() { return lastState; }

    private static void render(Context app, State state) {
        String key = state.artKey();
        if (!key.equals(artKey)) {
            artKey = key;
            art = null;
            if (!key.isEmpty()) {
                final String expected = key;
                ArtworkStore.loadAsync(app, state.trackId, state.thumbnail, bitmap -> MAIN.post(() -> {
                    if (!expected.equals(artKey) || bitmap == null || bitmap.isRecycled()) return;
                    art = scaled(bitmap);
                    push(app, lastState.artKey().equals(expected) ? lastState : state);
                }));
            }
        }
        push(app, state);
    }

    private static Bitmap scaled(Bitmap source) {
        int w = source.getWidth(), h = source.getHeight();
        int max = Math.max(w, h);
        if (max <= ART_PX) return source;
        float ratio = ART_PX / (float) max;
        return Bitmap.createScaledBitmap(source, Math.max(1, Math.round(w * ratio)), Math.max(1, Math.round(h * ratio)), true);
    }

    private static void push(Context app, State state) {
        try {
            AppWidgetManager manager = AppWidgetManager.getInstance(app);
            if (manager == null) return;
            int[] small = manager.getAppWidgetIds(new ComponentName(app, BreezeWidgetProvider.class));
            int[] large = manager.getAppWidgetIds(new ComponentName(app, BreezeWidgetLargeProvider.class));
            knownWidgets = small.length + large.length;
            if (small.length > 0) manager.updateAppWidget(small, views(app, R.layout.widget_breeze_small, state));
            if (large.length > 0) manager.updateAppWidget(large, views(app, R.layout.widget_breeze_large, state));
            renders++;
        } catch (Exception ignored) { }
    }

    static RemoteViews views(Context app, int layout, State state) {
        Context loc = BreezeLanguage.localized(app);
        RemoteViews views = new RemoteViews(app.getPackageName(), layout);
        boolean hasTrack = state.hasTrack();
        String dot = state.dot();
        views.setInt(R.id.widget_dot, "setColorFilter", dotColor(dot));
        views.setTextViewText(R.id.widget_title, hasTrack ? (state.title.isEmpty() ? loc.getString(R.string.widget_idle_title) : state.title)
                : loc.getString(R.string.widget_idle_title));
        String subtitle = !hasTrack ? loc.getString(R.string.widget_idle_subtitle)
                : state.loading && !state.playing ? loc.getString(R.string.widget_loading) : state.artist;
        views.setTextViewText(R.id.widget_artist, subtitle);
        views.setViewVisibility(R.id.widget_artist, subtitle.isEmpty() ? View.GONE : View.VISIBLE);

        Bitmap bitmap = hasTrack && state.artKey().equals(artKey) ? art : null;
        if (bitmap != null) {
            views.setImageViewBitmap(R.id.widget_art, bitmap);
            views.setViewVisibility(R.id.widget_art, View.VISIBLE);
            views.setViewVisibility(R.id.widget_fallback, View.GONE);
        } else {
            views.setViewVisibility(R.id.widget_art, View.GONE);
            views.setViewVisibility(R.id.widget_fallback, View.VISIBLE);
        }

        boolean showPause = hasTrack && (state.playing || state.loading);
        views.setImageViewResource(R.id.widget_play_pause, showPause ? R.drawable.ic_lock_pause : R.drawable.ic_lock_play);
        views.setContentDescription(R.id.widget_play_pause, loc.getString(showPause ? R.string.lock_screen_pause : R.string.lock_screen_play));
        views.setContentDescription(R.id.widget_next, loc.getString(R.string.lock_screen_next));
        views.setBoolean(R.id.widget_next, "setEnabled", !hasTrack || state.canNext);
        views.setInt(R.id.widget_next, "setImageAlpha", !hasTrack || state.canNext ? 255 : 90);

        PendingIntent open = openApp(app);
        views.setOnClickPendingIntent(R.id.widget_root, open);
        // Without a live player there is nothing to toggle: the buttons open Breeze instead.
        views.setOnClickPendingIntent(R.id.widget_play_pause, hasTrack ? command(app, ACTION_TOGGLE, 1) : open);
        views.setOnClickPendingIntent(R.id.widget_next, hasTrack ? command(app, ACTION_NEXT, 2) : open);
        return views;
    }

    static Intent openAppIntent(Context context) {
        return new Intent(context, MainActivity.class)
                .setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED);
    }

    private static PendingIntent openApp(Context app) {
        return PendingIntent.getActivity(app, 0, openAppIntent(app), PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private static PendingIntent command(Context app, String action, int requestCode) {
        Intent intent = new Intent(app, BreezeWidgetProvider.class).setAction(action);
        return PendingIntent.getBroadcast(app, requestCode, intent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    /** Test hook: forget cached state between Robolectric tests. */
    static void resetForTest() {
        knownWidgets = -1;
        lastState = State.idle();
        lastSignature = null;
        artKey = "";
        art = null;
        renders = 0;
    }
}
