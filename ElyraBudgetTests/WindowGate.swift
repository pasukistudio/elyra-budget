import UIKit
@testable import ElyraBudget

/// The windows, the key window and the keyboard are shared by the whole test
/// process. Tests that open a window or move the focus take turns here, also
/// across suites, so that none of them takes the key window or the keyboard
/// from another one in the middle of its check.
@MainActor
final class WindowGate {
    static let shared = WindowGate()

    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var windows: [UIWindow] = []
    private let keyboard = KeyboardState()

    /// Closes the window when the running test is over, together with its
    /// keyboard. Hiding it is not enough: its keyboard may only come up, and
    /// be put away again, while the next test is already running.
    func closeWhenDone(_ window: UIWindow) {
        windows.append(window)
    }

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
        do {
            let result = try await body()
            await cleanUp()
            return result
        } catch {
            await cleanUp()
            throw error
        }
    }

    /// The next test starts with the keyboard at rest. A keyboard still on its
    /// way up is waited for first, as one closed that early may come up late.
    /// Without a keyboard on the screen (hardware keyboard) the waits just end.
    private func cleanUp() async {
        if UIResponder.focusedTextInput != nil {
            _ = await wait(upTo: 5) { keyboard.phase == .up }
        }
        for window in windows.reversed() {
            window.endEditing(true)
        }
        _ = await wait(upTo: 5) { keyboard.phase == .down }
        for window in windows.reversed() {
            window.isHidden = true
        }
        windows = []
    }
}

/// Where the keyboard on the screen is, as the system reports it.
@MainActor
private final class KeyboardState {
    enum Phase { case down, moving, up }

    private(set) var phase = Phase.down

    init() {
        for (name, phase) in [
            (UIResponder.keyboardWillShowNotification, Phase.moving),
            (UIResponder.keyboardDidShowNotification, .up),
            (UIResponder.keyboardWillHideNotification, .moving),
            (UIResponder.keyboardDidHideNotification, .down),
        ] {
            // Never removed: the gate lives as long as the test process.
            _ = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.phase = phase }
            }
        }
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
