package app.melo.music;

import static org.junit.Assert.*;
import static org.robolectric.Shadows.shadowOf;

import android.app.Application;
import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.util.AtomicFile;
import android.view.View;
import android.widget.TextView;
import java.io.File;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowAppWidgetManager;
import org.robolectric.shadows.ShadowLooper;

/** 0.6.29 Phase 3C: native 4x1 / 4x2 home screen widgets follow PlaybackService without per-second redraws. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 33, application = Application.class, shadows = OfflineLibraryTest.PosixAtomicFileShadow.class)
public final class Phase3CHomeWidgetTest {
    private Context context;
    private ShadowAppWidgetManager widgets;

    @Before public void setUp() {
        context = RuntimeEnvironment.getApplication();
        new AtomicFile(new File(context.getFilesDir(), "playback-state.json")).delete();
        context.getSharedPreferences("playback", Context.MODE_PRIVATE).edit().clear().commit();
        context.getSharedPreferences("breeze_ui", Context.MODE_PRIVATE).edit().clear().commit();
        HomeWidgets.resetForTest();
        widgets = shadowOf(AppWidgetManager.getInstance(context));
        widgets.setAlwaysRecreateViewsDuringUpdate(true);
    }

    @After public void tearDown() { HomeWidgets.resetForTest(); }

    private static HomeWidgets.State playing(boolean playing) {
        return new HomeWidgets.State("espelho", "Espelho", "Raça Negra", "", playing, false, true, true);
    }

    private static String text(View root, int id) {
        return String.valueOf(((TextView) root.findViewById(id)).getText());
    }

    @Test public void dotFollowsPlayingPausedAndIdle() {
        assertEquals(HomeWidgets.DOT_ACTIVE, playing(true).dot());
        assertEquals(HomeWidgets.DOT_PAUSED, playing(false).dot());
        assertEquals(HomeWidgets.DOT_ACTIVE, new HomeWidgets.State("a", "A", "B", "", false, true, true, true).dot());
        assertEquals(HomeWidgets.DOT_IDLE, HomeWidgets.State.idle().dot());
        assertEquals(HomeWidgets.DOT_IDLE, new HomeWidgets.State("a", "A", "B", "", true, false, true, false).dot());
        assertEquals(0xFF92D3BB, HomeWidgets.dotColor(HomeWidgets.DOT_ACTIVE));
        assertEquals(0xFFF27480, HomeWidgets.dotColor(HomeWidgets.DOT_PAUSED));
        assertEquals(0xFF78A2AB, HomeWidgets.dotColor(HomeWidgets.DOT_IDLE));
    }

    @Test public void manifestDeclaresBothSizesPrivately() throws Exception {
        PackageManager pm = context.getPackageManager();
        for (Class<?> provider : new Class<?>[] { BreezeWidgetProvider.class, BreezeWidgetLargeProvider.class }) {
            ActivityInfo info = pm.getReceiverInfo(new ComponentName(context, provider), PackageManager.GET_META_DATA);
            assertFalse(provider.getSimpleName() + " must not be exported", info.exported);
            assertTrue(info.metaData.containsKey("android.appwidget.provider"));
        }
    }

    @Test public void redrawsOnlyWhenVisibleStateChangesAndSkipsWithoutWidgets() {
        HomeWidgets.onPlaybackState(context, playing(true));
        HomeWidgets.onPlaybackState(context, playing(false));
        assertEquals("no widgets installed: nothing is drawn", 0, HomeWidgets.renders);

        int small = widgets.createWidget(BreezeWidgetProvider.class, R.layout.widget_breeze_small);
        int large = widgets.createWidget(BreezeWidgetLargeProvider.class, R.layout.widget_breeze_large);
        HomeWidgets.invalidateCount();
        int base = HomeWidgets.renders;
        for (int i = 0; i < 5; i++) HomeWidgets.onPlaybackState(context, playing(true));
        assertEquals("five 1 Hz emits with the same state draw once", base + 1, HomeWidgets.renders);
        HomeWidgets.onPlaybackState(context, playing(false));
        assertEquals(base + 2, HomeWidgets.renders);

        for (int id : new int[] { small, large }) {
            View root = widgets.getViewFor(id);
            assertEquals("Espelho", text(root, R.id.widget_title));
            assertEquals("Raça Negra", text(root, R.id.widget_artist));
            assertEquals(context.getString(R.string.lock_screen_play), String.valueOf(root.findViewById(R.id.widget_play_pause).getContentDescription()));
            assertEquals(View.VISIBLE, root.findViewById(R.id.widget_fallback).getVisibility());
        }

        HomeWidgets.onServiceStopped(context);
        View idle = widgets.getViewFor(small);
        assertEquals(context.getString(R.string.widget_idle_title), text(idle, R.id.widget_title));
        assertEquals(context.getString(R.string.widget_idle_subtitle), text(idle, R.id.widget_artist));
    }

    @Test public void idleWidgetSpeaksBrazilianPortugueseWhenChosen() {
        context.getSharedPreferences("breeze_ui", Context.MODE_PRIVATE).edit().putString("language", "pt-BR").commit();
        int id = widgets.createWidget(BreezeWidgetProvider.class, R.layout.widget_breeze_small);
        View root = widgets.getViewFor(id);
        assertEquals("Toque para abrir e começar a ouvir", text(root, R.id.widget_artist));
    }

    @Test public void tapWithoutPlayerOpensBreezeInsteadOfStartingAudio() {
        PlaybackService.instance = null;
        assertFalse(BreezeWidgetProvider.handleCommand(context, "toggle"));
        Intent started = shadowOf((Application) context).getNextStartedActivity();
        assertNotNull(started);
        assertEquals(MainActivity.class.getName(), started.getComponent().getClassName());
    }

    @Test public void widgetFollowsRealServiceAndTogglesThroughIt() throws Exception {
        widgets.createWidget(BreezeWidgetProvider.class, R.layout.widget_breeze_small);
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            JSONObject track = PlaybackService.object("id", "first-light", "source", "local-demo", "kind", "music",
                    "title", "First light", "artist", "Breeze studio", "duration", 36, "queueId", "w1", "queueOrigin", "manual");
            java.util.concurrent.atomic.AtomicReference<String> playError = new java.util.concurrent.atomic.AtomicReference<>();
            service.play(PlaybackService.object("id", "first-light", "track", track, "tracks", new JSONArray().put(track), "index", 0, "autoplay", false),
                    () -> { }, playError::set);
            long deadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(15);
            while (!service.player.isPlaying() && playError.get() == null && System.nanoTime() < deadline) {
                ShadowLooper.idleMainLooper(20, java.util.concurrent.TimeUnit.MILLISECONDS);
                Thread.sleep(10);
            }
            assertNull("demo track failed: " + playError.get(), playError.get());
            assertTrue("demo track never started playing (state=" + service.player.getPlaybackState()
                    + ", playWhenReady=" + service.player.getPlayWhenReady() + ")", service.player.isPlaying());
            service.emit();
            assertEquals(HomeWidgets.DOT_ACTIVE, HomeWidgets.lastState().dot());
            assertEquals("First light", HomeWidgets.lastState().title);

            assertTrue(BreezeWidgetProvider.handleCommand(context, "toggle"));
            ShadowLooper.idleMainLooper();
            service.emit();
            assertFalse(service.player.isPlaying());
            assertEquals(HomeWidgets.DOT_PAUSED, HomeWidgets.lastState().dot());
        } finally {
            service.onDestroy();
        }
        assertEquals(HomeWidgets.DOT_IDLE, HomeWidgets.lastState().dot());
    }
}
