package com.qhwork.rayn;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.CookieHandler;
import java.net.CookieManager;
import java.net.URL;
import java.security.cert.Certificate;
import java.util.Arrays;
import javax.net.ssl.HttpsURLConnection;

/** Offline checks of the public index reader. No real sockets or cookies are used. */
public final class AlertIndexTest {
    private static final int LIMIT = 2 * 1024 * 1024;
    private static int cases;

    private static final class Reply extends HttpsURLConnection {
        int status = 200;
        boolean disconnected, requested, consumed;
        String type = "application/rss+xml; charset=UTF-8", encoding;
        byte[] body = {'<', 'r', 's', 's', '/', '>'};
        long length = -1;

        Reply(String suffix) throws IOException { super(new URL(WeatherPolicy.CMA_INDEX + suffix)); }
        @Override public int getResponseCode() { requested = true; return status; }
        @Override public String getContentType() { return type; }
        @Override public String getContentEncoding() { return encoding; }
        @Override public long getContentLengthLong() { return length; }
        @Override public InputStream getInputStream() {
            consumed = true;
            return new ByteArrayInputStream(body);
        }
        @Override public void disconnect() { disconnected = true; }
        @Override public boolean usingProxy() { return false; }
        @Override public String getCipherSuite() { throw new AssertionError(); }
        @Override public Certificate[] getLocalCertificates() { throw new AssertionError(); }
        @Override public Certificate[] getServerCertificates() { throw new AssertionError(); }
        @Override public void connect() { throw new AssertionError("Unexpected network operation"); }
    }

    private static void expect(boolean condition, String message) {
        cases++;
        if (!condition) throw new AssertionError(message);
    }

    private static void refused(Reply response, boolean bodyRead) {
        try {
            AlertIndex.read(response);
            throw new AssertionError("Invalid index accepted");
        } catch (IOException expected) {
            expect(response.disconnected && response.consumed == bodyRead, "rejected index lifetime");
        }
    }

    public static void main(String[] args) throws IOException {
        Reply reply = new Reply("");
        expect(Arrays.equals(reply.body, AlertIndex.read(reply)), "valid content without length");
        expect(reply.disconnected && reply.requested && reply.consumed, "close successful connection");
        expect(!reply.getInstanceFollowRedirects() && !reply.getAllowUserInteraction(), "no redirects or prompts");
        expect("GET".equals(reply.getRequestMethod()) && !reply.getDoOutput(), "read only");
        expect(reply.getConnectTimeout() > 0 && reply.getReadTimeout() > 0, "bounded network waits");
        expect(!reply.getUseCaches() && "no-store".equals(reply.getRequestProperty("Cache-Control")), "no cache");
        for (String header : new String[]{"Cookie", "Origin", "Referer", "Authorization"}) {
            expect(reply.getRequestProperty(header) == null, "no forwarded " + header);
        }
        for (int status : new int[]{204, 206, 301, 302, 307, 308, 404, 503}) {
            Reply invalid = new Reply("");
            invalid.status = status;
            refused(invalid, false);
        }
        for (String suffix : new String[]{"?demo", "#demo", ".js", "/"}) {
            Reply modified = new Reply(suffix);
            refused(modified, false);
            expect(!modified.requested, "reject a modified URL before requesting it");
        }
        Reply unexpected = new Reply("");
        unexpected.type = "text/html";
        refused(unexpected, false);
        unexpected = new Reply("");
        unexpected.encoding = "gzip";
        refused(unexpected, false);
        Reply knownOversize = new Reply("");
        knownOversize.length = LIMIT + 1;
        refused(knownOversize, false);
        Reply streamedOversize = new Reply("");
        streamedOversize.body = new byte[LIMIT + 1];
        refused(streamedOversize, true);
        Reply complete = new Reply("");
        complete.body = new byte[LIMIT];
        complete.length = LIMIT;
        expect(AlertIndex.read(complete).length == LIMIT, "accept the exact size limit");
        Reply incomplete = new Reply("");
        incomplete.length = 100;
        refused(incomplete, true);
        Reply empty = new Reply("");
        empty.body = new byte[0];
        refused(empty, true);
        CookieHandler original = CookieHandler.getDefault();
        try {
            CookieHandler.setDefault(new CookieManager());
            Reply ambient = new Reply("");
            refused(ambient, false);
            expect(!ambient.requested, "do not contact the service with an ambient cookie jar");
        } finally {
            CookieHandler.setDefault(original);
        }
        System.out.println("Passed " + cases + " alert index transport checks.");
    }
}
