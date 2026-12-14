// Optional Windows integration test. Explicitly uses the public Open-Meteo
// endpoints with a fixed city. No user settings or location API are touched.
#include "services.hpp"
#include <array>
#include <iostream>

int main() {
    using namespace rayn;
    HWND sink = CreateWindowExW(0, L"STATIC", L"RAYN transport test", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr,
                                GetModuleHandleW(nullptr), nullptr);
    if (!sink)
        return 2;
    const Place p{"shanghai", "上海", "中国", 31.2304, 121.4737};
    std::array<Token, 5> active{
        submit(sink, Request::forecast, p), submit(sink, Request::air, p),
        submit(sink, Request::lookup, {}, "Vienna"), submit(sink, Request::bulletins, p),
        submit(sink, Request::bulletins, {"newyork", "纽约", "美国", 40.7128, -74.006})};
    SetTimer(sink, 1, 38000, nullptr);
    int done = 0, verified = 0;
    MSG message{};
    while (done < 5 && GetMessageW(&message, nullptr, 0, 0) > 0) {
        if (message.message == WM_TIMER)
            break;
        if (message.message == completeMessage) {
            for (auto& task : active) {
                if (!task || !task->ready.load(std::memory_order_acquire))
                    continue;
                bool valid = task->error.empty();
                if (task->kind == Request::forecast) {
                    valid = valid && task->weather.valid() && task->weather.hours.size() >= 24 &&
                            task->weather.days.size() == 10;
                    std::cout << "Forecast " << task->weather.hours.size() << " slots, "
                              << task->weather.days.size() << " days";
                } else if (task->kind == Request::air) {
                    valid = valid && task->air.valid();
                    std::cout << "Air " << task->air.time;
                } else if (task->kind == Request::bulletins) {
                    valid = valid && task->official.valid;
                    std::cout << task->place.id << " bulletins " << task->official.items.size()
                              << (task->official.partial ? " (partial)" : "");
                } else {
                    valid = valid && !task->cities.empty();
                    std::cout << "Search " << task->cities.size() << " results";
                }
                std::cout << (valid ? " PASS" : " FAIL") << std::endl;
                if (valid)
                    ++verified;
                ++done;
                task.reset();
            }
        } else
            DispatchMessageW(&message);
    }
    for (auto& pending : active)
        cancel(pending);
    DestroyWindow(sink);
    return verified == 5 ? 0 : 1;
}
