"""Optional guidance and accessible navigation tests.

From Web, run npm run build and then python3 test/guidance_browser.py.
The project UI runs unchanged. All API responses are intercepted fixtures.
RAYN_GUIDE_SHOTS optionally saves QA screenshots to an existing directory.
"""
import mimetypes
import os
from pathlib import Path
from datetime import datetime, timezone
from email.utils import formatdate
from urllib.parse import urlsplit

from playwright.sync_api import sync_playwright, expect

from browser import BASE, ORIGIN, ROOT, air, weather


INDEX = "https://rayn-weather.majesticshortbread16.chatgpt.site/cma/index.xml"
NOTICE = ("https://alert-hub-hko.s3.amazonaws.com/cn-cma-xx/"
          "2026/12/13/17/10/2026-12-13-17-10-00-000-abcde.xml")
DATE = formatdate(BASE - 300, usegmt=True)
IDENTIFIER = "31000000000000_20261213171000"
FEED = f"""<rss><channel><pubDate>{DATE}</pubDate>
    <item><guid>{IDENTIFIER}</guid><link>{NOTICE}</link>
    <pubDate>{DATE}</pubDate></item></channel></rss>"""
CAP = f"""<alert xmlns="urn:oasis:names:tc:emergency:cap:1.2">
    <identifier>{IDENTIFIER}</identifier><sent>2026-12-13T17:10:00Z</sent>
    <status>Actual</status><scope>Public</scope><msgType>Alert</msgType>
    <info><language>zh-CN</language><severity>Moderate</severity>
    <senderName>测试_签发</senderName>
    <headline>测试区气象台发布测试通报</headline><description>测试原文 &lt;img src="x"&gt;</description>
    <instruction>模拟防御指南</instruction>
    <area><areaDesc>测试区域</areaDesc>
    <geocode><valueName>CPEAS Geographic Code</valueName><value>310000000000</value></geocode>
    </area></info></alert>"""


def exercise(browser, engine, width, height, standalone=False):
    touch = width <= 960
    doc = (ROOT / "dist/RAYN.html").as_uri() if standalone else ORIGIN
    page = browser.new_page(viewport={"width": width, "height": height}, locale="zh-CN",
                            timezone_id="America/Los_Angeles", has_touch=touch, reduced_motion="reduce")
    page.clock.set_fixed_time(BASE)
    page.set_default_timeout(8000)
    failures, queries, official = [], [], []
    page.on("pageerror", lambda error: failures.append(str(error)))

    def intercept(route):
        url = urlsplit(route.request.url)
        if url.scheme == "file":
            assert standalone and url.path == str(ROOT / "dist/RAYN.html")
            route.continue_()
            return
        if url.hostname == "rayn.test":
            assert not standalone
            file = (ROOT / (url.path[1:] or "index.html")).resolve()
            assert file.is_relative_to(ROOT)
            route.fulfill(path=file, content_type=mimetypes.guess_type(file)[0])
            return
        if route.request.url in (INDEX, NOTICE):
            assert route.request.method == "GET"
            assert "referer" not in route.request.headers
            assert "cookie" not in route.request.headers
            official.append(route.request.url)
            if len(official) == 1:
                route.fulfill(status=503, body="offline", headers={"Access-Control-Allow-Origin": "*"})
                return
            route.fulfill(body=FEED if route.request.url == INDEX else CAP,
                          content_type="application/xml", headers={"Access-Control-Allow-Origin": "*"})
            return
        queries.append(url.hostname)
        if url.hostname == "air-quality-api.open-meteo.com":
            data = air(BASE)
        elif url.hostname == "api.open-meteo.com":
            data = weather(BASE)
            data["hourly"]["apparent_temperature"][1] = None
            data["hourly"]["weather_code"][2] = 95
            data["hourly"]["wind_gusts_10m"][4] = 64
        elif url.hostname == "api.weather.gov":
            data = {"type": "FeatureCollection", "features": [{
                "id": "nws-fixture", "properties": {
                    "status": "Actual", "messageType": "Alert", "headline": "Wind advisory",
                    "senderName": "NWS New York NY",
                    "effective": datetime.fromtimestamp(BASE - 60, timezone.utc).isoformat(),
                    "expires": datetime.fromtimestamp(BASE + 2, timezone.utc).isoformat()
                }
            }]}
        else:
            failures.append(url.hostname)
            route.abort()
            return
        route.fulfill(json=data, headers={"Access-Control-Allow-Origin": "*"})

    def verify(name):
        expect(q("#frame")).to_have_attribute("data-page", name)
        page.evaluate("document.fonts.ready")
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth + 1")
        assert not page.evaluate("""() => Array.from(document.querySelectorAll(
            '.guidance-bar button,.guidance-bar strong,.guidance-detail,.wear-hour,.official-site'
        )).some(el => el.scrollWidth > el.clientWidth + 1)""")
        shots = os.environ.get("RAYN_GUIDE_SHOTS")
        if shots:
            label = "file" if standalone else "modules"
            page.screenshot(path=Path(shots) / f"{engine}-{width}-{label}-{name}.png", animations="disabled")

    page.route("**/*", intercept)
    q = page.locator
    click = lambda s: q(s).tap() if touch else q(s).click()
    try:
        page.goto(doc)
        expect(q(".air-link")).to_contain_text("38")
        expect(q(".clothing-link")).to_contain_text("厚外套或羽绒服")
        expect(q(".alerts-link")).to_contain_text("低温风险")
        verify("home")
        for target in [".clothing-link", ".alerts-link"]:
            control = q(target)
            assert control.bounding_box()["height"] >= 44
            assert control.bounding_box()["y"] < height
        click(".clothing-link")
        expect(q(".wear-hour")).to_have_count(6)
        expect(q(".wear-hour").first).to_contain_text("气温 −12°C")
        expect(q(".clothing-detail")).to_contain_text("早晚温差大")
        expect(q(".clothing-detail")).not_to_contain_text("带伞")
        verify("clothing")
        assert sorted(queries) == ["air-quality-api.open-meteo.com", "api.open-meteo.com"]
        assert not official
        page.keyboard.press("Escape")
        expect(q(".clothing-link")).to_be_focused()
        click(".alerts-link")
        expect(q(".risk-reports")).to_contain_text("雷暴")
        expect(q(".risk-reports")).to_contain_text("03:00")
        expect(q(".risk-reports")).to_contain_text("64 km/h")
        expect(q(".risk-reports")).to_contain_text("不代表官方预警")
        expect(q(".official-reports")).to_contain_text("中国气象局")
        expect(q(".official-site")).to_have_attribute("href", "https://www.nmc.cn/publish/alarm.html")
        expect(q(".official-site")).to_have_attribute("rel", "noopener noreferrer")
        expect(q(".official-reports")).to_contain_text("查询失败")
        assert official == [INDEX]
        if touch:
            click(".report-jump")
            expect(q(".official-reports h2")).to_be_focused()
            assert 0 <= q(".official-reports h2").bounding_box()["y"] < height - 80
        click(".back")
        expect(q(".alerts-link")).to_be_focused()
        click(".alerts-link")
        click("[data-go=retry-china]")
        expect(q(".official-reports")).to_contain_text("模拟防御指南")
        expect(q(".official-reports")).to_contain_text("测试区域")
        expect(q(".official-reports .guide-source").last).to_contain_text("发布机构 · 测试区气象台")
        expect(q(".official-reports")).not_to_contain_text("测试_签发")
        expect(q(".official-reports")).to_contain_text("未注明截止时间")
        expect(q(".official-reports")).to_contain_text("不反映当前生效状态")
        expect(q(".official-reports img")).to_have_count(0)
        assert official == [INDEX, INDEX, NOTICE]
        page.evaluate("window.scrollTo(0, 0)")
        verify("alerts")
        click(".back")
        expect(q(".alerts-link")).to_be_focused()
        page.keyboard.press("Enter")
        expect(q(".official-reports")).to_contain_text("模拟防御指南")
        assert official == [INDEX, INDEX, NOTICE]
        page.keyboard.press("Escape")
        expect(q(".alerts-link")).to_be_focused()
        click(".reading")
        expect(q(".tips [data-go=clothing]")).to_be_visible()
        expect(q(".conditions [data-go=alerts]")).to_be_visible()
        verify("conditions")
        click(".tips [data-go=clothing]")
        expect(q("#frame")).to_have_attribute("data-page", "clothing")
        click(".back")
        expect(q("#frame")).to_have_attribute("data-page", "conditions")
        click(".back")
        expect(q("#frame")).to_have_attribute("data-page", "home")
        if width == 390 and not standalone:
            # A record ending between two normal minute ticks must disappear
            # while the user keeps this page open and touches nothing.
            page.goto(ORIGIN + "?city=newyork#alerts")
            expect(q(".official-reports")).to_contain_text("Wind advisory")
            expect(q(".official-reports")).to_contain_text("1 条预警生效中")
            expect(q(".official-reports")).to_contain_text("发布机构 · NWS New York NY")
            page.clock.set_fixed_time(BASE + 2)
            expect(q(".official-reports")).to_contain_text("待复核")
            expect(q(".official-reports")).not_to_contain_text("Wind advisory")
            expect(q(".official-reports")).not_to_contain_text("没有生效")
        assert not failures, failures
    finally:
        page.close()


if __name__ == "__main__":
    with sync_playwright() as engine:
        for name in os.environ.get("RAYN_BROWSERS", "chromium,webkit").split(","):
            browser = getattr(engine, name).launch(headless=True, executable_path=os.environ.get(name.upper() + "_EXECUTABLE"))
            try:
                for width, height in ((1366, 768), (1024, 768), (768, 1024), (390, 844), (320, 640)):
                    exercise(browser, name, width, height)
                    print("PASS", name, width, height, flush=True)
                if name == "webkit":
                    exercise(browser, name, 390, 844, standalone=True)
                    print("PASS", name, "real file:// document with fixture responses", flush=True)
            finally:
                browser.close()
