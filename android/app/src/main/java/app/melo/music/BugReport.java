package app.melo.music;

import android.content.Context;
import android.content.res.Configuration;
import android.os.Build;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.Iterator;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;
import org.json.JSONObject;

/** 0.6.46: "Report a problem". Collects this app's own recent logs and redacts private details. */
final class BugReport {
    static final int MAX_LOG_CHARS = 240_000;
    private BugReport() { }

    static String platform(Context context) {
        int type = context.getResources().getConfiguration().uiMode & Configuration.UI_MODE_TYPE_MASK;
        return type == Configuration.UI_MODE_TYPE_TELEVISION ? "android-tv" : "android";
    }

    static String device() {
        return (Build.MANUFACTURER + " " + Build.MODEL).trim() + " · Android " + Build.VERSION.RELEASE + " (SDK " + Build.VERSION.SDK_INT + ")";
    }

    /** The report body: description plus interface log, Android log and a playback summary, redacted and capped. */
    static JSONObject body(Context context, JSONObject payload) throws Exception {
        StringBuilder logs = new StringBuilder();
        logs.append("== Playback ==\n").append(playbackSummary(PlaybackService.latestSnapshot)).append('\n');
        String web = payload.optString("webLogs");
        if (!web.isEmpty()) logs.append("== Interface ==\n").append(web).append('\n');
        logs.append("== Android ==\n").append(logcat());
        return PlaybackService.object(
                "description", payload.optString("description").trim(),
                "platform", platform(context),
                "appVersion", BuildConfig.VERSION_NAME,
                "device", device(),
                "logs", tail(redact(logs.toString()), MAX_LOG_CHARS));
    }

    /** Scalar playback fields plus the current track's id, title and artist; never full queue objects. */
    static String playbackSummary(String snapshot) {
        try {
            JSONObject state = new JSONObject(snapshot == null || snapshot.isEmpty() ? "{}" : snapshot), out = new JSONObject();
            for (Iterator<String> keys = state.keys(); keys.hasNext(); ) {
                String key = keys.next();
                Object value = state.opt(key);
                if (!(value instanceof JSONObject) && !(value instanceof JSONArray)) out.put(key, value);
            }
            JSONObject track = state.optJSONObject("track");
            if (track != null) out.put("track", PlaybackService.object("id", track.optString("id"), "title", track.optString("title"),
                    "artist", track.optString("artist"), "queueOrigin", track.optString("queueOrigin")));
            JSONArray queue = state.optJSONArray("queue");
            if (queue != null) out.put("queueLength", queue.length());
            return out.toString(1);
        } catch (Exception error) {
            return "unavailable: " + error.getClass().getSimpleName();
        }
    }

    /** Breeze's own log tags. Logcat cannot match a prefix, so list any new tag here. */
    static final String[] OWN_TAGS = {"BreezePlayback", "BreezePlaybackTiming", "BreezeTogether", "BreezeTV", "BreezeProfile"};

    /**
     * 0.6.51: keep every line from Breeze's own tags, but only warnings and errors from the
     * rest of the process (Android's view, input and graphics chatter filled 0.6.47 reports).
     */
    static java.util.List<String> logcatCommand(int pid) {
        java.util.List<String> command = new java.util.ArrayList<>(java.util.Arrays.asList(
                "logcat", "-d", "-v", "threadtime", "-t", "3000", "--pid", String.valueOf(pid)));
        for (String tag : OWN_TAGS) command.add(tag + ":V");
        command.add("*:W");
        return command;
    }

    /** This process's own log lines (Android lets an app read its own), newest last. */
    static String logcat() {
        try {
            Process process = new ProcessBuilder(logcatCommand(android.os.Process.myPid())).redirectErrorStream(true).start();
            ArrayDeque<String> lines = new ArrayDeque<>();
            int size = 0;
            try (BufferedReader reader = new BufferedReader(new InputStreamReader(process.getInputStream(), StandardCharsets.UTF_8))) {
                for (String line; (line = reader.readLine()) != null; ) {
                    lines.addLast(line);
                    size += line.length() + 1;
                    while (size > MAX_LOG_CHARS && !lines.isEmpty()) size -= lines.removeFirst().length() + 1;
                }
            }
            process.waitFor(5, TimeUnit.SECONDS);
            return String.join("\n", lines);
        } catch (Exception error) {
            return "logcat unavailable: " + error.getClass().getSimpleName();
        }
    }

    /** Removes link parameters (stream signatures, addresses), tokens, passwords, emails and IP addresses. */
    static String redact(String text) {
        if (text == null) return "";
        return text
                .replaceAll("(https?://[^\\s?#\"'<>]+)[?#][^\\s\"'<>]*", "$1?[…]")
                .replaceAll("(?i)(bearer\\s+)[A-Za-z0-9._~+/=-]+", "$1[redacted]")
                .replaceAll("(?i)(\"[a-z_]*(?:token|password|secret|cookie)[a-z_]*\"\\s*:\\s*\")[^\"]*", "$1[redacted]")
                .replaceAll("(?i)((?:token|password|secret|cookie)[a-z_]*\\s*[=:]\\s*)[^\\s,;&\"']+", "$1[redacted]")
                .replaceAll("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", "[email]")
                .replaceAll("\\b\\d{1,3}(?:\\.\\d{1,3}){3}\\b", "[ip]");
    }

    static String tail(String text, int max) {
        return text.length() <= max ? text : "[…earlier lines trimmed…]\n" + text.substring(text.length() - max);
    }
}
