"""Exercise the web client's geolocation bridge using simulated callbacks only."""
import mimetypes
import os
from urllib.parse import parse_qs, urlsplit

from playwright.sync_api import sync_playwright, expect
from browser import BASE, ROOT, ORIGIN, air, weather


def exercise(browser, name, width, clipboard):
    page = browser.new_page(viewport={"width": width, "height": 690}, has_touch=True,
                            locale="zh-CN", timezone_id="Asia/Shanghai", reduced_motion="reduce")
    page.set_default_timeout(5500)
    page.clock.set_fixed_time(BASE)
    failures, points = [], []
    page.on("pageerror", lambda e: failures.append(str(e)))

    def intercept(route):
        url = urlsplit(route.request.url)
        if url.hostname == "rayn.test":
            file = (ROOT / (url.path[1:] or "index.html")).resolve()
            assert file.is_relative_to(ROOT)
            route.fulfill(path=file, content_type=mimetypes.guess_type(file)[0] or "application/octet-stream")
        elif url.hostname == "api.open-meteo.com":
            params = parse_qs(url.query)
            points.append((float(params["latitude"][0]), float(params["longitude"][0])))
            route.fulfill(json=weather(BASE))
        elif url.hostname == "air-quality-api.open-meteo.com":
            route.fulfill(json=air(BASE))
        elif url.hostname == "marine-api.open-meteo.com":
            route.fulfill(json={"current": {"wave_height": None}})
        else:
            failures.append(url.hostname)
            route.abort()

    page.route("**/*", intercept)
    page.add_init_script("""
        window.calls = [];
        Object.defineProperty(navigator, 'geolocation', { value: {
            getCurrentPosition(ok, fail) { calls.push('get'); fail({ code: 2 }); },
            watchPosition(ok, fail) {
                calls.push('retry');
                setTimeout(() => ok({ coords: { latitude: 35.6153, longitude: -120.4224 } }), 20);
                return 3;
            },
            clearWatch(id) { calls.push(id); }
        }});
        Object.defineProperty(navigator, 'clipboard', { value: {
            async writeText(text) {
                if (!CLIPBOARD) throw new Error('disabled');
                window.copied = text;
            }
        }});
    """.replace("CLIPBOARD", str(clipboard).lower()))
    find = page.locator
    try:
        page.goto(ORIGIN + "/?q=private#locate")
        expect(find("#city-search")).to_be_visible()
        assert page.evaluate("window.calls") == []
        find('[data-panel="locate"]').click()
        expect(find("#panel [role=status]")).to_contain_text("暂时没有返回")
        assert find("#city-results").evaluate("el => el.scrollWidth <= el.clientWidth + 1")
        find('[data-panel="copy-location"]').click()
        if clipboard:
            expect(find("#panel [role=status]")).to_contain_text("已复制")
            assert page.evaluate("window.copied") == ORIGIN + "/#locate"
        else:
            expect(find(".location-help input")).to_have_value(ORIGIN + "/#locate")
        find('[data-panel="retry-location"]').click()
        expect(find("#city-search")).not_to_be_visible()
        expect(find(".current-name")).to_have_text("当前位置")
        assert page.evaluate("window.calls") == ["get", "retry", 3]
        page.wait_for_function("document.querySelector('.current-temp, .place-temp, footer .status') !== null")
        assert (35.62, -120.42) in points, points
        assert "35.62" not in page.url and "35.62" not in page.evaluate("JSON.stringify(localStorage)")
        assert not failures, failures
        print("PASS location", name, width, "clipboard", clipboard, flush=True)
    finally:
        page.close()


if __name__ == "__main__":
    with sync_playwright() as engine:
        for name in os.environ.get("RAYN_BROWSERS", "chromium,webkit").split(","):
            browser = getattr(engine, name).launch(headless=True, executable_path=os.getenv(name.upper()+"_EXECUTABLE"))
            try:
                for width, clipboard in [(320, False), (430, True)]:
                    exercise(browser, name, width, clipboard)
            finally:
                browser.close()
