package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import androidx.media3.common.MediaItem;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 33, application = Application.class)
public final class NativeQueueTest {
    private JSONObject track(String recording, String slot, String origin) {
        return PlaybackService.object("id", recording, "title", recording, "artist", "Queue QA", "duration", 60,
                "source", "youtube", "kind", "music", "queueId", slot, "queueOrigin", origin);
    }
    private NativeQueue fixture() {
        NativeQueue queue = new NativeQueue();
        queue.replace(new JSONArray().put(track("A", "a1", "context")).put(track("B", "b1", "manual"))
                .put(track("A", "a2", "manual")).put(track("C", "c1", "autoplay")), 0, false);
        return queue;
    }
    @Test public void autoplayPrunesAgainstHistoryCurrentAllManualEntriesAndItself() {
        NativeQueue queue = new NativeQueue();
        queue.replace(new JSONArray().put(track("H", "h1", "context")).put(track("A", "a1", "context"))
                .put(track("H", "ha", "autoplay")).put(track("A", "aa", "autoplay"))
                .put(track("B", "ba", "autoplay")).put(track("C", "c1", "autoplay"))
                .put(track("C", "c2", "autoplay")).put(track("B", "b1", "manual"))
                .put(track("B", "b2", "manual")), 1, false);
        assertEquals("[\"h1\",\"a1\",\"c1\",\"b1\",\"b2\"]", ids(queue));
        queue.edit(PlaybackService.object("action", "playNext", "tracks", new JSONArray().put(track("C", "cm1", "context")).put(track("C", "cm2", "context"))));
        assertEquals("[\"h1\",\"a1\",\"cm1\",\"cm2\",\"b1\",\"b2\"]", ids(queue));
        queue.entries.add(track("B", "stale", "autoplay")); queue.pruneAutoplay();
        assertEquals(6, queue.entries.size()); assertEquals("a1", queue.current().optString("queueId"));
    }
    private JSONObject edit(String action, String id) { return PlaybackService.object("action", action, "queueId", id); }
    private String ids(NativeQueue queue) {
        JSONArray ids = new JSONArray(); for (JSONObject entry : queue.entries) ids.put(entry.optString("queueId")); return ids.toString();
    }
    private void rejected(NativeQueue queue, JSONObject payload) {
        String before = ids(queue); int cursor = queue.index;
        try { queue.edit(payload); fail("Invalid queue edit was accepted: " + payload); } catch (IllegalArgumentException expected) { }
        assertEquals(before, ids(queue)); assertEquals(cursor, queue.index);
    }
    @Test public void normalizationClonesTracksAndRepairsDuplicateEntryIds() throws Exception {
        JSONObject original = track("A", "same", "context");
        NativeQueue queue = new NativeQueue();
        queue.replace(new JSONArray().put(original).put(original), 0, false);
        assertEquals("same", queue.entries.get(0).getString("queueId"));
        assertNotEquals("same", queue.entries.get(1).getString("queueId"));
        assertNotSame(queue.entries.get(0), queue.entries.get(1)); assertNotSame(original, queue.entries.get(0));
        String stable = ids(queue); queue.replace(new JSONArray(queue.entries), 0, true); assertEquals(stable, ids(queue));
    }
    @Test public void duplicateRemovalAndMoveTargetOneOccurrence() throws Exception {
        NativeQueue queue = fixture();
        queue.edit(PlaybackService.object("action", "move", "queueId", "a2", "beforeId", "b1"));
        assertEquals("[\"a1\",\"a2\",\"b1\",\"c1\"]", ids(queue));
        queue.edit(edit("remove", "a2"));
        assertEquals("[\"a1\",\"b1\",\"c1\"]", ids(queue)); assertEquals(0, queue.index);
    }
    @Test public void explicitAdditionsRemainBeforeAutoplayAndBecomeManual() throws Exception {
        NativeQueue queue = fixture();
        queue.edit(PlaybackService.object("action", "enqueue", "tracks", new JSONArray().put(track("D", "d1", "autoplay"))));
        assertEquals("[\"a1\",\"b1\",\"a2\",\"d1\",\"c1\"]", ids(queue));
        assertEquals("manual", queue.entries.get(3).getString("queueOrigin"));
        queue.edit(PlaybackService.object("action", "playNext", "tracks", new JSONArray().put(track("E", "e1", "context"))));
        assertEquals("e1", queue.entries.get(1).getString("queueId")); assertEquals("manual", queue.entries.get(1).getString("queueOrigin"));
        assertEquals("a1", queue.current().getString("queueId"));
    }
    @Test public void invalidEditsProtectHistoryCurrentAndSectionBoundaries() {
        NativeQueue queue = fixture(); queue.index = 1;
        rejected(queue, edit("remove", "a1")); rejected(queue, edit("remove", "b1"));
        rejected(queue, PlaybackService.object("action", "move", "queueId", "a2", "beforeId", "b1"));
        rejected(queue, PlaybackService.object("action", "move", "queueId", "c1", "beforeId", "a2"));
        queue.entries.add(track("D", "d1", "autoplay"));
        rejected(queue, PlaybackService.object("action", "move", "queueId", "a2", "beforeId", "d1"));
        rejected(queue, edit("select", "missing"));
    }
    @Test public void movingToSelfIsNoOpAndMovingManualToEndStopsBeforeAutoplay() {
        NativeQueue queue = fixture(); String before = ids(queue);
        queue.edit(PlaybackService.object("action", "move", "queueId", "a2", "beforeId", "a2")); assertEquals(before, ids(queue));
        queue.edit(edit("move", "b1")); assertEquals("[\"a1\",\"a2\",\"b1\",\"c1\"]", ids(queue));
        queue.edit(PlaybackService.object("action", "move", "queueId", "a2", "beforeId", "c1"));
        assertEquals("[\"a1\",\"b1\",\"a2\",\"c1\"]", ids(queue));
    }
    @Test public void clearRetainsHistoryCurrentAndSupportsAnUnstartedQueue() {
        NativeQueue queue = fixture(); queue.index = 1; queue.edit(edit("clear", ""));
        assertEquals("[\"a1\",\"b1\"]", ids(queue)); assertEquals(1, queue.index);
        queue.edit(edit("clear", "")); assertEquals(2, queue.entries.size());
        queue.index = -1; queue.edit(edit("clear", "")); assertTrue(queue.entries.isEmpty()); assertEquals(-1, queue.index);
    }
    @Test public void selectingDuplicateHonorsEntryIdAndConsecutiveDuplicatesStayIndependent() throws Exception {
        NativeQueue queue = fixture(); JSONObject selected = queue.edit(edit("select", "a2"));
        JSONObject playback = queue.selectForPlay(selected, "A", false);
        // a2 moves up to play right after a1; b1 stays up next.
        assertEquals(1, queue.index); assertEquals("a2", playback.getString("queueId"));
        assertEquals("[\"a1\",\"a2\",\"b1\",\"c1\"]", ids(queue));
        queue.replace(new JSONArray().put(track("A", "a1", "context")).put(track("A", "a2", "manual")), 0, false);
        selected = queue.edit(edit("select", "a2")); assertEquals(1, queue.index); assertEquals("a2", selected.getString("queueId"));
    }
    @Test public void tappingAnUpcomingEntryPlaysItNowAndKeepsTheOthersInOrder() {
        NativeQueue queue = new NativeQueue();
        queue.replace(new JSONArray().put(track("A", "a", "manual")).put(track("B", "b", "manual"))
                .put(track("C", "c", "manual")).put(track("D", "d1", "manual")).put(track("D", "d2", "manual")), 0, false);
        queue.edit(edit("select", "d2"));
        assertEquals("[\"a\",\"d2\",\"b\",\"c\",\"d1\"]", ids(queue)); assertEquals(1, queue.index);
        queue.edit(edit("select", "a"));
        assertEquals("[\"d2\",\"a\",\"b\",\"c\",\"d1\"]", ids(queue)); assertEquals(1, queue.index);
        queue.index = -1; queue.edit(edit("select", "c"));
        assertEquals("[\"c\",\"d2\",\"a\",\"b\",\"d1\"]", ids(queue)); assertEquals(0, queue.index);
    }
    private JSONObject suggestion(String recording, String slot) throws Exception { return track(recording, slot, "autoplay").put("autoplayChain", "S"); }
    @Test public void takingSuggestionsKeepsTheOthersAndTheRadioAnchor() throws Exception {
        // 0.6.65: adding a song from the suggestions refreshed the whole list, so only one could be picked.
        NativeQueue queue = new NativeQueue();
        queue.replace(new JSONArray().put(track("S", "s", "context")).put(suggestion("A", "a")).put(suggestion("B", "b"))
                .put(suggestion("C", "c")).put(suggestion("D", "d")).put(suggestion("E", "e")), 0, false);
        queue.edit(edit("promote", "c"));
        assertEquals("[\"s\",\"c\",\"a\",\"b\",\"d\",\"e\"]", ids(queue));
        JSONObject taken = queue.entries.get(1);
        assertEquals("manual", taken.optString("queueOrigin")); assertEquals("S", taken.optString("autoplayChain"));
        assertTrue(NativeAutoplay.takenSuggestion(taken));
        queue.edit(edit("promote", "a")); queue.edit(edit("promote", "e"));
        assertEquals("[\"s\",\"c\",\"a\",\"e\",\"b\",\"d\"]", ids(queue));
        assertEquals("taken suggestions do not move the anchor", 0, NativeAutoplay.anchorIndex(queue.entries, queue.index));
        try { queue.edit(edit("promote", "a")); fail("a taken suggestion cannot be taken again"); }
        catch (IllegalArgumentException expected) { assertEquals("That suggestion is no longer available.", expected.getMessage()); }
        // A song added from search still becomes the anchor; suggestions taken after it do not replace it.
        queue.edit(PlaybackService.object("action", "enqueue", "tracks", new JSONArray().put(track("X", "x", "manual"))));
        queue.edit(edit("promote", "b"));
        assertEquals("X", queue.entries.get(NativeAutoplay.anchorIndex(queue.entries, queue.index)).optString("id"));
    }
    @Test public void legacyReplacementKeepsDuplicateOccurrenceAndCurrentCursor() throws Exception {
        NativeQueue queue = fixture(); queue.index = 2;
        JSONArray legacy = new JSONArray();
        for (JSONObject entry : queue.entries) { JSONObject old = NativeQueue.copy(entry); old.remove("queueId"); legacy.put(old); }
        queue.replace(legacy, 0, true);
        assertEquals(2, queue.index); assertEquals("a2", queue.current().getString("queueId"));
        try { queue.replace(new JSONArray().put(track("B", "b1", "context")), 0, true); fail("Current entry removed"); } catch (IllegalArgumentException expected) { }
        assertEquals(2, queue.index); assertEquals(4, queue.entries.size());
    }
    @Test public void removingPlayedDuplicateKeepsCurrentEntryAndLoadedAudio() throws Exception {
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            NativeQueue queue = fixture();
            service.setQueue(PlaybackService.object("tracks", new JSONArray(queue.entries), "index", 2));
            java.lang.reflect.Field track = PlaybackService.class.getDeclaredField("track");
            track.setAccessible(true);
            track.set(service, NativeQueue.copy(queue.entries.get(2)));
            service.player.setMediaItem(new MediaItem.Builder().setMediaId("A").setUri("asset:///audio/first-light.wav").build());
            service.player.seekTo(12345);
            MediaItem loaded = service.player.getCurrentMediaItem();
            assertThrows(IllegalArgumentException.class, () -> service.queueEdit(edit("removePlayed", "a2")));
            assertThrows(IllegalArgumentException.class, () -> service.queueEdit(edit("removePlayed", "c1")));

            JSONObject snapshot = service.queueEdit(edit("removePlayed", "a1"));
            assertSame(loaded, service.player.getCurrentMediaItem());
            assertEquals(12345, service.player.getCurrentPosition());
            assertEquals("a2", snapshot.getJSONObject("track").getString("queueId"));
            assertEquals(1, snapshot.getInt("queueIndex"));
            JSONArray entries = snapshot.getJSONArray("queue");
            assertEquals(3, entries.length());
            assertEquals("b1", entries.getJSONObject(0).getString("queueId"));
            assertEquals("a2", entries.getJSONObject(1).getString("queueId"));
            assertEquals("c1", entries.getJSONObject(2).getString("queueId"));
        } finally { service.onDestroy(); }
    }
    @Test public void clearingPlayedEntriesKeepsCurrentEntryAndLoadedAudio() throws Exception {
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            NativeQueue queue = fixture();
            service.setQueue(PlaybackService.object("tracks", new JSONArray(queue.entries), "index", 2));
            java.lang.reflect.Field track = PlaybackService.class.getDeclaredField("track");
            track.setAccessible(true);
            track.set(service, NativeQueue.copy(queue.entries.get(2)));
            service.player.setMediaItem(new MediaItem.Builder().setMediaId("A").setUri("asset:///audio/first-light.wav").build());
            service.player.seekTo(12345);
            MediaItem loaded = service.player.getCurrentMediaItem();

            JSONObject snapshot = service.queueEdit(PlaybackService.object("action", "clearPlayed"));
            assertSame(loaded, service.player.getCurrentMediaItem());
            assertEquals(12345, service.player.getCurrentPosition());
            assertEquals("a2", snapshot.getJSONObject("track").getString("queueId"));
            assertEquals(0, snapshot.getInt("queueIndex"));
            JSONArray entries = snapshot.getJSONArray("queue");
            assertEquals(2, entries.length());
            assertEquals("a2", entries.getJSONObject(0).getString("queueId"));
            assertEquals("c1", entries.getJSONObject(1).getString("queueId"));
        } finally { service.onDestroy(); }
    }
    @Test public void serviceEditsPreserveLoadedAudioPositionVolumeAndCurrentEntry() throws Exception {
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            NativeQueue queue = fixture();
            service.setQueue(PlaybackService.object("tracks", new JSONArray(queue.entries), "index", 0, "autoplay", true, "repeat", "all"));
            java.lang.reflect.Field track = PlaybackService.class.getDeclaredField("track"); track.setAccessible(true); track.set(service, NativeQueue.copy(queue.entries.get(0)));
            service.player.setMediaItem(new MediaItem.Builder().setMediaId("A").setUri("asset:///audio/first-light.wav").build());
            service.player.seekTo(12345); service.player.setVolume(0.37f);
            MediaItem loaded = service.player.getCurrentMediaItem(); long position = service.player.getCurrentPosition();
            service.queueEdit(PlaybackService.object("action", "move", "queueId", "a2", "beforeId", "b1"));
            service.queueEdit(edit("remove", "a2"));
            try { service.queueEdit(PlaybackService.object("action", "remove", "queueId", "a1", "autoplay", false)); fail("Current entry removed"); } catch (IllegalArgumentException expected) { }
            assertTrue(new JSONObject(PlaybackService.latestSnapshot).getBoolean("autoplay"));
            JSONObject snapshot = service.queueEdit(PlaybackService.object("action", "clear", "autoplay", false, "repeat", "off"));
            assertSame(loaded, service.player.getCurrentMediaItem()); assertEquals(position, service.player.getCurrentPosition());
            assertEquals(0.37f, service.player.getVolume(), 0.0001f); assertFalse(service.player.getPlayWhenReady());
            assertEquals("a1", snapshot.getJSONObject("track").getString("queueId"));
            assertEquals(0, snapshot.getInt("queueIndex")); assertEquals(1, snapshot.getJSONArray("queue").length()); assertFalse(snapshot.getBoolean("autoplay"));
            assertEquals("off", snapshot.getString("repeat"));
            java.lang.reflect.Method advance = PlaybackService.class.getDeclaredMethod("advance", boolean.class); advance.setAccessible(true); advance.invoke(service, false);
            assertSame(loaded, service.player.getCurrentMediaItem()); assertEquals(position, service.player.getCurrentPosition());
            service.emit(); assertFalse(new JSONObject(PlaybackService.latestSnapshot).getBoolean("loading"));
        } finally { service.onDestroy(); }
    }
    @Test public void serviceAutoplayConfigurationIsExplicitAndDisabledTailDoesNotStart() throws Exception {
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            service.emit(); assertFalse(new JSONObject(PlaybackService.latestSnapshot).getBoolean("autoplayConfigured"));
            try { service.queueEdit(PlaybackService.object("action", "remove", "queueId", "missing", "autoplay", false)); fail("Missing entry removed"); } catch (IllegalArgumentException expected) { }
            service.emit(); assertFalse(new JSONObject(PlaybackService.latestSnapshot).getBoolean("autoplayConfigured"));
            service.remoteCommand("autoplay", PlaybackService.object("value", false));
            JSONObject configured = new JSONObject(PlaybackService.latestSnapshot);
            assertTrue(configured.getBoolean("autoplayConfigured")); assertFalse(configured.getBoolean("autoplay"));
            JSONObject current = track("A", "a1", "context");
            service.setQueue(PlaybackService.object("tracks", new JSONArray().put(current).put(track("C", "c1", "autoplay")), "index", 0));
            java.lang.reflect.Field track = PlaybackService.class.getDeclaredField("track"); track.setAccessible(true); track.set(service, current);
            service.player.setMediaItem(new MediaItem.Builder().setMediaId("A").setUri("asset:///audio/first-light.wav").build());
            service.player.seekTo(4567); MediaItem loaded = service.player.getCurrentMediaItem();
            java.lang.reflect.Method advance = PlaybackService.class.getDeclaredMethod("advance", boolean.class); advance.setAccessible(true);
            advance.invoke(service, false);
            service.setQueue(PlaybackService.object("shuffle", true)); advance.invoke(service, false);
            assertSame(loaded, service.player.getCurrentMediaItem()); assertEquals(4567, service.player.getCurrentPosition());
            service.emit(); assertEquals(0, new JSONObject(PlaybackService.latestSnapshot).getInt("queueIndex"));
        } finally { service.onDestroy(); }
    }
    @Test public void servicePlayKeepsExplicitDuplicateSlotAfterRepairingLegacyQueueIds() throws Exception {
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            JSONObject first = track("first-light", "same", "context"); first.put("source", "local-demo");
            JSONObject second = track("slow-orbit", "middle", "context"); second.put("source", "local-demo");
            JSONArray entries = new JSONArray().put(first).put(second).put(NativeQueue.copy(first));
            service.play(PlaybackService.object("id", "first-light", "track", first, "queue", entries, "index", 2), () -> { }, error -> { });
            JSONObject state = new JSONObject(PlaybackService.latestSnapshot);
            assertEquals(2, state.getInt("queueIndex"));
            String selectedId = state.getJSONArray("queue").getJSONObject(2).getString("queueId");
            assertNotEquals("same", selectedId); assertEquals(selectedId, state.getJSONObject("track").getString("queueId"));
        } finally { service.onDestroy(); }
    }
    @Test public void nativeQueueContentVersionAndServiceCachedQueueJsonAvoidRedundantSerialization() throws Exception {
        NativeQueue q = new NativeQueue();
        long v0 = q.contentVersion;
        q.replace(new JSONArray().put(track("a", "q1", "context")).put(track("b", "q2", "manual")), 0, false);
        assertTrue(q.contentVersion > v0);
        long vAfterReplace = q.contentVersion;
        q.pruneAutoplay(); // no-op
        assertEquals(vAfterReplace, q.contentVersion);
        q.edit(PlaybackService.object("action", "clear"));
        assertTrue(q.contentVersion > vAfterReplace);

        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            service.setQueue(PlaybackService.object("tracks", new JSONArray().put(track("A", "a1", "context")).put(track("B", "b1", "manual")), "index", 0));
            String first = service.cachedQueueJson();
            String second = service.cachedQueueJson();
            assertSame("Unchanged queue should reuse exact cached String", first, second);

            // Paused with deadline == 0 -> emitTick() is a no-op
            long beforeAt = PlaybackService.latestSnapshotAt;
            Thread.sleep(2);
            service.emitTick();
            assertEquals(beforeAt, PlaybackService.latestSnapshotAt);

            // Queue mutation invalidates cachedQueueJson()
            service.queueEdit(PlaybackService.object("action", "remove", "queueId", "b1"));
            String third = service.cachedQueueJson();
            assertNotSame(first, third);
            assertEquals(1, new JSONArray(third).length());
        } finally { service.onDestroy(); }
    }
}
