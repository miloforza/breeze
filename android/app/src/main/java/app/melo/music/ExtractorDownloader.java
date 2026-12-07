package app.melo.music;

import java.io.IOException;
import java.io.InterruptedIOException;
import java.io.File;
import android.content.Context;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.RequestBody;
import org.schabi.newpipe.extractor.downloader.Downloader;
import org.schabi.newpipe.extractor.downloader.Request;
import org.schabi.newpipe.extractor.downloader.Response;

/** HTTP transport for the on-device extractor. No cookies or Google credentials. */
public final class ExtractorDownloader extends Downloader {
    private static final Map<Long, Set<okhttp3.Call>> active = new ConcurrentHashMap<>();
    static void cancelThread(long id) {
        Set<okhttp3.Call> calls = active.get(id);
        if (calls != null) for (okhttp3.Call call : calls) call.cancel();
    }
    private static final OkHttpClient transport = new OkHttpClient.Builder()
            .connectTimeout(20, TimeUnit.SECONDS).readTimeout(35, TimeUnit.SECONDS)
            .callTimeout(55, TimeUnit.SECONDS).build();
    private final OkHttpClient client;
    public ExtractorDownloader() { client = transport; }
    public ExtractorDownloader(Context context) {
        client = transport.newBuilder().cache(new okhttp3.Cache(new File(context.getCacheDir(), "extractor-player"), 8L * 1024 * 1024))
                .addNetworkInterceptor(chain -> {
                    okhttp3.Response response = chain.proceed(chain.request());
                    okhttp3.HttpUrl url = response.request().url();
                    // Player version is part of the URL. Cache only immutable player code,
                    // never watch/search responses or signed audio, across cold starts.
                    if (url.isHttps() && (url.host().equals("youtube.com") || url.host().endsWith(".youtube.com"))
                            && url.encodedPath().startsWith("/s/player/") && url.encodedPath().endsWith("/base.js") && response.isSuccessful()) {
                        return response.newBuilder().header("Cache-Control", "public, max-age=604800, immutable").build();
                    }
                    return response;
                }).build();
    }

    @Override public Response execute(Request request) throws IOException {
        if (Thread.currentThread().isInterrupted()) throw new InterruptedIOException("This request was replaced.");
        okhttp3.Request.Builder b = new okhttp3.Request.Builder().url(request.url())
                .header("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36");
        for (Map.Entry<String, List<String>> h : request.headers().entrySet()) {
            b.removeHeader(h.getKey());
            for (String v : h.getValue()) b.addHeader(h.getKey(), v);
        }
        byte[] bytes = request.dataToSend();
        RequestBody body = bytes == null ? null : RequestBody.create(bytes, (MediaType) null);
        if (body == null && (request.httpMethod().equals("POST") || request.httpMethod().equals("PUT"))) {
            body = RequestBody.create(new byte[0], (MediaType) null);
        }
        b.method(request.httpMethod(), body);
        okhttp3.Call call = client.newCall(b.build());
        long thread = Thread.currentThread().getId();
        Set<okhttp3.Call> calls = active.computeIfAbsent(thread, ignored -> ConcurrentHashMap.newKeySet());
        calls.add(call);
        if (Thread.currentThread().isInterrupted()) call.cancel();
        try (okhttp3.Response response = call.execute()) {
            return new Response(response.code(), response.message(), response.headers().toMultimap(),
                    response.body() == null ? "" : response.body().string(), response.request().url().toString());
        } finally { calls.remove(call); if (calls.isEmpty()) active.remove(thread, calls); }
    }
}
