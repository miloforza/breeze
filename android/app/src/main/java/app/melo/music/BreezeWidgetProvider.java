package app.melo.music;

import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.Context;
import android.content.Intent;
import org.json.JSONObject;

/** 0.6.29 Phase 3C: 4x1 home screen widget; also receives the widget's Play/Pause and Next taps. */
public class BreezeWidgetProvider extends AppWidgetProvider {
    @Override public void onReceive(Context context, Intent intent) {
        String action = intent == null ? null : intent.getAction();
        if (HomeWidgets.ACTION_TOGGLE.equals(action) || HomeWidgets.ACTION_NEXT.equals(action)) {
            handleCommand(context, HomeWidgets.ACTION_TOGGLE.equals(action) ? "toggle" : "next");
            return;
        }
        super.onReceive(context, intent);
    }

    /** Returns true when the command reached a live player; otherwise Breeze is opened. */
    static boolean handleCommand(Context context, String type) {
        PlaybackService service = PlaybackService.instance;
        if (service != null && HomeWidgets.lastState().hasTrack()) {
            try {
                service.userCommand(type, new JSONObject());
                return true;
            } catch (Exception ignored) { }
        }
        HomeWidgets.refreshAll(context);
        try {
            context.startActivity(HomeWidgets.openAppIntent(context));
        } catch (Exception ignored) { }
        return false;
    }

    @Override public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
        HomeWidgets.refreshAll(context);
    }

    @Override public void onEnabled(Context context) { HomeWidgets.invalidateCount(); }

    @Override public void onDisabled(Context context) { HomeWidgets.invalidateCount(); }

    @Override public void onDeleted(Context context, int[] ids) { HomeWidgets.invalidateCount(); }
}
