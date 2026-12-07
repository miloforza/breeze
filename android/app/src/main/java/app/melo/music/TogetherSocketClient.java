package app.melo.music;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.IBinder;
import androidx.media3.session.MediaSessionService;
import android.net.Uri;
import java.io.IOException;
import java.util.Locale;
import java.util.concurrent.TimeUnit;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.RequestBody;
import okhttp3.Response;
import okhttp3.WebSocket;
import okhttp3.WebSocketListener;
import org.json.JSONObject;

/** Native WebSocket and REST client for Breeze Together listening sessions. Zero traffic when idle. */
public final class TogetherSocketClient {
    public interface EventSink {
        void emit(JSONObject event);
    }

    private static final MediaType JSON_MEDIA = MediaType.parse("application/json; charset=utf-8");

    private final Context context;
    private final CloudAccountStore store;
    private ServiceConnection playerBinding;
    private final EventSink sink;
    private final OkHttpClient http;
    private volatile WebSocket socket;
    volatile boolean confirmed;
    private volatile long socketSeq;
    private volatile String connection = "";

    public TogetherSocketClient(Context context) {
        this(context, MainActivity::emitEvent);
    }

    TogetherSocketClient(Context context, EventSink sink) {
        this.context = context.getApplicationContext();
        this.store = new CloudAccountStore(this.context);
        this.sink = sink;
        this.http = new OkHttpClient.Builder()
                .connectTimeout(15, TimeUnit.SECONDS)
                .readTimeout(15, TimeUnit.SECONDS)
                .writeTimeout(15, TimeUnit.SECONDS)
                .pingInterval(20, TimeUnit.SECONDS)
                .build();
    }

    public JSONObject handle(JSONObject payload) throws Exception {
        String action = payload.optString("action", "");
        String base = CloudAccountClient.resolveBase(store);
        switch (action) {
            case "createRoom": {
                ensureConfigured(base);
                return requestJson(base + "/v1/together/rooms", "POST", PlaybackService.object(
                        "mode", payload.optString("mode", "synced"),
                        "guestsCanControl", payload.optBoolean("guestsCanControl", true)
                ));
            }
            case "inspectRoom": {
                ensureConfigured(base);
                String code = CloudAccountClient.parseTogetherCode(payload.optString("code", ""));
                android.util.Log.i("BreezeTogether", "room lookup started");
                JSONObject info = requestJson(base + "/v1/together/rooms/" + code, "GET", null);
                android.util.Log.i("BreezeTogether", "room lookup found");
                return info;
            }
            case "connect": {
                ensureConfigured(base);
                String code = CloudAccountClient.parseTogetherCode(payload.optString("code", ""));
                String memberId = payload.optString("memberId", store.deviceId());
                String displayName = payload.optString("displayName", "Listener");
                String platform = payload.optString("platform", "android-phone");
                boolean claimHost = payload.optBoolean("claimHost", false);
                connectSocket(base, code, memberId, displayName, platform, claimHost, payload.optString("connection"));
                return PlaybackService.object("ok", true, "code", code);
            }
            case "send": {
                WebSocket current = socket;
                if (current == null || !connection.equals(payload.optString("connection"))) return PlaybackService.object("sent", false);
                Object msgObj = payload.opt("message");
                String serialized = msgObj instanceof JSONObject ? msgObj.toString() : payload.optString("message", "");
                if (serialized.isEmpty()) return PlaybackService.object("sent", false);
                boolean enqueued = current.send(serialized);
                return PlaybackService.object("sent", enqueued);
            }
            case "disconnect": {
                disconnect();
                return PlaybackService.object("ok", true);
            }
            default:
                throw new IllegalArgumentException("Unsupported Breeze Together action.");
        }
    }

    private synchronized void connectSocket(String base, String code, String memberId, String displayName, String platform, boolean claimHost, String token) {
        closeSocket();
        connection = token;
        String validatedBase = CloudAccountClient.validateEndpointBase(base);
        String wsBase = validatedBase.startsWith("https://")
                ? "wss://" + validatedBase.substring("https://".length())
                : "ws://" + validatedBase.substring("http://".length());
        String wsUrl = Uri.parse(wsBase + "/v1/together/rooms/" + code.toUpperCase(Locale.ROOT) + "/ws")
                .buildUpon()
                .appendQueryParameter("protocol", "2")
                .appendQueryParameter("memberId", memberId)
                .appendQueryParameter("name", displayName)
                .appendQueryParameter("platform", platform)
                .appendQueryParameter("host", claimHost ? "1" : "0")
                .build()
                .toString();

        final long seq = ++socketSeq;
        Request request = new Request.Builder().url(wsUrl).build();
        WebSocketListener listener = new WebSocketListener() {
            @Override
            public void onOpen(WebSocket ws, Response response) {
                if (seq != socketSeq) return;
                sink.emit(PlaybackService.object("type", "together", "connection", token, "event", "open", "code", code));
            }

            @Override
            public void onMessage(WebSocket ws, String text) {
                if (seq != socketSeq) return;
                try {
                    JSONObject data = new JSONObject(text);
                    if ("welcome".equals(data.optString("type"))) {
                        confirmed = true;
                        android.util.Log.i("BreezeTogether", "membership confirmed");
                    }
                    JSONObject membership = data.optJSONObject("state");
                    if (membership == null) membership = data.optJSONObject("changes");
                    if (confirmed && membership != null && membership.has("hostId")) {
                        boolean follower = !memberId.equals(membership.optString("hostId"));
                        boolean welcome = "welcome".equals(data.optString("type"));
                        onPlayer(service -> {
                            if (seq != socketSeq) return;
                            if (welcome) service.enterRoomQueue(follower);
                            else service.setRoomFollower(follower);
                            sink.emit(PlaybackService.object("type", "together", "connection", token, "event", "message", "room", code, "data", data));
                        });
                        return;
                    }
                    onPlayer(service -> { if (seq == socketSeq) sink.emit(PlaybackService.object("type", "together", "connection", token, "event", "message", "room", code, "data", data)); });
                } catch (Exception ignored) { }
            }

            @Override
            public void onClosing(WebSocket ws, int closeCode, String reason) {
                ws.close(closeCode, reason);
            }

            @Override
            public void onClosed(WebSocket ws, int closeCode, String reason) {
                if (seq != socketSeq) return;
                confirmed = false;
                socket = null;
                sink.emit(PlaybackService.object("type", "together", "connection", token, "event", "close", "code", closeCode, "reason", reason == null ? "" : reason));
            }

            @Override
            public void onFailure(WebSocket ws, Throwable t, Response response) {
                if (seq != socketSeq) return;
                confirmed = false;
                socket = null;
                String msg = t != null && t.getMessage() != null ? t.getMessage() : "Connection closed.";
                if (response != null) {
                    try {
                        String body = response.body() != null ? response.body().string() : "";
                        JSONObject err = body.isEmpty() ? null : new JSONObject(body);
                        if (err != null && err.has("error")) msg = err.getString("error");
                    } catch (Exception ignored) { }
                }
                sink.emit(PlaybackService.object("type", "together", "connection", token, "event", "error", "room", code, "status", response == null ? 0 : response.code(), "message", msg));
            }
        };
        // An empty or paused room has no foreground audio. Keep its ephemeral queue
        // alive while this process owns the room, including during a screen-off wait.
        ServiceConnection binding = new ServiceConnection() {
            @Override public void onServiceConnected(ComponentName name, IBinder binder) {
                synchronized (TogetherSocketClient.this) {
                    if (seq == socketSeq && socket == null) socket = http.newWebSocket(request, listener);
                }
            }
            @Override public void onServiceDisconnected(ComponentName name) { }
        };
        Intent player = new Intent(context, PlaybackService.class).setAction(MediaSessionService.SERVICE_INTERFACE);
        if (!context.bindService(player, binding, Context.BIND_AUTO_CREATE)) {
            throw new IllegalStateException("Could not connect to Breeze Together.");
        }
        // Acquire the replacement before releasing the old binding on reconnect.
        if (playerBinding != null) context.unbindService(playerBinding);
        playerBinding = binding;
    }

    private static void onPlayer(java.util.function.Consumer<PlaybackService> action) {
        new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> {
            PlaybackService service = PlaybackService.instance;
            if (service != null) action.accept(service);
        });
    }

    public synchronized void disconnect() {
        closeSocket();
        ServiceConnection binding = playerBinding;
        playerBinding = null;
        if (binding == null) return;
        new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> {
            try {
                PlaybackService service = PlaybackService.instance;
                if (service != null) service.leaveRoomQueue();
            } finally {
                context.unbindService(binding);
            }
        });
    }

    private void closeSocket() {
        confirmed = false;
        socketSeq++;
        WebSocket current = socket;
        socket = null;
        if (current != null) {
            try { current.close(1000, "Client disconnected"); } catch (Exception ignored) { }
        }
    }

    private JSONObject requestJson(String url, String method, JSONObject body) throws Exception {
        Request.Builder builder = new Request.Builder().url(url);
        if ("GET".equals(method)) {
            builder.get();
        } else {
            RequestBody reqBody = RequestBody.create(body == null ? "{}" : body.toString(), JSON_MEDIA);
            builder.method(method, reqBody);
        }
        try (Response response = http.newCall(builder.build()).execute()) {
            String raw = response.body() != null ? response.body().string() : "{}";
            JSONObject parsed;
            try {
                parsed = raw.isEmpty() ? new JSONObject() : new JSONObject(raw);
            } catch (Exception ignored) {
                parsed = PlaybackService.object("error", raw);
            }
            if (!response.isSuccessful()) {
                android.util.Log.i("BreezeTogether", "room HTTP " + response.code());
                if (response.code() == 404) throw new IllegalStateException("Session not found or expired.");
                throw new IllegalStateException(parsed.optString("error", "Request failed (" + response.code() + ")"));
            }
            return parsed;
        } catch (IOException io) {
            throw new IllegalStateException("Could not connect to Breeze Together.", io);
        }
    }

    private static void ensureConfigured(String base) {
        if (base == null || base.isEmpty()) {
            throw new IllegalStateException("Breeze Cloud server is not configured.");
        }
    }
}
