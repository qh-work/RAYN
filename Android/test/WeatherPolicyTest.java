package com.qhwork.rayn;

/** JVM regression checks for the exact production allowlist. */
public final class WeatherPolicyTest {
    private static int cases;

    private static void expect(boolean value, String explanation) {
        cases++;
        if (!value) throw new AssertionError(explanation);
    }

    public static void main(String[] args) {
        expect(WeatherPolicy.localPage(WeatherPolicy.HOME + "#air"), "detail backstack");
        expect(WeatherPolicy.localOrigin(WeatherPolicy.ORIGIN), "app assets");
        expect(WeatherPolicy.localOrigin(WeatherPolicy.ORIGIN + ":443/"), "explicit TLS port");
        expect(!WeatherPolicy.localPage(WeatherPolicy.HOME + "?city=other"), "no launch intent override");
        expect(!WeatherPolicy.localPage("file:///android_asset/index.html"), "file URL");
        expect(!WeatherPolicy.localOrigin(WeatherPolicy.ORIGIN + ".example"), "wrong origin");
        expect(!WeatherPolicy.localOrigin(null), "opaque origin");
        expect(WeatherPolicy.externalCredit("https://github.com/qh-work/RAYN"), "project credit");
        expect(!WeatherPolicy.externalCredit("https://github.com/"), "unlisted link");
        expect(!WeatherPolicy.externalCredit("https://open-meteo.com/?other"), "unlisted query");
        expect(WeatherPolicy.supportsLayout("Mozilla/5.0 Chrome/108.0.5359.79 Mobile"), "minimum version");
        expect(WeatherPolicy.supportsLayout("Chrome/148.0.0.0"), "current version");
        expect(!WeatherPolicy.supportsLayout("Chrome/104.0.5112.97"), "renderer update");
        String noaa = "https://opengeo.ncep.noaa.gov/geoserver/conus/conus_bref_qcd/ows";
        String hash = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
        String policy = WeatherPolicy.contentPolicy(hash);
        String bulletin = "https://www.nmc.cn/publish/alarm.html";
        expect(WeatherPolicy.externalCredit(bulletin), "public alert bulletin");
        expect(!WeatherPolicy.localPage(bulletin), "bulletin cannot replace the signed app");
        expect(!WeatherPolicy.localOrigin("https://www.nmc.cn"), "no bulletin location permission");
        expect(!WeatherPolicy.subresource(bulletin), "bulletin is not an app data service");
        expect(!policy.contains("nmc.cn"), "no bulletin origin in the document CSP");
        for (String other : new String[] {
                bulletin + "?city=example", bulletin + "#detail", bulletin + "/",
                "http://www.nmc.cn/publish/alarm.html", "https://www.nmc.cn/publish/",
                "https://nmc.cn/publish/alarm.html"
        }) expect(!WeatherPolicy.externalCredit(other), "exact bulletin address only");
        expect(WeatherPolicy.provider("https://api.weather.gov/alerts/active?point=40.71%2C-74.01&status=actual"),
            "active warning lookup");
        expect(WeatherPolicy.provider("https://api.open-meteo.com/v1/forecast?hourly=apparent_temperature%2Cwind_speed_10m"),
            "existing forecast fields used by clothing advice");
        String index = "https://alert-feed-worldweather-org.s3.amazonaws.com/cn-cma-xx/rss.xml";
        String reports = "https://alert-hub-hko.s3.amazonaws.com/cn-cma-xx/";
        String cap = reports + "2026/05/03/04/05/2026-05-03-04-05-12-123-abcde.xml";
        expect(index.equals(WeatherPolicy.CMA_INDEX), "single native index URL");
        expect(!WeatherPolicy.subresource(index), "never fall back to a direct WebView index fetch");
        expect(WeatherPolicy.subresource(cap), "public CAP document");
        expect(policy.contains(index) && policy.contains(reports), "CSP connects to both restricted endpoints");
        expect(!WeatherPolicy.externalCredit(index) && !WeatherPolicy.externalCredit(cap), "data only");
        for (String other : new String[]{
                index + "?search=demo", index + "#section", index + ".js", index.replace("https:", "http:"),
                cap + "?point=1,2", cap + "#area", cap + ".js", cap.replace("https:", "http:"),
                cap.replace("/04/05/", "/04/06/"), cap.replace("/cn-cma-xx/", "/other/"),
                cap.replace("abcde", "zzzzz"), cap.replace("123-abcde", "123-abcdef"), reports
        }) expect(!WeatherPolicy.subresource(other) && !other.equals(WeatherPolicy.CMA_INDEX), "restricted feed URL");
        for (String resource : new String[]{
                "https://api.open-meteo.com/v1/forecast",
                "https://air-quality-api.open-meteo.com/v1/air-quality",
                "https://marine-api.open-meteo.com/v1/marine",
                "https://geocoding-api.open-meteo.com/v1/search",
                "https://api.weather.gov/alerts/active",
                "https://api.rainviewer.com/public/weather-maps.json",
                noaa
        }) {
            expect(WeatherPolicy.subresource(resource + "?latitude=1&longitude=2"), resource);
            expect(policy.contains(resource), "CSP includes " + resource);
        }
        for (String resource : new String[]{
                "https://tilecache.rainviewer.com/v2/radar/1946884200/512/5/1.000000/2.000000/2/1_0.png",
                "https://tile.openstreetmap.org/7/112/56.png", "data:font/woff2;base64,AA==",
                "data:image/jpeg;base64,AA==", "blob:" + WeatherPolicy.ORIGIN + "/abc"
        }) expect(WeatherPolicy.subresource(resource), "expected asset " + resource);
        for (String invalid : new String[]{
                null, "http://api.open-meteo.com/v1/forecast", "https://api.open-meteo.com:444/v1/forecast",
                "https://api.open-meteo.com/other", "https://unlisted.example/v1/forecast",
                "file:///android_asset/NOTICE.md", "content://assets", "data:text/html,foo",
                "blob:https://example.org/image", "https://tile.openstreetmap.org/8/123/456.png"
        }) expect(!WeatherPolicy.subresource(invalid), "decline " + invalid);
        expect(policy.contains("script-src 'sha256-" + hash + "';"), "inline script pinned");
        expect(!policy.contains("unsafe-eval"), "no eval");
        for (String bad : new String[]{null, "", "missing digest"}) {
            try {
                WeatherPolicy.contentPolicy(bad);
                throw new AssertionError("Missing script digest was accepted");
            } catch (IllegalArgumentException expected) {
                cases++;
            }
        }
        System.out.println("Passed " + cases + " Android web policy checks.");
    }
}
