import Combine
import Foundation

/// One in-memory snapshot per signed-in home. Entering Pay reuses the visible card's request.
@MainActor
final class PayOverviewStore: ObservableObject {
    enum State {
        case loading
        case loaded(PayOverview)
        case failed
    }

    private let fetch: @MainActor (PayIdentity) async throws -> PayOverview
    private var current: PayIdentity?
    private var request: Task<Void, Never>?
    @Published private var state: State = .loading

    init(fetch: @escaping @MainActor (PayIdentity) async throws -> PayOverview) {
        self.fetch = fetch
    }

    func visibleState(for identity: PayIdentity?) -> State {
        identity != nil && identity == current ? state : .loading
    }

    func bind(_ identity: PayIdentity?) async {
        guard current != identity else { return }
        request?.cancel()
        request = nil
        current = identity
        state = .loading
        await refresh()
    }

    func refresh() async {
        guard let identity = current else { return }
        if let request {
            await request.value
            return
        }
        if case .failed = state { state = .loading }
        let task = Task { [weak self, fetch] in
            let result: State
            do {
                result = .loaded(try await fetch(identity))
            } catch {
                result = .failed
            }
            guard !Task.isCancelled, let self, self.current == identity else { return }
            self.request = nil
            self.state = result
        }
        request = task
        await task.value
    }
}
