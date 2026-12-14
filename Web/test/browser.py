"""Optional Playwright regression checks for the real UI, without internet or GPS.

Run with python3 test/browser.py from Web. The only fixtures are inputs to
intercepted providers. The app, styles and media are read directly from disk.
"""
import mimetypes
import os
from pathlib import Path
from datetime import datetime
from urllib.parse import parse_qs, urlsplit

from playwright.sync_api import sync_playwright, expect

ROOT = Path(__file__).resolve().parents[1]
ORIGIN = "https://rayn.test"
# Keep the fixture, the document and every intercepted provider on one clock.
# Starting a real run just before the host's hour change cannot move a cursor.
BASE = int(datetime.fromisoformat("2026-12-14T01:15:00+08:00").timestamp())


def series(first, step, count, values):
    return {"time": [first + i * step for i in range(count)],
            **{key: [value] * count for key, value in values.items()}}


def weather(at=BASE):
    hour = at // 3600 * 3600
    start = (hour + 8 * 3600) // 86400 * 86400 - 8 * 3600
    daily = series(start, 86400, 10, {
        "temperature_2m_max": 3, "temperature_2m_min": -16, "weather_code": 73,
        "precipitation_probability_max": 85, "precipitation_sum": 1.2,
        "wind_speed_10m_max": 28, "wind_gusts_10m_max": 51, "uv_index_max": 1.4,
        "daylight_duration": 36000
    })
    for key, offset in [("sunrise", 7), ("sunset", 17), ("moonrise", 11), ("moonset", 21)]:
        daily[key] = [t + 3600 * offset for t in daily["time"]]
    readings = {
        "temperature_2m": -12.1, "apparent_temperature": -17, "weather_code": 73,
        "precipitation": 0.3, "snowfall": 0.2, "precipitation_probability": 82, "is_day": 0,
        "wind_speed_10m": 23, "wind_gusts_10m": 34, "wind_direction_10m": 45, "visibility": 7000
    }
    return {"timezone": "Asia/Shanghai", "daily": daily, "hourly": series(hour, 3600, 48, readings),
            "current": {**readings, "time": hour, "relative_humidity_2m": 76, "dew_point_2m": -15,
                        "pressure_msl": 1014, "cloud_cover": 91, "uv_index": None}}


def air(at=BASE):
    values = {"european_aqi": 38, "pm2_5": 9, "pm10": 17, "ozone": 86,
              "nitrogen_dioxide": 12, "sulphur_dioxide": 4, "carbon_monoxide": 222.3}
    hour = at // 3600 * 3600
    return {"current": {"time": hour, **values}, "hourly": series(hour, 3600, 24, values)}


def exercise(browser, width, height):
    mobile = width <= 960
    page = browser.new_page(viewport={"width": width, "height": height},
                            locale="zh-CN", timezone_id="America/Chicago", has_touch=mobile,
                            reduced_motion="reduce")
    page.clock.set_fixed_time(BASE)
    page.set_default_timeout(7000)
    failures, calls = [], []
    offline = False
    provider_time = BASE
    page.on("pageerror", lambda e: failures.append(str(e)))

    def intercept(route):
        url = urlsplit(route.request.url)
        if url.hostname == "rayn.test":
            requested = (ROOT / (url.path[1:] or "index.html")).resolve()
            assert requested.is_relative_to(ROOT)
            mime = mimetypes.guess_type(requested)[0] or "application/octet-stream"
            route.fulfill(path=requested, content_type=mime)
            return
        calls.append((url.hostname, parse_qs(url.query)))
        if url.hostname == "api.open-meteo.com":
            if offline:
                route.fulfill(status=503, json={"error": True})
                return
            data = weather(provider_time)
        elif url.hostname == "air-quality-api.open-meteo.com":
            data = air(provider_time)
        elif url.hostname == "marine-api.open-meteo.com":
            data = {"current": {"wave_height": None}}
        elif route.request.url == "https://rayn-weather.majesticshortbread16.chatgpt.site/cma/index.xml":
            route.fulfill(status=503, json={"error": True}, headers={"Access-Control-Allow-Origin": "*"})
            return
        elif url.hostname == "geocoding-api.open-meteo.com":
            data = {"results": [{"id": 7878, "name": "厦门", "admin1": "福建省", "country": "中国",
                                 "latitude": 24.48, "longitude": 118.08, "timezone": "Asia/Shanghai"}]}
        else:
            failures.append("Unexpected network request to " + str(url.hostname))
            route.abort()
            return
        route.fulfill(json=data)

    page.route("**/*", intercept)
    page.goto(ORIGIN)
    query = page.locator
    key = page.keyboard.press
    click = (lambda selector: query(selector).tap()) if mobile else (lambda selector: query(selector).click())

    def view(name):
        expect(query("#frame")).to_have_attribute("data-page", name)
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth + 1")
        assert "NaN" not in query("body").inner_text()
        assert "undefined" not in query("body").inner_text()

    try:
        expect(query(".air-link")).to_contain_text("38")
        view("home")
        assert len(calls) == 2
        expect(query(".degree")).to_contain_text("−12")
        expect(query(".hours [data-go=hourly]")).to_have_count(24)
        expect(query(".hours .solar-hour")).to_have_count(2)
        expect(query(".hours button:visible")).to_have_count(26)
        # In the wide layout the hourly forecast uses four equal units.
        # Its lower edge stops just above the daily list and air panel.
        expect(query(".atlas-map")).to_have_count(1)
        # Read all six rectangles in the same layout pass. The fixture uses
        # the real fonts and fluid breakpoints regardless of host locale.
        page.evaluate("document.fonts.ready")
        city, temp, hourly, outlook, air_panel, atlas = page.evaluate("""
            () => ['.current-name','.degree','.next-hours','.next-days','.air-link','.map-link'].map(
                sel => document.querySelector(sel).getBoundingClientRect().toJSON()
            )
        """)
        if width in (1366, 390):
            page.evaluate("""() => {
                window.previousControls = ['.current-name','.hours','.air-link'].map(s=>document.querySelector(s));
            }""")
            page.clock.set_fixed_time(BASE + 60)
            page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
            expect(query(".clock time")).to_have_text("01:16")
            assert page.evaluate("window.previousControls.every(node => node.isConnected)")
            page.clock.set_fixed_time(BASE)
            page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
            expect(query(".clock time")).to_have_text("01:15")
        assert abs((city["x"] + city["width"] / 2) - width/2) < 3
        assert abs((temp["x"] + temp["width"] / 2) - width/2) < 3
        assert temp["y"] >= city["y"] + city["height"] - 1
        assert .28*height < hourly["y"] < .49*height
        assert outlook["y"] >= hourly["y"] + hourly["height"]
        if width >= 1000:
            assert abs(atlas["y"] - hourly["y"]) < 1
            assert abs(air_panel["y"] - outlook["y"]) < 1
            assert abs(atlas["height"] + atlas["y"] - air_panel["y"] - air_panel["height"]) < 2
            assert abs(hourly["x"] - outlook["x"]) < 1
            assert atlas["x"] > hourly["x"] + hourly["width"]
            assert abs(atlas["width"] - air_panel["width"]) < 1
            assert air_panel["x"] > outlook["x"] + outlook["width"]
        elif width < 680:
            assert air_panel["y"] >= outlook["y"] + outlook["height"]
            assert atlas["y"] >= air_panel["y"] + air_panel["height"]
        else:
            assert abs(air_panel["y"] - hourly["y"]) < 1
            assert abs(outlook["x"] - hourly["x"]) < 1
        assert query(".atlas-city").count() >= 3
        expect(query(".atlas-value")).to_contain_text("−12°")
        for metric, value in (("rain", "82%"), ("wind", "23"), ("temperature", "−12°")):
            click(".hour-picker [data-key=" + metric + "]")
            expect(query(".next-hours")).to_have_attribute("data-metric", metric)
            expect(query(".hours .value").first).to_have_text(value)
            expect(query(".hour-picker [data-key=" + metric + "]")).to_have_attribute("aria-pressed", "true")
        assert len(calls) == 2
        expect(query(".outlook-row")).to_have_count(10)
        expect(query(".moon-face")).to_have_count(0)
        if width >= 680:
            assert query(".city").bounding_box()["x"] < width * .15
        else:
            assert query(".city").bounding_box()["x"] > width *.69
            assert query(".city").bounding_box()["y"] > height * .76
        if not mobile:
            query(".city").focus()
            key("ArrowDown")
            expect(query(".reading")).to_be_focused()
        if mobile:
            page.evaluate("window.scrollTo(0,220)")
            assert page.evaluate("window.scrollY") > 0
        click('.outlook-row[data-index="3"]')
        view("day")
        expect(query(".day-actions span")).to_have_text("4 / 10")
        # The fixture publishes only two days of hourly readings.
        expect(query(".summary-only .day-data")).to_be_visible()
        expect(query(".probe-input")).to_have_count(0)
        click(".back")
        view("home")
        expect(query('.outlook-row[data-index="3"]')).to_be_focused()
        if mobile:
            assert page.evaluate("window.scrollY") > 0
        click(".next-days .tile-head")
        view("daily")
        expect(query(".day-row")).to_have_count(10)
        click("nav [data-go=home]")
        view("home")
        click(".next-hours .tile-head")
        view("hourly")
        click("nav [data-go=home]")
        view("home")
        click(".wind-link")
        view("day")
        expect(query(".metric-select select")).to_have_value("wind")
        expect(query(".probe-value")).to_have_text("23 km/h")
        click('.date-strip [data-index="1"]')
        expect(query(".day-actions span")).to_have_text("2 / 10")
        slider = query(".probe-input")
        slider.focus()
        key("End")
        expect(slider).to_have_value("23")
        key("ArrowLeft")
        expect(slider).to_have_value("22")
        expect(query(".probe-caption")).to_contain_text("22:00")
        query(".metric-select select").select_option("precipitation")
        expect(query(".probe-value")).to_have_text("82%")
        expect(query(".plot-drawing rect")).to_have_count(24)
        expect(slider).to_have_value("22")
        if width == 390:
            slider.evaluate("e=>{window.previousProbe=e}")
            page.clock.set_fixed_time(BASE + 60)
            page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
            expect(query(".clock time")).to_have_text("01:16")
            assert slider.evaluate("e=>window.previousProbe===e")
            page.clock.set_fixed_time(BASE)
            page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
            expect(query(".clock time")).to_have_text("01:15")
        box = slider.bounding_box()
        x, y = box["x"] + .4 * box["width"], box["y"] + .5 * box["height"]
        if mobile:
            page.touchscreen.tap(x, y)
        else:
            page.mouse.move(x, y, steps=4)
        expect(slider).to_have_value("9")
        click(".day-moon")
        view("moon")
        key("Escape")
        view("day")
        expect(slider).to_have_value("9")
        expect(query(".metric-select select")).to_have_value("precipitation")
        expect(query(".day-moon")).to_be_focused()
        key("Escape")
        view("home")
        expect(query(".wind-link")).to_be_focused()
        click(".reading")
        view("conditions")
        expect(query(".details-grid")).to_contain_text("—")
        click(".back")
        view("home")
        click(".air-link")
        view("air")
        expect(query("[data-go=aqpoint]")).to_have_count(24)
        click("[data-go=pollutant][data-key=pm25]")
        expect(query("[data-go=pollutant][data-key=pm25]")).to_have_attribute("aria-pressed", "true")
        click('[data-go=aqpoint][data-index="10"]')
        expect(query('[data-go=aqpoint][data-index="10"]')).to_have_attribute("aria-pressed", "true")
        if width == 1366:
            focus = query('[data-go=aqpoint][data-index="10"]')
            focus.focus()
            instant = focus.get_attribute("data-instant")
            base = BASE
            page.clock.set_fixed_time(base + 3600)
            page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
            moved = query('[data-go=aqpoint][data-index="9"]')
            expect(moved).to_be_focused()
            expect(moved).to_have_attribute("aria-pressed","true")
            expect(moved).to_have_attribute("data-instant",instant)
            page.clock.set_fixed_time(base)
            page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
            expect(focus).to_be_focused()
        click("nav [data-go=home]")
        if query(".hours").evaluate("e=>e.scrollWidth > e.clientWidth"):
            query('.hour[data-index="17"]').scroll_into_view_if_needed()
            left=query(".hours").evaluate("e=>e.scrollLeft")
            assert left>150
            click('.hour[data-index="17"]')
            view("hourly")
            page.go_back()
            view("home")
            expect(query('.hour[data-index="17"]')).to_be_focused()
            assert query(".hours").evaluate("e=>e.scrollLeft")>150
        click('.hour[data-index="4"]')
        view("hourly")
        expect(query('[data-go=point][data-index="4"]')).to_have_attribute("aria-pressed", "true")
        expect(query(".plot-hour")).to_have_count(24)
        if not mobile:
            query('[data-go=point][data-index="4"]').focus()
            key("ArrowRight")
            expect(query('[data-go=point][data-index="5"]')).to_be_focused()
            if width == 1366:
                point = query('[data-go=point][data-index="5"]')
                instant = point.get_attribute('data-instant')
                before = query('.hour-stamp').inner_text()
                base = BASE
                page.clock.set_fixed_time(base + 3600)
                page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
                target = query('[data-go=point][data-index="4"]')
                expect(target).to_be_focused()
                expect(target).to_have_attribute('aria-pressed','true')
                expect(target).to_have_attribute('data-instant', instant)
                assert query('.hour-stamp').inner_text() == before
                page.clock.set_fixed_time(base)
                page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
                expect(point).to_be_focused()
        click("nav [data-go=daily]")
        view("daily")
        expect(query(".day-row")).to_have_count(10)
        click('.day-row[data-index="3"]')
        view("day")
        query('[data-key=next]').focus()
        for index in (5, 6):
            key("Enter")
            expect(query(".day-actions span")).to_have_text(f"{index} / 10")
            expect(query('[data-key=next]')).to_be_focused()
        key("Escape")
        view("daily")
        expect(query('.day-row[data-index="5"]')).to_have_attribute("aria-pressed", "true")
        click("nav [data-go=sky]")
        view("sky")
        expect(query(".moon-face")).to_be_visible()
        if not mobile:
            query('[data-go=moon]').focus()
            key("ArrowLeft")
            expect(query('[data-go=sun]')).to_be_focused()
        click("[data-go=moon]")
        view("moon")
        expect(query(".phase-date")).to_have_count(14)
        click('.phase-date[data-index="13"]')
        expect(query('.phase-date[data-index="13"]')).to_have_attribute("aria-pressed", "true")
        click(".gear")
        click('[data-choice=fahrenheit][data-value=true]')
        click('[data-choice=twelve][data-value=true]')
        click('[data-panel=about]')
        key("Escape")
        expect(query("#panel-title")).to_have_text("设置")
        page.go_back()
        expect(query("#panel")).not_to_be_visible()
        view("moon")
        expect(query(".unit")).to_have_text("°F")
        click("nav [data-go=daily]")
        click(".logo")
        query("#city-search").fill("厦门")
        expect(query("[data-select]")).to_have_count(7)
        key("Enter")
        expect(query("#panel")).not_to_be_visible()
        expect(query(".logo")).to_contain_text("厦门")
        expect(query(".day-row")).to_have_count(10)
        view("daily")
        click("nav [data-go=home]")
        expect(query(".city")).to_contain_text("厦门")
        offline = True
        click(".refresh")
        expect(query("footer .status")).to_contain_text("更新失败")
        expect(query(".reading")).to_be_visible()
        offline = False
        click(".refresh")
        expect(query("footer .status")).to_contain_text("已更新")
        click(".city")
        click(".save-star >> nth=0")
        click(".panel-close")
        expect(query("#panel")).not_to_be_visible()
        page.reload()
        expect(query(".city")).to_contain_text("厦门")
        expect(query(".unit")).to_have_text("°F")
        if width == 390:
            # Favourites change while the weather view is behind the drawer.
            # No refresh or clock tick should be required to update the dots.
            click(".city")
            click('[aria-label="收藏北京"]')
            click('[aria-label="收藏深圳"]')
            click(".panel-close")
            expect(query("#panel")).not_to_be_visible()
            expect(query("#city-pages [data-go=city-page]")).to_have_count(3)
            click(".city")
            click('[aria-label="取消收藏北京"]')
            click(".panel-close")
            expect(query("#panel")).not_to_be_visible()
            expect(query("#city-pages [data-go=city-page]")).to_have_count(2)
            expect(query('#city-pages [aria-label="切换至北京"]')).to_have_count(0)
            click('#city-pages [aria-label="切换至深圳"]')
            expect(query(".current-name")).to_have_text("深圳")
            assert any(params.get("latitude") == ["22.5431"] for host, params in calls)
            # An offline tab should remember a network recovery that happened
            # in the background. Only foregrounding the page may trigger a fetch.
            offline = True
            click(".refresh")
            expect(query("footer .status")).to_contain_text("更新失败")
            offline = False
            page.evaluate("""() => {
                Object.defineProperty(document, "hidden", {value: true, configurable:true});
                document.dispatchEvent(new Event('visibilitychange'));
                window.dispatchEvent(new Event('online'));
                delete document.hidden;
                document.dispatchEvent(new Event('visibilitychange'));
            }""")
            expect(query("footer .status")).to_contain_text("已更新")
            # A stale copy may explain when a reading was obtained. It cannot
            # serve as a current forecast or offer a present-tense advisory.
            base = BASE
            offline = True
            page.clock.set_fixed_time(base + 49 * 3600)
            page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
            expect(query("main")).to_contain_text("上次天气记录")
            expect(query("footer .status")).to_contain_text("数据已过期")
            expect(query(".hours")).to_have_count(0)
            expect(query(".reading")).to_have_count(0)
            assert query(".gear").evaluate("e=>e.getBoundingClientRect().right<=innerWidth")
            page.clock.set_fixed_time(base)
            offline = False
            click("main .primary")
            expect(query(".current-name")).to_have_text("深圳")
        if width in (390, 1366):
            for name in ("air", "alerts", "marine"):
                offline = True
                page.goto(ORIGIN + "?city=shanghai&retry=" + name + "#" + name)
                expect(query("main .primary")).to_have_text("重试")
                expect(query("footer .status")).to_contain_text("更新失败")
                offline = False
                click("main .primary")
                expect(query("main .subhead")).to_be_visible()
                view(name)
                expect(query("main")).not_to_contain_text("暂时无法获取")
        if width == 390:
            def advance(seconds):
                nonlocal provider_time
                provider_time += seconds
                page.clock.set_fixed_time(provider_time)
                page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
                page.wait_for_function(
                    "t => Date.parse(document.querySelector('.clock time').dateTime) === t * 1000",
                    arg=provider_time)
                expect(query("footer .status")).to_have_text("已更新")

            # Back must follow the chosen instant even if the forecast window
            # moved while another scene was in front.
            for scene, link, point in [
                ("hourly", '.hour[data-index="8"]', "point"),
                ("air", ".air-link", "aqpoint")
            ]:
                click("nav [data-go=home]")
                click(link)
                view(scene)
                if scene == "air":
                    click("[data-go=pollutant][data-key=pm25]")
                    click('.air-point[data-index="8"]')
                chosen = query(f"[data-go={point}][aria-pressed=true]")
                expect(chosen).to_have_attribute("data-index", "8")
                instant = chosen.get_attribute("data-instant")
                click("nav [data-go=daily]")
                view("daily")
                advance(3600)
                page.go_back()
                view(scene)
                expect(chosen).to_have_attribute("data-instant", instant)
                expect(chosen).to_have_attribute("data-index", "7")
                expect(chosen).to_be_focused()

            # An earlier city's air selection must not reappear for Beijing.
            click("nav [data-go=daily]")
            click(".logo")
            click('[data-select]:has-text("北京")')
            expect(query(".logo")).to_contain_text("北京")
            page.go_back()
            view("air")
            expect(query(".air-index")).to_have_attribute("aria-pressed", "true")
            expect(query(".air-point[aria-pressed=true]")).to_have_attribute("data-index", "0")

            click("nav [data-go=home]")
            click('.outlook-row[data-index="1"]')
            view("day")
            date = query('.date-strip [aria-pressed=true]')
            instant = date.get_attribute("data-instant")
            query(".metric-select select").select_option("wind")
            query(".probe-input").focus()
            key("End")
            expect(query(".probe-input")).to_have_value("23")
            # Touch-only WebKit can send a compatibility mouse move at the
            # last tap position when the chart scrolls under that position.
            query(".probe-input").evaluate("""e => {
                const r = e.getBoundingClientRect();
                e.dispatchEvent(new PointerEvent('pointermove', {
                    bubbles: true, pointerType: 'mouse', clientX: r.left + r.width / 2
                }));
            }""")
            expect(query(".probe-input")).to_have_value("23")
            click(".day-moon")
            view("moon")
            advance(24 * 3600)
            click(".back")
            view("day")
            expect(date).to_have_attribute("data-instant", instant)
            expect(date).to_have_attribute("data-index", "0")
            expect(query(".metric-select select")).to_have_value("wind")
            expect(query(".probe-input")).to_have_value("23")

            # On reload both the clock and the session counter can repeat.
            # The new document starts in the newly saved city.
            page.goto(ORIGIN)
            click(".wind-link")
            click('.date-strip [data-index="1"]')
            click(".day-moon")
            click(".logo")
            click('[aria-label="收藏北京"]')
            click('[data-select]:has-text("北京")')
            expect(query(".logo")).to_contain_text("北京")
            page.reload()
            expect(query(".logo")).to_contain_text("北京")
            page.go_back()
            view("day")
            expect(date).to_have_attribute("data-index", "0")
            expect(query(".metric-select select")).to_have_value("temperature")
        assert not failures, failures
    finally:
        page.close()


if __name__ == "__main__":
    with sync_playwright() as engine:
        for name in os.environ.get("RAYN_BROWSERS", "chromium,webkit").split(","):
            browser_type = getattr(engine, name)
            binary = os.environ.get(name.upper() + "_EXECUTABLE")
            browser = browser_type.launch(headless=True, executable_path=binary)
            try:
                for size in [(1920, 1080), (1366, 768), (1024, 768), (768, 1024), (390, 844), (320, 640)]:
                    exercise(browser, *size)
                    print("PASS", name, *size, flush=True)
            finally:
                browser.close()
