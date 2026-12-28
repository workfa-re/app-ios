// Run from the project root without starting an iOS simulator.
// swiftc app-ios/Features/Auth/SessionRoute.swift Tests/StartRouteTests.swift -o "$TMPDIR/JobBridgeRouteTests" && "$TMPDIR/JobBridgeRouteTests"
private typealias StartRoute = SessionRoute<String>

@main
struct StartRouteTests {
    static func main() {
        var route = StartRoute()
        precondition(route.state == .checking)
        route.observe(.empty)
        precondition(route.state == .entry)
        route.observe(.valid("A"))
        precondition(route.state == .member("A") && route.refresh == nil)
        route.observe(.inaccessible)
        precondition(route.state == .retry)
        let first = route.observe(.renewable("A"))!
        precondition(route.state == .renewing)
        precondition(route.observe(.renewable("A")) == nil)
        route.finish(first, result: .unavailable)
        precondition(route.state == .retry)
        let retry = route.observe(.renewable("A"))!
        route.finish(first, result: .revoked)
        precondition(route.state == .renewing && route.refresh == retry)
        route.finish(retry, result: .renewed("A"))
        precondition(route.state == .member("A"))
        let expired = route.observe(.renewable("A"))!
        route.finish(expired, result: .revoked)
        route.observe(.empty)
        precondition(route.state == .reauthenticate)
        let old = route.observe(.renewable("A"))!
        route.observe(.signedOut)
        route.finish(old, result: .renewed("A"))
        precondition(route.state == .entry)
        let beforeChange = route.observe(.renewable("A"))!
        route.observe(.valid("B"))
        route.finish(beforeChange, result: .renewed("A"))
        precondition(route.state == .member("B"))
        let mismatch = route.observe(.renewable("B"))!
        route.finish(mismatch, result: .renewed("A"))
        precondition(route.state == .retry)
        var cold = StartRoute()
        let launch = cold.observe(.renewable("A"))!
        precondition(cold.state == .renewing)
        cold.observe(.valid("A"))
        cold.finish(launch, result: .unavailable)
        precondition(cold.state == .member("A"))
        print("Alle Prüfungen der Startentscheidung bestanden.")
    }
}
