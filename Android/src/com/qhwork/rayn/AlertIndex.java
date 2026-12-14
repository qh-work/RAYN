package com.qhwork.rayn;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.CookieHandler;
import java.net.SocketTimeoutException;
import java.net.URL;
import javax.net.ssl.HttpsURLConnection;

/** Read the single public national bulletin index with no input from the page. */
final class AlertIndex {
    private static final int LIMIT = 2 * 1024 * 1024;
    private static final long MAX_NANOS = 9_000_000_000L;

    private AlertIndex() {}

    static byte[] read() throws IOException {
        return read((HttpsURLConnection) new URL(WeatherPolicy.CMA_INDEX).openConnection());
    }

    static byte[] read(HttpsURLConnection connection) throws IOException {
        long start = System.nanoTime();
        try {
            // WebView has its own cookie jar. Never pass its headers to
            // java.net, or use any cookie handler installed in this process.
            if (!WeatherPolicy.CMA_INDEX.equals(connection.getURL().toString()) || CookieHandler.getDefault() != null) {
                throw new IOException("Unexpected index connection");
            }
            connection.setRequestMethod("GET");
            connection.setInstanceFollowRedirects(false);
            connection.setUseCaches(false);
            connection.setAllowUserInteraction(false);
            connection.setConnectTimeout(3500);
            connection.setReadTimeout(3000);
            connection.setRequestProperty("User-Agent", WeatherPolicy.CLIENT);
            connection.setRequestProperty("Accept", "application/rss+xml, application/xml, text/xml");
            connection.setRequestProperty("Accept-Encoding", "identity");
            connection.setRequestProperty("Cache-Control", "no-store");
            if (connection.getResponseCode() != 200) throw new IOException("Index unavailable");
            String type = connection.getContentType();
            String mime = type == null ? "" : type.split(";", 2)[0].trim();
            String encoding = connection.getContentEncoding();
            if (!("application/rss+xml".equalsIgnoreCase(mime) || "application/xml".equalsIgnoreCase(mime)
                    || "text/xml".equalsIgnoreCase(mime)) || (encoding != null && !"identity".equalsIgnoreCase(encoding))) {
                throw new IOException("Unexpected index format");
            }
            long length = connection.getContentLengthLong();
            if (length == 0 || length > LIMIT) throw new IOException("Unexpected index length");
            try (InputStream input = connection.getInputStream()) {
                ByteArrayOutputStream output = new ByteArrayOutputStream(length > 0 ? (int) length : 8192);
                byte[] buffer = new byte[8192];
                for (;;) {
                    int count = input.read(buffer, 0, Math.min(buffer.length, LIMIT + 1 - output.size()));
                    if (System.nanoTime() - start >= MAX_NANOS) throw new SocketTimeoutException();
                    if (count == -1) break;
                    if (output.size() + count > LIMIT) throw new IOException("Oversized index");
                    output.write(buffer, 0, count);
                }
                if (output.size() == 0 || (length >= 0 && output.size() != length)) {
                    throw new IOException("Incomplete index");
                }
                return output.toByteArray();
            }
        } finally {
            connection.disconnect();
        }
    }
}
