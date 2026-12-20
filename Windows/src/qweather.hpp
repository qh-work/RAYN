#pragma once
#include "model.hpp"
#include <string>

namespace rayn {
std::string qweatherPath(const Place& place, const char* resource);
std::string qweatherToOpenMeteo(const std::string& currentBody, const std::string& hourlyBody,
                                const std::string& dailyBody);
} // namespace rayn
