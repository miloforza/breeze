package app.melo.music;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.Settings;
import android.view.KeyEvent;
import android.view.View;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.view.inputmethod.InputMethodManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.Toast;
import androidx.webkit.WebViewAssetLoader;
import com.google.zxing.client.android.Intents;
import com.google.zxing.integration.android.IntentIntegrator;
import com.google.zxing.integration.android.IntentResult;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.ref.WeakReference;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONObject;

public final class MainActivity extends Activity {
    private static final String ORIGIN = "https://appassets.androidplatform.net";
    private static WeakReference<MainActivity> current = new WeakReference<>(null);
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService requests = Executors.newFixedThreadPool(2);
    // Multi-request genre prefetch must not block the JS bridge or interactive search.
    private final ExecutorService discoveryRequests = Executors.newSingleThreadExecutor();
    private final ExecutorService offlineRequests = Executors.newSingleThreadExecutor();
    private final ExecutorService roomRequests = Executors.newSingleThreadExecutor();
    private final ExecutorService syncRequests = Executors.newFixedThreadPool(2);
    private WebView web;
    private FrameLayout rootFrame;
    private IntroOverlay intro;
    private BreezeUpdates androidUpdates;
    private boolean freshTask;
    private volatile boolean trustedPage;
    private boolean pageReady, backPending, playbackServiceStartPending;
    private boolean televisionMode;
    private float safeTopDp;
    private float safeBottomDp;
    private boolean televisionImeVisible;
    private static final long TV_SELECT_LONG_PRESS_MS = 450L;
    private Runnable tvSelectLongPressTask;
    private boolean tvSelectLongPressed;
    private KeyEvent tvSelectDownEvent;
    private android.widget.PopupWindow televisionEditor;
    private int backSequence;
    private final RootBackGuard rootBack = new RootBackGuard();
    private android.window.OnBackInvokedCallback systemBack;
    private Object pendingFileId;
    private String pendingExport;
    private Object pendingQrId;
    private JSONObject pendingCloudDeepLink;
    private volatile CloudAccountClient cloudAccountClient;
    private volatile TogetherSocketClient togetherClient;
    private volatile DeviceRelayClient deviceRelayClient;
    private static final int ACCOUNT_QR_REQUEST = 24;
    private static final int TOGETHER_QR_REQUEST = 25;
    private static final int BACKUP_UNLOCK_REQUEST = 26;
    private static final int BACKUP_FILE_REQUEST = 27;
    // 0.6.53: backup codes: the screen-lock check before showing them, and the PDF/TXT save picker.
    private Object pendingBackupId;
    private String pendingBackupEmail;
    private Object pendingBackupFileId;
    private byte[] pendingBackupFile;
    private static final String UI_PREFS = "breeze_ui";
    private static final String PREF_THEME = "theme";
    private static final String PREF_ACCENT = "accent";
    private static final String PREF_ACCENT_RGB = "accent_rgb";
    private static final String PREF_INTRO_STYLE = "intro_style";
    private static final String PREF_INTRO_LAST_RANDOM = "intro_last_random";
    private boolean tvIntroDismissConsumed;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        televisionMode = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_TYPE_MASK)
                == Configuration.UI_MODE_TYPE_TELEVISION;
        freshTask = state == null;
        current = new WeakReference<>(this);
        androidUpdates = new BreezeUpdates(this, update ->
                evaluate("window.__nativeEvent && window.__nativeEvent(" + update + ");"),
                () -> pageReady && (intro == null || !intro.isShowing())
                        && (!televisionMode || web != null && web.getAlpha() != 0f));
        SharedPreferences uiPrefs = getSharedPreferences(UI_PREFS, MODE_PRIVATE);
        String savedTheme = televisionMode
                ? ("oled".equals(uiPrefs.getString(PREF_THEME, "dark")) ? "oled" : "dark")
                : uiPrefs.getString(PREF_THEME, "light");
        int initialBg = systemBarBackgroundForTheme(savedTheme);
        if (televisionMode) {
            configureLegacySystemBars(Color.BLACK);
        } else {
            enableEdgeToEdgeBars();
            getWindow().setBackgroundDrawable(new ColorDrawable(initialBg));
        }
        web = new WebView(this);
        web.setBackgroundColor(initialBg);
        WebSettings settings = web.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setJavaScriptCanOpenWindowsAutomatically(false);
        settings.setSupportMultipleWindows(false);
        settings.setMediaPlaybackRequiresUserGesture(true);
        if (Build.VERSION.SDK_INT >= 26) settings.setSafeBrowsingEnabled(true);
        web.addJavascriptInterface(new NativeBridge(), "MeloNative");
        WebViewAssetLoader assets = new WebViewAssetLoader.Builder()
                .addPathHandler("/", new WebViewAssetLoader.AssetsPathHandler(this)).build();
        web.setWebViewClient(new WebViewClient() {
            @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                Uri uri = request.getUrl();
                if (uri.toString().startsWith(ORIGIN + "/")) return assets.shouldInterceptRequest(uri);
                String host = uri.getHost();
                if ("https".equals(uri.getScheme()) && host != null && (host.equals("i.ytimg.com")
                        || host.endsWith(".ytimg.com") || host.equals("img.youtube.com")
                        || host.equals("images.unsplash.com") || host.equals("yt3.ggpht.com") || host.equals("lh3.ggpht.com")
                        || host.equals("lh3.googleusercontent.com") || host.equals("yt3.googleusercontent.com"))) return null;
                if("https".equals(uri.getScheme())&&!request.isForMainFrame()&&request.getMethod().equals("GET")) {
                    try(okhttp3.Response response=PodcastHttp.execute(new okhttp3.Request.Builder().url(PodcastHttp.canonical(uri.toString())).build())) {
                        String mime=response.header("Content-Type","").toLowerCase(java.util.Locale.ROOT).split(";",2)[0];
                        if(response.isSuccessful()&&response.body()!=null&&mime.matches("image/(png|jpeg|webp|gif|avif)")) {
                            ByteArrayOutputStream bytes=new ByteArrayOutputStream();try(InputStream input=response.body().byteStream()){byte[] chunk=new byte[8192];int n;while((n=input.read(chunk))!=-1){if(bytes.size()+n>2_000_000)throw new IllegalArgumentException("Podcast artwork is too large.");bytes.write(chunk,0,n);}}
                            return new WebResourceResponse(mime,null,new ByteArrayInputStream(bytes.toByteArray()));
                        }
                    }catch(Exception ignored){}
                }
                return new WebResourceResponse("text/plain", "UTF-8", new ByteArrayInputStream(new byte[0]));
            }
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                if (request.getUrl().toString().startsWith(ORIGIN + "/")) return false;
                if (request.isForMainFrame()) openExternal(request.getUrl());
                return true;
            }
            @Override public void onPageStarted(WebView view, String url, android.graphics.Bitmap favicon) {
                pageReady = false;
                PlaybackService.pageQueueText = null;
                if (televisionMode) view.setAlpha(0f);
                trustedPage = url.startsWith(ORIGIN + "/");
                if (!trustedPage) { view.removeJavascriptInterface("MeloNative"); view.stopLoading(); }
            }
            @Override public void onPageFinished(WebView view, String url) {
                pageReady = trustedPage && url.startsWith(ORIGIN + "/");
                if (pageReady && televisionMode) {
                    view.evaluateJavascript("(function(){document.body.classList.add('android-tv');"
                            + "if(document.getElementById('breeze-tv-navigation'))return;"
                            + "var remaining=2;function done(){if(--remaining<=0){document.body.offsetWidth;requestAnimationFrame(function(){MeloNative.tvReady();});setTimeout(function(){MeloNative.tvReady();},100);}}"
                            + "var css=document.createElement('link');css.rel='stylesheet';css.href='/tv-navigation.css';css.onload=done;css.onerror=done;document.head.appendChild(css);"
                            + "var js=document.createElement('script');js.type='module';js.id='breeze-tv-navigation';js.src='/tv-navigation.js';js.onload=done;js.onerror=done;document.head.appendChild(js);})();", null);
                    view.postDelayed(() -> {
                        if (web != null && web.getAlpha() == 0f) web.setAlpha(1f);
                        androidUpdates.publish();
                    }, 1500);
                } else if (pageReady) {
                    pushSafeAreaInsets();
                }
                if (pageReady && pendingCloudDeepLink != null) {
                    JSONObject pendingLink = pendingCloudDeepLink;
                    pendingCloudDeepLink = null;
                    main.postDelayed(() -> emitEvent(pendingLink), 120);
                }
                if (PlaybackService.instance != null) PlaybackService.instance.emit();
                if (pageReady) androidUpdates.publish();
            }
        });
        web.setWebChromeClient(new WebChromeClient());
        FrameLayout frame = new FrameLayout(this);
        rootFrame = frame;
        frame.setBackgroundColor(initialBg);
        frame.addView(web, new FrameLayout.LayoutParams(-1, -1));
        intro = new IntroOverlay(this, televisionMode,
                () -> pageReady && (!televisionMode || (web != null && web.getAlpha() != 0f)),
                androidUpdates::publish);
        frame.setOnApplyWindowInsetsListener((view, insets) -> {
            if (Build.VERSION.SDK_INT >= 30) {
                android.graphics.Insets bars = insets.getInsets(android.view.WindowInsets.Type.systemBars()
                        | android.view.WindowInsets.Type.displayCutout());
                if (televisionMode) {
                    view.setPadding(bars.left, bars.top, bars.right, bars.bottom);
                    return insets;
                }
                android.graphics.Insets ime = insets.getInsets(android.view.WindowInsets.Type.ime());
                int effectiveBottomPad = ime.bottom > bars.bottom ? ime.bottom : 0;
                view.setPadding(bars.left, 0, bars.right, effectiveBottomPad);
                updateSafeAreaDp(bars.top, effectiveBottomPad > 0 ? 0 : bars.bottom);
                return android.view.WindowInsets.CONSUMED;
            }
            int left = insets.getSystemWindowInsetLeft();
            int top = insets.getSystemWindowInsetTop();
            int right = insets.getSystemWindowInsetRight();
            int bottom = insets.getSystemWindowInsetBottom();
            if (televisionMode) {
                view.setPadding(left, top, right, bottom);
                return insets;
            }
            float density = getResources().getDisplayMetrics().density;
            if (density <= 0f) density = 1f;
            boolean imeOpen = bottom > (int) (100f * density);
            int effectiveBottomPad = imeOpen ? bottom : 0;
            view.setPadding(left, 0, right, effectiveBottomPad);
            updateSafeAreaDp(top, imeOpen ? 0 : bottom);
            return consumeLegacyInsets(insets);
        });
        setContentView(frame);
        if (!televisionMode) {
            applySystemTheme(savedTheme, false);
            frame.requestApplyInsets();
        }
        if (televisionMode) {
            try { DownloadStore.get(this).command(PlaybackService.object("action","configure","settings",
                    PlaybackService.object("cacheEnabled",false,"preparationEnabled",false))); }
            catch(Exception error){ android.util.Log.w("BreezeTV","Could not disable background audio cache",error); }

            web.requestFocus();
            web.setOnApplyWindowInsetsListener((view, insets) -> {
                boolean showing;
                if (Build.VERSION.SDK_INT >= 30) showing = insets.isVisible(android.view.WindowInsets.Type.ime());
                else {
                    android.graphics.Rect visible = new android.graphics.Rect();view.getWindowVisibleDisplayFrame(visible);
                    showing = view.getRootView().getHeight() - visible.bottom > view.getRootView().getHeight() / 4;
                }
                if (televisionImeVisible != showing) {
                    televisionImeVisible = showing;
                    view.post(() -> web.evaluateJavascript("if(window.__breezeTvIme)window.__breezeTvIme(" + televisionImeVisible + ")", null));
                }
                return view.onApplyWindowInsets(insets);
            });
            web.requestApplyInsets();
        }
        if (Build.VERSION.SDK_INT >= 33) {
            systemBack = this::handleBack;
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, systemBack);
        }
        ensurePlaybackServiceStarted();
        captureCloudDeepLink(getIntent(), false);
        web.loadUrl(ORIGIN + "/index.html");
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{ Manifest.permission.POST_NOTIFICATIONS }, 10);
        }
    }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        captureCloudDeepLink(intent, true);
    }

    private void captureCloudDeepLink(Intent intent, boolean dispatchIfReady) {
        if (intent == null || !Intent.ACTION_VIEW.equals(intent.getAction())) return;
        JSONObject parsed = CloudAccountClient.parseDeepLink(intent.getData());
        if (parsed == null) return;
        if (dispatchIfReady && pageReady && web != null && trustedPage && !isDestroyed()) {
            emitEvent(parsed);
        } else {
            pendingCloudDeepLink = parsed;
        }
    }

    private CloudAccountClient cloudClient() {
        if (cloudAccountClient == null) {
            synchronized (this) {
                if (cloudAccountClient == null) cloudAccountClient = new CloudAccountClient(this);
            }
        }
        return cloudAccountClient;
    }

    private void openExternal(Uri uri) {
        if (!"https".equals(uri.getScheme()) && !"http".equals(uri.getScheme())) return;
        try { startActivity(new Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE)); }
        catch (Exception ignored) { }
    }

    static boolean routeRoomControl(String command, JSONObject payload) {
        MainActivity activity = current.get();
        if (activity == null || activity.togetherClient == null || !activity.togetherClient.confirmed) return false;
        emitEvent(PlaybackService.object("type", "togetherControl", "command", command, "payload", payload));
        return true;
    }


    /** 0.6.68 (Gus: "the TV turned off probably cus of the usual tv sleep timer, so breeze should keep it awake"):
     *  while Breeze plays on Android TV its window keeps the screen on; paused, the TV may sleep as usual.
     *  A maker's own power-off timer outside Android may still apply. */
    private boolean keepingTelevisionAwake;
    static void keepTelevisionAwake(boolean playing) {
        MainActivity activity = current.get();
        if (activity == null || !activity.televisionMode || activity.isDestroyed() || activity.keepingTelevisionAwake == playing) return;
        activity.keepingTelevisionAwake = playing;
        if (playing) activity.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        else activity.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        android.util.Log.i("BreezePlayback", playing ? "TV kept awake while playing" : "TV may sleep (paused)");
    }
    /** 0.6.68: a lock-screen or notification button while Play on controls another device. False when no page can send it. */
    static boolean routeRemoteSession(String command, JSONObject payload) {
        MainActivity activity = current.get();
        if (activity == null || activity.web == null || !activity.trustedPage) return false;
        emitEvent(PlaybackService.object("type", "remoteSessionCommand", "command", command, "payload", payload == null ? new JSONObject() : payload));
        return true;
    }

    /** 0.6.59: a playback update already written as JSON. False when no page is there to receive it. */
    static boolean emitPlayback(String json) {
        MainActivity activity = current.get();
        if (activity == null || activity.web == null || !activity.trustedPage) return false;
        activity.evaluate("window.__nativeEvent && window.__nativeEvent(" + json + ");");
        return true;
    }

    public static void emitEvent(JSONObject event) {
        MainActivity activity = current.get();
        if (activity != null) activity.evaluate("window.__nativeEvent && window.__nativeEvent(" + event + ");");
    }

    private void evaluate(String script) {
        main.post(() -> { if (web != null && trustedPage && !isDestroyed()) web.evaluateJavascript(script, null); });
    }

    private void reply(Object id, Object result, String error) {
        JSONObject message = PlaybackService.object("id", id, "result", result == null ? JSONObject.NULL : result,
                "error", error == null ? JSONObject.NULL : error);
        evaluate("window.__nativeReply && window.__nativeReply(" + message + ");");
    }

    private void chooseDocument(Object id, String text, String filename) {
        main.post(() -> {
            if (pendingFileId != null || pendingQrId != null) { reply(id, null, "Finish the open file picker or scanner first."); return; }
            pendingFileId = id;
            pendingExport = text;
            Intent intent = new Intent(text == null ? Intent.ACTION_OPEN_DOCUMENT : Intent.ACTION_CREATE_DOCUMENT);
            intent.addCategory(Intent.CATEGORY_OPENABLE).setType("application/json");
            if (text != null) intent.putExtra(Intent.EXTRA_TITLE, filename);
            try { startActivityForResult(intent, text == null ? 21 : 22); }
            catch (Exception error) { pendingFileId = null; pendingExport = null; reply(id, null, "No Android file picker is available."); }
        });
    }

    private void scanAccountQr(Object id) {
        main.post(() -> {
            if (pendingQrId != null || pendingFileId != null) { reply(id, null, "Finish the open scanner or file picker first."); return; }
            if (!getPackageManager().hasSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY)) {
                reply(id, null, "This device has no camera available. Type the 6-character TV code instead."); return;
            }
            pendingQrId = id;
            try {
                new IntentIntegrator(this).setRequestCode(ACCOUNT_QR_REQUEST)
                        .setCaptureActivity(PairingQrCaptureActivity.class)
                        .setDesiredBarcodeFormats(IntentIntegrator.QR_CODE)
                        .setPrompt("Scan the sign-in QR code shown in Breeze on your TV")
                        .setOrientationLocked(false).setBeepEnabled(false).setBarcodeImageEnabled(false)
                        .addExtra(Intents.Scan.SHOW_MISSING_CAMERA_PERMISSION_DIALOG, true)
                        .addExtra(Intents.Scan.MISSING_CAMERA_PERMISSION_DIALOG_MESSAGE,
                                "Camera access is only used to scan the TV sign-in QR code. You can type the 6-character code instead.")
                        .initiateScan();
            } catch (Exception error) {
                pendingQrId = null;
                reply(id, null, "The camera scanner could not open. Type the 6-character TV code instead.");
            }
        });
    }

    private void finishAccountQr(int resultCode, Intent data) {
        final Object id = pendingQrId; pendingQrId = null;
        if (id == null) return;
        if (resultCode != RESULT_OK || data == null) {
            boolean denied = data != null && data.getBooleanExtra(Intents.Scan.MISSING_CAMERA_PERMISSION, false);
            reply(id, denied ? PlaybackService.object("cancelled", true, "permissionDenied", true,
                    "message", "Camera access was not allowed. Type the 6-character TV code instead.")
                    : PlaybackService.object("cancelled", true), null);
            return;
        }
        IntentResult result = IntentIntegrator.parseActivityResult(resultCode, data);
        final String contents = result == null ? null : result.getContents();
        if (contents == null || contents.trim().isEmpty()) { reply(id, PlaybackService.object("cancelled", true), null); return; }
        try {
            String code = CloudAccountClient.parseTvAuthCode(contents);
            reply(id, PlaybackService.object("code", code), null);
        } catch (IllegalArgumentException invalid) {
            reply(id, null, invalid.getMessage());
        }
    }

    private TogetherSocketClient togetherSocketClient() {
        if (togetherClient == null) {
            synchronized (this) {
                if (togetherClient == null) togetherClient = new TogetherSocketClient(this);
            }
        }
        return togetherClient;
    }

    private DeviceRelayClient deviceRelayClient() {
        if (deviceRelayClient == null) {
            synchronized (this) {
                if (deviceRelayClient == null) deviceRelayClient = new DeviceRelayClient(this);
            }
        }
        return deviceRelayClient;
    }

    private void scanTogetherQr(Object id) {
        main.post(() -> {
            if (pendingQrId != null || pendingFileId != null) { reply(id, null, "Finish the open scanner or file picker first."); return; }
            if (!getPackageManager().hasSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY)) {
                reply(id, null, "This device has no camera available. Enter the 6-character session code instead."); return;
            }
            pendingQrId = id;
            try {
                android.util.Log.i("BreezeTogether", "camera opened");
                new IntentIntegrator(this).setRequestCode(TOGETHER_QR_REQUEST)
                        .setCaptureActivity(TogetherQrCaptureActivity.class)
                        .setDesiredBarcodeFormats(IntentIntegrator.QR_CODE)
                        .setPrompt("Scan the Breeze Together QR code shown by your host")
                        .setOrientationLocked(false).setBeepEnabled(false).setBarcodeImageEnabled(false)
                        .addExtra(Intents.Scan.SHOW_MISSING_CAMERA_PERMISSION_DIALOG, true)
                        .addExtra(Intents.Scan.MISSING_CAMERA_PERMISSION_DIALOG_MESSAGE,
                                "Camera access is only used to scan the Breeze Together QR code. You can type the 6-character code instead.")
                        .initiateScan();
            } catch (Exception error) {
                pendingQrId = null;
                reply(id, null, "The camera scanner could not open. Enter the 6-character session code instead.");
            }
        });
    }

    private void finishTogetherQr(int resultCode, Intent data) {
        final Object id = pendingQrId; pendingQrId = null;
        if (id == null) return;
        if (resultCode != RESULT_OK || data == null) {
            boolean denied = data != null && data.getBooleanExtra(Intents.Scan.MISSING_CAMERA_PERMISSION, false);
            android.util.Log.i("BreezeTogether", denied ? "camera denied" : "camera cancelled before decode");
            reply(id, denied ? PlaybackService.object("cancelled", true, "permissionDenied", true,
                    "message", "Camera access was not allowed. Enter the 6-character session code instead.")
                    : PlaybackService.object("cancelled", true), null);
            return;
        }
        IntentResult result = IntentIntegrator.parseActivityResult(resultCode, data);
        final String contents = result == null ? null : result.getContents();
        if (contents == null || contents.trim().isEmpty()) { reply(id, PlaybackService.object("cancelled", true), null); return; }
        try {
            android.util.Log.i("BreezeTogether", "camera decoded");
            String code = CloudAccountClient.parseTogetherCode(contents);
            reply(id, PlaybackService.object("code", code), null);
        } catch (IllegalArgumentException invalid) {
            reply(id, null, invalid.getMessage());
        }
    }

    @Override protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == BreezeUpdates.SETTINGS_REQUEST) { androidUpdates.settingsReturned(); return; }
        if (requestCode == ACCOUNT_QR_REQUEST) { finishAccountQr(resultCode, data); return; }
        if (requestCode == TOGETHER_QR_REQUEST) { finishTogetherQr(resultCode, data); return; }
        if (requestCode == BACKUP_UNLOCK_REQUEST) { finishBackupUnlock(resultCode == RESULT_OK, null); return; }
        if (requestCode == BACKUP_FILE_REQUEST) { finishBackupFile(resultCode, data); return; }
        if (requestCode != 21 && requestCode != 22) return;
        final Object id = pendingFileId;
        final String text = pendingExport;
        pendingFileId = null; pendingExport = null;
        if (id == null) return;
        if (resultCode != RESULT_OK || data == null || data.getData() == null) { reply(id, null, "Backup picker canceled."); return; }
        final Uri uri = data.getData();
        requests.submit(() -> {
            try {
                if (requestCode == 22) {
                    try (OutputStream out = getContentResolver().openOutputStream(uri, "wt")) {
                        if (out == null) throw new IllegalStateException("This location is not writable.");
                        out.write(text.getBytes(StandardCharsets.UTF_8));
                    }
                    reply(id, PlaybackService.object("ok", true), null);
                } else {
                    try (InputStream in = getContentResolver().openInputStream(uri);
                         ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                        if (in == null) throw new IllegalStateException("This backup could not be opened.");
                        byte[] buffer = new byte[8192]; int n;
                        while ((n = in.read(buffer)) != -1) {
                            if (out.size() + n > 5_000_000) throw new IllegalArgumentException("This backup is too large (maximum 5 MB).");
                            out.write(buffer, 0, n);
                        }
                        reply(id, new JSONObject(out.toString("UTF-8")), null);
                    }
                }
            } catch (Exception error) { reply(id, null, error.getMessage()); }
        });
    }

    // ----- 0.6.53: backup codes -----

    private void backupCodes(Object id, JSONObject p) throws Exception {
        switch (p.optString("action")) {
            case "reveal": revealBackupCodes(id, p); break;
            case "file": {
                String format = "pdf".equals(p.optString("format")) ? "pdf" : "txt";
                java.util.List<String> lines = BackupCodesFiles.lines(p.optJSONArray("lines"));
                if (lines.isEmpty()) throw new IllegalArgumentException("There are no codes to save.");
                byte[] bytes = format.equals("pdf") ? BackupCodesFiles.pdf(lines) : BackupCodesFiles.text(lines);
                String name = format.equals("pdf") ? "breeze-backup-codes.pdf" : "breeze-backup-codes.txt";
                saveBackupFile(id, bytes, format.equals("pdf") ? "application/pdf" : "text/plain", name);
                break;
            }
            case "share": {
                final String text = p.optString("text");
                final String title = p.optString("title", "Breeze backup codes");
                main.post(() -> {
                    Intent send = new Intent(Intent.ACTION_SEND).setType("text/plain")
                            .putExtra(Intent.EXTRA_SUBJECT, title).putExtra(Intent.EXTRA_TEXT, text);
                    try { startActivity(Intent.createChooser(send, title)); reply(id, PlaybackService.object("ok", true), null); }
                    catch (Exception error) { reply(id, null, "No app on this phone can share text."); }
                });
                break;
            }
            case "copy": {
                final String text = p.optString("text");
                main.post(() -> {
                    android.content.ClipboardManager clipboard = getSystemService(android.content.ClipboardManager.class);
                    if (clipboard == null) { reply(id, null, "Could not copy."); return; }
                    android.content.ClipData clip = android.content.ClipData.newPlainText("Breeze backup codes", text);
                    if (Build.VERSION.SDK_INT >= 33) {
                        // Hides the codes from the clipboard preview Android shows after copying.
                        android.os.PersistableBundle extras = new android.os.PersistableBundle();
                        extras.putBoolean(android.content.ClipDescription.EXTRA_IS_SENSITIVE, true);
                        clip.getDescription().setExtras(extras);
                    }
                    clipboard.setPrimaryClip(clip);
                    reply(id, PlaybackService.object("ok", true), null);
                });
                break;
            }
            default: throw new IllegalArgumentException("Unsupported backup codes action.");
        }
    }

    /** Asks for the phone's screen lock (fingerprint, face, PIN, pattern or password), then returns the saved codes. */
    private void revealBackupCodes(Object id, JSONObject p) {
        final String email = p.optString("email");
        final String title = p.optString("title", "View backup codes");
        final String subtitle = p.optString("subtitle", "");
        main.post(() -> {
            if (pendingBackupId != null) { reply(id, null, "Finish the open screen lock check first."); return; }
            android.app.KeyguardManager keyguard = getSystemService(android.app.KeyguardManager.class);
            if (keyguard == null || !keyguard.isDeviceSecure()) { deliverBackupCodes(id, email, true); return; }
            pendingBackupId = id;
            pendingBackupEmail = email;
            try {
                if (Build.VERSION.SDK_INT >= 30) {
                    android.hardware.biometrics.BiometricPrompt.Builder builder = new android.hardware.biometrics.BiometricPrompt.Builder(this)
                            .setTitle(title)
                            .setAllowedAuthenticators(android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK
                                    | android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL);
                    if (!subtitle.isEmpty()) builder.setSubtitle(subtitle);
                    builder.build().authenticate(new android.os.CancellationSignal(), getMainExecutor(),
                            new android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
                                @Override public void onAuthenticationSucceeded(android.hardware.biometrics.BiometricPrompt.AuthenticationResult result) { finishBackupUnlock(true, null); }
                                @Override public void onAuthenticationError(int code, CharSequence message) {
                                    android.util.Log.w("BreezeAccount", "Screen lock check ended: code " + code);
                                    // 5 canceled, 10 user canceled, 13 negative button: the person backed out.
                                    boolean backedOut = code == 5 || code == 10 || code == 13;
                                    finishBackupUnlock(false, backedOut || message == null ? null : message.toString());
                                }
                            });
                } else {
                    Intent confirm = keyguard.createConfirmDeviceCredentialIntent(title, subtitle);
                    if (confirm == null) { pendingBackupId = null; deliverBackupCodes(id, email, true); return; }
                    startActivityForResult(confirm, BACKUP_UNLOCK_REQUEST);
                }
            } catch (Exception error) {
                pendingBackupId = null;
                android.util.Log.w("BreezeAccount", "Screen lock check could not start", error);
                reply(id, null, "Could not open the screen lock check.");
            }
        });
    }

    /** problem: null when the person backed out (silent in the app), otherwise Android's reason, shown to them. */
    private void finishBackupUnlock(boolean unlocked, String problem) {
        Object id = pendingBackupId;
        String email = pendingBackupEmail;
        pendingBackupId = null;
        pendingBackupEmail = null;
        if (id == null) return;
        if (unlocked) deliverBackupCodes(id, email, false);
        else reply(id, null, problem == null ? "Screen lock check canceled." : problem);
    }

    private void deliverBackupCodes(Object id, String email, boolean noScreenLock) {
        requests.submit(() -> {
            try {
                JSONObject codes = new BackupCodesVault(MainActivity.this).reveal(email);
                codes.put("noScreenLock", noScreenLock);
                reply(id, codes, null);
            } catch (Exception error) {
                android.util.Log.w("BreezeAccount", "Saved backup codes could not be opened: " + error.getClass().getSimpleName());
                reply(id, null, error.getMessage() == null ? "Could not open the backup codes." : error.getMessage());
            }
        });
    }

    /** Lets the person pick where the PDF/TXT goes (Downloads by default), so no storage permission is needed. */
    private void saveBackupFile(Object id, byte[] bytes, String mime, String filename) {
        main.post(() -> {
            if (pendingBackupFileId != null || pendingFileId != null || pendingQrId != null) { reply(id, null, "Finish the open file picker first."); return; }
            pendingBackupFileId = id;
            pendingBackupFile = bytes;
            Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(mime).putExtra(Intent.EXTRA_TITLE, filename);
            try { startActivityForResult(intent, BACKUP_FILE_REQUEST); }
            catch (Exception error) { pendingBackupFileId = null; pendingBackupFile = null; reply(id, null, "No Android file picker is available."); }
        });
    }

    private void finishBackupFile(int resultCode, Intent data) {
        final Object id = pendingBackupFileId;
        final byte[] bytes = pendingBackupFile;
        pendingBackupFileId = null;
        pendingBackupFile = null;
        if (id == null) return;
        if (resultCode != RESULT_OK || data == null || data.getData() == null) { reply(id, null, "Saving canceled."); return; }
        final Uri uri = data.getData();
        requests.submit(() -> {
            try (OutputStream out = getContentResolver().openOutputStream(uri, "wt")) {
                if (out == null) throw new IllegalStateException("This location is not writable.");
                out.write(bytes);
                reply(id, PlaybackService.object("ok", true), null);
            } catch (Exception error) {
                reply(id, null, "Could not save the file.");
            }
        });
    }

    private void withService(Object id, java.util.function.Consumer<PlaybackService> operation) {
        main.post(() -> attemptService(id, operation, false));
    }

    private void attemptService(Object id, java.util.function.Consumer<PlaybackService> operation, boolean retried) {
        PlaybackService service = PlaybackService.instance;
        if (service == null && !retried) {
            try {
                startService(new Intent(this, PlaybackService.class));
                main.postDelayed(() -> attemptService(id, operation, true), 250);
            } catch (Exception error) { reply(id, null, "Open Breeze to restart its audio player."); }
            return;
        }
        if (service == null) { reply(id, null, "The audio service is starting. Please try again."); return; }
        try { operation.accept(service); }
        catch (Exception error) { reply(id, null, error.getMessage()); }
    }

    public final class NativeBridge {
        @JavascriptInterface public boolean isTelevision() {
            return trustedPage && televisionMode;
        }

        @JavascriptInterface public String playbackSnapshot() {
            return trustedPage ? PlaybackService.latestSnapshot : "{}";
        }

        @JavascriptInterface public String systemLanguage() {
            return trustedPage ? BreezeLanguage.systemLanguage(MainActivity.this) : "";
        }

        @JavascriptInterface public String systemRegion() {
            return trustedPage ? BreezeLanguage.systemCountry(MainActivity.this) : "";
        }

        @JavascriptInterface public void setAppLanguage(String choice) {
            if (trustedPage) {
                BreezeLanguage.save(MainActivity.this, choice);
                main.post(() -> {
                    if (PlaybackService.instance != null) PlaybackService.instance.emit();
                });
            }
        }

        @JavascriptInterface public void setSystemTheme(String theme) {
            if (!trustedPage) return;
            main.post(() -> applySystemTheme(theme, true));
        }

        @JavascriptInterface public void setIntroPreferences(String style, String accent, String accentRgb) {
            if (!trustedPage) return;
            String normalizedStyle = IntroStyle.normalize(style);
            String cleanAccent = accent == null ? "breeze" : accent.trim();
            String cleanRgb = accentRgb == null ? "" : accentRgb.trim();
            getSharedPreferences(UI_PREFS, MODE_PRIVATE).edit()
                    .putString(PREF_INTRO_STYLE, normalizedStyle)
                    .putString(PREF_ACCENT, cleanAccent)
                    .putString(PREF_ACCENT_RGB, cleanRgb)
                    .apply();
        }

        @JavascriptInterface public void previewIntro(String style) {
            if (!trustedPage) return;
            main.post(() -> {
                if (isDestroyed() || intro == null) return;
                SharedPreferences prefs = getSharedPreferences(UI_PREFS, MODE_PRIVATE);
                String lastRandom = prefs.getString(PREF_INTRO_LAST_RANDOM, "");
                String picked = IntroStyle.pickForLaunch(style, lastRandom, new java.util.Random());
                if (picked == null) return;
                if (IntroStyle.RANDOM.equals(IntroStyle.normalize(style))) {
                    prefs.edit().putString(PREF_INTRO_LAST_RANDOM, picked).apply();
                }
                intro.show(picked, currentIntroPalette(prefs), true);
            });
        }

        @JavascriptInterface public String systemInsets() {
            if (!trustedPage || televisionMode) return "{\"top\":0,\"bottom\":0}";
            return String.format(java.util.Locale.US, "{\"top\":%.2f,\"bottom\":%.2f}", safeTopDp, safeBottomDp);
        }

        @JavascriptInterface public void tvReady() {
            main.post(() -> {
                if (televisionMode && trustedPage && web != null && !isDestroyed()) {
                    web.setAlpha(1f);
                    androidUpdates.publish();
                }
            });
        }
        @JavascriptInterface public void dismissTvEditor() {
            main.post(() -> { if(televisionEditor != null && televisionEditor.isShowing()) televisionEditor.dismiss(); });
        }

        @JavascriptInterface public void backResult(int sequence, boolean handled) {
            if(!trustedPage)return;
            main.post(()->finishBack(sequence,handled));
        }
        @JavascriptInterface public void request(String json) {
            if (!trustedPage || json == null || json.length() > 5_000_000) return;
            try {
                final JSONObject parsed = new JSONObject(json);
                final String action = parsed.optString("action");
                Runnable operation = () -> {
                    Object id = JSONObject.NULL;
                    try {
                        id = parsed.get("id");
                        final Object requestId = id;
                        JSONObject p = parsed.optJSONObject("payload");
                        if (p == null) p = new JSONObject();
                        final JSONObject payload = p;
                    switch (action) {
                        case "health": reply(id, PlaybackService.object("youtubeAvailable", true,
                                "platform", "android", "standalone", true, "version", BuildConfig.VERSION_NAME, "normalizationAvailable", true,
                                "androidUpdates", true,
                                "equalizerAvailable", true, "crossfadeAvailable", true, "lyricsAvailable", true,
                                "downloads", !televisionMode, "searchPagination", true,
                                "catalogAvailable", true, "cloudAccountAvailable",true,"cloudApiConfigured",!CloudAccountClient.resolveBase(MainActivity.this).isEmpty(),"togetherAvailable",true,"feedsAvailable",true,
                                "exactAlarmsAllowed", SleepTimer.allowed(MainActivity.this),
                                "overlayAllowed", Settings.canDrawOverlays(MainActivity.this),
                                "lockScreenPlayer", PlaybackService.lockScreenPlayerEnabled(MainActivity.this),
                                "backupConfigured", false, "lanEnabled", false), null); break;
                        case "requestOverlayPermission":
                            main.post(() -> {
                                if (!Settings.canDrawOverlays(MainActivity.this)) {
                                    try {
                                        startActivity(new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                                Uri.parse("package:" + getPackageName())));
                                    } catch (Exception ignored) { }
                                }
                                reply(requestId, PlaybackService.object("allowed", Settings.canDrawOverlays(MainActivity.this)), null);
                            });
                            break;
                        case "lockScreenPlayer":
                            withService(id, s -> {
                                s.setLockScreenPlayerEnabled(payload.optBoolean("enabled", true));
                                reply(requestId, true, null);
                            });
                            break;
                        case "previewLockScreenPlayer":
                            main.post(() -> {
                                PlaybackService svc = PlaybackService.instance;
                                if (svc == null || svc.currentTrackCopy().optString("id").isEmpty()) {
                                    reply(requestId, null, "Play a track first to preview the lock-screen player.");
                                    return;
                                }
                                startActivity(new Intent(MainActivity.this, LockScreenPlayerActivity.class)
                                        .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP));
                                reply(requestId, true, null);
                            });
                            break;
                        case "syncReactions": {
                            PlaybackReactions reactions = PlaybackReactions.get(MainActivity.this);
                            reactions.syncFromWeb(payload.optJSONObject("reactions"));
                            main.post(() -> {
                                if (PlaybackService.instance != null) PlaybackService.instance.emit();
                            });
                            reply(id, PlaybackService.object("pending", reactions.pendingSnapshot()), null);
                            break;
                        }
                        case "setReaction": {
                            PlaybackReactions reactions = PlaybackReactions.get(MainActivity.this);
                            reactions.setFromWeb(payload.optString("id"), payload.optString("value"));
                            main.post(() -> {
                                if (PlaybackService.instance != null) PlaybackService.instance.emit();
                            });
                            reply(id, true, null);
                            break;
                        }
                        case "ackReactions": {
                            PlaybackReactions.get(MainActivity.this).acknowledgePending(payload.optJSONArray("ids"));
                            reply(id, true, null);
                            break;
                        }
                        case "requestExactAlarmPermission":
                            main.post(() -> {
                                if (Build.VERSION.SDK_INT >= 31 && !SleepTimer.allowed(MainActivity.this)) {
                                    startActivity(new Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                            Uri.parse("package:" + getPackageName())));
                                }
                                reply(requestId, PlaybackService.object("allowed", SleepTimer.allowed(MainActivity.this)), null);
                            });
                            break;
                        case "scanAccountQr": scanAccountQr(id); break;
                        case "cloudAuth": {
                            JSONObject authRes = cloudClient().handleAuth(p);
                            if ("googleStart".equals(p.optString("action")) && authRes.has("authorizeUrl")) {
                                final String authUrl = authRes.getString("authorizeUrl");
                                main.post(() -> openExternal(Uri.parse(authUrl)));
                            }
                            reply(id, authRes, null);
                            break;
                        }
                        case "cloudSync": reply(id, cloudClient().handleSync(p), null); break;
                        case "bugReport": reply(id, cloudClient().sendReport(p), null); break;
                        case "backupCodes": backupCodes(id, p); break;
                        case "scanTogetherQr": scanTogetherQr(id); break;
                        case "together": reply(id, togetherSocketClient().handle(p), null); break;
                        case "deviceRelay": reply(id, deviceRelayClient().handle(p), null); break;
                        case "search": reply(id, YouTubeRepository.search(p.getString("q"), p.optString("mode", "music"), p.optString("cursor", "")), null); break;
                        case "catalogGenre": reply(id, MusicCatalog.genre(p.getString("id"), p.optString("region", "")), null); break;
                        case "catalogSuggest": reply(id, MusicCatalog.suggest(p.getString("q"), p.optString("mode", "music"), p.optString("region", "")), null); break;
                        case "catalogSearch": reply(id, MusicCatalog.search(p.getString("q"), p.optString("type", "songs"), p.optString("cursor", ""), p.optString("versions", "standard"), p.optString("region", "")), null); break;
                        case "catalogBrowse": reply(id, MusicCatalog.browse(p.getString("type"), p.getString("id"), p.optString("cursor", "")), null); break;
                        case "lyrics": reply(id, LyricsClient.lookup(p.optString("title", ""), p.optString("artist", ""), p.optString("album", ""), p.optDouble("duration", 0), p.optBoolean("alternatives", false)), null); break;
                        case "artworkTint": {
                            int[] rgb = ArtworkStore.loadAmbientRgb(MainActivity.this, p.optString("id", ""), p.optString("thumbnail", ""));
                            reply(id, rgb == null
                                    ? PlaybackService.object("r", JSONObject.NULL, "g", JSONObject.NULL, "b", JSONObject.NULL)
                                    : PlaybackService.object("r", rgb[0], "g", rgb[1], "b", rgb[2]), null);
                            break;
                        }
                        case "localPlaybackProgress": reply(id, PodcastProgress.get(MainActivity.this).localPlaybackProgress(), null); break;
                        case "feeds": reply(id,PodcastFeeds.get(MainActivity.this).command(p),null);break;
                        case "downloads":
                            if(televisionMode && p.optString("action").matches("add|resume")) throw new IllegalStateException("Downloads are unavailable on TV.");
                            reply(id, DownloadStore.get(MainActivity.this).command(p), null); break;
                        case "playlist": reply(id, YouTubeRepository.playlist(p.getString("url")), null); break;
                        case "resolve": reply(id, MediaTracks.resolve(p.optJSONObject("track")==null?p:p.optJSONObject("track"), p.optString("quality", "high")).json(), null); break;
                        case "play": withService(id, s -> s.play(payload,
                                () -> reply(requestId, PlaybackService.object("ok", true), null),
                                error -> reply(requestId, null, error))); break;
                        case "pause": withService(id, s -> { s.pause(); reply(requestId, true, null); }); break;
                        // 0.6.68: while this phone controls another device (Play on), the lock screen and notification show that device.
                        case "remoteSession": withService(id, s -> { s.setRemoteMirror(payload); reply(requestId, true, null); }); break;
                        // 0.6.68: an empty player and queue after 6 hours without listening, checked when the page opens or returns.
                        case "freshStart": withService(id, s -> reply(requestId, PlaybackService.object("cleared", s.freshStartIfIdle()), null)); break;
                        case "resume": withService(id, s -> { s.resume(); reply(requestId, true, null); }); break;
                        case "stop": withService(id, s -> { s.stopPlayback(); reply(requestId, true, null); }); break;
                        case "seek": withService(id, s -> { if (togetherClient != null && togetherClient.confirmed) android.util.Log.i("BreezeTogether", "seek " + payload.optString("roomReason", "user") + " " + payload.optDouble("seconds")); s.seekSessionTo((long) (Math.max(0, payload.optDouble("seconds", 0)) * 1000)); reply(requestId, true, null); }); break;
                        case "seekDelta": withService(id, s -> { s.seekByDeltaMs(Math.round(payload.optDouble("seconds", 0) * 1000.0)); reply(requestId, true, null); }); break;
                        case "podcastSpeed": withService(id, s -> {
                            float nextSpeed = payload.optBoolean("cycle", false)
                                    ? s.cyclePodcastSpeed()
                                    : s.setPodcastSpeed(payload.optDouble("value", 1.0));
                            reply(requestId, PlaybackService.object("speed", nextSpeed), null);
                        }); break;
                        case "equalizer": withService(id, s -> {
                            s.remoteCommand("equalizer", payload);
                            reply(requestId, s.equalizer == null ? new JSONObject() : s.equalizer.toJson(), null);
                        }); break;
                        case "crossfade": withService(id, s -> {
                            s.remoteCommand("crossfade", payload);
                            reply(requestId, PlaybackService.object("seconds", s.getCrossfadeSeconds()), null);
                        }); break;
                        case "repeat": withService(id, s -> {
                            s.remoteCommand("repeat", payload);
                            try { reply(requestId, new JSONObject(PlaybackService.latestSnapshot), null); }
                            catch (Exception ignored) { reply(requestId, true, null); }
                        }); break;
                        case "shuffle": withService(id, s -> {
                            s.remoteCommand("shuffle", payload);
                            try { reply(requestId, new JSONObject(PlaybackService.latestSnapshot), null); }
                            catch (Exception ignored) { reply(requestId, true, null); }
                        }); break;
                        case "normalization": withService(id, s -> { s.remoteCommand("normalization",payload); reply(requestId,true,null); }); break;
                        case "volume": withService(id, s -> { s.setMasterVolume((float) Math.max(0, Math.min(1, payload.optDouble("value", 1)))); reply(requestId, true, null); }); break;
                        case "timer": withService(id, s -> { s.setTimer(payload.optLong("deadline", 0)); reply(requestId, true, null); }); break;
                        case "queue": withService(id, s -> reply(requestId,s.setQueue(payload),null)); break;
                        case "playback": withService(id, s -> { s.emit();try{reply(requestId,new JSONObject(PlaybackService.latestSnapshot),null);}catch(Exception error){reply(requestId,null,"Playback state is unavailable.");} }); break;
                        case "next": withService(id, s -> { s.remoteCommand("next",payload);reply(requestId,true,null); }); break;
                        case "queueEdit":
                            if(televisionMode && payload.optString("action").equals("removePlayed"))
                                throw new IllegalArgumentException("This queue action is not available.");
                            withService(id, s -> reply(requestId, s.queueEdit(payload), null));
                            break;
                        case "export": chooseDocument(id, p.getString("text"), p.optString("filename", "melo-backup.json")); break;
                        case "import": chooseDocument(id, null, null); break;
                        case "androidUpdates": main.post(() -> {
                            if (!trustedPage || isDestroyed()) return;
                            try {
                                reply(requestId, androidUpdates.handle(payload.optString("action"), payload.optString("key")), null);
                            } catch (IllegalArgumentException error) {
                                reply(requestId, null, error.getMessage());
                            }
                        }); break;
                        case "openExternal": main.post(() -> { openExternal(Uri.parse(payload.optString("url"))); reply(requestId, true, null); }); break;
                        default: reply(id, null, "This feature is not available in the Android app yet.");
                    }
                } catch (Exception error) {
                    reply(id, null, error.getMessage() == null ? "The request could not be completed." : error.getMessage());
                }
            };
                if (action.equals("cloudAuth")) {
                    JSONObject payload = parsed.optJSONObject("payload");
                    if (payload != null && "status".equals(payload.optString("action", "status"))) offlineRequests.submit(operation);
                    else syncRequests.submit(operation);
                }
                else if (action.equals("together")) roomRequests.submit(operation);
                else if (action.equals("cloudSync") || action.equals("bugReport")) syncRequests.submit(operation);
                else if (action.equals("catalogGenre")) discoveryRequests.submit(operation);
                else if (action.equals("downloads")||action.equals("localPlaybackProgress")) offlineRequests.submit(operation);
                else if (action.equals("search") || action.equals("playlist") || action.equals("resolve")
                        || action.equals("catalogSearch") || action.equals("catalogBrowse") || action.equals("catalogSuggest") || action.equals("feeds") || action.equals("lyrics") || action.equals("artworkTint")) requests.submit(operation);
                else operation.run();
            } catch (Exception ignored) { }
        }
    }

    @Override protected void onStart() {
        super.onStart();
        android.content.SharedPreferences introState = getSharedPreferences("breeze-intro", MODE_PRIVATE);
        boolean show = IntroPolicy.shouldShow(freshTask, introState.getLong("backgroundAt", 0), System.currentTimeMillis());
        freshTask = false;
        introState.edit().remove("backgroundAt").apply();
        if (show && pendingFileId == null && pendingQrId == null
                && pendingBackupId == null && pendingBackupFileId == null && pendingCloudDeepLink == null) {
            SharedPreferences prefs = getSharedPreferences(UI_PREFS, MODE_PRIVATE);
            String configured = prefs.getString(PREF_INTRO_STYLE, IntroStyle.DEFAULT);
            String lastRandom = prefs.getString(PREF_INTRO_LAST_RANDOM, "");
            String picked = IntroStyle.pickForLaunch(configured, lastRandom, new java.util.Random());
            if (picked != null) {
                if (IntroStyle.RANDOM.equals(IntroStyle.normalize(configured))) {
                    prefs.edit().putString(PREF_INTRO_LAST_RANDOM, picked).apply();
                }
                intro.show(picked, currentIntroPalette(prefs), false);
            }
        }
    }

    private void cancelTvSelectLongPress() {
        if (tvSelectLongPressTask != null) {
            main.removeCallbacks(tvSelectLongPressTask);
            tvSelectLongPressTask = null;
        }
        tvSelectLongPressed = false;
        tvSelectDownEvent = null;
    }

    @Override protected void onPause() {
        androidUpdates.pause();
        cancelTvSelectLongPress();
        if(televisionMode && !isChangingConfigurations() && PlaybackService.instance != null)PlaybackService.instance.pause();
        if (intro != null) intro.dismiss();
        super.onPause();
    }

    @Override protected void onStop() {
        if(televisionMode && !isChangingConfigurations()) {
            if(televisionEditor != null)televisionEditor.dismiss();
            PlaybackService playback = PlaybackService.instance;
            if(playback != null)playback.pause();
        }
        getSharedPreferences("breeze-intro", MODE_PRIVATE).edit()
                .putLong("backgroundAt", System.currentTimeMillis()).apply();
        super.onStop();
    }

    static boolean tryStartService(Runnable starter) {
        try {
            starter.run();
            return true;
        } catch (IllegalStateException | SecurityException ignored) {
            return false;
        }
    }

    private void ensurePlaybackServiceStarted() {
        if (PlaybackService.instance != null) {
            playbackServiceStartPending = false;
            return;
        }
        playbackServiceStartPending = !tryStartService(() -> startService(new Intent(this, PlaybackService.class)));
    }

    @Override protected void onResume() {
        super.onResume();
        androidUpdates.resume();
        ensurePlaybackServiceStarted();
        if (web != null) web.onResume();
        if (PlaybackService.instance != null) PlaybackService.instance.emit();
    }

    @Override public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus && (playbackServiceStartPending || PlaybackService.instance == null)) {
            ensurePlaybackServiceStarted();
        }
    }

    @Override protected void onDestroy() {
        androidUpdates.destroy();
        cancelTvSelectLongPress();
        if (intro != null) intro.dismiss();
        if(Build.VERSION.SDK_INT>=33&&systemBack!=null)getOnBackInvokedDispatcher().unregisterOnBackInvokedCallback(systemBack);
        backPending=false;backSequence++;
        if (togetherClient != null) togetherClient.disconnect();
        if (deviceRelayClient != null) deviceRelayClient.disconnect();
        // 0.6.68: without the page nothing can control the other device, so the lock screen returns to this phone.
        if (!isChangingConfigurations() && PlaybackService.instance != null) PlaybackService.instance.setRemoteMirror(null);
        if (current.get() == this) current.clear();
        requests.shutdownNow();
        discoveryRequests.shutdownNow();
        offlineRequests.shutdownNow();
        roomRequests.shutdownNow();
        syncRequests.shutdownNow();
        if (web != null) { web.removeJavascriptInterface("MeloNative"); web.destroy(); web = null; }
        super.onDestroy();
    }

    @Override public boolean dispatchKeyEvent(KeyEvent event) {
        int code = event.getKeyCode();
        if (televisionMode && (code == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE || code == KeyEvent.KEYCODE_MEDIA_PLAY
                || code == KeyEvent.KEYCODE_MEDIA_PAUSE || code == KeyEvent.KEYCODE_MEDIA_NEXT
                || code == KeyEvent.KEYCODE_MEDIA_PREVIOUS || code == KeyEvent.KEYCODE_MEDIA_STOP
                || code == KeyEvent.KEYCODE_MEDIA_FAST_FORWARD || code == KeyEvent.KEYCODE_MEDIA_REWIND)) {
            PlaybackService svc = PlaybackService.instance;
            if (svc == null) return super.dispatchKeyEvent(event);
            if (event.getAction() == KeyEvent.ACTION_DOWN) {
                if (web != null && trustedPage && pageReady) {
                    web.evaluateJavascript("if(window.__breezeTvUserActivity)window.__breezeTvUserActivity()", null);
                }
                if (code == KeyEvent.KEYCODE_MEDIA_FAST_FORWARD) {
                    svc.seekByDeltaMs(svc.isPodcastActive() ? 30_000L : 10_000L);
                } else if (code == KeyEvent.KEYCODE_MEDIA_REWIND) {
                    svc.seekByDeltaMs(svc.isPodcastActive() ? -15_000L : -10_000L);
                } else if (event.getRepeatCount() == 0) {
                    if (code == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE) svc.userCommand("toggle", new JSONObject());
                    else if (code == KeyEvent.KEYCODE_MEDIA_PLAY) svc.userCommand("resume", new JSONObject());
                    else if (code == KeyEvent.KEYCODE_MEDIA_PAUSE || code == KeyEvent.KEYCODE_MEDIA_STOP) svc.userCommand("pause", new JSONObject());
                    else if (code == KeyEvent.KEYCODE_MEDIA_NEXT) svc.userCommand("next", new JSONObject());
                    else if (code == KeyEvent.KEYCODE_MEDIA_PREVIOUS) svc.userCommand("previous", new JSONObject());
                }
            }
            return true;
        }
        if (televisionMode && televisionImeVisible) return super.dispatchKeyEvent(event);
        boolean selectKey = code == KeyEvent.KEYCODE_DPAD_CENTER || code == KeyEvent.KEYCODE_ENTER
                || code == KeyEvent.KEYCODE_NUMPAD_ENTER;
        boolean menuKey = code == KeyEvent.KEYCODE_MENU;
        boolean navigationKey = code == KeyEvent.KEYCODE_DPAD_UP || code == KeyEvent.KEYCODE_DPAD_DOWN
                || code == KeyEvent.KEYCODE_DPAD_LEFT || code == KeyEvent.KEYCODE_DPAD_RIGHT
                || selectKey || menuKey;
        if (televisionMode && intro != null && intro.isShowing() && (navigationKey || code == KeyEvent.KEYCODE_BACK)) {
            if (event.getAction() == KeyEvent.ACTION_DOWN) {
                tvIntroDismissConsumed = true;
                intro.dismiss();
            }
            return true;
        }
        if (televisionMode && tvIntroDismissConsumed && event.getAction() == KeyEvent.ACTION_UP) {
            tvIntroDismissConsumed = false;
            return true;
        }
        if (!televisionMode || !navigationKey || web == null || !trustedPage || !pageReady)
            return super.dispatchKeyEvent(event);
        // Dispatch each remote press once. Hold OK (450 ms) or Menu opens song/card options.
        if (menuKey) {
            if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                if (intro != null && intro.isShowing()) { intro.dismiss(); return true; }
                web.evaluateJavascript("typeof window.__breezeTvMenu==='function'?window.__breezeTvMenu():false", null);
            }
            return true;
        }
        if (selectKey) {
            if (event.getAction() == KeyEvent.ACTION_DOWN) {
                if (event.getRepeatCount() > 0) return true;
                if (intro != null && intro.isShowing()) { intro.dismiss(); return true; }
                cancelTvSelectLongPress();
                tvSelectDownEvent = new KeyEvent(event);
                tvSelectLongPressTask = () -> {
                    tvSelectLongPressTask = null;
                    tvSelectLongPressed = true;
                    if (web != null && !isDestroyed() && trustedPage && pageReady) {
                        web.evaluateJavascript("typeof window.__breezeTvMenu==='function'?window.__breezeTvMenu():false", null);
                    }
                };
                main.postDelayed(tvSelectLongPressTask, TV_SELECT_LONG_PRESS_MS);
            } else if (event.getAction() == KeyEvent.ACTION_UP) {
                if (tvSelectLongPressTask != null) {
                    main.removeCallbacks(tvSelectLongPressTask);
                    tvSelectLongPressTask = null;
                }
                KeyEvent down = tvSelectDownEvent;
                boolean wasLongPressed = tvSelectLongPressed;
                tvSelectDownEvent = null;
                tvSelectLongPressed = false;
                if (wasLongPressed) return true;
                if (down == null) return true;
                web.evaluateJavascript("typeof window.__breezeTvKey==='function'?window.__breezeTvKey(" + code + "):'native'", result -> {
                    if (web == null || isDestroyed() || !trustedPage) return;
                    if ("\"keyboard\"".equals(result)) {
                        showTelevisionEditor();
                    } else if (!"\"handled\"".equals(result)) {
                        web.dispatchKeyEvent(down);
                        web.dispatchKeyEvent(KeyEvent.changeAction(down, KeyEvent.ACTION_UP));
                    }
                });
            }
            return true;
        }
        if (event.getAction() == KeyEvent.ACTION_DOWN) {
            cancelTvSelectLongPress();
            if (intro != null && intro.isShowing()) { intro.dismiss(); return true; }
            KeyEvent down = new KeyEvent(event);
            web.evaluateJavascript("typeof window.__breezeTvKey==='function'?window.__breezeTvKey(" + code + "):'native'", result -> {
                if (web == null || isDestroyed() || !trustedPage) return;
                if ("\"keyboard\"".equals(result)) {
                    showTelevisionEditor();
                } else if (!"\"handled\"".equals(result)) {
                    web.dispatchKeyEvent(down);
                    web.dispatchKeyEvent(KeyEvent.changeAction(down, KeyEvent.ACTION_UP));
                }
            });
        }
        return true;
    }

    private void showTelevisionEditor() {
        if (televisionEditor != null && televisionEditor.isShowing()) return;
        web.evaluateJavascript("window.__breezeTvEditInfo?window.__breezeTvEditInfo():null", encoded -> {
            try {
                JSONObject info = new JSONObject(encoded);
                boolean search = info.optBoolean("search"), multiline = info.optBoolean("multiline");
                android.widget.EditText input = new android.widget.EditText(this) {
                    @Override public boolean onKeyPreIme(int code, KeyEvent event) {
                        if (code == KeyEvent.KEYCODE_BACK) {
                            if (event.getAction() == KeyEvent.ACTION_UP && televisionEditor != null) televisionEditor.dismiss();
                            return true;
                        }
                        return super.onKeyPreIme(code, event);
                    }
                };
                input.setSingleLine(!multiline);
                int inputType = info.optBoolean("number") ? android.text.InputType.TYPE_CLASS_NUMBER
                        : android.text.InputType.TYPE_CLASS_TEXT | (info.optBoolean("password")
                        ? android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD
                        : info.optBoolean("url") ? android.text.InputType.TYPE_TEXT_VARIATION_URI
                        : multiline ? android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE : 0);
                input.setInputType(inputType);
                input.setImeOptions(search ? android.view.inputmethod.EditorInfo.IME_ACTION_SEARCH : multiline ? android.view.inputmethod.EditorInfo.IME_FLAG_NO_ENTER_ACTION : android.view.inputmethod.EditorInfo.IME_ACTION_DONE);
                input.setText(info.optString("value"));input.setSelection(input.length());input.setTextSize(search ? 18 : 16);
                if (search) {
                    input.addTextChangedListener(new android.text.TextWatcher() {
                        @Override public void beforeTextChanged(CharSequence s, int start, int count, int after) { }
                        @Override public void onTextChanged(CharSequence s, int start, int before, int count) { }
                        @Override public void afterTextChanged(android.text.Editable s) {
                            if (web != null && trustedPage && !isDestroyed()) {
                                web.evaluateJavascript("if(window.__breezeTvLiveInput)window.__breezeTvLiveInput(" + JSONObject.quote(s.toString()) + ")", null);
                            }
                        }
                    });
                }
                float density = getResources().getDisplayMetrics().density;
                boolean dark = info.optBoolean("dark");
                input.setTextColor(dark ? android.graphics.Color.rgb(225,233,248) : android.graphics.Color.rgb(25,43,77));
                input.setBackgroundColor(android.graphics.Color.TRANSPARENT);
                int padding = (int)(12 * density);
                input.setPadding(padding, 0, padding, 0);
                float scale = web.getScale();int[] location = new int[2];web.getLocationOnScreen(location);
                int width = Math.max(150, (int)(info.optDouble("width",300)*scale));
                int height = Math.max((int)(44*density),(int)(info.optDouble("height",44)*scale));
                android.widget.PopupWindow editor = new android.widget.PopupWindow(input,width,height,true);
                android.graphics.drawable.GradientDrawable background = new android.graphics.drawable.GradientDrawable();
                background.setColor(dark ? android.graphics.Color.rgb(22,28,38) : android.graphics.Color.WHITE);background.setCornerRadius(search ? height/2f : 12f*density);
                editor.setBackgroundDrawable(background);editor.setOutsideTouchable(false);
                editor.setInputMethodMode(android.widget.PopupWindow.INPUT_METHOD_NEEDED);
                editor.setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE | android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING);
                televisionEditor = editor;
                web.evaluateJavascript("if(window.__breezeTvIme)window.__breezeTvIme(true)", null);
                editor.setOnDismissListener(() -> { televisionEditor = null;
                    web.evaluateJavascript("if(window.__breezeTvIme)window.__breezeTvIme(false)",null);
                });
                input.setOnEditorActionListener((view, action, event) -> {
                    if (!multiline && (action == android.view.inputmethod.EditorInfo.IME_ACTION_SEARCH
                            || action == android.view.inputmethod.EditorInfo.IME_ACTION_DONE
                            || event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER && event.getAction() == KeyEvent.ACTION_DOWN)) {
                        web.evaluateJavascript("if(window.__breezeTvCommit)window.__breezeTvCommit(" + JSONObject.quote(input.getText().toString()) + "," + search + ")",null);
                        editor.dismiss();return true;
                    }
                    return false;
                });
                editor.showAtLocation(web,android.view.Gravity.TOP|android.view.Gravity.LEFT,
                        location[0]+(int)(info.optDouble("x")*scale),location[1]+(int)(info.optDouble("y")*scale));
                input.requestFocus();input.postDelayed(() -> {
                    InputMethodManager keyboard = (InputMethodManager)getSystemService(INPUT_METHOD_SERVICE);
                    if (keyboard != null) keyboard.showSoftInput(input,InputMethodManager.SHOW_IMPLICIT);
                },150);
            } catch (Exception error) { android.util.Log.w("BreezeTV","Could not open text input",error); }
        });
    }

    @Override public void onBackPressed() {
        if (televisionMode && televisionImeVisible) {
            InputMethodManager keyboard = (InputMethodManager) getSystemService(INPUT_METHOD_SERVICE);
            if (keyboard != null) keyboard.hideSoftInputFromWindow(web.getWindowToken(), 0);
            return;
        }
        handleBack();
    }
    private void handleBack() {
        if (intro != null && intro.isShowing()) { intro.dismiss(); return; }
        if(backPending||isDestroyed())return;
        if(web==null||!trustedPage||!pageReady){handleRootBack();return;}
        backPending=true;final int sequence=++backSequence;
        main.postDelayed(()->finishBack(sequence,false),4000);
        try {
            web.evaluateJavascript("(function(){try{Promise.resolve(typeof window.__breezeBack==='function'?window.__breezeBack():false).then(function(handled){MeloNative.backResult("+sequence+",handled===true);},function(){MeloNative.backResult("+sequence+",false);});}catch(error){MeloNative.backResult("+sequence+",false);}})();",null);
        }catch(Exception unavailable){finishBack(sequence,false);}
    }
    private void finishBack(int sequence,boolean handled) {
        if(!backPending||sequence!=backSequence||isDestroyed())return;
        backPending=false;
        if(handled)rootBack.reset();else handleRootBack();
    }
    private void handleRootBack() {
        if(rootBack.press(SystemClock.elapsedRealtime()))moveTaskToBack(true);
        else Toast.makeText(this, BreezeLanguage.localized(this).getString(R.string.back_to_leave), Toast.LENGTH_SHORT).show();
    }

    private static int systemBarBackgroundForTheme(String theme) {
        if ("oled".equals(theme)) return Color.BLACK;
        if ("dark".equals(theme)) return Color.rgb(0x10, 0x1A, 0x27);
        return Color.rgb(0xF6, 0xF8, 0xFB);
    }

    private static String normalizeThemeName(String theme) {
        if ("oled".equals(theme)) return "oled";
        if ("dark".equals(theme)) return "dark";
        return "light";
    }

    @SuppressWarnings("deprecation")
    private void configureLegacySystemBars(int color) {
        getWindow().setStatusBarColor(color);
        getWindow().setNavigationBarColor(color);
    }

    @SuppressWarnings("deprecation")
    private void enableEdgeToEdgeBars() {
        if (Build.VERSION.SDK_INT >= 30) {
            getWindow().setDecorFitsSystemWindows(false);
        } else {
            getWindow().getDecorView().setSystemUiVisibility(
                    View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                            | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                            | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
        }
        if (Build.VERSION.SDK_INT >= 28) {
            WindowManager.LayoutParams lp = getWindow().getAttributes();
            lp.layoutInDisplayCutoutMode = Build.VERSION.SDK_INT >= 30
                    ? WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                    : WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
            getWindow().setAttributes(lp);
        }
        configureLegacySystemBars(Color.TRANSPARENT);
        if (Build.VERSION.SDK_INT >= 29) {
            getWindow().setStatusBarContrastEnforced(false);
            getWindow().setNavigationBarContrastEnforced(false);
        }
    }

    @SuppressWarnings("deprecation")
    private android.view.WindowInsets consumeLegacyInsets(android.view.WindowInsets insets) {
        return insets.consumeSystemWindowInsets();
    }

    private IntroStyle.Palette currentIntroPalette(SharedPreferences prefs) {
        String rawTheme = prefs.getString(PREF_THEME, televisionMode ? "dark" : "light");
        String theme = televisionMode
                ? ("oled".equals(rawTheme) ? "oled" : "dark")
                : normalizeThemeName(rawTheme);
        String accent = prefs.getString(PREF_ACCENT, "breeze");
        String accentRgb = prefs.getString(PREF_ACCENT_RGB, "");
        return IntroStyle.resolvePalette(theme, accent, accentRgb);
    }

    @SuppressWarnings("deprecation")
    private void applySystemTheme(String theme, boolean save) {
        if (isDestroyed()) return;
        String resolved = televisionMode
                ? ("oled".equals(theme) ? "oled" : "dark")
                : normalizeThemeName(theme);
        if (save) {
            SharedPreferences prefs = getSharedPreferences(UI_PREFS, MODE_PRIVATE);
            prefs.edit().putString(PREF_THEME, resolved).apply();
        }
        if (televisionMode) return;
        int bg = systemBarBackgroundForTheme(resolved);
        boolean lightIcons = "light".equals(resolved);
        getWindow().setBackgroundDrawable(new ColorDrawable(bg));
        if (rootFrame != null) rootFrame.setBackgroundColor(bg);
        if (web != null) web.setBackgroundColor(bg);
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController controller = getWindow().getInsetsController();
            if (controller != null) {
                int mask = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                        | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
                controller.setSystemBarsAppearance(lightIcons ? mask : 0, mask);
            }
        } else {
            View decor = getWindow().getDecorView();
            int flags = decor.getSystemUiVisibility();
            int lightFlags = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
                    | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
            decor.setSystemUiVisibility(lightIcons ? (flags | lightFlags) : (flags & ~lightFlags));
        }
    }

    private void updateSafeAreaDp(int topPx, int bottomPx) {
        float density = getResources().getDisplayMetrics().density;
        if (density <= 0f) density = 1f;
        safeTopDp = topPx / density;
        safeBottomDp = bottomPx / density;
        main.post(this::pushSafeAreaInsets);
    }

    private void pushSafeAreaInsets() {
        if (televisionMode || !pageReady || web == null || isDestroyed()) return;
        String topVal = String.format(java.util.Locale.US, "%.2fpx", safeTopDp);
        String bottomVal = String.format(java.util.Locale.US, "%.2fpx", safeBottomDp);
        String js = "(function(){var r=document.documentElement.style;"
                + "r.setProperty('--breeze-safe-top','" + topVal + "');"
                + "r.setProperty('--breeze-safe-bottom','" + bottomVal + "');})();";
        web.evaluateJavascript(js, null);
    }
}
