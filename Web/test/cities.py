"""Offline regression for the live app and the single HTML build. Run after npm run build."""
import json
import mimetypes
import os
import subprocess
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from playwright.sync_api import sync_playwright, expect
from browser import BASE, ROOT, ORIGIN, air, weather


def directory_fixture():
    # Load the canonical data directly, independently of the rendered menus.
    # Use the same expected quick picks in the module and single-file clients.
    script = r"""
        import { presets } from './src/preferences.js';
        import { places } from './src/china-data.js';
        const rows = places.trimEnd().split('\n').map(line => line.split('\t'));
        const town = rows.find(([code]) => code.length === 9);
        const district = rows.find(([code]) => code === town[0].slice(0, 6));
        const province = rows.filter(([,p,,part]) => p === town[1] && !part);
        const city = province.find(([,,name]) => name === town[2]);
        const districts = rows.filter(([code,p,c,d]) => code.length === 6 && p === town[1] && c === town[2] && d);
        console.log(JSON.stringify({
            presets: presets.map(place => place.name),
            province: city[0].slice(0, 2), cityCount: province.length,
            city: city[0], names: [city[2].replace(/市$/, ''), ...districts.map(row => row[3])],
            district: district[0], parent: district[3], town: town[3],
            address: town[1] + town[2] + district[3] + town[3]
        }));
    """
    return json.loads(subprocess.check_output(["node", "--input-type=module", "-e", script], cwd=ROOT))


def exercise(browser, engine, width, height, single, catalog):
    page = browser.new_page(viewport={"width": width, "height": height}, has_touch=width <= 530,
                            locale="zh-CN", timezone_id="Europe/Paris", reduced_motion="reduce")
    page.set_default_timeout(5500)
    page.clock.set_fixed_time(BASE)
    failures, weather_points, lookups = [], [], []
    online = False
    page.on("pageerror", lambda e: failures.append(str(e)))
    entry = ORIGIN + "/"
    if single:
        # Some managed Chromium installations prohibit top-level file:// URLs.
        entry = (ROOT / "dist/RAYN.html").as_uri() if engine == "webkit" else ORIGIN + "/dist/RAYN.html"

    def serve(route):
        url = urlsplit(route.request.url)
        if url.scheme == "file":
            route.continue_()
            return
        if url.hostname == "rayn.test":
            requested = (ROOT / (url.path[1:] or "index.html")).resolve()
            assert requested.is_relative_to(ROOT)
            route.fulfill(path=requested, content_type=mimetypes.guess_type(requested)[0] or "application/octet-stream")
            return
        if url.hostname == "geocoding-api.open-meteo.com":
            lookups.append(parse_qs(url.query)["name"][0])
            route.fulfill(status=503, json={"error": True})
            return
        if not online:
            route.abort()
            return
        params = parse_qs(url.query)
        if url.hostname == "api.open-meteo.com":
            assert "city" not in params
            weather_points.append((params["latitude"][0], params["longitude"][0]))
            route.fulfill(json=weather(BASE))
        elif url.hostname == "air-quality-api.open-meteo.com":
            route.fulfill(json=air(BASE))
        elif url.hostname == "marine-api.open-meteo.com":
            route.fulfill(json={"current": {"wave_height": None}})
        else:
            failures.append(str(url.hostname))
            route.abort()

    def screenshot(scene):
        folder = os.environ.get("RAYN_CITY_CAPTURES")
        if folder:
            file = Path(folder) / f"{engine}-{width}-{scene}.png"
            file.parent.mkdir(parents=True, exist_ok=True)
            page.screenshot(path=file, animations="disabled")

    page.route("**/*", serve)
    loc = page.locator
    click = lambda selector: loc(selector).tap() if width <= 530 else loc(selector).click()
    search = loc("#city-search")
    names = loc("#city-results button[data-select] bdi")

    def layout():
        assert loc("#city-results").evaluate("(el) => el.scrollWidth <= el.clientWidth + 1")
        assert not failures, failures

    try:
        # Offline provider failure must not disable switching the first city.
        page.goto(entry)
        expect(loc("footer .status")).to_have_text("更新失败")
        click('main button[data-go=city]')
        expect(names).to_have_text(catalog["presets"])
        assert not parse_qs(urlsplit(page.url).query)
        click(".area-link")
        expect(loc(".area-grid button")).to_have_count(31)
        layout()
        screenshot("provinces")
        # Navigate to a real town using the bundled hierarchy on an offline device.
        click(f'.area-grid [data-area="{catalog["province"]}"]')
        expect(loc(".area-grid button")).to_have_count(catalog["cityCount"])
        layout()
        click(f'.area-grid [data-area="{catalog["city"]}"]')
        expect(names).to_have_text(catalog["names"])
        click(f'[data-area="{catalog["district"]}"]')
        expect(names.first).to_have_text(catalog["parent"])
        expect(loc('button[data-select]').filter(has_text=catalog["town"])).to_have_count(1)
        layout()
        click(".place-privacy")
        click(".panel-back")
        expect(names.first).to_have_text(catalog["parent"])
        click(".area-back")
        expect(names).to_have_text(catalog["names"])
        page.keyboard.press("Escape")
        expect(loc(".area-grid button")).to_have_count(catalog["cityCount"])
        search.fill("廈門")
        expect(names).to_have_count(7)
        search.fill("鼓楼区")
        expect(names).to_have_count(4)
        expect(loc("#city-results")).to_contain_text("江苏省 · 南京市")
        expect(loc("#city-results")).to_contain_text("福建省 · 福州市")
        screenshot("homonyms")
        search.fill(catalog["address"])
        expect(names).to_have_text([catalog["town"]])
        search.fill("厦门")
        expect(names).to_have_count(7)
        layout()
        screenshot("districts")
        click('[aria-label="收藏思明区"]')
        expect(loc('[aria-label="取消收藏思明区"]')).to_have_count(1)
        assert not lookups, lookups
        online = True
        click('#city-results [data-select]:has-text("思明区")')
        expect(loc(".current-name")).to_have_text("思明区")
        assert weather_points[-1] == ("24.45822", "118.07461"), weather_points
        assert not parse_qs(urlsplit(page.url).query)
        if not single:
            page.reload()
            expect(loc(".current-name")).to_have_text("思明区")
        click(".current-city")
        # An online failure has a route back into the local directory.
        search.fill("Unknowncitytotest")
        expect(loc('#panel [role="status"]')).to_contain_text("在线搜索暂时不可用")
        assert len(lookups) == 1
        search.fill("xiamen")
        expect(names).to_have_count(7)
        search.press("Enter")
        expect(loc(".current-name")).to_have_text("厦门")
        assert weather_points[-1] == ("24.47972", "118.08194"), weather_points

        # Shared links can select a place without retaining its ID in a copied URL.
        if entry.startswith("file:"):
            # Local browsers may disallow changing the query via history.replaceState.
            page.goto(entry + "?city=cn-440106")
        else:
            page.goto(entry + "?ref=one&city=cn-440106&ref=two&city=beijing&blank=#hourly")
            expect(loc("#frame")).to_have_attribute("data-page", "hourly")
            expect(loc("footer .status")).to_have_text("已更新")
            current = urlsplit(page.url)
            assert current.path == urlsplit(entry).path
            assert current.fragment == "hourly"
            assert parse_qs(current.query, keep_blank_values=True) == {"ref": ["one", "two"], "blank": [""]}
            click("nav [data-go=home]")
        expect(loc(".current-name")).to_have_text("天河区")
        assert weather_points[-1] == ("23.12714", "113.35608"), weather_points
        click(".current-city")
        search.fill("广东深圳南山")
        expect(names).to_have_text(["南山区"])
        assert len(lookups) == 1
        layout()
        click("#city-results button[data-select]")
        expect(loc(".current-name")).to_have_text("南山区")
        if not entry.startswith("file:"):
            assert parse_qs(urlsplit(page.url).query, keep_blank_values=True) == {"ref": ["one", "two"], "blank": [""]}
    finally:
        page.close()


if __name__ == "__main__":
    catalog = directory_fixture()
    with sync_playwright() as engine:
        for name in os.environ.get("RAYN_BROWSERS", "chromium,webkit").split(","):
            browser = getattr(engine, name).launch(headless=True, executable_path=os.environ.get(name.upper()+"_EXECUTABLE"))
            try:
                for size in [(390, 844, False), (320, 640, True), (1366, 768, False)]:
                    exercise(browser, name, *size, catalog)
                    print("PASS city search", name, *size, flush=True)
            finally:
                browser.close()
