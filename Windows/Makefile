# Cross-build a standalone Win32 executable. JSON_INCLUDE may point at a
# nlohmann-json single_include directory. No DLL installation is required.
BUILD ?= out
JSON_INCLUDE ?= $(BUILD)/include
WINCXX ?= x86_64-w64-mingw32-g++
WINDRES ?= x86_64-w64-mingw32-windres
FLAGS = -std=c++17 -Wall -Wextra -Wpedantic -Os -finput-charset=UTF-8 -fexec-charset=UTF-8 \
        -I$(JSON_INCLUDE) -Isrc -fdata-sections -ffunction-sections -MMD -MP
WINFLAGS = $(FLAGS) -DNDEBUG "-ffile-prefix-map=$(JSON_INCLUDE)=include" -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0a00 -DNOMINMAX -DWIN32_LEAN_AND_MEAN
LINK = -mwindows -municode -static -s -Wl,--gc-sections,--no-insert-timestamp,--nxcompat,--dynamicbase,--high-entropy-va
LIBS = -lgdiplus -lgdi32 -luser32 -lwinhttp -lshell32 -lole32 -luuid -ldwmapi -lcomctl32 -lruntimeobject
OBJ = $(addprefix $(BUILD)/,model.o json.o paint.o services.o location.o app.o res.o)
.PHONY: all test
all: $(BUILD)/RAYN.exe

$(BUILD):
	mkdir -p $@
$(BUILD)/places.tsv: tools/places.mjs ../Web/src/china-data.js ../Web/src/preferences.js | $(BUILD)
	node $< $@
$(BUILD)/res.o: res/rayn.rc res/rayn.ico res/rayn.manifest $(BUILD)/places.tsv | $(BUILD)
	$(WINDRES) -Ires -I$(BUILD) $< -O coff -o $@
$(BUILD)/%.o: src/%.cpp Makefile | $(BUILD)
	$(WINCXX) $(WINFLAGS) -c $< -o $@
$(BUILD)/RAYN.exe: $(OBJ)
	$(WINCXX) $(LINK) $^ $(LIBS) -o $@
$(BUILD)/model-test: tests/model.cpp src/model.cpp src/json.cpp src/model.hpp | $(BUILD)
	g++ -std=c++17 -Wall -Wextra -Wpedantic -O1 -I$(JSON_INCLUDE) -Isrc $(filter %.cpp,$^) -o $@
test: $(BUILD)/model-test $(BUILD)/places.tsv
	$< $(BUILD)/places.tsv $(LIVE_FIXTURES)
-include $(OBJ:.o=.d)


# Explicit opt-in. Building this test never sends a network request.
$(BUILD)/network-test.exe: tests/network.cpp $(addprefix $(BUILD)/,services.o model.o json.o location.o)
	$(WINCXX) $(WINFLAGS) -static -s -Wl,--gc-sections,--no-insert-timestamp $^ $(LIBS) -o $@
