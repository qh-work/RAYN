package com.qhwork.rayn;

import java.io.UnsupportedEncodingException;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.URLDecoder;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** No general-purpose browsing, file:// grants, remote app code, or native JavaScript bridge. */
final class WeatherPolicy {
    static final String ORIGIN = "https://appassets.androidplatform.net";
    static final String HOME = ORIGIN + "/index.html";
    static final String CLIENT = "RAYN/1.0.3 (https://github.com/qh-work/RAYN)";
    // The index is served only by the fixed native reader. Individual CAP
    // documents already support CORS and are fetched directly by WebView.
    static final String CMA_INDEX = "https://alert-feed-worldweather-org.s3.amazonaws.com/cn-cma-xx/rss.xml";
    private static final String CMA_REPORTS = "https://alert-hub-hko.s3.amazonaws.com/cn-cma-xx/";
    private static final Pattern CMA_DOCUMENT = Pattern.compile(Pattern.quote(CMA_REPORTS)
        + "([0-9]{4})/(0[1-9]|1[0-2])/(0[1-9]|[12][0-9]|3[01])/([01][0-9]|2[0-3])/([0-5][0-9])/"
        + "\\1-\\2-\\3-\\4-\\5-[0-5][0-9]-[0-9]{3}-[0-9a-f]{5}\\.xml");
    private static final String NOAA = "https://opengeo.ncep.noaa.gov/geoserver/conus/conus_bref_qcd/ows";
    private static final String RADAR = "https://tilecache.rainviewer.com/v2/radar/";
    private static final String MAP = "https://tile.openstreetmap.org/7/";
    private static final String PLACE = "https://geocoding-api.open-meteo.com/v1/get";
    private static final String WIKIDATA = "https://www.wikidata.org/w/api.php";
    private static final String ROR = "https://api.ror.org/v2/organizations";
    private static final String ITEM = "Q[1-9][0-9]{0,11}";
    private static final List<String> SERVICES = Arrays.asList(
        "https://api.open-meteo.com/v1/forecast",
        "https://air-quality-api.open-meteo.com/v1/air-quality",
        "https://marine-api.open-meteo.com/v1/marine",
        "https://geocoding-api.open-meteo.com/v1/search",
        PLACE, WIKIDATA, ROR,
        "https://api.weather.gov/alerts/active",
        "https://api.rainviewer.com/public/weather-maps.json",
        NOAA
    );
    // Links opened in a separate browser after a tap. These grant no WebView network access.
    private static final List<String> CREDITS = Arrays.asList(
        "https://open-meteo.com/", "https://open-meteo.com/en/docs/marine-weather-api",
        "https://creativecommons.org/licenses/by/4.0/", "https://www.geonames.org/",
        "https://www.wikidata.org/wiki/Wikidata:Licensing", "https://www.weather.gov/",
        "https://www.nmc.cn/publish/alarm.html",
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
        if (value.startsWith(CMA_REPORTS)) return CMA_DOCUMENT.matcher(value).matches();
        try {
            URI request = new URI(value);
            if (!"https".equals(request.getScheme()) || request.getHost() == null
                    || request.getRawUserInfo() != null || request.getFragment() != null
                    || (request.getPort() != -1 && request.getPort() != 443)) return false;
            String resource = "https://" + request.getHost() + request.getRawPath();
            if (resource.equals(PLACE) || resource.equals(WIKIDATA) || resource.equals(ROR)) {
                return placeLookup(resource, request.getRawQuery());
            }
            if (SERVICES.contains(resource)) return true;
            if (resource.startsWith(MAP)) return resource.substring(MAP.length()).matches("[0-9]+/[0-9]+\\.png");
            return resource.startsWith(RADAR) && !resource.contains("..")
                && resource.substring(RADAR.length()).matches("[a-zA-Z0-9_./-]+\\.png");
        } catch (URISyntaxException | UnsupportedEncodingException invalid) {
            return false;
        }
    }

    // Keep typed names separate from public identifiers. Split before decoding
    // so a name containing an encoded ampersand remains one search term.
    private static boolean placeLookup(String service, String query) throws UnsupportedEncodingException {
        if (query == null || query.length() > 2048) return false;
        List<String> fields = new ArrayList<>();
        for (String item : query.split("&", -1)) fields.add(URLDecoder.decode(item, "UTF-8"));
        if (service.equals(PLACE)) return lookupFields(fields, "id=[1-9][0-9]*", "language=zh");
        if (service.equals(ROR)) {
            return lookupFields(fields, "query\\.advanced=external_ids\\.all:\\(" + ITEM
                + "(?: OR " + ITEM + "){0,9}\\)", "filter=types:education");
        }
        if (!fields.remove("format=json") || !fields.remove("origin=*")) return false;
        if (fields.remove("action=query")) {
            return lookupFields(fields, "srsearch=[\\p{L}\\p{M} .'’&-]{2,80} haswbstatement:P(?:6782|1566)", "list=search",
                "srnamespace=0", "srlimit=10", "uselang=zh", "srprop=snippet");
        }
        if (fields.remove("action=wbgetentities")) {
            return lookupFields(fields, "ids=" + ITEM + "(?:\\|" + ITEM + "){0,9}",
                "languages=zh|zh-hans|zh-cn|en", "props=labels");
        }
        return fields.remove("action=wbgetclaims") && lookupFields(fields, "entity=" + ITEM, "property=P1566");
    }

    private static boolean lookupFields(List<String> fields, String variable, String... fixed) {
        if (fields.size() != fixed.length + 1) return false;
        for (String field : fixed) if (!fields.remove(field)) return false;
        return fields.get(0).matches(variable);
    }

    static String contentPolicy(String digest) {
        if (digest == null || !digest.matches("[A-Za-z0-9+/]{43}=")) {
            throw new IllegalArgumentException("Invalid script digest");
        }
        return "default-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; "
            + "script-src 'sha256-" + digest + "'; style-src 'unsafe-inline'; font-src data:; "
            + "img-src blob: data: " + MAP + " " + NOAA + "; connect-src "
            + String.join(" ", SERVICES) + " " + RADAR + " " + CMA_INDEX + " " + CMA_REPORTS + ";";
    }
}
