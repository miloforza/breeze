package app.melo.music;

import android.content.Context;
import java.util.concurrent.TimeUnit;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.WebSocket;
import okhttp3.WebSocketListener;
import org.json.JSONObject;

/** Native WebSocket relay for signed-in Breeze Devices / Play On. Zero traffic when signed out. */
public final class DeviceRelayClient {
    public interface EventSink {
        void emit(JSONObject event);
    }

    private final EventSink sink;
    private final OkHttpClient http;
    private volatile WebSocket socket;
    private volatile long socketSeq;

    public DeviceRelayClient(Context context) {
        this(context, MainActivity::emitEvent);
    }

    DeviceRelayClient(Context context, EventSink sink) {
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
        switch (action) {
            case "connect": {
                String wsUrl = payload.optString("wsUrl", "").trim();
                if (!wsUrl.startsWith("wss://") && !wsUrl.startsWith("ws://")) {
                    throw new IllegalArgumentException("Invalid device relay URL.");
                }
                connect(wsUrl);
                return PlaybackService.object("ok", true);
            }
            case "send": {
                WebSocket current = socket;
                if (current == null) return PlaybackService.object("sent", false);
                Object msgObj = payload.opt("message");
                String serialized = msgObj instanceof JSONObject ? msgObj.toString() : payload.optString("message", "");
                if (serialized.isEmpty()) return PlaybackService.object("sent", false);
                return PlaybackService.object("sent", current.send(serialized));
            }
            case "disconnect": {
                disconnect();
                return PlaybackService.object("ok", true);
            }
            default:
                throw new IllegalArgumentException("Unsupported device relay action.");
        }
    }

    private synchronized void connect(String wsUrl) {
        disconnect();
        long seq = ++socketSeq;
        Request req = new Request.Builder().url(wsUrl).build();
        socket = http.newWebSocket(req, new WebSocketListener() {
            @Override public void onOpen(WebSocket webSocket, Response response) {
                if (seq != socketSeq) return;
                android.util.Log.i("BreezeRelay", "Device relay open");
                sink.emit(PlaybackService.object("type", "deviceRelay", "event", "open"));
            }

            @Override public void onMessage(WebSocket webSocket, String text) {
                if (seq != socketSeq) return;
                try {
                    JSONObject data = new JSONObject(text);
                    sink.emit(PlaybackService.object("type", "deviceRelay", "event", "message", "data", data));
                } catch (Exception ignored) { }
            }

            @Override public void onClosed(WebSocket webSocket, int code, String reason) {
                if (seq != socketSeq) return;
                socket = null;
                android.util.Log.i("BreezeRelay", "Device relay closed code=" + code);
                sink.emit(PlaybackService.object("type", "deviceRelay", "event", "close", "code", code));
            }

            @Override public void onFailure(WebSocket webSocket, Throwable t, Response response) {
                if (seq != socketSeq) return;
                socket = null;
                // 0.6.68: why Play on dropped (Gus, Dec 6): log the failure kind and HTTP status, never the address.
                android.util.Log.w("BreezeRelay", "Device relay failed: " + (t == null ? "unknown" : t.getClass().getSimpleName()) + (response == null ? "" : " http=" + response.code()));
                sink.emit(PlaybackService.object("type", "deviceRelay", "event", "close", "code", 1006));
            }
        });
    }

    public synchronized void disconnect() {
        socketSeq++;
        WebSocket current = socket;
        socket = null;
        if (current != null) {
            try { current.close(1000, "Client disconnected"); } catch (Exception ignored) { }
        }
    }
}
