import UIKit
@testable import ElyraBudget

/// Records how the key window and the first responder change while a focus
/// test runs, so that a failure on a build machine says what happened.
@MainActor
final class FocusTrace {
    private let start = ContinuousClock.now
    private let window: UIWindow
    private let names: [(String, UIResponder)]
    private var last = ""
    private(set) var lines: [String] = []
    private var sampler: Task<Void, Never>?

    private var observers: [NSObjectProtocol] = []

    init(window: UIWindow, names: [(String, UIResponder)]) {
        self.window = window
        self.names = names
        // Begin and end of editing are noted even when the main thread was
        // too busy for the sampler to see the change.
        for (event, notification) in [
            ("began", UITextField.textDidBeginEditingNotification),
            ("ended", UITextField.textDidEndEditingNotification),
        ] {
            observers.append(NotificationCenter.default.addObserver(
                forName: notification, object: nil, queue: nil
            ) { [weak self] note in
                let object = note.object as AnyObject?
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.note("\(self.name(object as? UIResponder)) \(event)")
                    // Sent while the focus is being given up: the calls
                    // that led here say who took it.
                    if event == "ended" {
                        self.lines += Thread.callStackSymbols.prefix(40).map { "    \($0)" }
                    }
                }
            })
        }
        for (event, notification) in [
            ("keyboard will show", UIResponder.keyboardWillShowNotification),
            ("keyboard did show", UIResponder.keyboardDidShowNotification),
            ("keyboard will hide", UIResponder.keyboardWillHideNotification),
            ("keyboard did hide", UIResponder.keyboardDidHideNotification),
        ] {
            observers.append(NotificationCenter.default.addObserver(
                forName: notification, object: nil, queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.note(event) }
            })
        }
    }

    /// Notes the state now, if it differs from the last one noted.
    func note(_ event: String = "") {
        let state = describe()
        guard !event.isEmpty || state != last else { return }
        last = state
        let elapsed = ContinuousClock.now - start
        let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
        lines.append("+\(ms)ms \(event.isEmpty ? "" : "[\(event)] ")\(state)")
    }

    /// Notes every change until stopped.
    func startSampling() {
        sampler = Task { [weak self] in
            while !Task.isCancelled {
                self?.note()
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    func stop() {
        sampler?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        note("end")
    }

    var report: String { "\n" + lines.joined(separator: "\n") }

    private func name(_ responder: UIResponder?) -> String {
        guard let responder else { return "nil" }
        return names.first { $0.1 === responder }?.0 ?? String(describing: type(of: responder))
    }

    private func describe() -> String {
        let scene = window.windowScene
        let windows = scene?.windows ?? []
        let key = windows.first { $0.isKeyWindow }
        let keyName = key === window ? "test" : key.map { "other(\(type(of: $0.rootViewController as Any)))" } ?? "none"
        let firsts = names.filter { $0.1.isFirstResponder }.map(\.0)
        let state = UIApplication.shared.applicationState.rawValue
        let sceneState = scene?.activationState.rawValue ?? -1
        let visible = windows.filter { !$0.isHidden }.count
        return "key=\(keyName) first=\(firsts) reported=\(name(UIResponder.focusedTextInput))"
            + " app=\(state) scene=\(sceneState) visibleWindows=\(visible)/\(windows.count)"
    }
}
