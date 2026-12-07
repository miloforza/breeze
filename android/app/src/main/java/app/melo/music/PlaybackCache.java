package app.melo.music;

import android.content.Context;
import androidx.media3.common.C;
import androidx.media3.database.StandaloneDatabaseProvider;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSink;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.DefaultDataSource;
import androidx.media3.datasource.DefaultHttpDataSource;
import androidx.media3.datasource.FileDataSource;
import androidx.media3.datasource.cache.Cache;
import androidx.media3.datasource.cache.CacheDataSource;
import androidx.media3.datasource.cache.CacheDataSink;
import androidx.media3.datasource.cache.CacheEvictor;
import androidx.media3.datasource.cache.CacheSpan;
import androidx.media3.datasource.cache.CacheWriter;
import androidx.media3.datasource.cache.ContentMetadata;
import androidx.media3.datasource.cache.SimpleCache;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.Comparator;
import java.util.TreeSet;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Playback and bounded preparation share the exact same bytes and representation key.
 * Explicit saved downloads retain their separate, resumable, protected file lifecycle. */
final class PlaybackCache {
    static final long PREPARE_BYTES = 512L * 1024;
    private static PlaybackCache instance;
    private final Context context;
    final SimpleCache cache;
    private final BudgetEvictor evictor = new BudgetEvictor();
    private final DataSource.Factory upstream;
    private final ExecutorService exports = Executors.newSingleThreadExecutor();
    volatile long epoch;

    static synchronized PlaybackCache get(Context context) {
        if (instance == null) instance = new PlaybackCache(context.getApplicationContext());
        return instance;
    }
    static synchronized PlaybackCache existing() { return instance; }
    private PlaybackCache(Context value) {
        context = value;
        cleanInterruptedExports(context.getCacheDir());
        DataSource.Factory ordinary = new DefaultDataSource.Factory(context, new DefaultHttpDataSource.Factory()
                .setUserAgent("Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36")
                .setConnectTimeoutMs(20000).setReadTimeoutMs(25000));
        upstream = () -> new DataSource() {
            DataSource delegate;
            final java.util.List<androidx.media3.datasource.TransferListener> listeners = new java.util.ArrayList<>();
            public void addTransferListener(androidx.media3.datasource.TransferListener listener) { listeners.add(listener); if(delegate!=null)delegate.addTransferListener(listener); }
            public long open(DataSpec spec) throws IOException {
                delegate = spec.key != null && spec.key.startsWith("podcast:") ? new PodcastDataSource() : ordinary.createDataSource();
                for(androidx.media3.datasource.TransferListener l:listeners)delegate.addTransferListener(l);return delegate.open(spec);
            }
            public int read(byte[] b,int o,int l)throws IOException{return delegate.read(b,o,l);}
            public android.net.Uri getUri(){return delegate==null?null:delegate.getUri();}
            public java.util.Map<String,java.util.List<String>> getResponseHeaders(){return delegate==null?java.util.Collections.emptyMap():delegate.getResponseHeaders();}
            public void close()throws IOException{if(delegate!=null)delegate.close();}
        };
        cache = new SimpleCache(new File(context.getCacheDir(), "playback-audio"), evictor,
                new StandaloneDatabaseProvider(context));
    }
    static void cleanInterruptedExports(File directory) {
        File[] leftovers = directory.listFiles((parent, name) -> name.matches("complete-(?:[A-Za-z0-9_-]{11}|pod-[a-f0-9]{32})\\.stream-tmp"));
        if (leftovers != null) for (File file : leftovers) if (file.isFile()) file.delete();
    }
    DataSource.Factory playbackFactory() {
        return () -> new DataSource() {
            DataSource delegate;
            final java.util.List<androidx.media3.datasource.TransferListener> listeners = new java.util.ArrayList<>();
            public void addTransferListener(androidx.media3.datasource.TransferListener listener) {
                listeners.add(listener); if (delegate != null) delegate.addTransferListener(listener);
            }
            public long open(DataSpec spec) throws IOException {
                String scheme = spec.uri.getScheme();
                // Completed offline files and bundled demos bypass the streaming cache entirely.
                delegate = ("https".equals(scheme) || "http".equals(scheme))
                        ? factory(upstream, DownloadStore.get(context).cacheAllowed()).createDataSource() : upstream.createDataSource();
                for (androidx.media3.datasource.TransferListener listener : listeners) delegate.addTransferListener(listener);
                return delegate.open(spec);
            }
            public int read(byte[] buffer, int offset, int length) throws IOException { return delegate.read(buffer, offset, length); }
            public android.net.Uri getUri() { return delegate == null ? null : delegate.getUri(); }
            public java.util.Map<String, java.util.List<String>> getResponseHeaders() { return delegate == null ? java.util.Collections.emptyMap() : delegate.getResponseHeaders(); }
            public void close() throws IOException { if (delegate != null) delegate.close(); }
        };
    }
    CacheDataSource.Factory factory(DataSource.Factory source, boolean write) {
        CacheDataSource.Factory factory = new CacheDataSource.Factory().setCache(cache)
                .setUpstreamDataSourceFactory(source).setFlags(CacheDataSource.FLAG_BLOCK_ON_CACHE
                        | CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR);
        if (!write) factory.setCacheWriteDataSinkFactory(null);
        else factory.setCacheWriteDataSinkFactory(() -> new DataSink() {
            final DataSink sink = new CacheDataSink.Factory().setCache(cache).setFragmentSize(PREPARE_BYTES).createDataSink();
            boolean active;
            long checkedAt;
            public void open(DataSpec spec) throws IOException {
                active = DownloadStore.get(context).cacheAllowed();
                if (active) try { sink.open(spec); } catch (IOException error) { discard(); }
            }
            public void write(byte[] buffer, int offset, int length) throws IOException {
                if (!active) return;
                long now = android.os.SystemClock.elapsedRealtime();
                if (now - checkedAt > 1000) {
                    checkedAt = now;
                    if (!DownloadStore.get(context).cacheAllowed()) { close(); return; }
                }
                try { sink.write(buffer, offset, length); } catch (IOException error) { discard(); }
            }
            private void discard() { active = false; try { sink.close(); } catch (IOException ignored) { } }
            public void close() throws IOException { if (active) discard(); }
        });
        return factory;
    }
    CacheWriter prepare(YouTubeRepository.Resolved source, String id, String quality) {
        return prepare(source, id, quality, upstream);
    }
    CacheWriter prepare(YouTubeRepository.Resolved source, String id, String quality, DataSource.Factory input) {
        DownloadStore.get(context).reservePlaybackWindow(PREPARE_BYTES);
        return new CacheWriter(factory(input, true).createDataSource(),
                new DataSpec.Builder().setUri(source.url).setKey(source.cacheKey(id, quality))
                        .setLength(PREPARE_BYTES).build(), new byte[32 * 1024], (length, cached, added) -> {
                            if (!DownloadStore.get(context).preparationAllowed()) throw new java.util.concurrent.CancellationException("Preparation is no longer allowed.");
                        });
    }
    void budget(long availableBytes) {
        synchronized (cache) { evictor.limit = Math.max(0, availableBytes); evictor.evict(cache, 0); }
    }
    long bytes() { return cache.getCacheSpace(); }
    void clear() { epoch++; synchronized (cache) { for (String key : cache.getKeys()) cache.removeResource(key); } }

    /** No HTTP is possible here. A hole, unknown length, or invalid container leaves only cache spans. */
    void exportComplete(String key, YouTubeRepository.Resolved source, String quality) {
        if (key == null || source == null) return;
        long expectedEpoch = epoch;
        exports.execute(() -> {
            File temporary = null;
            try {
                DownloadStore store = DownloadStore.get(context);
                if (!store.cacheEnabled()) return;
                String id = source.track.optString("id");
                if (!id.matches("[A-Za-z0-9_-]{11}")) return;
                temporary = new File(context.getCacheDir(), "complete-" + id + ".stream-tmp");
                long length;
                synchronized (cache) {
                    length = ContentMetadata.getContentLength(cache.getContentMetadata(key));
                    if (length <= 0 || !cache.isCached(key, 0, length)) return;
                    if (context.getCacheDir().getUsableSpace() < length + 32L * 1024 * 1024) return;
                    CacheDataSource input = new CacheDataSource.Factory().setCache(cache)
                            .setCacheReadDataSourceFactory(FileDataSource::new).setCacheWriteDataSinkFactory(null)
                            .createDataSource(); // No upstream: missing spans must fail.
                    try (FileOutputStream output = new FileOutputStream(temporary)) {
                        input.open(new DataSpec.Builder().setUri(source.url).setKey(key).setLength(length).build());
                        byte[] buffer = new byte[64 * 1024]; long copied = 0; int count;
                        try {
                            while ((count = input.read(buffer, 0, buffer.length)) != C.RESULT_END_OF_INPUT) {
                                if (copied + count > length) throw new IOException("Cached audio exceeded its length.");
                                output.write(buffer, 0, count); copied += count;
                            }
                            output.getFD().sync();
                            if (copied != length) throw new IOException("Cached audio was incomplete.");
                        } finally { input.close(); }
                    }
                }
                if (!AudioDownloadWorker.audioSignature(temporary)) return;
                if (store.importPlayback(source.track, quality, source.qualityLabel, temporary, length, expectedEpoch)) {
                    // Export is requested only after this media item has been released or ended.
                    cache.removeResource(key);
                    store.refreshCacheBudget();
                }
            } catch (Exception ignored) {
                // Caching is optional. Disk/cache failures cannot interrupt an explicit Play action.
            } finally { if (temporary != null) temporary.delete(); }
        });
    }

    /** Mutable LRU budget subtracts completed recent files, while saved files are excluded. */
    private static final class BudgetEvictor implements CacheEvictor {
        long limit = 512L * 1024 * 1024, used;
        final TreeSet<CacheSpan> spans = new TreeSet<>(Comparator
                .comparingLong((CacheSpan s) -> s.lastTouchTimestamp).thenComparing(s -> s.key)
                .thenComparingLong(s -> s.position));
        public boolean requiresCacheSpanTouches() { return true; }
        public void onCacheInitialized() { }
        public void onStartFile(Cache cache, String key, long position, long length) { evict(cache, length == C.LENGTH_UNSET ? 0 : length); }
        public void onSpanAdded(Cache cache, CacheSpan span) { spans.add(span); used += span.length; evict(cache, 0); }
        public void onSpanRemoved(Cache cache, CacheSpan span) { spans.remove(span); used -= span.length; }
        public void onSpanTouched(Cache cache, CacheSpan old, CacheSpan updated) { onSpanRemoved(cache, old); onSpanAdded(cache, updated); }
        void evict(Cache cache, long required) {
            while (used + required > limit && !spans.isEmpty()) cache.removeSpan(spans.first());
        }
    }
}
