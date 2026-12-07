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
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;
import org.json.JSONArray;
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
public final class CloudAccountTest {
    private ServerSocket server;
    private Thread serverThread;
    private volatile boolean running;
    private String baseUrl;
    private CloudAccountStore store;
    private CloudAccountClient client;
    private BackupCodesVault vault;
    private android.content.SharedPreferences vaultPrefs;
    static final String[] FIRST_CODES = {"K7NP4-X2MQ8", "ABCDE-FGHJK", "LMNPQ-RSTUV", "WXYZ2-34567", "89ABC-DEFGH", "JKLMN-PQRST", "UVWXY-Z2345", "6789A-BCDEF"};
    static final String[] NEW_CODES = {"NEWAA-AAAA2", "NEWBB-BBBB3", "NEWCC-CCCC4", "NEWDD-DDDD5", "NEWEE-EEEE6", "NEWFF-FFFF7", "NEWGG-GGGG8", "NEWHH-HHHH9"};

    /** Robolectric has no Android Keystore; this stands in for it (still not readable as plain text). */
    static final class FakeSealer implements BackupCodesVault.Sealer {
        @Override public String seal(String plain) {
            return java.util.Base64.getEncoder().encodeToString(plain.getBytes(StandardCharsets.UTF_8));
        }
        @Override public String open(String sealed) {
            return new String(java.util.Base64.getDecoder().decode(sealed), StandardCharsets.UTF_8);
        }
    }
    private AtomicInteger refreshCount;
    private AtomicInteger pollCount;
    private AtomicInteger syncRev;
    private volatile JSONObject serverDoc;
    private volatile String singleUseRefresh;

    @Before
    public void setUp() throws Exception {
        Application app = RuntimeEnvironment.getApplication();
        app.getSharedPreferences("breeze_cloud_account", 0).edit().clear().commit();
        store = new CloudAccountStore(app);
        refreshCount = new AtomicInteger();
        pollCount = new AtomicInteger();
        syncRev = new AtomicInteger(0);
        serverDoc = null;

        server = new ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"));
        baseUrl = "http://127.0.0.1:" + server.getLocalPort();
        store.setApiBaseOverride(baseUrl);
        vaultPrefs = app.getSharedPreferences("breeze_backup_codes", 0);
        vaultPrefs.edit().clear().commit();
        vault = new BackupCodesVault(app, new FakeSealer());
        client = new CloudAccountClient(app, store, vault);
        running = true;

        serverThread = new Thread(() -> {
            while (running) {
                try {
                    Socket socket = server.accept();
                    Thread worker = new Thread(() -> handleConnection(socket), "cloud-account-test-conn");
                    worker.setDaemon(true);
                    worker.start();
                } catch (IOException ignored) {
                    if (!running) break;
                }
            }
        }, "cloud-account-test-http");
        serverThread.setDaemon(true);
        serverThread.start();
    }

    @After
    public void tearDown() throws Exception {
        running = false;
        if (server != null) server.close();
        if (serverThread != null) serverThread.join(1000);
    }

    private void handleConnection(Socket socket) {
        try (Socket s = socket) {
            BufferedInputStream in = new BufferedInputStream(s.getInputStream());
            String requestLine = readLine(in);
            if (requestLine == null || requestLine.isEmpty()) return;
            String[] parts = requestLine.split(" ");
            String method = parts.length > 0 ? parts[0] : "GET";
            String path = parts.length > 1 ? parts[1] : "/";
            int qIdx = path.indexOf('?');
            if (qIdx >= 0) path = path.substring(0, qIdx);

            Map<String, String> headers = new HashMap<>();
            String line;
            while ((line = readLine(in)) != null && !line.isEmpty()) {
                int colon = line.indexOf(':');
                if (colon > 0) {
                    headers.put(
                            line.substring(0, colon).trim().toLowerCase(Locale.ROOT),
                            line.substring(colon + 1).trim()
                    );
                }
            }

            int contentLength = 0;
            if (headers.containsKey("content-length")) {
                contentLength = Integer.parseInt(headers.get("content-length"));
            }
            byte[] reqBytes = readExact(in, contentLength);
            String rawBody = new String(reqBytes, StandardCharsets.UTF_8);
            String auth = headers.get("authorization");

            int status = 200;
            JSONObject res = new JSONObject();
            try {
                JSONObject body = rawBody.isEmpty() ? new JSONObject() : new JSONObject(rawBody);
                if ("/v1/auth/register".equals(path) && "POST".equals(method)) {
                    // 0.6.51: sign-up is invite-only; the client must forward the code.
                    if (!"K7NP-4X2M".equals(body.optString("inviteCode"))) throw new IllegalStateException("invite missing: " + body);
                    status = 201;
                    res = PlaybackService.object(
                            "accessToken", "access-1",
                            "refreshToken", "refresh-1",
                            "user", PlaybackService.object("id", "u1", "email", body.getString("email"), "displayName", body.optString("displayName", "Gus")),
                            "backupCodes", new JSONArray(FIRST_CODES),
                            "backupCodesCreatedAt", 1_700_000_000_000L
                    );
                } else if ("/v1/auth/backup-codes".equals(path) && "GET".equals(method)) {
                    res = PlaybackService.object("available", true, "total", 8, "unused", 8, "createdAt", 1_700_000_000_000L);
                } else if ("/v1/auth/backup-codes".equals(path) && "POST".equals(method)) {
                    boolean byCode = "NEWBB-BBBB3".equals(body.optString("backupCode")) && !body.has("currentPassword");
                    if (!byCode && !"pw-1".equals(body.optString("currentPassword"))) {
                        status = 403;
                        res = PlaybackService.object("error", "Your current password is incorrect.", "code", "invalid_credentials");
                    } else {
                        res = PlaybackService.object("codes", new JSONArray(NEW_CODES), "createdAt", 1_700_000_001_000L);
                    }
                } else if ("/v1/auth/change-password".equals(path) && "POST".equals(method)) {
                    if (!"pw-1".equals(body.optString("currentPassword")) || !"pw-2-longer".equals(body.optString("newPassword"))) status = 403;
                    res = status == 403
                            ? PlaybackService.object("error", "Your current password is incorrect.")
                            : PlaybackService.object("ok", true, "signedOutDevices", 1);
                } else if ("/v1/auth/reset-password".equals(path) && "POST".equals(method)) {
                    String code = body.optString("code").replaceAll("[^A-Za-z0-9]", "").toUpperCase(Locale.ROOT);
                    if (!"NEWAAAAAA2".equals(code) || !"gus@example.com".equals(body.optString("email"))) {
                        status = 403;
                        res = PlaybackService.object("error", "That email and code do not match, or the code was already used.", "code", "reset_code_invalid");
                    } else {
                        res = PlaybackService.object("accessToken", "access-reset", "refreshToken", "refresh-reset",
                                "user", PlaybackService.object("id", "u1", "email", "gus@example.com", "displayName", "Gus"),
                                "via", "backup-code", "backupCodesLeft", 7);
                    }
                } else if ("/v1/auth/login".equals(path) && "POST".equals(method)) {
                    res = PlaybackService.object(
                            "accessToken", "access-1",
                            "refreshToken", "refresh-1",
                            "user", PlaybackService.object("id", "u1", "email", body.getString("email"), "displayName", "Gus")
                    );
                } else if ("/v1/auth/refresh".equals(path) && "POST".equals(method)) {
                    synchronized (this) {
                        String sentRefresh = body.optString("refreshToken");
                        if (singleUseRefresh != null && !singleUseRefresh.equals(sentRefresh)) {
                            status = 401;
                            res = PlaybackService.object("error", "Session expired. Please sign in again.");
                        } else {
                            int n = refreshCount.incrementAndGet();
                            String nextRefresh = "refresh-fresh-" + n;
                            if (singleUseRefresh != null) singleUseRefresh = nextRefresh;
                            res = PlaybackService.object(
                                    "accessToken", "access-fresh-" + n,
                                    "refreshToken", nextRefresh,
                                    "user", PlaybackService.object("id", "u1", "email", "gus@example.com", "displayName", "Gus")
                            );
                        }
                    }
                } else if ("/v1/devices/ticket".equals(path) && "POST".equals(method)) {
                    if (!"Bearer access-fresh-1".equals(auth)) {
                        status = 401;
                        res = PlaybackService.object("error", "expired");
                    } else {
                        res = PlaybackService.object("wsUrl", "wss://example.test/v1/devices/ws?ticket=t", "deviceId", "d1");
                    }
                } else if ("/v1/auth/me".equals(path) && "PUT".equals(method)) {
                    if (!"Bearer access-1".equals(auth) || !"u1".equals(body.optString("userId"))) {
                        status = 403;
                    } else if ("Second rename".equals(body.getString("displayName"))) {
                        status = 429;
                        res = PlaybackService.object("cooldown", true, "user",
                                PlaybackService.object("id", "u1", "displayName", "Mãe", "usernameChangeAfter", 2600000000L));
                    } else {
                        res = PlaybackService.object("user", PlaybackService.object("id", "u1", "displayName", body.getString("displayName")));
                    }
                } else if ("/v1/auth/logout".equals(path) && "POST".equals(method)) {
                    res = PlaybackService.object("ok", true);
                } else if ("/v1/auth/device/start".equals(path) && "POST".equals(method)) {
                    status = 201;
                    res = PlaybackService.object(
                            "deviceCode", "devcode-123",
                            "userCode", "K7M4P2",
                            "formattedCode", "K7M-4P2",
                            "qrUri", "breeze://tv-auth?code=K7M4P2",
                            "verificationUri", baseUrl + "/activate?code=K7M4P2",
                            "interval", 3,
                            "expiresIn", 600
                    );
                } else if ("/v1/auth/device/poll".equals(path) && "POST".equals(method)) {
                    int n = pollCount.incrementAndGet();
                    if (n == 1) {
                        status = 202;
                        res = PlaybackService.object("status", "pending");
                    } else {
                        res = PlaybackService.object(
                                "status", "approved",
                                "accessToken", "access-tv-1",
                                "refreshToken", "refresh-tv-1",
                                "user", PlaybackService.object("id", "u1", "email", "gus@example.com", "displayName", "Gus")
                        );
                    }
                } else if ("/v1/auth/device/approve".equals(path) && "POST".equals(method)) {
                    res = PlaybackService.object("ok", true, "deviceName", "Living Room TV");
                } else if ("/v1/sync/library".equals(path) && "GET".equals(method)) {
                    if (!"Bearer access-fresh-1".equals(auth)) {
                        status = 401;
                        res = PlaybackService.object("error", "expired");
                    } else {
                        res = PlaybackService.object("revision", syncRev.get(), "document", serverDoc == null ? JSONObject.NULL : serverDoc,
                                "user", PlaybackService.object("id", "u1", "displayName", "Name from another phone"));
                    }
                } else if ("/v1/sync/library".equals(path) && "PUT".equals(method)) {
                    int baseRev = body.getInt("baseRevision");
                    if (baseRev != syncRev.get()) {
                        status = 409;
                        res = PlaybackService.object("conflict", true, "revision", syncRev.get(), "document", serverDoc == null ? JSONObject.NULL : serverDoc);
                    } else {
                        serverDoc = body.getJSONObject("document");
                        int next = syncRev.incrementAndGet();
                        res = PlaybackService.object("revision", next, "document", serverDoc);
                    }
                } else {
                    status = 404;
                }
            } catch (Exception e) {
                status = 500;
                res = new JSONObject();
            }

            byte[] out = res.toString().getBytes(StandardCharsets.UTF_8);
            String head = "HTTP/1.1 " + status + " OK\r\n"
                    + "Content-Type: application/json; charset=utf-8\r\n"
                    + "Content-Length: " + out.length + "\r\n"
                    + "Connection: close\r\n\r\n";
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
        if (b == -1 && buf.size() == 0) return null;
        return buf.toString(StandardCharsets.US_ASCII.name());
    }

    private static byte[] readExact(BufferedInputStream in, int len) throws IOException {
        byte[] data = new byte[Math.max(0, len)];
        int read = 0;
        while (read < data.length) {
            int n = in.read(data, read, data.length - read);
            if (n == -1) break;
            read += n;
        }
        return data;
    }

    @Test
    public void legacyLanFlagsStayOffAndHttpsRuleIsEnforced() {
        assertFalse(BuildConfig.PROFILE_SYNC_ENABLED);
        assertFalse(BuildConfig.REMOTE_CONTROL_ENABLED);
        assertEquals("https://breeze-cloud.workers.dev", CloudAccountClient.validateEndpointBase("https://breeze-cloud.workers.dev/"));
        try {
            CloudAccountClient.validateEndpointBase("http://192.168.1.50:8787");
            fail("Non-loopback cleartext URL must be rejected");
        } catch (IllegalArgumentException expected) { }
    }

    @Test
    public void pkceDeepLinkAndQrParsersAcceptOnlyValidBreezeLinks() {
        String verifier = CloudAccountClient.generatePkceVerifier();
        String challenge = CloudAccountClient.pkceS256Challenge(verifier);
        assertTrue(verifier.length() >= 43);
        assertTrue(challenge.length() >= 43);
        assertNotEquals(verifier, challenge);

        JSONObject callback = CloudAccountClient.parseDeepLink(Uri.parse("breeze://auth/callback?ticket=tok123&state=st456"));
        assertNotNull(callback);
        assertEquals("auth-callback", callback.optString("kind"));
        assertEquals("tok123", callback.optString("ticket"));

        JSONObject tvLink = CloudAccountClient.parseDeepLink(Uri.parse("breeze://tv-auth?code=k7m-4p2"));
        assertNotNull(tvLink);
        assertEquals("tv-auth", tvLink.optString("kind"));
        assertEquals("K7M4P2", tvLink.optString("code"));

        JSONObject invite = CloudAccountClient.parseDeepLink(Uri.parse("breeze://invite?code=k7np-4x2m"));
        assertNotNull(invite);
        assertEquals("invite", invite.optString("kind"));
        assertEquals("K7NP4X2M", invite.optString("code"));
        assertNull(CloudAccountClient.parseDeepLink(Uri.parse("breeze://invite?code=SHORT")));

        assertEquals("K7M4P2", CloudAccountClient.parseTvAuthCode("breeze://tv-auth?code=k7m4p2"));
        assertEquals("K7M4P2", CloudAccountClient.parseTvAuthCode("https://breeze-cloud.workers.dev/activate?code=K7M4P2"));
        assertEquals("K7M4P2", CloudAccountClient.parseTvAuthCode("K7M-4P2"));

        assertNull(CloudAccountClient.parseDeepLink(Uri.parse("http://192.168.1.5:4784/?pair=abc&remote=1")));
        try {
            CloudAccountClient.parseTvAuthCode("http://192.168.1.5:4784/?pair=" + "a".repeat(64) + "&remote=1");
            fail("LAN pairing URL must be rejected by TV auth scanner");
        } catch (IllegalArgumentException expected) { }
    }

    @Test
    public void renameUsesAuthenticatedAccountAndCachesProfileAcrossRestart() throws Exception {
        store.saveSession("access-1", "refresh-1", PlaybackService.object("id", "u1", "displayName", "Original"));
        client.handleAuth(PlaybackService.object("action", "updateUsername", "userId", "u1", "displayName", "Mãe"));
        CloudAccountStore reopened = new CloudAccountStore(RuntimeEnvironment.getApplication());
        assertEquals("Mãe", reopened.user().getString("displayName"));
        JSONObject locked = client.handleAuth(PlaybackService.object("action", "updateUsername", "userId", "u1", "displayName", "Second rename"));
        assertTrue(locked.getBoolean("cooldown"));
        assertEquals("Mãe", reopened.user().getString("displayName"));
        assertEquals(2600000000L, reopened.user().getLong("usernameChangeAfter"));
        client.handleSync(PlaybackService.object("action", "pull"));
        assertEquals("Name from another phone", reopened.user().getString("displayName"));
        reopened.updateUser(PlaybackService.object("id", "another", "displayName", "Wrong account"));
        assertEquals("u1", reopened.user().getString("id"));
        assertEquals("Name from another phone", reopened.user().getString("displayName"));
    }

    @Test
    public void authSyncAutoRefreshConflictAndLogoutWorkEndToEnd() throws Exception {
        JSONObject initialStatus = client.handleAuth(PlaybackService.object("action", "status"));
        assertFalse(initialStatus.getBoolean("signedIn"));
        assertTrue(initialStatus.getBoolean("configured"));

        JSONObject reg = client.handleAuth(PlaybackService.object(
                "action", "register",
                "email", "gus@example.com",
                "password", "Password!23",
                "displayName", "Gus",
                "inviteCode", "K7NP-4X2M"
        ));
        assertTrue(reg.getBoolean("signedIn"));
        assertEquals("gus@example.com", reg.getJSONObject("user").getString("email"));

        JSONObject pub = store.publicStatusJson(true, true);
        assertFalse(pub.has("accessToken"));
        assertFalse(pub.has("refreshToken"));
        assertTrue(pub.getBoolean("signedIn"));

        JSONObject pulled = client.handleSync(PlaybackService.object("action", "pull"));
        assertEquals(0, pulled.getInt("revision"));
        assertEquals(1, refreshCount.get());
        assertEquals("access-fresh-1", store.accessToken());

        JSONObject doc = PlaybackService.object("schemaVersion", 1, "playlists", new JSONArray());
        JSONObject pushed = client.handleSync(PlaybackService.object("action", "push", "baseRevision", 0, "document", doc));
        assertEquals(1, pushed.getInt("revision"));

        JSONObject conflict = client.handleSync(PlaybackService.object("action", "push", "baseRevision", 0, "document", doc));
        assertTrue(conflict.getBoolean("conflict"));
        assertEquals(1, conflict.getInt("revision"));

        client.handleAuth(PlaybackService.object("action", "logout"));
        assertFalse(store.isSignedIn());
        assertEquals("", store.refreshToken());
    }

    @Test
    public void tvDeviceAuthFlowWorksEndToEnd() throws Exception {
        JSONObject started = client.handleAuth(PlaybackService.object("action", "deviceStart", "deviceName", "Living Room TV"));
        assertEquals("K7M-4P2", started.getString("formattedCode"));

        JSONObject pending = client.handleAuth(PlaybackService.object("action", "devicePoll", "deviceCode", "devcode-123"));
        assertEquals("pending", pending.getString("status"));

        JSONObject approved = client.handleAuth(PlaybackService.object("action", "devicePoll", "deviceCode", "devcode-123"));
        assertEquals("approved", approved.getString("status"));
        assertTrue(store.isSignedIn());
        assertEquals("gus@example.com", approved.getJSONObject("user").getString("email"));
    }

    @Test
    public void backupCodesAreKeptOnThisPhoneAndSpentCodesAreMarked() throws Exception {
        JSONObject registered = client.handleAuth(PlaybackService.object("action", "register", "email", "gus@example.com",
                "password", "pw-1", "displayName", "Gus", "inviteCode", "K7NP-4X2M"));
        assertEquals(8, registered.getJSONArray("backupCodes").length());
        assertEquals(1_700_000_000_000L, registered.getLong("backupCodesCreatedAt"));

        // Kept per email (any case), sealed at rest, and readable only through reveal.
        JSONObject local = client.handleAuth(PlaybackService.object("action", "backupLocal", "email", " GUS@example.com "));
        assertTrue(local.getBoolean("saved"));
        assertEquals(1_700_000_000_000L, local.getLong("createdAt"));
        assertFalse(client.handleAuth(PlaybackService.object("action", "backupLocal", "email", "other@example.com")).getBoolean("saved"));
        for (Object stored : vaultPrefs.getAll().values()) assertFalse(String.valueOf(stored).contains("K7NP4"));
        assertEquals(FIRST_CODES[0], vault.reveal("gus@example.com").getJSONArray("codes").getString(0));

        // A wrong password is a plain error (403), not an expired session, so no token refresh happens.
        try {
            client.handleAuth(PlaybackService.object("action", "backupRegenerate", "currentPassword", "nope"));
            fail("wrong password must fail");
        } catch (IllegalStateException expected) {
            assertEquals("Your current password is incorrect.", expected.getMessage());
        }
        assertEquals(0, refreshCount.get());
        assertTrue(store.isSignedIn());

        JSONObject fresh = client.handleAuth(PlaybackService.object("action", "backupRegenerate", "currentPassword", "pw-1"));
        assertEquals(8, fresh.getJSONArray("codes").length());
        JSONObject revealed = vault.reveal("gus@example.com");
        assertEquals(NEW_CODES[0], revealed.getJSONArray("codes").getString(0));
        assertEquals(1_700_000_001_000L, revealed.getLong("createdAt"));
        assertEquals(0, revealed.getJSONArray("usedCodes").length());

        // 0.6.54: after the fingerprint/PIN prompt, a saved code is sent instead of the password.
        JSONObject byFingerprint = client.handleAuth(PlaybackService.object("action", "backupRegenerate", "backupCode", "NEWBB-BBBB3"));
        assertEquals(8, byFingerprint.getJSONArray("codes").length());

        JSONObject changed = client.handleAuth(PlaybackService.object("action", "changePassword", "currentPassword", "pw-1", "newPassword", "pw-2-longer"));
        assertEquals(1, changed.getInt("signedOutDevices"));

        // Signing out keeps the codes, so a forgotten password can still be reset from this phone.
        client.handleAuth(PlaybackService.object("action", "logout"));
        assertFalse(store.isSignedIn());
        assertTrue(vault.local("gus@example.com").getBoolean("saved"));

        try {
            client.handleAuth(PlaybackService.object("action", "resetPassword", "email", "gus@example.com", "code", "WRONG-CODE2", "newPassword", "pw-3-longer"));
            fail("a wrong code must fail");
        } catch (IllegalStateException expected) {
            assertEquals("That email and code do not match, or the code was already used.", expected.getMessage());
        }
        JSONObject reset = client.handleAuth(PlaybackService.object("action", "resetPassword", "email", "gus@example.com",
                "code", "newaa aaaa2", "newPassword", "pw-3-longer"));
        assertTrue(reset.getBoolean("signedIn"));
        assertEquals("backup-code", reset.getString("via"));
        assertEquals(7, reset.getInt("backupCodesLeft"));
        assertTrue(store.isSignedIn());
        assertEquals("access-reset", store.accessToken());
        JSONArray used = vault.reveal("gus@example.com").getJSONArray("usedCodes");
        assertEquals(1, used.length());
        assertEquals(NEW_CODES[0], used.getString(0));
    }

    @Test
    public void theFingerprintPromptPermissionIsDeclared() throws Exception {
        android.content.Context app = RuntimeEnvironment.getApplication();
        String[] requested = app.getPackageManager()
                .getPackageInfo(app.getPackageName(), android.content.pm.PackageManager.GET_PERMISSIONS).requestedPermissions;
        assertNotNull(requested);
        assertTrue(java.util.Arrays.asList(requested).contains("android.permission.USE_BIOMETRIC"));
    }

    @Test
    public void backupCodeFilesHoldEveryLineAndMarkCodeLines() throws Exception {
        JSONArray raw = new JSONArray(new String[]{"Breeze backup codes", "Account: gus@example.com", "Made: 5 Dec 2026", "",
                "1. K7NP4-X2MQ8", "2. ABCDE-FGHJK (used)", "", "Each code works once. Keep this file private."});
        java.util.List<String> lines = BackupCodesFiles.lines(raw);
        assertEquals(8, lines.size());
        String text = new String(BackupCodesFiles.text(lines), StandardCharsets.UTF_8);
        assertTrue(text.contains("1. K7NP4-X2MQ8\n2. ABCDE-FGHJK (used)\n"));
        assertTrue(text.endsWith("private.\n"));
        assertTrue(BackupCodesFiles.isCodeLine("1. K7NP4-X2MQ8"));
        assertTrue(BackupCodesFiles.isCodeLine("8. ABCDE-FGHJK (used)"));
        assertFalse(BackupCodesFiles.isCodeLine("Account: gus@example.com"));
        // Control characters cannot sneak into the file.
        assertEquals("a b", BackupCodesFiles.lines(new JSONArray(new String[]{"a\u0007b"})).get(0));
        // BackupCodesFiles.pdf needs Android's real PdfDocument (Robolectric's is always closed); checked on a device.
    }

    @Test
    public void concurrentRefreshOnlyRefreshesOnceAndKeepsSessionSignedIn() throws Exception {
        singleUseRefresh = "refresh-1";
        store.saveSession("expired-access", "refresh-1",
                PlaybackService.object("id", "u1", "email", "gus@example.com", "displayName", "Gus"));

        java.util.concurrent.CountDownLatch ready = new java.util.concurrent.CountDownLatch(2);
        java.util.concurrent.CountDownLatch start = new java.util.concurrent.CountDownLatch(1);
        java.util.concurrent.ExecutorService pool = java.util.concurrent.Executors.newFixedThreadPool(2);
        try {
            java.util.concurrent.Future<JSONObject> syncFuture = pool.submit(() -> {
                ready.countDown();
                start.await();
                return client.handleSync(PlaybackService.object("action", "pull"));
            });
            java.util.concurrent.Future<JSONObject> ticketFuture = pool.submit(() -> {
                ready.countDown();
                start.await();
                return client.handleAuth(PlaybackService.object("action", "deviceTicket"));
            });
            ready.await();
            start.countDown();

            JSONObject syncRes = syncFuture.get(5, java.util.concurrent.TimeUnit.SECONDS);
            JSONObject ticketRes = ticketFuture.get(5, java.util.concurrent.TimeUnit.SECONDS);
            assertFalse(syncRes.optBoolean("sessionExpired", false));
            assertEquals("wss://example.test/v1/devices/ws?ticket=t", ticketRes.getString("wsUrl"));
            assertEquals(1, refreshCount.get());
            assertTrue(store.isSignedIn());
            assertEquals("access-fresh-1", store.accessToken());
            assertEquals("refresh-fresh-1", store.refreshToken());
        } finally {
            pool.shutdownNow();
        }
    }
}
