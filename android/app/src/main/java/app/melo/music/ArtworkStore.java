package app.melo.music;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.os.Bundle;
import android.util.LruCache;
import androidx.annotation.Nullable;
import androidx.media3.common.MediaMetadata;
import androidx.media3.common.util.BitmapLoader;
import com.google.common.util.concurrent.ListenableFuture;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.Callable;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.json.JSONObject;

/** High-resolution artwork URL upgrades and persistent offline artwork storage. */
public final class ArtworkStore {
    static final String EXTRA_TRACK_ID = "breeze.trackId";
    static final String EXTRA_THUMBNAIL = "breeze.thumbnail";
    private static final int MAX_DIMENSION = 1200;
    private static final int MAX_DOWNLOAD_BYTES = 6 * 1024 * 1024;
    private static final int MAX_CACHE_FILES = 120;
    private static final long MAX_CACHE_BYTES = 48L * 1024 * 1024;
    private static final Pattern GOOGLE_WH = Pattern.compile("=w(\\d+)(?:-h(\\d+))?(?=-|$)");
    private static final Pattern GOOGLE_S = Pattern.compile("=s(\\d+)(?=-|$)");
    private static final Pattern YT_VIDEO_PATH = Pattern.compile("^/vi(?:_webp)?/[\\w-]{11}/[^/]+$");

    private static final OkHttpClient http = new OkHttpClient.Builder()
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .build();
    private static final ExecutorService IO = Executors.newFixedThreadPool(2);
    private static final LruCache<String, Bitmap> MEMORY = new LruCache<String, Bitmap>(16 * 1024 * 1024) {
        @Override protected int sizeOf(String key, Bitmap value) {
            return Math.max(1, value.getAllocationByteCount());
        }
    };
    private static final LruCache<String, int[]> TINT_CACHE = new LruCache<>(120);

    private ArtworkStore() { }

    /** Expands known YouTube / YouTube Music artwork URLs up to maxSize while preserving fallbacks. */
    public static List<String> candidates(@Nullable String rawThumbnail, int maxSize) {
        if (rawThumbnail == null) return java.util.Collections.emptyList();
        String original = rawThumbnail.trim();
        if (original.isEmpty() || original.length() > 4000) return java.util.Collections.emptyList();
        Uri parsed;
        try {
            parsed = Uri.parse(original);
        } catch (Exception invalid) {
            return java.util.Collections.emptyList();
        }
        String scheme = parsed.getScheme();
        String host = parsed.getHost();
        if (!"https".equalsIgnoreCase(scheme) || host == null || parsed.getUserInfo() != null) {
            return java.util.Collections.emptyList();
        }
        String lowerHost = host.toLowerCase(Locale.ROOT);
        String path = parsed.getEncodedPath() == null ? "" : parsed.getEncodedPath();
        Set<String> list = new LinkedHashSet<>();

        if (lowerHost.equals("lh3.googleusercontent.com")
                || lowerHost.equals("lh3.ggpht.com")
                || lowerHost.equals("yt3.googleusercontent.com")
                || lowerHost.equals("yt3.ggpht.com")) {
            String upgraded = replaceGoogleSize(path, maxSize);
            if (!upgraded.equals(path)) {
                list.add(parsed.buildUpon().encodedPath(upgraded).build().toString());
            }
        } else if ((lowerHost.equals("i.ytimg.com") || lowerHost.equals("img.youtube.com"))
                && YT_VIDEO_PATH.matcher(path).matches()) {
            String ext = path.toLowerCase(Locale.ROOT).endsWith(".webp") ? ".webp" : ".jpg";
            for (String variant : new String[] { "maxresdefault", "sddefault", "hqdefault" }) {
                String nextPath = path.replaceFirst("/[^/]+$", "/" + variant + ext);
                list.add(parsed.buildUpon().encodedPath(nextPath).build().toString());
            }
        }
        list.add(original);
        return new ArrayList<>(list);
    }

    private static String replaceGoogleSize(String path, int maxSize) {
        Matcher wh = GOOGLE_WH.matcher(path);
        StringBuffer out = new StringBuffer();
        boolean changed = false;
        while (wh.find()) {
            int w = safeParseInt(wh.group(1), 0);
            int h = wh.group(2) != null ? safeParseInt(wh.group(2), w) : w;
            if (Math.min(w, h) < maxSize) {
                wh.appendReplacement(out, Matcher.quoteReplacement("=w" + maxSize + "-h" + maxSize));
                changed = true;
            } else {
                wh.appendReplacement(out, Matcher.quoteReplacement(wh.group(0)));
            }
        }
        wh.appendTail(out);
        String intermediate = changed ? out.toString() : path;
        Matcher s = GOOGLE_S.matcher(intermediate);
        StringBuffer finalOut = new StringBuffer();
        boolean sChanged = false;
        while (s.find()) {
            int w = safeParseInt(s.group(1), 0);
            if (w < maxSize) {
                s.appendReplacement(finalOut, Matcher.quoteReplacement("=s" + maxSize));
                sChanged = true;
            } else {
                s.appendReplacement(finalOut, Matcher.quoteReplacement(s.group(0)));
            }
        }
        s.appendTail(finalOut);
        return sChanged ? finalOut.toString() : intermediate;
    }

    private static int safeParseInt(String text, int fallback) {
        try { return Integer.parseInt(text); } catch (Exception ignored) { return fallback; }
    }

    static boolean isYoutubePlaceholder(String url, int width) {
        if (width >= 200 || url == null) return false;
        String path = Uri.parse(url).getPath();
        if (path == null) return false;
        return path.endsWith("/maxresdefault.jpg") || path.endsWith("/maxresdefault.webp")
                || path.endsWith("/sddefault.jpg") || path.endsWith("/sddefault.webp");
    }

    private static File cacheDir(Context context) {
        File dir = new File(context.getFilesDir(), "artwork-cache");
        if (!dir.exists()) dir.mkdirs();
        return dir;
    }

    private static String keyFor(@Nullable String idOrUrl) {
        if (idOrUrl == null || idOrUrl.trim().isEmpty()) return "";
        return MediaTracks.hash(idOrUrl.trim()).substring(0, 32);
    }

    static File savedFile(Context context, String trackId) {
        return new File(cacheDir(context), "saved-" + keyFor(trackId) + ".jpg");
    }

    static File tempCacheFile(Context context, String trackId) {
        return new File(cacheDir(context), "cache-" + keyFor(trackId) + ".jpg");
    }

    @Nullable public static File cachedFile(Context context, @Nullable String trackId) {
        if (context == null || trackId == null || trackId.trim().isEmpty()) return null;
        File saved = savedFile(context, trackId);
        if (saved.isFile() && saved.length() > 0) return saved;
        File cached = tempCacheFile(context, trackId);
        if (cached.isFile() && cached.length() > 0) return cached;
        return null;
    }

    public static synchronized void promoteSaved(Context context, @Nullable String trackId) {
        if (context == null || trackId == null || trackId.trim().isEmpty()) return;
        File saved = savedFile(context, trackId);
        if (saved.isFile() && saved.length() > 0) return;
        File cached = tempCacheFile(context, trackId);
        if (!cached.isFile() || cached.length() == 0) return;
        if (!cached.renameTo(saved)) {
            copyBytes(cached, saved);
            cached.delete();
        }
    }

    public static synchronized void unpin(Context context, @Nullable String trackId) {
        if (context == null || trackId == null || trackId.trim().isEmpty()) return;
        File saved = savedFile(context, trackId);
        if (saved.isFile()) saved.delete();
    }

    private static synchronized void writeCacheFile(Context context, String cacheKey, byte[] jpegBytes, boolean pinned) {
        if (cacheKey.isEmpty() || jpegBytes == null || jpegBytes.length == 0) return;
        File target = pinned ? savedFile(context, cacheKey) : tempCacheFile(context, cacheKey);
        File tmp = new File(cacheDir(context), target.getName() + ".tmp");
        try (FileOutputStream out = new FileOutputStream(tmp)) {
            out.write(jpegBytes);
            out.getFD().sync();
        } catch (IOException ignored) {
            tmp.delete();
            return;
        }
        if ((target.exists() && !target.delete()) || !tmp.renameTo(target)) {
            copyBytes(tmp, target);
            tmp.delete();
        }
        if (pinned) {
            File oldCache = tempCacheFile(context, cacheKey);
            if (oldCache.isFile()) oldCache.delete();
        } else {
            pruneCache(context);
        }
    }

    private static void copyBytes(File from, File to) {
        try (FileInputStream in = new FileInputStream(from); FileOutputStream out = new FileOutputStream(to)) {
            byte[] buf = new byte[16384];
            int n;
            while ((n = in.read(buf)) != -1) out.write(buf, 0, n);
            out.getFD().sync();
        } catch (IOException ignored) { }
    }

    private static void pruneCache(Context context) {
        File[] files = cacheDir(context).listFiles((dir, name) -> name.startsWith("cache-") && name.endsWith(".jpg"));
        if (files == null || files.length == 0) return;
        long total = 0;
        for (File f : files) total += f.length();
        if (files.length <= MAX_CACHE_FILES && total <= MAX_CACHE_BYTES) return;
        Arrays.sort(files, Comparator.comparingLong(File::lastModified));
        int remaining = files.length;
        for (File f : files) {
            if (remaining <= MAX_CACHE_FILES && total <= MAX_CACHE_BYTES) break;
            long len = f.length();
            if (f.delete()) {
                remaining--;
                total -= len;
            }
        }
    }

    @Nullable public static Bitmap decodeBounded(byte[] bytes, @Nullable String sourceUrl, int maxDimension) {
        if (bytes == null || bytes.length == 0) return null;
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(bytes, 0, bytes.length, bounds);
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null;
        if (isYoutubePlaceholder(sourceUrl, bounds.outWidth)) return null;
        int sample = 1;
        int longest = Math.max(bounds.outWidth, bounds.outHeight);
        while (longest / sample > maxDimension * 2) sample *= 2;
        BitmapFactory.Options opts = new BitmapFactory.Options();
        opts.inSampleSize = sample;
        Bitmap decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.length, opts);
        if (decoded == null) return null;
        int w = decoded.getWidth(), h = decoded.getHeight();
        int max = Math.max(w, h);
        if (max > maxDimension) {
            float ratio = maxDimension / (float) max;
            int targetW = Math.max(1, Math.round(w * ratio));
            int targetH = Math.max(1, Math.round(h * ratio));
            Bitmap scaled = Bitmap.createScaledBitmap(decoded, targetW, targetH, true);
            if (scaled != decoded) decoded.recycle();
            decoded = scaled;
        }
        return decoded;
    }

    @Nullable private static byte[] fetchBytes(String url) {
        Request request = new Request.Builder()
                .url(url)
                .header("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36")
                .build();
        try (Response response = http.newCall(request).execute()) {
            if (!response.isSuccessful() || !response.request().url().isHttps()) return null;
            ResponseBody body = response.body();
            if (body == null) return null;
            String mime = response.header("Content-Type", "").toLowerCase(Locale.ROOT);
            if (!mime.isEmpty() && !mime.startsWith("image/")) return null;
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            try (InputStream in = body.byteStream()) {
                byte[] buf = new byte[16384];
                int n;
                while ((n = in.read(buf)) != -1) {
                    if (out.size() + n > MAX_DOWNLOAD_BYTES) return null;
                    out.write(buf, 0, n);
                }
            }
            return out.toByteArray();
        } catch (Exception ignored) {
            return null;
        }
    }

    @Nullable public static Bitmap load(Context context, @Nullable String trackId, @Nullable String rawThumbnail,
            boolean allowNetwork, boolean pinned) {
        if (context == null) return null;
        String cacheKey = (trackId != null && !trackId.trim().isEmpty()) ? trackId.trim() : (rawThumbnail == null ? "" : rawThumbnail.trim());
        if (cacheKey.isEmpty()) return null;
        String memKey = cacheKey + "|" + (rawThumbnail == null ? "" : rawThumbnail.trim());
        Bitmap cachedMem = MEMORY.get(memKey);
        if (cachedMem != null && !cachedMem.isRecycled()) return cachedMem;

        File disk = cachedFile(context, cacheKey);
        if (disk != null) {
            try (FileInputStream in = new FileInputStream(disk)) {
                byte[] diskBytes = readAll(in, MAX_DOWNLOAD_BYTES);
                Bitmap bmp = decodeBounded(diskBytes, null, MAX_DIMENSION);
                if (bmp != null) {
                    if (pinned) promoteSaved(context, cacheKey);
                    MEMORY.put(memKey, bmp);
                    return bmp;
                }
            } catch (Exception ignored) { }
        }

        if (!allowNetwork || rawThumbnail == null || rawThumbnail.trim().isEmpty()) return null;
        for (String url : candidates(rawThumbnail, MAX_DIMENSION)) {
            byte[] raw = fetchBytes(url);
            Bitmap bmp = decodeBounded(raw, url, MAX_DIMENSION);
            if (bmp == null) continue;
            ByteArrayOutputStream jpeg = new ByteArrayOutputStream();
            bmp.compress(Bitmap.CompressFormat.JPEG, 92, jpeg);
            writeCacheFile(context, cacheKey, jpeg.toByteArray(), pinned);
            MEMORY.put(memKey, bmp);
            return bmp;
        }
        return null;
    }

    public static void prefetch(Context context, @Nullable JSONObject track, boolean pinned) {
        if (context == null || track == null) return;
        load(context.getApplicationContext(), track.optString("id"), track.optString("thumbnail"), true, pinned);
    }

    public static void prefetchAsync(Context context, @Nullable JSONObject track, boolean pinned) {
        if (context == null || track == null) return;
        Context app = context.getApplicationContext();
        JSONObject copy = NativeQueue.copy(track);
        IO.execute(() -> prefetch(app, copy, pinned));
    }

    public static void loadAsync(Context context, @Nullable String trackId, @Nullable String rawThumbnail,
            Consumer<Bitmap> callback) {
        if (context == null || callback == null) return;
        Context app = context.getApplicationContext();
        IO.execute(() -> callback.accept(load(app, trackId, rawThumbnail, true, false)));
    }

    /** Extracts a subtle dominant RGB tint from an ARGB pixel buffer for Now Playing ambiance. */
    @Nullable public static int[] sampleAmbientRgbFromPixels(@Nullable int[] pixels, int width, int height) {
        if (pixels == null || width <= 0 || height <= 0 || pixels.length < width * height) return null;
        int stepX = Math.max(1, width / 16);
        int stepY = Math.max(1, height / 16);
        double vibR = 0, vibG = 0, vibB = 0, vibW = 0;
        double allR = 0, allG = 0, allB = 0, allW = 0;
        for (int y = 0; y < height; y += stepY) {
            int rowOffset = y * width;
            for (int x = 0; x < width; x += stepX) {
                int px = pixels[rowOffset + x];
                int a = (px >>> 24) & 0xff;
                if (a < 128) continue;
                int r = (px >>> 16) & 0xff;
                int g = (px >>> 8) & 0xff;
                int b = px & 0xff;
                int max = Math.max(r, Math.max(g, b));
                int min = Math.min(r, Math.min(g, b));
                double luma = 0.299 * r + 0.587 * g + 0.114 * b;
                double sat = max == 0 ? 0.0 : (double) (max - min) / max;
                allR += r; allG += g; allB += b; allW += 1.0;
                if (luma >= 24.0 && luma <= 232.0 && sat >= 0.18) {
                    double midWeight = Math.max(0.15, 1.0 - Math.abs(luma / 255.0 - 0.5));
                    double w = sat * sat * midWeight + 0.05;
                    vibR += r * w; vibG += g * w; vibB += b * w; vibW += w;
                }
            }
        }
        if (vibW > 0) {
            return new int[] {
                    clampByte(vibR / vibW),
                    clampByte(vibG / vibW),
                    clampByte(vibB / vibW)
            };
        }
        if (allW > 0) {
            return new int[] {
                    clampByte(allR / allW),
                    clampByte(allG / allW),
                    clampByte(allB / allW)
            };
        }
        return null;
    }

    private static int clampByte(double value) {
        return Math.max(0, Math.min(255, (int) Math.round(value)));
    }

    @Nullable public static int[] sampleAmbientRgb(@Nullable Bitmap bitmap) {
        if (bitmap == null || bitmap.isRecycled() || bitmap.getWidth() <= 0 || bitmap.getHeight() <= 0) return null;
        Bitmap small = bitmap;
        boolean created = false;
        if (bitmap.getWidth() > 32 || bitmap.getHeight() > 32) {
            small = Bitmap.createScaledBitmap(bitmap, 24, 24, true);
            created = small != bitmap;
        }
        int w = small.getWidth();
        int h = small.getHeight();
        int[] pixels = new int[w * h];
        small.getPixels(pixels, 0, w, 0, 0, w, h);
        if (created) small.recycle();
        return sampleAmbientRgbFromPixels(pixels, w, h);
    }

    @Nullable public static int[] loadAmbientRgb(Context context, @Nullable String trackId, @Nullable String rawThumbnail) {
        if (context == null) return null;
        String key = ((trackId == null ? "" : trackId.trim()) + "|" + (rawThumbnail == null ? "" : rawThumbnail.trim()));
        if (key.equals("|")) return null;
        int[] cached = TINT_CACHE.get(key);
        if (cached != null) return cached;
        Bitmap bmp = load(context, trackId, rawThumbnail, true, false);
        int[] rgb = sampleAmbientRgb(bmp);
        if (rgb != null) TINT_CACHE.put(key, rgb);
        return rgb;
    }

    private static byte[] readAll(InputStream in, int limit) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[16384];
        int n;
        while ((n = in.read(buf)) != -1) {
            if (out.size() + n > limit) throw new IOException("Artwork too large");
            out.write(buf, 0, n);
        }
        return out.toByteArray();
    }

    /** Media3 BitmapLoader backed by Breeze's upgraded high-res and offline artwork store. */
    public static BitmapLoader bitmapLoader(Context context) {
        final Context app = context.getApplicationContext();
        return new BitmapLoader() {
            @Override public boolean supportsMimeType(String mimeType) {
                return mimeType != null && mimeType.toLowerCase(Locale.ROOT).startsWith("image/");
            }

            @Override public ListenableFuture<Bitmap> decodeBitmap(byte[] data) {
                return submit(() -> {
                    Bitmap bmp = decodeBounded(data, null, MAX_DIMENSION);
                    if (bmp == null) throw new IllegalArgumentException("Could not decode artwork.");
                    return bmp;
                });
            }

            @Override public ListenableFuture<Bitmap> loadBitmap(Uri uri) {
                return submit(() -> loadUri(app, null, uri));
            }

            @Override public ListenableFuture<Bitmap> loadBitmapFromMetadata(MediaMetadata metadata) {
                if (metadata.artworkData != null && metadata.artworkData.length > 0) {
                    return decodeBitmap(metadata.artworkData);
                }
                Bundle extras = metadata.extras;
                String trackId = extras == null ? null : extras.getString(EXTRA_TRACK_ID);
                String rawThumb = extras == null ? null : extras.getString(EXTRA_THUMBNAIL);
                Uri uri = metadata.artworkUri;
                if ((trackId == null || trackId.isEmpty()) && (rawThumb == null || rawThumb.isEmpty()) && uri == null) {
                    return null;
                }
                return submit(() -> {
                    if (trackId != null && !trackId.isEmpty()) {
                        Bitmap bmp = load(app, trackId, rawThumb != null && !rawThumb.isEmpty()
                                ? rawThumb : (uri != null && "https".equalsIgnoreCase(uri.getScheme()) ? uri.toString() : ""),
                                true, false);
                        if (bmp != null) return bmp;
                    }
                    if (uri != null) return loadUri(app, trackId, uri);
                    throw new IllegalStateException("Artwork unavailable.");
                });
            }
        };
    }

    private static Bitmap loadUri(Context app, @Nullable String trackId, Uri uri) throws IOException {
        if ("file".equalsIgnoreCase(uri.getScheme()) && uri.getPath() != null) {
            File file = new File(uri.getPath());
            if (file.isFile()) {
                try (FileInputStream in = new FileInputStream(file)) {
                    Bitmap bmp = decodeBounded(readAll(in, MAX_DOWNLOAD_BYTES), null, MAX_DIMENSION);
                    if (bmp != null) return bmp;
                }
            }
            throw new IOException("Local artwork file missing.");
        }
        Bitmap bmp = load(app, trackId, uri.toString(), true, false);
        if (bmp == null) throw new IOException("Could not load artwork.");
        return bmp;
    }

    private static <T> ListenableFuture<T> submit(Callable<T> task) {
        SimpleListenableFuture<T> future = new SimpleListenableFuture<>(task);
        IO.execute(future);
        return future;
    }

    private static final class SimpleListenableFuture<T> extends FutureTask<T> implements ListenableFuture<T> {
        private final List<Listener> listeners = new ArrayList<>();
        private boolean executed;

        SimpleListenableFuture(Callable<T> callable) { super(callable); }

        @Override public void addListener(Runnable listener, Executor executor) {
            boolean runNow;
            synchronized (listeners) {
                runNow = executed;
                if (!runNow) listeners.add(new Listener(listener, executor));
            }
            if (runNow) executor.execute(listener);
        }

        @Override protected void done() {
            List<Listener> pending;
            synchronized (listeners) {
                executed = true;
                pending = new ArrayList<>(listeners);
                listeners.clear();
            }
            for (Listener l : pending) l.executor.execute(l.runnable);
        }

        private static final class Listener {
            final Runnable runnable;
            final Executor executor;
            Listener(Runnable r, Executor e) { runnable = r; executor = e; }
        }
    }
}
