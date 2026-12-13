import SwiftUI

struct RadarScene: View {
    let snapshot: WeatherSnapshot
    let playbackCommand: Int
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playback = RadarPlayback()
    @State private var visible = false
    @State private var mountedGeneration: Int?

    private var motionOff: Bool { reduceMotion || appState.settings.reduceMotion }
    private var canLoad: Bool { visible && phase == .active && !appState.showSettings }
    private var mounted: Bool { canLoad && mountedGeneration == playback.generation }

    var body: some View {
        VStack(spacing: 24) {
            if snapshot.radar.isAvailable, !snapshot.radar.frames.isEmpty {
                if let request = playback.request {
                    HStack(spacing: 56) {
                        map(request)
                        controls(request).frame(width: 407)
                    }
                    timeline
                    RadarLegend(frame: playback.displayedFrame ?? request.frame)
                } else {
                    ProgressView("Preparing Live Radar")
                }
            } else {
                unavailable
            }
        }
        .padding(.top, 46)
        .padding(.bottom, 40)
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            suspend()
        }
        .onChange(of: snapshot.radar, initial: true) { _, radar in
            playback.replace(with: radar, autoplay: !motionOff)
        }
        .onChange(of: playbackCommand) { _, _ in if canLoad { playback.toggle() } }
        .onChange(of: motionOff) { _, off in if off { playback.pause() } }
        .onChange(of: canLoad) { _, active in if !active { suspend() } }
        .task(id: canLoad ? playback.generation : nil) {
            guard canLoad, !playback.frames.isEmpty else { return }
            let generation = playback.generation
            do { try await Task.sleep(nanoseconds: RadarPerformancePolicy.mapActivationDelayNanoseconds) }
            catch { return }
            guard !Task.isCancelled, canLoad, playback.generation == generation else { return }
            mountedGeneration = generation
        }
        .task(id: mounted ? playback.pending : nil) {
            guard mounted, let request = playback.pending else { return }
            do { try await Task.sleep(nanoseconds: RadarPerformancePolicy.loadTimeoutNanoseconds) }
            catch { return }
            if !Task.isCancelled { playback.timeout(request) }
        }
        .task(id: mounted ? playback.buffering : nil) {
            // A first tile is enough to show the map and enable scrubbing.
            // Leave time for the slower visible tiles before autoplay, but
            // don't let a missing callback stall the clock indefinitely.
            guard mounted, let receipt = playback.buffering else { return }
            let seconds = receipt.frame.tileDescriptor?.kind == .xyz ? 14 : 6
            do { try await Task.sleep(for: .seconds(seconds)) }
            catch { return }
            if !Task.isCancelled { playback.settled(receipt) }
        }
        .task(id: mounted ? playback.readyToAdvance : nil) {
            guard mounted, let receipt = playback.readyToAdvance else { return }
            do { try await Task.sleep(nanoseconds: RadarPerformancePolicy.initialPlaybackDelayNanoseconds) }
            catch { return }
            if !Task.isCancelled { playback.advance(after: receipt) }
        }
    }

    private func suspend() {
        guard mountedGeneration != nil else { return }
        mountedGeneration = nil
        playback.restart()
    }

    private func map(_ request: RadarPlayback.Request) -> some View {
        ZStack {
            Color(hex: 0x102337)
            if playback.failed {
                VStack(spacing: 20) {
                    Image(systemName: "wifi.exclamationmark").tvType(46)
                    Text("Radar loading failed").tvType(32, .medium)
                    retry
                }
            } else if mounted {
                RadarMap(location: snapshot.location, frame: request.frame, onPresentation: { more in
                    guard mounted, playback.presented(request, loadingMore: more) else { return false }
                    RAYNPerformance.radarFramePresented()
                    return true
                }, onSettled: {
                    playback.settled(request)
                }, onInvalid: {
                    playback.timeout(request)
                })
                .id(request.generation)
            } else {
                ProgressView("Preparing Live Radar").tvType(27)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func controls(_ request: RadarPlayback.Request) -> some View {
        let clock = appState.settings.clock(for: snapshot)
        let displayed = playback.failed ? nil : playback.displayedFrame
        return VStack(alignment: .leading, spacing: 29) {
            Text("Precipitation Playback").tvType(29, .medium).foregroundStyle(Color.raynIce)
                .lineLimit(2).minimumScaleFactor(0.84)
            VStack(alignment: .leading, spacing: 9) {
                Text(clock.time(displayed?.date)).tvType(76, .light).monospacedDigit().singleLine(0.61)
                    .accessibilityIdentifier("radar-frame-time")
                Text(displayed.map { clock.dateLabel($0.date) } ?? "—")
                    .tvType(25).singleLine().foregroundStyle(.white.opacity(0.84))
            }
            HStack(spacing: 16) {
                if let index = playback.displayedIndex, !playback.failed {
                    Text("Frame \(index + 1) of \(playback.frames.count)")
                        .monospacedDigit().singleLine()
                } else if playback.pending != nil {
                    Text("Preparing Live Radar").singleLine()
                } else {
                    Text(verbatim: "—")
                }
                if playback.pending != nil || playback.buffering != nil { ProgressView().controlSize(.small) }
            }
            .tvType(23, .medium)
            .foregroundStyle(.white.opacity(0.78))
            .frame(height: 36)
            HStack(spacing: 20) {
                control("backward.fill", String(localized: "Earlier"), id: "radar-previous") { playback.step(-1) }
                    .disabled(request.index == 0)
                control(playback.isPlaying ? "pause.fill" : "play.fill",
                        playback.isPlaying ? String(localized: "Pause Radar") : String(localized: "Play Radar"),
                        id: "radar-play") { playback.toggle() }
                control("forward.fill", String(localized: "Later"), id: "radar-next") { playback.step(1) }
                    .disabled(request.index == playback.frames.count - 1)
            }
            .disabled(playback.failed || playback.frames.count < 2)
            .focusSection()
            Rule()
            Text("Coverage reflects available radar data")
                .tvType(22).foregroundStyle(.white.opacity(0.75))
                .lineLimit(3).minimumScaleFactor(0.84)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func control(_ symbol: String, _ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).tvType(27).frame(maxWidth: .infinity, minHeight: 72)
        }
        .buttonStyle(FocusButtonStyle(radius: 36, inset: 0, filled: true))
        .accessibilityLabel(Text(title))
        .accessibilityIdentifier(id)
    }

    private var timeline: some View {
        let clock = appState.settings.clock(for: snapshot)
        return HStack(spacing: 28) {
            Text(clock.time(playback.frames.first?.date)).monospacedDigit().singleLine()
                .layoutPriority(1)
            GeometryReader { proxy in
                let span = max(0, proxy.size.width - 22)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.28)).frame(height: 2)
                    ForEach(playback.frames) { frame in
                        Capsule().fill(.white.opacity(0.61)).frame(width: 3, height: 13)
                            .offset(x: span * CGFloat(playback.timeFraction(frame)) - 1.5)
                    }
                    if let frame = playback.displayedFrame, !playback.failed {
                        Circle().fill(Color.raynGold).frame(width: 20, height: 20)
                            .offset(x: span * CGFloat(playback.timeFraction(frame)) - 10)
                    }
                    if let target = playback.pending?.frame {
                        Circle().stroke(.white, lineWidth: 2).frame(width: 20, height: 20)
                            .offset(x: span * CGFloat(playback.timeFraction(target)) - 10)
                    }
                }
                .frame(width: span, height: proxy.size.height)
                .padding(.horizontal, 11)
            }
            .accessibilityHidden(true)
            Text(clock.time(playback.frames.last?.date)).monospacedDigit().singleLine()
                .layoutPriority(1)
        }
        .frame(height: 38)
        .tvType(24, .medium)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("radar-timeline")
    }

    private var retry: some View {
        Button {
            playback.restart()
            appState.weather.refresh([.radar], force: true)
        } label: {
            ActionLabel(title: String(localized: "Retry"), symbol: "arrow.clockwise")
        }
        .buttonStyle(FocusButtonStyle(radius: 32, inset: 0, filled: true))
        .accessibilityIdentifier("radar-retry")
    }

    @ViewBuilder private var unavailable: some View {
        if appState.weather.isRefreshing(.radar) {
            ProgressView("Preparing Live Radar").tvType(30)
        } else {
            VStack(spacing: 24) {
                Image(systemName: "dot.radiowaves.left.and.right").tvType(62).foregroundStyle(Color.raynIce)
                if appState.weather.failures.contains(.radar) {
                    Text("Radar loading failed").tvType(35, .medium)
                } else {
                    Text(snapshot.radar.message ?? String(localized: "No radar imagery is available for this area."))
                        .tvType(31, .medium)
                }
                retry
            }
            .multilineTextAlignment(.center)
        }
    }
}

private struct RadarMap: View {
    let location: SavedLocation
    let frame: RadarFrame
    let onPresentation: (Bool) -> Bool
    let onSettled: () -> Void
    let onInvalid: () -> Void

    private var liveTiles: Bool {
        #if targetEnvironment(simulator)
        #if DEBUG
        ProcessInfo.processInfo.environment["RAYN_SIMULATOR_RADAR"] == "1"
        #else
        false
        #endif
        #else
        true
        #endif
    }

    var body: some View {
        #if DEBUG
        // Do not mount MapKit for a test timeline, even on a physical TV.
        if UITestWeather.isEnabled {
            Text(verbatim: frame.source)
                .tvType(31, .medium)
                .accessibilityIdentifier("ui-test-radar")
                .task(id: frame) { _ = onPresentation(false) }
        } else {
            map
        }
        #else
        map
        #endif
    }

    @ViewBuilder private var map: some View {
        if !liveTiles {
            VStack(spacing: 20) {
                Image(systemName: "map").tvType(59).foregroundStyle(Color.raynIce)
                Text("The simulator does not render live map tiles").tvType(31, .medium)
                Text("Live radar maps appear on Apple TV hardware").tvType(25).foregroundStyle(.white.opacity(0.76))
            }
            .multilineTextAlignment(.center)
            .task(id: frame) { _ = onPresentation(false) }
        } else if let template = frame.tileDescriptor?.urlTemplate ?? frame.tileURLTemplate, !template.isEmpty {
            RadarTileMapView(
                location: location, frameID: frame.id, tileURLTemplate: template,
                maximumZoom: frame.tileDescriptor?.maximumZoom ?? 7,
                tilePixels: frame.tileDescriptor?.tilePixels == 512 ? 512 : 256,
                onMapReady: { RAYNPerformance.radarMapReady() },
                onFramePresented: { id, more in id == frame.id && onPresentation(more) },
                onFrameSettled: { id in if id == frame.id { onSettled() } }
            )
        } else {
            Text("No map tiles are available for this radar frame").tvType(27)
                .task(id: frame) { onInvalid() }
        }
    }
}

private struct RadarLegend: View {
    let frame: RadarFrame
    private let colors: [UInt] = [0x88DDEE, 0x0077AA, 0xFFEE00, 0xFF4400, 0xFFAAFF, 0xFFFFFF]

    var body: some View {
        HStack(spacing: 28) {
            Text("Reflectivity (dBZ)").singleLine().frame(width: 262, alignment: .leading)
            scale.frame(maxWidth: .infinity)
            Text(verbatim: frame.source).singleLine().frame(width: 262, alignment: .trailing)
        }
        .frame(height: 70)
        .tvType(23, .medium)
        .foregroundStyle(.white.opacity(0.83))
    }

    @ViewBuilder private var scale: some View {
        if let descriptor = frame.tileDescriptor, descriptor.palette == .universalBlue {
            HStack(spacing: 0) {
                // Samples from RainViewer's published Universal Blue CSV.
                ForEach(colors.indices, id: \.self) { index in
                    VStack(spacing: 9) {
                        Rectangle().fill(Color(hex: colors[index])).frame(height: 14)
                        Text(verbatim: "\(15 + index * 10)").monospacedDigit()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        } else if let legend = frame.tileDescriptor?.legendURLString, let url = URL(string: legend) {
            // The service supplies a single horizontal 500 × 30 image with
            // printed thresholds. Give it most of the TV's width.
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFit()
                case .empty: ProgressView().controlSize(.small)
                default: Text("Legend unavailable")
                }
            }
        } else {
            Text("Legend unavailable")
        }
    }
}
