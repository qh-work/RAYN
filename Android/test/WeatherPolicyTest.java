package com.qhwork.rayn;

/** JVM regression checks for the exact production allowlist. */
public final class WeatherPolicyTest {
    private static int cases;

    private static void expect(boolean value, String explanation) {
        cases++;
        if (!value) throw new AssertionError(explanation);
    }

    private static void checkPlaceLookups(String policy) {
        String geo = "https://geocoding-api.open-meteo.com/v1/get";
        String wiki = "https://www.wikidata.org/w/api.php";
        String ror = "https://api.ror.org/v2/organizations";
        String id = geo + "?id=123456&language=zh";
        String suffix = "&format=json&origin=*";
        String query = wiki + "?action=query&list=search&srsearch=North+%26+South+haswbstatement%3AP6782"
            + "&srnamespace=0&srlimit=10&uselang=zh&srprop=snippet" + suffix;
        String labels = wiki + "?action=wbgetentities&ids=Q123%7CQ456&languages=zh%7Czh-hans%7Czh-cn%7Cen&props=labels" + suffix;
        String search = query.replace("North+%26+South", "%E5%B7%B4%E9%BB%8E").replace("P6782", "P1566");
        String claim = wiki + "?action=wbgetclaims&entity=Q123&property=P1566" + suffix;
        String ids = ror + "?query.advanced=external_ids.all%3A%28Q123+OR+Q456%29&filter=types%3Aeducation";
        String ten = "Q1+OR+Q2+OR+Q3+OR+Q4+OR+Q5+OR+Q6+OR+Q7+OR+Q8+OR+Q9+OR+Q10";
        for (String path : new String[]{geo, wiki, ror}) {
            expect(policy.contains(" " + path + " "), "CSP contains the exact lookup endpoint");
            expect(!WeatherPolicy.provider(path), "no unconstrained lookup");
        }
        for (String url : new String[]{id, query, labels, search, claim, ids, ids.replace("Q123+OR+Q456", ten),
                query.replace("+", "%20").replace("*", "%2A"), id.replace("id=123456&language=zh", "language=zh&id=123456")}) {
            expect(WeatherPolicy.subresource(url), "allowed lookup");
            expect(!WeatherPolicy.localPage(url) && !WeatherPolicy.externalCredit(url), "data only");
            for (String denied : new String[]{url + "&latitude=1", url + "&longitude=2", url + "&extra=1",
                    url + "#more", url.replace("?", "/?"), url.replace("https:", "http:"),
                    url.replace("https://", "https://user@"), url.replace("?", ".js?")}) {
                expect(!WeatherPolicy.subresource(denied), "reject extra fields and other paths");
            }
        }
        for (String denied : new String[]{id.replace("123456", "-1"), id + "&id=1", id.replace("zh", "en"),
                query.replace("P6782", "P625"), query.replace("srnamespace=0", "srnamespace=1"),
                query.replace("action=query", "action=edit"), query.replace("North+%26+South", "12.5%2C34.5"),
                search.replace("%E5%B7%B4%E9%BB%8E", "12.5%2C34.5"), search.replace("srlimit=10", "srlimit=99"),
                wiki + "?action=wbsearchentities&search=test&language=zh&uselang=en&limit=8" + suffix,
                query.replace("North+%26+South", "location+12.5+34.5"),
                claim.replace("P1566", "P625"), claim.replace("Q123", "12.5"), claim + "&origin=*",
                labels.replace("props=labels", "props=claims"), labels.replace("Q123%7CQ456", ten.replace("+OR+", "%7C") + "%7CQ11"),
                ids.replace("Q123", "name"), ids.replace("Q123+OR+Q456", ten + "+OR+Q11"),
                ids.replace("education", "company"), ids.replace("query.advanced", "query")}) {
            expect(!WeatherPolicy.subresource(denied), "reject unrelated requests");
        }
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
        checkPlaceLookups(policy);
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
        String search = "https://geocoding-api.open-meteo.com/v1/search";
        String lookup = search + "?name=New+York&count=8&language=zh&format=json&countryCode=US";
        expect(policy.contains(" " + search + " "), "specific search endpoint in the CSP");
        expect(WeatherPolicy.subresource(lookup), "place name lookup");
        expect(!WeatherPolicy.externalCredit(lookup) && !WeatherPolicy.localPage(lookup), "lookup is data only");
        expect(!WeatherPolicy.localOrigin("https://geocoding-api.open-meteo.com"), "no location permission");
        for (String other : new String[]{
                lookup.replace("https:", "http:"), lookup.replace("/search?", "/search/?"),
                lookup.replace("/search?", "/searchMore?"), lookup.replace("/search?", "/other?"),
                lookup.replace(".com/", ".com.example/"), lookup.replace(".com/", ".com:444/"),
                lookup.replace("https://", "https://user@"), lookup + "#fragment"
        }) expect(!WeatherPolicy.subresource(other), "reject unexpected search address");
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
