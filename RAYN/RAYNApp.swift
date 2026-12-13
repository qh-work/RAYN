import SwiftUI

@main
@MainActor
struct RAYNApp: App {
    #if DEBUG
    @State private var appState = UITestWeather.makeAppState()
    #else
    @State private var appState = AppState()
    #endif
    @Environment(\.scenePhase) private var scenePhase

    private var hostingUnitTests: Bool {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil && environment["RAYN_CAPTURE_LOCATION"] == nil
        #else
        return false
        #endif
    }

    var body: some Scene {
        WindowGroup {
            if hostingUnitTests {
                // The hosted test bundle can inspect assets without initiating
                // location permission prompts or contacting weather providers.
                Color.clear
            } else {
                BroadcastView().environment(appState)
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // The permission prompt temporarily makes the app inactive.
            // Leave that in-flight request alone until the app backgrounds.
            if phase != .inactive { appState.setActive(phase == .active) }
        }
    }
}
