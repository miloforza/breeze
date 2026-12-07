package app.melo.music;

import android.content.Context;
import android.util.AtomicFile;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Iterator;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Versioned local profile document with atomic persistence. Today it holds podcast progress records (see PodcastProgress).
 * The file name, "enabled" flag and merge clocks stay as they were so documents written by earlier releases keep loading.
 */
public final class ProfileSyncStore {
    public static final int MAX_BYTES = 4 * 1024 * 1024;
    static final long MAX_INTEGER = 9_007_199_254_740_991L;
    private static ProfileSyncStore instance;
    private final AtomicFile file;
    private boolean enabled;
    private long revision;
    private JSONObject document = PlaybackService.object("version", 1, "clock", 0, "records", new JSONObject());
    private String storageError;

    public static synchronized ProfileSyncStore get(Context context) {
        if (instance == null) instance = new ProfileSyncStore(context.getApplicationContext());
        return instance;
    }
    ProfileSyncStore(Context context) {
        file = new AtomicFile(new File(context.getFilesDir(), "profile-sync.json"));
        try {
            byte[] bytes = file.readFully();
            if (bytes.length > MAX_BYTES + 1024) throw new IOException("Profile store is too large.");
            JSONObject saved = new JSONObject(new String(bytes, StandardCharsets.UTF_8));
            validateJson(saved);
            enabled = saved.optBoolean("enabled", false);
            revision = integer(saved.opt("revision"), "revision");
            if (!saved.isNull("document")) document = validateDocument(saved.getJSONObject("document"));
            if (!BuildConfig.PROFILE_SYNC_ENABLED && enabled) save(false, revision, document);
        } catch (FileNotFoundException empty) { }
        catch (Exception corrupt) { enabled = false; storageError = "The saved sync document could not be read. Your listening library has not been changed."; }
    }
    static long integer(Object value, String name) {
        if (!(value instanceof Number)) throw new IllegalArgumentException("A valid " + name + " is required.");
        double number = ((Number) value).doubleValue();
        if (!Double.isFinite(number) || number < 0 || number > MAX_INTEGER || number != Math.floor(number)) {
            throw new IllegalArgumentException("A valid " + name + " is required.");
        }
        return ((Number) value).longValue();
    }
    static void validateJson(Object value) { walk(value, 0, new int[]{0}); }
    private static void walk(Object value, int depth, int[] nodes) {
        if (depth > 64 || ++nodes[0] > 250_000) throw new IllegalArgumentException("The sync document is too complex.");
        if (value == null || value == JSONObject.NULL || value instanceof String || value instanceof Boolean) return;
        if (value instanceof Number) {
            if (!Double.isFinite(((Number) value).doubleValue())) throw new IllegalArgumentException("The sync document contains an invalid number.");
            return;
        }
        if (value instanceof JSONArray) {
            JSONArray array = (JSONArray) value;
            if (array.length() > 50_000) throw new IllegalArgumentException("The sync document contains too many items.");
            for (int i = 0; i < array.length(); i++) walk(array.opt(i), depth + 1, nodes);
            return;
        }
        if (value instanceof JSONObject) {
            JSONObject object = (JSONObject) value;
            if (object.length() > 50_000) throw new IllegalArgumentException("The sync document contains too many fields.");
            Iterator<String> keys = object.keys();
            while (keys.hasNext()) {
                String key = keys.next();
                if (key.length() > 4096 || key.equals("__proto__") || key.equals("constructor") || key.equals("prototype")) {
                    throw new IllegalArgumentException("The sync document contains an unsupported field.");
                }
                walk(object.opt(key), depth + 1, nodes);
            }
            return;
        }
        throw new IllegalArgumentException("The sync document contains unsupported data.");
    }
    static JSONObject validateDocument(JSONObject value) {
        if (value == null) throw new IllegalArgumentException("A profile sync document is required.");
        validateJson(value);
        if (integer(value.opt("version"), "document version") != 1 || !(value.opt("records") instanceof JSONObject)) {
            throw new IllegalArgumentException("This profile sync document version is not supported.");
        }
        integer(value.opt("clock"), "profile clock");
        JSONObject records=value.optJSONObject("records");
        if(records.length()>40_000)throw new IllegalArgumentException("The shared profile contains too many changes.");
        Iterator<String> names=records.keys();
        while(names.hasNext()) {
            JSONObject record=records.optJSONObject(names.next());JSONArray stamp=record==null?null:record.optJSONArray("clock");
            if(stamp==null||stamp.length()!=2||integer(stamp.opt(0),"change clock")<1||integer(stamp.opt(0),"change clock")>1_000_000_000_000L
                    ||!(stamp.opt(1) instanceof String)||!stamp.optString(1).matches("[A-Za-z0-9_-]{1,80}")||!record.has("value"))throw new IllegalArgumentException("The shared profile contains an invalid change.");
        }
        String text = value.toString();
        if (text.getBytes(StandardCharsets.UTF_8).length > MAX_BYTES) throw new IllegalArgumentException("The sync document is too large (maximum 4 MiB).");
        try { return new JSONObject(text); } catch (Exception impossible) { throw new IllegalArgumentException("The sync document could not be read."); }
    }
    private void healthy() {
        if (storageError != null) throw new IllegalStateException(storageError);
    }
    public synchronized JSONObject read() {
        JSONObject result = PlaybackService.object("enabled", enabled, "revision", revision,
                "document", document == null ? JSONObject.NULL : NativeQueue.copy(document));
        if (storageError != null) try { result.put("error", storageError); } catch (Exception ignored) { }
        return result;
    }
    private void save(boolean nextEnabled, long nextRevision, JSONObject nextDocument) {
        JSONObject saved = PlaybackService.object("version", 1, "enabled", nextEnabled, "revision", nextRevision,
                "document", nextDocument == null ? JSONObject.NULL : nextDocument);
        FileOutputStream output = null;
        try {
            output = file.startWrite(); output.write(saved.toString().getBytes(StandardCharsets.UTF_8)); file.finishWrite(output);
        } catch (IOException error) {
            if (output != null) file.failWrite(output);
            throw new IllegalStateException("The sync document could not be saved. Check free storage.", error);
        }
        enabled = nextEnabled; revision = nextRevision; document = nextDocument;
    }
    /** Merges local records (podcast progress) into the saved document. */
    public synchronized JSONObject pending(JSONObject incoming) {
        healthy();JSONObject next=merge(document,validateDocument(incoming));
        if(!document.toString().equals(next.toString())) {
            if(revision>=MAX_INTEGER)throw new IllegalStateException("The profile revision limit has been reached.");
            save(enabled,revision+1,next);
        }
        return read();
    }
    static JSONObject merge(JSONObject left,JSONObject right) {
        JSONObject a=validateDocument(left),b=validateDocument(right),records=new JSONObject();
        java.util.TreeSet<String> names=new java.util.TreeSet<>();a.optJSONObject("records").keys().forEachRemaining(names::add);b.optJSONObject("records").keys().forEachRemaining(names::add);long clock=0;
        try {
            for(String name:names) {
                JSONObject old=a.getJSONObject("records").optJSONObject(name),incoming=b.getJSONObject("records").optJSONObject(name),winner=old;
                if(old==null)winner=incoming;
                else if(incoming!=null) {
                    JSONArray x=old.getJSONArray("clock"),y=incoming.getJSONArray("clock");int order=Long.compare(y.getLong(0),x.getLong(0));if(order==0)order=y.getString(1).compareTo(x.getString(1));
                    if(order>0||order==0&&recordText(incoming).compareTo(recordText(old))>0)winner=incoming;
                }
                JSONObject normalized=new JSONObject(recordText(winner));records.put(name,normalized);clock=Math.max(clock,normalized.getJSONArray("clock").getLong(0));
            }
            return validateDocument(PlaybackService.object("version",1,"clock",clock,"records",records));
        } catch(org.json.JSONException invalid){throw new IllegalArgumentException("The shared profile could not be merged.",invalid);}
    }
    private static String recordText(JSONObject record) throws org.json.JSONException {
        JSONObject normalized=PlaybackService.object("clock",record.getJSONArray("clock"),"value",record.get("value"));
        if(record.optBoolean("deleted"))normalized.put("deleted",true);return normalized.toString();
    }
}
