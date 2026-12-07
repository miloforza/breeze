package app.melo.music;

import android.net.Uri;
import androidx.media3.common.C;
import androidx.media3.datasource.BaseDataSource;
import androidx.media3.datasource.DataSpec;
import java.io.IOException;
import java.io.InputStream;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import okhttp3.Request;
import okhttp3.Response;

/** Seekable podcast data source using the same DNS/redirect rules as feed import. */
final class PodcastDataSource extends BaseDataSource {
    private Response response; private InputStream input; private long remaining; private boolean opened;
    PodcastDataSource() { super(true); }
    @Override public long open(DataSpec spec) throws IOException {
        transferInitializing(spec);
        Request.Builder request = new Request.Builder().url(PodcastHttp.canonical(spec.uri.toString()))
                .header("User-Agent", "Breeze/0.5 podcast player").header("Accept-Encoding", "identity");
        for (Map.Entry<String,String> header : spec.httpRequestHeaders.entrySet()) request.header(header.getKey(),header.getValue());
        if (spec.position > 0 || spec.length != C.LENGTH_UNSET) request.header("Range", "bytes=" + spec.position + "-"
                + (spec.length == C.LENGTH_UNSET ? "" : spec.position + spec.length - 1));
        response = PodcastHttp.execute(request.build());
        if (!response.isSuccessful() || response.body() == null) { close(); throw new IOException("The podcast audio returned an unavailable response."); }
        String type = response.header("Content-Type", "").toLowerCase(java.util.Locale.ROOT);
        if (type.contains("text/") || type.contains("json") || type.contains("xml")) { close(); throw new IOException("The podcast enclosure did not return audio."); }
        input = response.body().byteStream();
        long length = response.body().contentLength();
        if (response.code() == 206) {
            long[] range = AudioDownloadWorker.parseRange(response.header("Content-Range", ""));
            if (range[0] != spec.position) { close(); throw new IOException("The podcast returned the wrong audio range."); }
            remaining = spec.length == C.LENGTH_UNSET ? range[1] - range[0] + 1 : Math.min(spec.length,range[1]-range[0]+1);
        } else {
            long skip = spec.position;
            byte[] buffer = new byte[8192];
            while (skip > 0) { int n = input.read(buffer,0,(int)Math.min(skip,buffer.length)); if(n < 0) { close(); throw new IOException("The podcast seek is beyond the audio file."); } skip -= n; }
            remaining = spec.length != C.LENGTH_UNSET ? spec.length : length < 0 ? C.LENGTH_UNSET : Math.max(0,length - spec.position);
        }
        opened = true; transferStarted(spec); return remaining;
    }
    @Override public int read(byte[] buffer,int offset,int length) throws IOException {
        if(length == 0) return 0; if(remaining == 0) return C.RESULT_END_OF_INPUT;
        int n = input.read(buffer,offset,remaining == C.LENGTH_UNSET ? length : (int)Math.min(length,remaining));
        if(n == -1) { if(remaining > 0) throw new IOException("The podcast audio transfer ended early."); return C.RESULT_END_OF_INPUT; }
        if(remaining != C.LENGTH_UNSET) remaining -= n; bytesTransferred(n); return n;
    }
    @Override public Uri getUri() { return response == null ? null : Uri.parse(response.request().url().toString()); }
    @Override public Map<String,List<String>> getResponseHeaders() { return response == null ? Collections.emptyMap() : response.headers().toMultimap(); }
    @Override public void close() throws IOException {
        if(response != null) response.close(); response = null; input = null;
        if(opened) { opened = false; transferEnded(); }
    }
}
