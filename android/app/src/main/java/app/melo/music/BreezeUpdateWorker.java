package app.melo.music;

import android.content.Context;
import android.os.SystemClock;
import androidx.annotation.NonNull;
import androidx.work.Data;
import androidx.work.Worker;
import androidx.work.WorkerParameters;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InterruptedIOException;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.util.Objects;
import java.util.function.LongConsumer;
import okhttp3.Call;
import okhttp3.Response;
import okhttp3.ResponseBody;

public final class BreezeUpdateWorker extends Worker {
    private volatile Call activeCall;
    private long lastProgress;

    public BreezeUpdateWorker(@NonNull Context context, @NonNull WorkerParameters parameters) {
        super(context, parameters);
    }

    @NonNull @Override public Result doWork() {
        Context context = getApplicationContext();
        BreezeUpdateFeed.Asset asset = BreezeUpdates.requested(context);
        if (asset == null || !asset.key().equals(getInputData().getString("assetKey"))) return Result.failure();
        try {
            download(context, asset, new BreezeUpdateFeed());
            return Result.success();
        } catch (BadApk error) {
            return fail(context, asset, "integrity");
        } catch (BreezeUpdateFeed.CheckException error) {
            return fail(context, asset, "downloadFailed");
        } catch (IOException error) {
            return isStopped() || getRunAttemptCount() < 2 ? Result.retry() : fail(context, asset, "downloadFailed");
        } finally {
            activeCall = null;
        }
    }

    private Result fail(Context context, BreezeUpdateFeed.Asset asset, String reason) {
        BreezeUpdates.recordFailure(context, asset, reason);
        return Result.failure(new Data.Builder().putString("reason", reason).build());
    }

    private void download(Context context, BreezeUpdateFeed.Asset asset, BreezeUpdateFeed feed) throws IOException {
        File target = BreezeUpdateFiles.finalApk(context, asset);
        if (BreezeUpdateFiles.hasExpectedBytes(target, asset) && BreezeUpdateFiles.matchesArchive(context, target, asset)) return;
        if (isStopped()) throw new InterruptedIOException("Update work stopped");
        File incoming = BreezeUpdateFiles.incoming(context);
        Files.createDirectories(incoming.toPath());
        Files.createDirectories(target.getParentFile().toPath());
        File temp = new File(incoming, asset.key() + ".part.apk");
        try {
            try (Response response = feed.download(asset, call -> {
                activeCall = call;
                if (isStopped()) call.cancel();
            })) {
                ResponseBody body = Objects.requireNonNull(response.body());
                if (body.contentLength() != -1 && body.contentLength() != asset.size()) throw new BadApk();
                try (InputStream in = body.byteStream()) {
                    reportProgress(0, asset.size());
                    writeVerifiedBytes(in, temp, asset, this::isStopped, bytes -> reportProgress(bytes, asset.size()));
                }
            }
            if (!BreezeUpdateFiles.matchesArchive(context, temp, asset)) throw new BadApk();
            Files.move(temp.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } finally {
            Files.deleteIfExists(temp.toPath());
        }
    }

    static void writeVerifiedBytes(InputStream in, File target, BreezeUpdateFeed.Asset asset,
                                   java.util.function.BooleanSupplier stopped, LongConsumer progress) throws IOException {
        MessageDigest digest = BreezeUpdateFiles.sha256();
        long bytes = 0;
        try (FileOutputStream out = new FileOutputStream(target)) {
            byte[] buffer = new byte[64 * 1024];
            for (int count; (count = in.read(buffer)) != -1;) {
                if (stopped.getAsBoolean()) throw new InterruptedIOException("Update work stopped");
                bytes += count;
                if (bytes > asset.size()) throw new BadApk();
                digest.update(buffer, 0, count);
                out.write(buffer, 0, count);
                progress.accept(bytes);
            }
            if (bytes != asset.size() || !asset.sha256().equals(BreezeUpdateFiles.hex(digest.digest()))) throw new BadApk();
            out.getFD().sync();
        }
    }

    private void reportProgress(long bytes, long total) {
        long now = SystemClock.elapsedRealtime();
        if (bytes != 0 && bytes != total && now - lastProgress < 500) return;
        lastProgress = now;
        setProgressAsync(new Data.Builder().putLong("bytes", bytes).build());
    }

    @Override public void onStopped() {
        Call call = activeCall;
        if (call != null) call.cancel();
    }

    static final class BadApk extends IOException {}
}
