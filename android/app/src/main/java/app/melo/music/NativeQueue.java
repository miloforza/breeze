package app.melo.music;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import org.json.JSONArray;
import org.json.JSONObject;

/** Queue entries have identities independent of their recording IDs. Main-thread owned. */
final class NativeQueue {
    final List<JSONObject> entries = new ArrayList<>();
    int index = -1;
    long contentVersion;
    static JSONObject copy(JSONObject value) {
        try { return new JSONObject(value.toString()); }
        catch (Exception error) { throw new IllegalArgumentException("This queue entry could not be read.", error); }
    }
    private static String origin(String value) { return value.matches("manual|context|autoplay") ? value : "context"; }
    private static String queueId(JSONObject entry) {
        String value = entry.optString("queueId");
        return value.matches("[A-Za-z0-9_.:-]{1,128}") ? value : "";
    }
    static JSONObject normalize(JSONObject track, Set<String> used, String forcedOrigin) {
        if (track == null || track.optString("id").isEmpty()) throw new IllegalArgumentException("Choose a recording for this queue entry.");
        JSONObject entry = copy(track);
        String id = queueId(entry);
        if (id.isEmpty() || used.contains(id)) id = UUID.randomUUID().toString();
        used.add(id);
        try { entry.put("queueId", id).put("queueOrigin", forcedOrigin == null ? origin(entry.optString("queueOrigin")) : forcedOrigin); }
        catch (Exception impossible) { throw new IllegalStateException(impossible); }
        return entry;
    }
    JSONObject current() { return index >= 0 && index < entries.size() ? entries.get(index) : null; }
    void pruneAutoplay() {
        Set<String> selected = new HashSet<>();
        for (int i = 0; i < entries.size(); i++) if (i <= index || !entries.get(i).optString("queueOrigin").equals("autoplay")) selected.add(entries.get(i).optString("id"));
        for (int i = Math.max(0, index + 1); i < entries.size();) {
            JSONObject entry = entries.get(i);
            if (entry.optString("queueOrigin").equals("autoplay") && !selected.add(entry.optString("id"))) {
                entries.remove(i);
                contentVersion++;
            }
            else i++;
        }
    }
    int find(String id) {
        if (id == null || id.isEmpty()) return -1;
        for (int i = 0; i < entries.size(); i++) if (id.equals(entries.get(i).optString("queueId"))) return i;
        return -1;
    }
    void replace(JSONArray input, int requestedIndex, boolean preserveCurrent) {
        if (input.length() > 1000) throw new IllegalArgumentException("The queue can hold up to 1,000 entries.");
        JSONObject oldCurrent = current();
        String currentId = oldCurrent == null ? "" : oldCurrent.optString("queueId");
        Set<String> used = new HashSet<>(), reused = new HashSet<>();
        List<JSONObject> next = new ArrayList<>();
        for (int i = 0; i < input.length(); i++) {
            JSONObject raw = input.optJSONObject(i);
            if (raw == null || raw.optString("id").isEmpty()) throw new IllegalArgumentException("The queue contains an invalid recording.");
            JSONObject entry = copy(raw);
            // Old clients resend tracks without entry IDs. Reuse IDs by occurrence.
            if (queueId(entry).isEmpty()) for (JSONObject previous : entries) {
                String previousId = previous.optString("queueId");
                if (!used.contains(previousId) && !reused.contains(previousId)
                        && previous.optString("id").equals(entry.optString("id"))
                        && previous.optString("kind").equals(entry.optString("kind"))) {
                    try { entry.put("queueId", previousId); } catch (Exception ignored) { }
                    reused.add(previousId); break;
                }
            }
            next.add(normalize(entry, used, null));
        }
        int selected = -1;
        if (preserveCurrent && !currentId.isEmpty()) {
            for (int i = 0; i < next.size(); i++) if (currentId.equals(next.get(i).optString("queueId"))) selected = i;
            if (selected < 0) throw new IllegalArgumentException("Keep the current recording in the queue. Edit upcoming entries instead.");
            if (!next.get(selected).optString("id").equals(oldCurrent.optString("id"))) {
                throw new IllegalArgumentException("The current queue entry cannot be replaced by another recording.");
            }
        } else if (requestedIndex >= 0 && requestedIndex < next.size()) selected = requestedIndex;
        entries.clear(); entries.addAll(next); index = selected; contentVersion++; pruneAutoplay();
    }
    JSONObject selectForPlay(JSONObject requested, String recordingId, boolean suppliedQueue) {
        int selected = find(requested.optString("queueId"));
        if (selected < 0 && current() != null && current().optString("id").equals(recordingId)) selected = index;
        if (selected < 0) for (int i = 0; i < entries.size(); i++) if (entries.get(i).optString("id").equals(recordingId)) { selected = i; break; }
        if (selected < 0) {
            if (suppliedQueue) throw new IllegalArgumentException("The selected recording is missing from this queue.");
            replace(new JSONArray().put(requested), 0, false); selected = 0;
        }
        if (!entries.get(selected).optString("id").equals(recordingId)) throw new IllegalArgumentException("This queue entry points to another recording.");
        index = selected; pruneAutoplay();
        JSONObject result = copy(requested), entry = entries.get(index);
        try { result.put("id", recordingId).put("queueId", entry.getString("queueId")).put("queueOrigin", entry.getString("queueOrigin")); }
        catch (Exception impossible) { throw new IllegalStateException(impossible); }
        return result;
    }
    /** Returns the selected entry only for select. Other edits preserve the current recording. */
    JSONObject edit(JSONObject payload) {
        String action = payload.optString("action"), id = payload.optString("queueId"), beforeId = payload.optString("beforeId");
        if (action.equals("enqueue") || action.equals("playNext")) {
            JSONArray tracks = payload.optJSONArray("tracks");
            if (tracks == null || tracks.length() == 0) throw new IllegalArgumentException("Choose recordings to add to the queue.");
            if (entries.size() + tracks.length() > 1000) throw new IllegalArgumentException("The queue can hold up to 1,000 entries.");
            Set<String> used = new HashSet<>(); for (JSONObject entry : entries) used.add(entry.optString("queueId"));
            List<JSONObject> added = new ArrayList<>();
            for (int i = 0; i < tracks.length(); i++) added.add(normalize(tracks.optJSONObject(i), used, "manual"));
            int position = Math.max(0, index + 1);
            if (action.equals("enqueue")) {
                position = entries.size();
                for (int i = Math.max(0, index + 1); i < entries.size(); i++) if (entries.get(i).optString("queueOrigin").equals("autoplay")) { position = i; break; }
            }
            entries.addAll(position, added); contentVersion++; pruneAutoplay(); return null;
        }
        if (action.equals("clear")) { entries.subList(Math.max(0, index + 1), entries.size()).clear(); contentVersion++; return null; }
        if (action.equals("clearPlayed")) {
            if (index > 0) {
                entries.subList(0, index).clear();
                index = 0;
                contentVersion++;
            }
            return null;
        }
        int target = find(id);
        if (target < 0) throw new IllegalArgumentException("That queue entry is no longer available.");
        if (action.equals("select")) {
            // 0.6.50: the chosen entry plays now; the current one goes into history and the rest keep their order.
            if (target != index) {
                JSONObject entry = entries.remove(target); int cursor = index;
                if (target < cursor) cursor--;
                entries.add(cursor + 1, entry); index = cursor + 1;
                contentVersion++;
            }
            return entries.get(index);
        }
        if (action.equals("removePlayed")) {
            if (target >= index) throw new IllegalArgumentException("Only previously played entries can be removed here.");
            entries.remove(target);
            index--;
            contentVersion++;
            return null;
        }
        if (target <= index) throw new IllegalArgumentException("Only upcoming queue entries can be edited.");
        if (action.equals("remove")) { entries.remove(target); contentVersion++; return null; }
        if (action.equals("promote")) {
            // 0.6.65: a suggestion joins Up next in place, keeping its queue ID and the radio it came from, so the
            // other suggestions stay and the listener can keep picking from them.
            if (!entries.get(target).optString("queueOrigin").equals("autoplay")) throw new IllegalArgumentException("That suggestion is no longer available.");
            JSONObject entry = entries.remove(target);
            try { entry.put("queueOrigin", "manual"); } catch (Exception impossible) { throw new IllegalStateException(impossible); }
            int position = entries.size();
            for (int i = Math.max(0, index + 1); i < entries.size(); i++) if (entries.get(i).optString("queueOrigin").equals("autoplay")) { position = i; break; }
            entries.add(position, entry); contentVersion++; return null;
        }
        if (action.equals("move")) {
            if (beforeId.equals(id)) return null;
            boolean autoplay = entries.get(target).optString("queueOrigin").equals("autoplay");
            int before = beforeId.isEmpty() ? entries.size() : find(beforeId);
            if (!beforeId.isEmpty() && (before < 0 || before <= index)) throw new IllegalArgumentException("Move an entry before another upcoming entry.");
            int firstAutoplay = -1;
            for (int i = Math.max(0, index + 1); i < entries.size(); i++) if (entries.get(i).optString("queueOrigin").equals("autoplay")) { firstAutoplay = i; break; }
            boolean atManualEnd = !autoplay && before == firstAutoplay;
            if (!beforeId.isEmpty() && entries.get(before).optString("queueOrigin").equals("autoplay") != autoplay && !atManualEnd) {
                throw new IllegalArgumentException("Move entries within their queue section.");
            }
            if (beforeId.isEmpty() && !autoplay) for (int i = Math.max(0, index + 1); i < entries.size(); i++) {
                if (entries.get(i).optString("queueOrigin").equals("autoplay")) { before = i; break; }
            }
            JSONObject entry = entries.remove(target);
            if (target < before) before--;
            entries.add(before, entry); contentVersion++; return null;
        }
        throw new IllegalArgumentException("This queue action is not available.");
    }
}
