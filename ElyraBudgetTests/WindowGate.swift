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
