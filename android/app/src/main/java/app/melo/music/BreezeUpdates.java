package app.melo.music;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import androidx.core.content.FileProvider;
import androidx.lifecycle.LiveData;
import androidx.lifecycle.Observer;
import androidx.work.BackoffPolicy;
import androidx.work.Constraints;
import androidx.work.Data;
import androidx.work.ExistingWorkPolicy;
import androidx.work.NetworkType;
import androidx.work.OneTimeWorkRequest;
import androidx.work.WorkInfo;
import androidx.work.WorkManager;
import java.io.File;
import java.io.IOException;
import java.util.List;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;
import org.json.JSONException;
import org.json.JSONObject;

final class BreezeUpdates {
    static final int SETTINGS_REQUEST = 28;
    private static final long CHECK_INTERVAL = TimeUnit.DAYS.toMillis(1);
    private static final long CHECK_BACKOFF = TimeUnit.MINUTES.toMillis(15);
    private static final long SETTINGS_TIMEOUT = TimeUnit.MINUTES.toMillis(15);
    private static final String TAG = "breeze-android-update";
    private static final String PREFS = "breeze-android-updates";
    private static final String IN_APP = "inApp";
    private static final String REQUESTED = "requested";
    private static final String OFFER = "offer";
    private static final String FAILURE = "failure";
    private static final String PENDING_KEY = "pendingInstallKey";
    private static final String PENDING_TIME = "pendingInstallTime";
    private static final String AUTO_INSTALL_KEY = "autoInstallKey";

    private enum InstallReason { USER, SETTINGS_RETURN, DOWNLOAD_COMPLETE }

    private final Activity activity;
    private final SharedPreferences prefs;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private final Consumer<JSONObject> changed;
    private final BooleanSupplier promptReady;
    private LiveData<List<WorkInfo>> work;
    private final Observer<List<WorkInfo>> workObserver = this::workChanged;
    private List<WorkInfo> knownWork;
    private boolean resumed, checking, settingsOpen, installerOpen, verifying, destroyed;
    private int installerReturns;
    private String submitting = "";
    private String checkStatus = "idle";
    private String installStatus = "";

    BreezeUpdates(Activity activity, Consumer<JSONObject> changed, BooleanSupplier promptReady) {
        this.activity = activity;
        this.changed = changed;
        this.promptReady = promptReady;
        prefs = prefs(activity);
    }

    void resume() {
        resumed = true;
        if (installerOpen) {
            installerOpen = false;
            installerReturns++;
        }
        if (work == null) {
            clearInstalledAsset();
            work = WorkManager.getInstance(activity).getWorkInfosByTagLiveData(TAG);
            work.observeForever(workObserver);
            io.execute(() -> cleanInstalledUpdates(activity.getApplicationContext()));
        }
        finishSettingsHandoff();
        maybeInstallDownloaded();
        if (IN_APP.equals(mode()) && permitted()) check(false);
        publish();
    }

    void pause() { resumed = false; }

    void destroy() {
        destroyed = true;
        if (work != null) work.removeObserver(workObserver);
        io.shutdownNow();
    }

    void settingsReturned() {
        settingsOpen = false;
        if (resumed) finishSettingsHandoff();
        maybeInstallDownloaded();
        if (resumed && IN_APP.equals(mode()) && permitted()) check(false);
        publish();
    }

    JSONObject handle(String action, String key) {
        switch (action) {
            case "status": break;
            case "check": check(true); break;
            case "manual":
                prefs.edit().putString("mode", "manual").remove(PENDING_KEY).remove(PENDING_TIME)
                        .remove(AUTO_INSTALL_KEY).apply();
                installStatus = "";
                break;
            case "settings":
                if (resumed) {
                    prefs.edit().putString("mode", IN_APP).apply();
                    if (openSettings()) installStatus = "";
                }
                break;
            case "download": download(key); break;
            case "install": install(key); break;
            default: throw new IllegalArgumentException("Unknown update action.");
        }
        publish();
        return snapshot();
    }

    private void check(boolean forced) {
        long now = System.currentTimeMillis();
        if (checking || (!forced && (recent(now, prefs.getLong("lastSuccess", 0), CHECK_INTERVAL)
                || recent(now, prefs.getLong("lastAttempt", 0), CHECK_BACKOFF)))) return;
        checking = true;
        checkStatus = "checking";
        prefs.edit().putLong("lastAttempt", now).apply();
        publish();
        io.execute(() -> {
            String status;
            try {
                BreezeUpdateFeed.Asset latest = new BreezeUpdateFeed().check(BuildConfig.VERSION_CODE);
                SharedPreferences.Editor editor = prefs.edit().putLong("lastSuccess", System.currentTimeMillis());
                if (latest == null) editor.remove(OFFER); else editor.putString(OFFER, latest.json().toString());
                editor.apply();
                status = latest == null ? "current" : "available";
            } catch (BreezeUpdateFeed.CheckException error) {
                status = error.status;
            } catch (JSONException error) {
                status = "invalid";
            } catch (IOException error) {
                status = "offline";
            }
            String result = status;
            ui.post(() -> {
                checking = false;
                checkStatus = result;
                publish();
            });
        });
    }

    private void download(String key) {
        BreezeUpdateFeed.Asset asset = displayed();
        if (!IN_APP.equals(mode()) || asset == null || !asset.key().equals(key)
                || isReady(asset) || isActive(asset)) return;
        if (!prefs.edit().remove(FAILURE).putString(REQUESTED, asset.json().toString())
                .putString(AUTO_INSTALL_KEY, asset.key()).commit()) {
            installStatus = "downloadFailed";
            return;
        }
        installStatus = "";
        enqueue(asset);
    }

    private void enqueue(BreezeUpdateFeed.Asset asset) {
        if (isReady(asset) || isActive(asset)) return;
        submitting = asset.key();
        OneTimeWorkRequest request = new OneTimeWorkRequest.Builder(BreezeUpdateWorker.class)
                .setInputData(new Data.Builder().putString("assetKey", asset.key()).build())
                .addTag(TAG).addTag(asset.workName())
                .setConstraints(new Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
                .keepResultsForAtLeast(1, TimeUnit.DAYS).build();
        var result = WorkManager.getInstance(activity).enqueueUniqueWork(asset.workName(), ExistingWorkPolicy.KEEP, request)
                .getResult();
        result.addListener(() -> {
            if (destroyed) return;
            try {
                result.get();
                // The observer normally clears this. It can already show a finished request after a crash or fast download.
                if (findWork(asset) != null && !findWork(asset).getState().isFinished()) submitting = "";
            } catch (InterruptedException error) {
                Thread.currentThread().interrupt();
                submitting = "";
                recordFailure(activity, asset, "downloadFailed");
            } catch (ExecutionException error) {
                submitting = "";
                recordFailure(activity, asset, "downloadFailed");
            }
            publish();
        }, ui::post);
    }

    private void workChanged(List<WorkInfo> infos) {
        boolean recovered = knownWork == null;
        knownWork = infos == null ? List.of() : infos;
        BreezeUpdateFeed.Asset asset = requested(activity);
        if (asset != null) {
            WorkInfo info = findWork(asset);
            if (info != null && (isReady(asset) || !info.getState().isFinished() || !failure(asset).isEmpty()
                    || info.getState() == WorkInfo.State.FAILED || info.getState() == WorkInfo.State.CANCELLED)) {
                submitting = "";
            }
            // A process can die between committing a tap and WorkManager persisting its request.
            if (recovered && info == null && failure(asset).isEmpty()) enqueue(asset);
        }
        maybeInstallDownloaded();
        publish();
    }

    private WorkInfo findWork(BreezeUpdateFeed.Asset asset) {
        if (knownWork == null) return null;
        WorkInfo finished = null;
        for (WorkInfo info : knownWork) {
            if (!info.getTags().contains(asset.workName())) continue;
            if (!info.getState().isFinished()) return info;
            if (finished == null || info.getState() == WorkInfo.State.FAILED) finished = info;
        }
        return finished;
    }

    private boolean isActive(BreezeUpdateFeed.Asset asset) {
        if (asset.key().equals(submitting)) return true;
        WorkInfo info = findWork(asset);
        return info != null && !info.getState().isFinished();
    }

    private boolean isReady(BreezeUpdateFeed.Asset asset) {
        File apk = BreezeUpdateFiles.finalApk(activity, asset);
        return apk.isFile() && apk.length() == asset.size();
    }

    private BreezeUpdateFeed.Asset displayed() {
        BreezeUpdateFeed.Asset accepted = requested(activity);
        BreezeUpdateFeed.Asset latest = readAsset(prefs, OFFER);
        if (accepted != null && (isReady(accepted) || isActive(accepted)
                || latest == null || accepted.versionCode() >= latest.versionCode())) return accepted;
        return latest;
    }

    private JSONObject snapshot() {
        BreezeUpdateFeed.Asset asset = displayed();
        String status = "idle";
        long bytes = 0, total = 0;
        if (asset != null) {
            WorkInfo info = findWork(asset);
            if (isReady(asset)) status = "ready";
            else if (!failure(asset).isEmpty()) status = failure(asset);
            else if (isActive(asset)) status = "downloading";
            else if (info != null && info.getState() == WorkInfo.State.FAILED) status = "downloadFailed";
            else status = "available";
            if ("downloading".equals(status)) {
                total = asset.size();
                if (info != null && info.getState() == WorkInfo.State.RUNNING) {
                    bytes = Math.min(total, Math.max(0, info.getProgress().getLong("bytes", 0)));
                }
            }
        }
        return PlaybackService.object("type", "androidUpdates", "mode", mode(), "permission", permitted(),
                "promptReady", resumed && promptReady.getAsBoolean(),
                "check", checkStatus, "status", status, "install", installStatus, "verifying", verifying,
                "installerReturns", installerReturns, "installerOpen", installerOpen,
                "downloadBytes", bytes, "downloadTotal", total,
                "installedCode", BuildConfig.VERSION_CODE, "installedVersion", BuildConfig.VERSION_NAME,
                "versionCode", asset == null ? 0 : asset.versionCode(),
                "key", asset == null ? "" : asset.key(), "version", asset == null ? "" : asset.versionName());
    }

    void publish() {
        if (!destroyed) changed.accept(snapshot());
    }

    private void install(String key) {
        BreezeUpdateFeed.Asset asset = displayed();
        if (!resumed || settingsOpen || installerOpen || verifying || !IN_APP.equals(mode())
                || asset == null || !asset.key().equals(key) || !isReady(asset)) return;
        installStatus = "";
        verifyForInstall(asset, InstallReason.USER);
    }

    private void maybeInstallDownloaded() {
        if (!resumed || destroyed || settingsOpen || installerOpen || verifying || !IN_APP.equals(mode()) || !permitted()) return;
        BreezeUpdateFeed.Asset asset = requested(activity);
        if (asset != null && asset.key().equals(prefs.getString(AUTO_INSTALL_KEY, "")) && isReady(asset)) {
            installStatus = "";
            verifyForInstall(asset, InstallReason.DOWNLOAD_COMPLETE);
        }
    }

    private void verifyForInstall(BreezeUpdateFeed.Asset asset, InstallReason reason) {
        verifying = true;
        publish();
        io.execute(() -> {
            File apk = BreezeUpdateFiles.finalApk(activity, asset);
            boolean valid;
            try {
                valid = BreezeUpdateFiles.hasExpectedBytes(apk, asset) && BreezeUpdateFiles.matchesArchive(activity, apk, asset);
            } catch (IOException unreadable) {
                valid = false;
            }
            if (!valid && apk.exists()) apk.delete();
            boolean success = valid;
            ui.post(() -> {
                verifying = false;
                if (destroyed) return;
                if (!success) {
                    consumeInstallRequests();
                    recordFailure(activity, asset, "integrity");
                } else if (resumed && IN_APP.equals(mode())) {
                    if (permitted()) {
                        if (consumeInstallRequests()) startInstaller(apk);
                        else installStatus = "installerUnavailable";
                    } else if (reason == InstallReason.USER) {
                        if (prefs.edit().putString(PENDING_KEY, asset.key())
                                .putLong(PENDING_TIME, System.currentTimeMillis()).commit()) {
                            if (!openSettings()) consumeInstallRequests();
                        } else installStatus = "installerUnavailable";
                    } else if (reason == InstallReason.SETTINGS_RETURN) clearHandoff();
                }
                publish();
            });
        });
    }

    private void finishSettingsHandoff() {
        String key = prefs.getString(PENDING_KEY, "");
        if (settingsOpen || verifying || key.isEmpty()) return;
        BreezeUpdateFeed.Asset asset = requested(activity);
        if (asset == null || !asset.key().equals(key) || !IN_APP.equals(mode()) || !permitted()
                || !recent(System.currentTimeMillis(), prefs.getLong(PENDING_TIME, 0), SETTINGS_TIMEOUT)) {
            clearHandoff();
            return;
        }
        verifyForInstall(asset, InstallReason.SETTINGS_RETURN);
    }

    private boolean openSettings() {
        if (settingsOpen) return true;
        Intent intent = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.fromParts("package", activity.getPackageName(), null));
        try {
            settingsOpen = true;
            activity.startActivityForResult(intent, SETTINGS_REQUEST);
            return true;
        } catch (ActivityNotFoundException | SecurityException unsupported) {
            settingsOpen = false;
            installStatus = "settingsUnavailable";
            return false;
        }
    }

    private void startInstaller(File apk) {
        if (!resumed || !permitted()) return;
        try {
            Uri uri = FileProvider.getUriForFile(activity, activity.getPackageName() + ".updates", apk);
            Intent intent = new Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            activity.startActivity(intent);
            installerOpen = true;
        } catch (ActivityNotFoundException | SecurityException | IllegalArgumentException unsupported) {
            installStatus = "installerUnavailable";
        }
    }

    private boolean clearHandoff() {
        return prefs.edit().remove(PENDING_KEY).remove(PENDING_TIME).commit();
    }

    private boolean consumeInstallRequests() {
        return prefs.edit().remove(PENDING_KEY).remove(PENDING_TIME).remove(AUTO_INSTALL_KEY).commit();
    }

    private boolean permitted() { return activity.getPackageManager().canRequestPackageInstalls(); }
    private String mode() { return prefs.getString("mode", "unasked"); }

    static boolean recent(long now, long previous, long interval) {
        return previous > 0 && now >= previous && now - previous < interval;
    }

    private String failure(BreezeUpdateFeed.Asset asset) {
        String stored = prefs.getString(FAILURE, "");
        String prefix = asset.key() + ":";
        return stored.startsWith(prefix) ? stored.substring(prefix.length()) : "";
    }

    static void recordFailure(Context context, BreezeUpdateFeed.Asset asset, String reason) {
        prefs(context).edit().putString(FAILURE, asset.key() + ":" + reason).commit();
    }

    static BreezeUpdateFeed.Asset requested(Context context) { return readAsset(prefs(context), REQUESTED); }

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    private static BreezeUpdateFeed.Asset readAsset(SharedPreferences prefs, String key) {
        BreezeUpdateFeed.Asset asset = readSavedAsset(prefs, key);
        return asset != null && asset.versionCode() > BuildConfig.VERSION_CODE ? asset : null;
    }

    private static BreezeUpdateFeed.Asset readSavedAsset(SharedPreferences prefs, String key) {
        try {
            return BreezeUpdateFeed.Asset.parse(new JSONObject(prefs.getString(key, "")));
        } catch (JSONException error) {
            return null;
        }
    }

    private void clearInstalledAsset() {
        BreezeUpdateFeed.Asset request = readSavedAsset(prefs, REQUESTED);
        BreezeUpdateFeed.Asset offer = readSavedAsset(prefs, OFFER);
        SharedPreferences.Editor editor = prefs.edit();
        if (offer != null && offer.versionCode() <= BuildConfig.VERSION_CODE) editor.remove(OFFER);
        if (request != null && request.versionCode() <= BuildConfig.VERSION_CODE) {
            editor.remove(REQUESTED).remove(FAILURE).remove(PENDING_KEY).remove(PENDING_TIME).remove(AUTO_INSTALL_KEY);
            if (request.versionCode() == BuildConfig.VERSION_CODE) checkStatus = "installed";
        }
        editor.apply();
    }

    private static void cleanInstalledUpdates(Context context) {
        for (String path : new String[] {"updates/incoming", "updates/verified"}) {
            File[] files = new File(context.getFilesDir(), path).listFiles();
            if (files == null) continue;
            for (File file : files) {
                if (!file.getName().matches("[1-9][0-9]{0,9}-[a-f0-9]{64}(\\.part)?\\.apk")) continue;
                long code = Long.parseLong(file.getName().substring(0, file.getName().indexOf('-')));
                if (code <= BuildConfig.VERSION_CODE) file.delete();
            }
        }
    }
}
