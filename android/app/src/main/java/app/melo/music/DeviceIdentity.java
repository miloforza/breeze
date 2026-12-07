package app.melo.music;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.UUID;

/** App-private device id, used to stamp local profile records. Never included in exports. */
final class DeviceIdentity {
    private static SharedPreferences preferences(Context context) { return context.getSharedPreferences("device-identity",Context.MODE_PRIVATE); }
    static synchronized String id(Context context) {
        SharedPreferences p=preferences(context);String id=p.getString("deviceId","");
        if(id.isEmpty()) { id=UUID.randomUUID().toString();if(!p.edit().putString("deviceId",id).commit())throw new IllegalStateException("The device identity could not be saved."); }return id;
    }
}
