package app.melo.music.host

import android.content.Context
import android.content.res.Configuration
import android.provider.Settings
import app.melo.music.BuildConfig

/** Whether Breeze runs on Android TV / Google TV. Dart picks the TV layout from this. */
object Television {
    fun isTelevision(uiMode: Int) = uiMode and Configuration.UI_MODE_TYPE_MASK == Configuration.UI_MODE_TYPE_TELEVISION

    /** Debug builds also obey `adb shell settings put global breeze_beta_tv 1`, to try the TV layout on a test phone. */
    fun of(context: Context) = isTelevision(context.resources.configuration.uiMode) ||
        BuildConfig.DEBUG && Settings.Global.getInt(context.contentResolver, "breeze_beta_tv", 0) == 1

    /** A TV has no touch while music plays, so its own sleep timer would switch it off mid-song. */
    fun keepsAwake(tv: Boolean, s: Snapshot) = tv && s.hasTrack && s.intent && (s.playing || s.loading)
}
