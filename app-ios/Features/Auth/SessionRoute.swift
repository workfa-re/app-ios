/// No offline access to member data. Refresh completions are scoped to one account and attempt.
nonisolated struct SessionRoute<ID: Equatable> {
    enum State: Equatable {
        case checking, entry, renewing, retry, reauthenticate, member(ID)
    }

    /// Read from current storage. A temporarily inaccessible keychain is not an empty one.
    enum Snapshot {
        case inaccessible, empty, renewable(ID), valid(ID), signedOut
    }

    enum Result {
        case renewed(ID), unavailable, revoked
    }

    struct Request: Equatable {
        let account: ID
        fileprivate let version: Int
    }

    private(set) var state = State.checking
    private(set) var refresh: Request?
    private var version = 0

    /// Only a new request should trigger a refresh.
    @discardableResult
    mutating func observe(_ snapshot: Snapshot) -> Request? {
        switch snapshot {
        case .valid(let account):
            refresh = nil
            state = .member(account)
        case .signedOut:
            refresh = nil
            state = .entry
        case .empty:
            // An invalidated session goes directly to reauthentication.
            if state == .checking || state == .entry { state = .entry }
            else { state = .reauthenticate }
            refresh = nil
        case .inaccessible:
            refresh = nil
            state = .retry
        case .renewable(let account):
            guard refresh?.account != account else { return nil }
            version += 1
            refresh = Request(account: account, version: version)
            state = .renewing
            return refresh
        }
        return nil
    }

    mutating func finish(_ request: Request, result: Result) {
        guard refresh == request else { return }
        refresh = nil
        switch result {
        case .renewed(let account):
            state = account == request.account ? .member(account) : .retry
        case .unavailable:
            state = .retry
        case .revoked:
            state = .reauthenticate
        }
    }
}
