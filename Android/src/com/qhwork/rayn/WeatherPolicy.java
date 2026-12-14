package com.qhwork.rayn;

import java.net.URI;
import java.net.URISyntaxException;
import java.util.Arrays;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** No general-purpose browsing, file:// grants, remote app code, or native JavaScript bridge. */
final class WeatherPolicy {
    static final String ORIGIN = "https://appassets.androidplatform.net";
    static final String HOME = ORIGIN + "/index.html";
    private static final String NOAA = "https://opengeo.ncep.noaa.gov/geoserver/conus/conus_bref_qcd/ows";
    private static final String RADAR = "https://tilecache.rainviewer.com/v2/radar/";
    private static final String MAP = "https://tile.openstreetmap.org/7/";
    private static final List<String> SERVICES = Arrays.asList(
        "https://api.open-meteo.com/v1/forecast",
        "https://air-quality-api.open-meteo.com/v1/air-quality",
        "https://marine-api.open-meteo.com/v1/marine",
        "https://geocoding-api.open-meteo.com/v1/search",
        "https://api.weather.gov/alerts/active",
        "https://api.rainviewer.com/public/weather-maps.json",
        NOAA
    );
    private static final List<String> CREDITS = Arrays.asList(
        "https://open-meteo.com/", "https://open-meteo.com/en/docs/marine-weather-api",
        "https://creativecommons.org/licenses/by/4.0/", "https://www.geonames.org/",
        "https://www.wikidata.org/wiki/Wikidata:Licensing", "https://www.weather.gov/",
        "https://www.naturalearthdata.com/", "https://opengeo.ncep.noaa.gov/",
        "https://www.rainviewer.com/", "https://www.openstreetmap.org/copyright",
        "https://images.nasa.gov/details/GSFC_20171208_Archive_e000868", "https://openfontlicense.org/",
        "https://github.com/qh-work/RAYN"
    );

    private static final Pattern CHROMIUM = Pattern.compile("\\bChrome/(\\d+)\\.");
    private WeatherPolicy() {}

    static boolean localOrigin(String origin) {
        return ORIGIN.equals(origin) || (ORIGIN + "/").equals(origin)
            || (ORIGIN + ":443").equals(origin) || (ORIGIN + ":443/").equals(origin);
    }

    static boolean localPage(String url) {
        return HOME.equals(url) || (url != null && url.startsWith(HOME + "#"));
    }

    static boolean externalCredit(String url) {
        return CREDITS.contains(url);
    }

    static boolean subresource(String url) {
        if (url == null) return false;
        // Some WebView versions also call shouldInterceptRequest for data:
        // fonts and images. The document CSP limits these to display assets.
        return url.startsWith("data:image/") || url.startsWith("data:font/woff2;")
            || url.startsWith("blob:" + ORIGIN + "/") || provider(url);
    }

    static boolean supportsLayout(String userAgent) {
        if (userAgent == null) return true;
        Matcher m = CHROMIUM.matcher(userAgent);
        if (!m.find()) return true; // Give unbranded system renderers a chance.
        try {
            return Integer.parseInt(m.group(1)) >= 108;
        } catch (NumberFormatException invalid) {
            return false;
        }
    }

    static boolean provider(String value) {
        if (value == null) return false;
        try {
            URI request = new URI(value);
            if (!"https".equals(request.getScheme()) || request.getHost() == null
                    || request.getRawUserInfo() != null || request.getFragment() != null
                    || (request.getPort() != -1 && request.getPort() != 443)) return false;
            String resource = "https://" + request.getHost() + request.getRawPath();
            if (SERVICES.contains(resource)) return true;
            if (resource.startsWith(MAP)) return resource.substring(MAP.length()).matches("[0-9]+/[0-9]+\\.png");
            return resource.startsWith(RADAR) && !resource.contains("..")
                && resource.substring(RADAR.length()).matches("[a-zA-Z0-9_./-]+\\.png");
        } catch (URISyntaxException invalid) {
            return false;
        }
    }

    static String contentPolicy(String digest) {
        if (digest == null || !digest.matches("[A-Za-z0-9+/]{43}=")) {
            throw new IllegalArgumentException("Invalid script digest");
        }
        return "default-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; "
            + "script-src 'sha256-" + digest + "'; style-src 'unsafe-inline'; font-src data:; "
            + "img-src blob: data: " + MAP + " " + NOAA + "; connect-src "
            + String.join(" ", SERVICES) + " " + RADAR + ";";
    }
}
