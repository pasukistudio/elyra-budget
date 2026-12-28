import Foundation

/// The windows, the key window and the keyboard are shared by the whole test
/// process. Tests that open a window or move the focus take turns here, also
/// across suites, so that none of them takes the key window or the keyboard
/// from another one in the middle of its check.
@MainActor
final class WindowGate {
    static let shared = WindowGate()

    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run<T>(_ body: () async throws -> T) async rethrows -> T {
        if isBusy {
            await withCheckedContinuation { waiting.append($0) }
        }
        isBusy = true
        defer {
            if waiting.isEmpty {
                isBusy = false
            } else {
                // Handed over directly: the gate stays busy.
                waiting.removeFirst().resume()
            }
        }
        return try await body()
    }
}

/// Waits until the condition holds; a fixed sleep is too short on a slow machine
/// and too long on a fast one. Gives up only when the time is over and
/// the condition was looked at often enough: on a build machine the main thread
/// can stand still for longer than the whole time, and then the app has not
/// had its turn yet either.
@MainActor
func wait(upTo seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(seconds)
    var checks = 0
    while !condition() {
        checks += 1
        if ContinuousClock.now > end, checks > 150 { return false }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}
