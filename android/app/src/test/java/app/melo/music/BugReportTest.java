package app.melo.music;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import android.app.Application;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

/** 0.6.46: "Report a problem" never sends stream links, tokens, passwords, emails or addresses. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class)
public class BugReportTest {
    @Test public void redactsPrivateDetailsButKeepsTheUsefulPart() {
        String raw = "GET https://rr3---sn-abc.googlevideo.com/videoplayback?expire=1&ip=189.1.2.3&sig=AAA failed 403\n"
                + "Authorization: Bearer eyJhbGciOi.abc.def\n"
                + "{\"accessToken\":\"secret-value\",\"refreshToken\":\"r1\",\"password\":\"hunter2\"}\n"
                + "token=abc123&x=1 cookie: SID=zzz\n"
                + "signed in as listener@example.com from 192.168.15.14\n"
                + "I BreezePlayback: Native related fill entries=3";
        String clean = BugReport.redact(raw);
        assertTrue(clean.contains("https://rr3---sn-abc.googlevideo.com/videoplayback?[…] failed 403"));
        for (String secret : new String[]{"sig=AAA", "189.1.2.3", "eyJhbGciOi", "secret-value", "r1\"", "hunter2", "abc123", "SID=zzz", "listener@example.com", "192.168.15.14"})
            assertFalse(secret + " leaked: " + clean, clean.contains(secret));
        assertTrue(clean.contains("Native related fill entries=3"));
    }

    @Test public void playbackSummaryKeepsScalarsAndTheCurrentTrackOnly() throws Exception {
        String snapshot = "{\"playing\":true,\"currentTime\":12.5,\"queueIndex\":1,\"track\":{\"id\":\"aaaaaaaaaaa\",\"title\":\"Song\",\"artist\":\"Artist\",\"url\":\"https://x/y?sig=1\"},"
                + "\"queue\":[{\"id\":\"a\"},{\"id\":\"b\"}],\"autoplayContext\":{\"dislikedIds\":[\"c\"]}}";
        JSONObject summary = new JSONObject(BugReport.playbackSummary(snapshot));
        assertTrue(summary.getBoolean("playing"));
        assertEquals(2, summary.getInt("queueLength"));
        assertEquals("Song", summary.getJSONObject("track").getString("title"));
        assertFalse(summary.getJSONObject("track").has("url"));
        assertFalse(summary.has("autoplayContext"));
    }

    @Test public void logcatKeepsBreezeTagsAndOnlyWarningsFromTheRest() {
        java.util.List<String> command = BugReport.logcatCommand(1234);
        assertEquals("1234", command.get(command.indexOf("--pid") + 1));
        for (String tag : new String[]{"BreezePlayback", "BreezePlaybackTiming", "BreezeTogether", "BreezeTV", "BreezeProfile"})
            assertTrue(tag + " missing", command.contains(tag + ":V"));
        assertEquals("*:W", command.get(command.size() - 1));
    }

    @Test public void bodyCarriesDescriptionVersionAndCappedLogs() throws Exception {
        StringBuilder web = new StringBuilder();
        for (int i = 0; i < 30_000; i++) web.append("line ").append(i).append(" me@example.com\n");
        JSONObject body = BugReport.body(RuntimeEnvironment.getApplication(), PlaybackService.object("description", "  Autoplay is stuck  ", "webLogs", web.toString()));
        assertEquals("Autoplay is stuck", body.getString("description"));
        assertEquals("android", body.getString("platform"));
        assertEquals(BuildConfig.VERSION_NAME, body.getString("appVersion"));
        assertTrue(body.getString("logs").length() <= BugReport.MAX_LOG_CHARS + 40);
        assertFalse(body.getString("logs").contains("me@example.com"));
    }
}
