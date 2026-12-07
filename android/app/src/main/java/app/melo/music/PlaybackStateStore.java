package app.melo.music;

import android.content.Context;
import android.util.AtomicFile;
import android.util.Log;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;

/** App-private queue recovery. A restore remains paused until an explicit play. */
final class PlaybackStateStore {
    private final AtomicFile file;
    PlaybackStateStore(Context context) { file=new AtomicFile(new File(context.getFilesDir(),"playback-state.json")); }
    JSONObject read() {
        try { byte[] bytes=file.readFully();if(bytes.length>4_000_000)return new JSONObject();JSONObject value=new JSONObject(new String(bytes,StandardCharsets.UTF_8));return value.optInt("version")==1?value:new JSONObject(); }
        catch(Exception absent) { return new JSONObject(); }
    }
    void write(JSONObject state) {
        if (state != null) writeJson(state.toString());
    }
    synchronized void writeJson(String json) {
        if (json == null) return;
        FileOutputStream out=null;
        try { byte[] bytes=json.getBytes(StandardCharsets.UTF_8);if(bytes.length>4_000_000)throw new IllegalStateException("Queue state is too large");out=file.startWrite();out.write(bytes);file.finishWrite(out); }
        catch(Exception failure) { if(out!=null)file.failWrite(out);Log.w("BreezePlayback","Could not save local playback state",failure); }
    }
}
