"""Offline regression for the live app and the single HTML build. Run after npm run build."""
import mimetypes
import os
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from playwright.sync_api import sync_playwright, expect
from browser import BASE, ROOT, ORIGIN, air, weather


def exercise(browser, engine, width, height, single):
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
        click(".area-link")
        expect(loc(".area-grid button")).to_have_count(31)
        layout()
        click('.area-grid [data-area="32"]')
        expect(loc(".area-grid button")).to_have_count(13)
        layout()
        screenshot("jiangsu")
        click('.area-grid [data-area="320700"]')
        expect(names).to_have_text(["连云港","连云区","海州区","赣榆区","东海县","灌云县","灌南县"])
        click('[data-area="320706"]')
        expect(names.first).to_have_text("海州区")
        expect(loc('button[data-select]').filter(has_text="花果山街道")).to_have_count(1)
        layout()
        screenshot("streets")
        click(".place-privacy")
        click(".panel-back")
        expect(names.first).to_have_text("海州区")
        click(".area-back")
        expect(names).to_have_count(7)
        page.keyboard.press("Escape")
        expect(loc(".area-grid button")).to_have_count(13)
        search.fill("連雲港")
        expect(names).to_have_count(7)
        search.fill("海州区")
        expect(names).to_have_count(2)
        expect(loc("#city-results")).to_contain_text("辽宁省 · 阜新市")
        expect(loc("#city-results")).to_contain_text("江苏省 · 连云港市")
        screenshot("homonyms")
        search.fill("江苏省连云港市海州区花果山街道")
        expect(names).to_have_text(["花果山街道"])
        search.fill("连云港")
        expect(names).to_have_count(7)
        layout()
        screenshot("lianyungang")
        click('[aria-label="收藏海州区"]')
        expect(loc('[aria-label="取消收藏海州区"]')).to_have_count(1)
        assert not lookups, lookups
        online = True
        click('#city-results [data-select]:has-text("海州区")')
        expect(loc(".current-name")).to_have_text("海州区")
        assert weather_points[-1] == ("34.57242","119.13306"), weather_points
        if not single:
            page.reload()
            expect(loc(".current-name")).to_have_text("海州区")
        click(".current-city")
        # An online failure has a route back into the local directory.
        search.fill("Unknowncitytotest")
        expect(loc('#panel [role="status"]')).to_contain_text("在线搜索暂时不可用")
        assert len(lookups) == 1
        search.fill("lianyungang")
        expect(names).to_have_count(7)
        search.press("Enter")
        expect(loc(".current-name")).to_have_text("连云港")
        assert weather_points[-1] == ("34.59057","119.1801")
        page.goto(entry + "?city=cn-320707")
        expect(loc(".current-name")).to_have_text("赣榆区")
        assert weather_points[-1] == ("34.84107","119.12371")
        click(".current-city")
        search.fill("东海牛山")
        expect(names).to_have_text(["牛山街道"])
        assert len(lookups) == 1
        layout()
    finally:
        page.close()


if __name__ == "__main__":
    with sync_playwright() as engine:
        for name in os.environ.get("RAYN_BROWSERS", "chromium,webkit").split(","):
            browser = getattr(engine,name).launch(headless=True,executable_path=os.environ.get(name.upper()+"_EXECUTABLE"))
            try:
                for size in [(390,844,False),(320,640,True),(1366,768,False)]:
                    exercise(browser,name,*size)
                    print("PASS city search",name,*size,flush=True)
            finally:
                browser.close()
