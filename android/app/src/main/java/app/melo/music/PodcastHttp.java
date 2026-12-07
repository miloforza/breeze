package app.melo.music;

import java.io.IOException;
import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.TimeUnit;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;

/** Public HTTPS only. Every DNS answer and every redirect is checked before connecting. */
final class PodcastHttp {
    private PodcastHttp() { }
    static final OkHttpClient CLIENT = new OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS).readTimeout(25, TimeUnit.SECONDS)
            .callTimeout(45, TimeUnit.SECONDS).followRedirects(false).followSslRedirects(false)
            .dns(host -> {
                List<InetAddress> answers = Arrays.asList(InetAddress.getAllByName(host));
                if (answers.isEmpty()) throw new UnknownHostException("The podcast host has no public address.");
                for (InetAddress address : answers) if (!publicAddress(address)) throw new UnknownHostException("Podcast hosts must use public network addresses.");
                return answers;
            }).build();

    static boolean publicAddress(InetAddress address) {
        if (address.isAnyLocalAddress() || address.isLoopbackAddress() || address.isLinkLocalAddress()
                || address.isSiteLocalAddress() || address.isMulticastAddress()) return false;
        byte[] b = address.getAddress();
        if (b.length == 4) {
            int a = b[0] & 255, c = b[1] & 255;
            return !(a == 0 || a == 10 || a == 127 || a >= 224 || a == 100 && c >= 64 && c <= 127
                    || a == 169 && c == 254 || a == 172 && c >= 16 && c <= 31 || a == 192 && (c == 168 || c == 0 || c == 2)
                    || a == 198 && (c == 18 || c == 19 || c == 51) || a == 203 && c == 0);
        }
        // Public global-unicast IPv6, excluding documentation and transition/tunnel ranges.
        return b.length == 16 && (b[0] & 0xe0) == 0x20 && !((b[0] & 255) == 0x20 && (b[1] & 255) == 1
                && ((b[2] & 255) == 0 && (b[3] & 255) == 0 || (b[2] & 255) == 0x0d && (b[3] & 255) == 0xb8))
                && !((b[0] & 255) == 0x20 && (b[1] & 255) == 2);
    }
    static String canonical(String value) {
        HttpUrl url = value == null ? null : HttpUrl.parse(value.trim());
        if (value == null || value.length() > 2048 || url == null || !url.isHttps() || url.port() != 443
                || !url.username().isEmpty() || !url.password().isEmpty()) throw new IllegalArgumentException("Use a public HTTPS podcast address.");
        String host = url.host();
        if (host.equalsIgnoreCase("localhost") || host.endsWith(".localhost") || host.endsWith(".local") || host.endsWith(".internal"))
            throw new IllegalArgumentException("Use a public HTTPS podcast address.");
        if (host.matches("[0-9.]+") || host.contains(":")) try {
            if (!publicAddress(InetAddress.getByName(host))) throw new IllegalArgumentException("Use a public HTTPS podcast address.");
        } catch (UnknownHostException invalid) { throw new IllegalArgumentException("Use a public HTTPS podcast address."); }
        return url.newBuilder().fragment(null).build().toString();
    }
    static Response execute(Request initial) throws IOException {
        return execute(initial,call->{});
    }
    static Response execute(Request initial,java.util.function.Consumer<okhttp3.Call> active) throws IOException {
        Request request = initial.newBuilder().url(canonical(initial.url().toString())).build();
        for (int redirects = 0; redirects <= 5; redirects++) {
            okhttp3.Call call=CLIENT.newCall(request);active.accept(call);Response response = call.execute();
            if (response.code() < 300 || response.code() >= 400 || response.code() == 304) return response;
            String location = response.header("Location");
            HttpUrl next = location == null ? null : request.url().resolve(location);
            response.close();
            if (redirects == 5 || next == null) throw new IOException("The podcast returned too many or invalid redirects.");
            try { request = request.newBuilder().url(canonical(next.toString())).build(); }
            catch (IllegalArgumentException error) { throw new IOException("The podcast redirected to an unsafe address.", error); }
        }
        throw new IOException("The podcast could not be loaded.");
    }
}
