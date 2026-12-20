# Cross-build a standalone Win32 executable. JSON_INCLUDE may point at a
# nlohmann-json single_include directory. No DLL installation is required.
BUILD ?= out
JSON_INCLUDE ?= $(BUILD)/include
WINCXX ?= x86_64-w64-mingw32-g++-win32
WINLINK ?=
OPTIMIZE ?= -Oz
WINDRES ?= x86_64-w64-mingw32-windres
FLAGS = -std=c++17 -Wall -Wextra -Wpedantic $(OPTIMIZE) -fno-rtti -DJSON_NO_IO=1 -finput-charset=UTF-8 -fexec-charset=UTF-8 \
        -I$(JSON_INCLUDE) -Isrc -I$(BUILD) -fdata-sections -ffunction-sections -MMD -MP
WINFLAGS = $(FLAGS) -DNDEBUG "-ffile-prefix-map=$(JSON_INCLUDE)=include" -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0a00 -DNOMINMAX -DWIN32_LEAN_AND_MEAN
LINK = -mwindows -municode -static -s -Wl,--gc-sections,--no-insert-timestamp,--nxcompat,--dynamicbase,--high-entropy-va
LIBS = -lgdiplus -lgdi32 -luser32 -lwinhttp -lshell32 -lole32 -luuid -ldwmapi -lcomctl32 -lruntimeobject -lxmllite -lshlwapi
OBJ = $(addprefix $(BUILD)/,model.o directory.o advice.o official.o cma.o json.o paint.o services.o qweather.o location.o app.o res.o)
.PHONY: all test
all: $(BUILD)/RAYN.exe

$(BUILD):
	mkdir -p $@
$(BUILD)/places.inc: tools/places.mjs ../Web/src/china-data.js ../Web/src/preferences.js | $(BUILD)
	node $< $@
$(BUILD)/res.o: res/rayn.rc res/rayn.ico res/rayn.manifest res/notices.txt | $(BUILD)
	$(WINDRES) -Ires -I$(BUILD) $< -O coff -o $@
$(BUILD)/directory.o: $(BUILD)/places.inc
$(BUILD)/%.o: src/%.cpp Makefile | $(BUILD)
	$(WINCXX) $(WINFLAGS) -c $< -o $@
$(BUILD)/RAYN.exe: $(OBJ)
	$(WINCXX) $(WINLINK) $(LINK) $^ $(LIBS) -o $@
$(BUILD)/model-test: tests/model.cpp src/model.cpp src/json.cpp src/directory.cpp src/official.cpp src/advice.cpp src/official.hpp src/advice.hpp src/model.hpp $(BUILD)/places.inc Makefile | $(BUILD)
	g++ -std=c++17 -Wall -Wextra -Wpedantic -O2 -DJSON_NO_IO=1 -I$(JSON_INCLUDE) -Isrc -I$(BUILD) $(filter %.cpp,$^) -o $@
$(BUILD)/official-test: tests/official.cpp src/official.cpp src/model.cpp src/official.hpp src/model.hpp Makefile | $(BUILD)
	g++ -std=c++17 -Wall -Wextra -Wpedantic -O2 -DJSON_NO_IO=1 -I$(JSON_INCLUDE) -Isrc $(filter %.cpp,$^) -o $@
$(BUILD)/qweather-test: tests/qweather.cpp src/qweather.cpp src/model.cpp src/json.cpp src/official.cpp src/advice.cpp src/qweather.hpp src/qweather_options.hpp src/model.hpp src/advice.hpp src/official.hpp Makefile | $(BUILD)
	g++ -std=c++17 -Wall -Wextra -Wpedantic -O2 -DJSON_NO_IO=1 -I$(JSON_INCLUDE) -Isrc $(filter %.cpp,$^) -o $@
test: $(BUILD)/model-test $(BUILD)/official-test $(BUILD)/qweather-test
	$< $(LIVE_FIXTURES)
	$(BUILD)/official-test $(NWS_FIXTURE)
	$(BUILD)/qweather-test
-include $(OBJ:.o=.d)

# Explicit opt-in. Building this test never sends a network request.
$(BUILD)/network-test.exe: tests/network.cpp $(addprefix $(BUILD)/,services.o advice.o official.o cma.o model.o json.o qweather.o location.o)
	$(WINCXX) $(WINFLAGS) -static -s -Wl,--gc-sections,--no-insert-timestamp $^ $(LIBS) -o $@

# Offline native rendering regression. Does not open a window.
$(BUILD)/paint-test.exe: tests/paint.cpp $(addprefix $(BUILD)/,paint.o directory.o advice.o official.o model.o)
	$(WINCXX) $(WINFLAGS) -static -s -Wl,--gc-sections,--no-insert-timestamp $^ $(LIBS) -o $@

$(BUILD)/cma-test.exe: tests/cma.cpp $(addprefix $(BUILD)/,cma.o official.o model.o)
	$(WINCXX) $(WINFLAGS) -static -s -Wl,--gc-sections,--no-insert-timestamp $^ $(LIBS) -o $@
