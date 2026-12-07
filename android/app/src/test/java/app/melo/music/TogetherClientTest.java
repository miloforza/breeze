package app.melo.music;

import static org.junit.Assert.*;

import android.app.Application;
import android.net.Uri;
import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONObject;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 33, application = Application.class)
public final class TogetherClientTest {
    private ServerSocket server;
    private Thread thread;
    private volatile boolean running;
    private CloudAccountStore store;
    private TogetherSocketClient client;
    private List<JSONObject> events;

    @Before
    public void setUp() throws Exception {
        Application app = RuntimeEnvironment.getApplication();
        app.getSharedPreferences("breeze_cloud_account", 0).edit().clear().commit();
        store = new CloudAccountStore(app);
        events = new ArrayList<>();

        server = new ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"));
        String baseUrl = "http://127.0.0.1:" + server.getLocalPort();
        store.setApiBaseOverride(baseUrl);
        client = new TogetherSocketClient(app, events::add);
        running = true;
        thread = new Thread(() -> {
            while (running) {
                try {
                    Socket s = server.accept();
                    handle(s, baseUrl);
                } catch (IOException ignored) {
                    if (!running) break;
                }
            }
        });
        thread.setDaemon(true);
        thread.start();
    }

    @After
    public void tearDown() throws Exception {
        running = false;
        if (server != null) server.close();
        if (thread != null) thread.join(1000);
    }

    private static void handle(Socket socket, String baseUrl) {
        try (Socket s = socket) {
            BufferedInputStream in = new BufferedInputStream(s.getInputStream());
            String line = readLine(in);
            if (line == null) return;
            String[] parts = line.split(" ");
            String method = parts[0];
            String path = parts[1];
            int len = 0;
            String h;
            while ((h = readLine(in)) != null && !h.isEmpty()) {
                if (h.toLowerCase().startsWith("content-length:")) {
                    len = Integer.parseInt(h.substring(15).trim());
                }
            }
            for (int i = 0; i < len; i++) in.read();
            int status = 200;
            JSONObject res = new JSONObject();
            if ("/v1/together/rooms".equals(path) && "POST".equals(method)) {
                status = 201;
                res = PlaybackService.object(
                        "code", "K7M4P2",
                        "formattedCode", "K7M-4P2",
                        "mode", "synced",
                        "guestsCanControl", true,
                        "qrUri", "breeze://together/K7M4P2",
                        "joinUrl", baseUrl + "/together/K7M4P2"
                );
            } else if ("/v1/together/rooms/K7M4P2".equals(path) && "GET".equals(method)) {
                res = PlaybackService.object(
                        "exists", true,
                        "code", "K7M4P2",
                        "formattedCode", "K7M-4P2",
                        "participantCount", 2,
                        "maxParticipants", 4,
                        "mode", "host-only",
                        "hostName", "Gus"
                );
            } else {
                status = 404;
            }
            byte[] out = res.toString().getBytes(StandardCharsets.UTF_8);
            String head = "HTTP/1.1 " + status + " OK\r\nContent-Type: application/json\r\nContent-Length: "
                    + out.length + "\r\nConnection: close\r\n\r\n";
            OutputStream os = s.getOutputStream();
            os.write(head.getBytes(StandardCharsets.US_ASCII));
            os.write(out);
            os.flush();
        } catch (Exception ignored) { }
    }

    private static String readLine(BufferedInputStream in) throws IOException {
        ByteArrayOutputStream buf = new ByteArrayOutputStream();
        int b;
        while ((b = in.read()) != -1) {
            if (b == '\n') break;
            if (b != '\r') buf.write(b);
        }
        return b == -1 && buf.size() == 0 ? null : buf.toString(StandardCharsets.US_ASCII.name());
    }

    @Test
    public void togetherDeepLinkAndQrParsersRejectInvalidOrLanLinks() {
        JSONObject link = CloudAccountClient.parseDeepLink(Uri.parse("breeze://together/k7m-4p2"));
        assertNotNull(link);
        assertEquals("togetherDeepLink", link.optString("type"));
        assertEquals("K7M4P2", link.optString("code"));

        assertEquals("K7M4P2", CloudAccountClient.parseTogetherCode("breeze://together/k7m4p2"));
        assertEquals("K7M4P2", CloudAccountClient.parseTogetherCode("https://breeze-cloud.gustavray42.workers.dev/together/K7M4P2"));
        assertEquals("K7M4P2", CloudAccountClient.parseTogetherCode("K7M-4P2"));

        try {
            CloudAccountClient.parseTogetherCode("http://192.168.1.10:4784/?pair=" + "a".repeat(64) + "&remote=1");
            fail("LAN pairing QR must be rejected");
        } catch (IllegalArgumentException expected) { }
    }

    @Test
    public void roomConnectionHoldsPlayerServiceUntilLeave() throws Exception {
        Application app = RuntimeEnvironment.getApplication();
        org.robolectric.shadows.ShadowApplication shadow = org.robolectric.Shadows.shadowOf(app);
        JSONObject connect = PlaybackService.object("action", "connect", "code", "K7M4P2", "connection", "first");
        client.handle(connect);
        assertEquals(1, shadow.getBoundServiceConnections().size());
        android.content.ServiceConnection first = shadow.getBoundServiceConnections().get(0);
        client.handle(connect.put("connection", "replacement"));
        assertEquals(1, shadow.getBoundServiceConnections().size());
        assertTrue(shadow.getUnboundServiceConnections().contains(first));
        client.disconnect();
        org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
        assertTrue(shadow.getBoundServiceConnections().isEmpty());
    }

    @Test
    public void createAndInspectRoomWorkAgainstCloudEndpoint() throws Exception {
        JSONObject created = client.handle(PlaybackService.object("action", "createRoom", "mode", "synced", "guestsCanControl", true));
        assertEquals("K7M4P2", created.getString("code"));
        assertEquals("breeze://together/K7M4P2", created.getString("qrUri"));

        JSONObject info = client.handle(PlaybackService.object("action", "inspectRoom", "code", "k7m-4p2"));
        assertTrue(info.getBoolean("exists"));
        assertEquals(2, info.getInt("participantCount"));
        assertEquals("host-only", info.getString("mode"));
    }
    @org.junit.Test public void resolvingAudioKeepsTheCurrentQueueOccurrenceAuthor() throws Exception {
        JSONObject catalog = new JSONObject().put("id", "same").put("addedBy", "Another listener");
        JSONObject requested = new JSONObject().put("id", "same").put("queueId", "second")
                .put("addedBy", "Mum").put("addedById", "guest");
        JSONObject merged = PlaybackService.mergeResolvedTrack(requested, catalog);
        org.junit.Assert.assertEquals("Mum", merged.getString("addedBy"));
        org.junit.Assert.assertEquals("guest", merged.getString("addedById"));
        org.junit.Assert.assertEquals("second", merged.getString("queueId"));
        requested.remove("addedBy"); requested.remove("addedById");
        org.junit.Assert.assertFalse(PlaybackService.mergeResolvedTrack(requested, catalog).has("addedBy"));
    }
}
