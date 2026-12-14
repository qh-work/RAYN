import Foundation
import Observation

@Observable @MainActor
final class LocationSearch {
    enum State: Equatable {
        case idle, searching, results([LocationSuggestion]), failed
    }

    private(set) var state: State = .idle
    private let provider: LocationSearchProvider
    @ObservationIgnored private var task: Task<Void, Never>?

    init(provider: LocationSearchProvider) { self.provider = provider }

    deinit { task?.cancel() }

    var dataAttributions: [DataAttribution] { provider.dataAttributions }

    func search(_ query: String) {
        reset()
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        state = .searching
        task = Task { [weak self, provider] in
            guard !Task.isCancelled else { return }
            let result: State
            do {
                result = .results(try await provider.suggestions(query: name))
            } catch {
                result = .failed
            }
            guard !Task.isCancelled else { return }
            self?.state = result
            self?.task = nil
        }
    }

    func reset() {
        task?.cancel()
        task = nil
        if state != .idle { state = .idle }
    }
}
