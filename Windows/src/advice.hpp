#pragma once
#include "model.hpp"

namespace rayn {
struct Risk {
    std::string title, time, action;
};
struct Advice {
    std::string grade, outfit, layer, conditions, extra;
    std::vector<Risk> risks;
    // Array indices, never pointers into the mutable weather snapshot.
    std::vector<size_t> hours;
    bool complete = false;
};
int clothingLevel(double celsius);
const char* clothingName(double celsius);

// Derived locally from the same current conditions and hourly forecast.
Advice adviceFor(const Weather& w);
bool freshObservation(const Weather& w, int64_t now);
std::string mainlandCode(const Place& place);
bool useNWS(const Place& place);
} // namespace rayn
