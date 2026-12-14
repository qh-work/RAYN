#include "services.hpp"
#include <roapi.h>
#include <winstring.h>
#include <wrl/client.h>
#include <windows.foundation.h>
#include <windows.devices.geolocation.h>

namespace rayn {
namespace {
using Microsoft::WRL::ComPtr;
namespace Geo = ABI::Windows::Devices::Geolocation;
using Fix = ABI::Windows::Foundation::IAsyncOperation<Geo::Geoposition*>;
struct Apartment {
    HRESULT hr = RoInitialize(RO_INIT_MULTITHREADED);
    ~Apartment() {
        if (SUCCEEDED(hr))
            RoUninitialize();
    }
};

// Run only on a worker after a click in the city picker. The SDK call requests
// one fix at the default accuracy. There is no PositionChanged subscription.
HRESULT oneFix(Result& task) {
    Apartment apartment;
    if (FAILED(apartment.hr))
        return apartment.hr;
    HSTRING name{};
    constexpr wchar_t className[] = L"Windows.Devices.Geolocation.Geolocator";
    HRESULT hr = WindowsCreateString(className, ARRAYSIZE(className) - 1, &name);
    if (FAILED(hr))
        return hr;
    ComPtr<IInspectable> object;
    hr = RoActivateInstance(name, object.GetAddressOf());
    WindowsDeleteString(name);
    if (FAILED(hr))
        return hr;
    ComPtr<Geo::IGeolocator> source;
    if (FAILED(hr = object.As(&source)))
        return hr;
    ComPtr<Fix> request;
    if (FAILED(hr = source->GetGeopositionAsync(request.GetAddressOf())))
        return hr;
    ComPtr<IAsyncInfo> info;
    if (FAILED(hr = request.As(&info)))
        return hr;
    const auto deadline = GetTickCount64() + 16000;
    for (;;) {
        AsyncStatus status;
        if (FAILED(hr = info->get_Status(&status)))
            return hr;
        if (status != Started)
            break;
        if (task.cancelled || GetTickCount64() >= deadline) {
            info->Cancel();
            return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
        }
        Sleep(150);
    }
    ComPtr<Geo::IGeoposition> position;
    if (FAILED(hr = request->GetResults(position.GetAddressOf())) || !position)
        return FAILED(hr) ? hr : E_FAIL;
    ComPtr<Geo::IGeocoordinate> coord;
    if (FAILED(hr = position->get_Coordinate(coord.GetAddressOf())) || !coord)
        return FAILED(hr) ? hr : E_FAIL;
    double lat, lon;
    if (FAILED(hr = coord->get_Latitude(&lat)) || FAILED(hr = coord->get_Longitude(&lon)))
        return hr;
    task.place = {"device", "当前位置", "", std::round(lat * 100) / 100, std::round(lon * 100) / 100};
    return task.place.valid() ? S_OK : E_FAIL;
}
} // namespace

void locate(Result& task) {
    const HRESULT hr = oneFix(task);
    if (FAILED(hr)) {
        task.error = hr == E_ACCESSDENIED ? "请在 Windows 隐私设置里允许桌面应用使用位置，或手动选择城市。"
                                          : "没有获取到位置，请检查 Windows 定位服务，或手动选择城市。";
    }
}
} // namespace rayn
