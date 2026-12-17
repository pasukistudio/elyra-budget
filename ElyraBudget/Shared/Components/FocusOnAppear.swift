import SwiftUI
import UIKit

/// A field asked to take the focus while its sheet or page is still sliding in
/// is often refused without a word. So the request is repeated until the focus
/// stays.
enum InitialFocus {
    static let interval: TimeInterval = 0.1
    /// About two and a half seconds in all.
    static let attempts = 25
    /// Checks in a row that must find the field focused.
    static let settled = 3
}

/// A text field that opens the keyboard by itself once it is on screen.
final class FocusingTextField: UITextField {
    var focusesOnAppear = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, focusesOnAppear else { return }
        focusesOnAppear = false
        takeFocus(attemptsLeft: InitialFocus.attempts, held: 0)
    }

    private func takeFocus(attemptsLeft: Int, held: Int) {
        guard attemptsLeft > 0, held < InitialFocus.settled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + InitialFocus.interval) { [weak self] in
            guard let self else { return }
            let focused = isFirstResponder
            if !focused, window != nil { becomeFirstResponder() }
            takeFocus(attemptsLeft: attemptsLeft - 1, held: focused ? held + 1 : 0)
        }
    }
}

extension View {
    /// The same for a SwiftUI text field.
    func focused(onAppear wanted: Bool) -> some View {
        modifier(FocusOnAppear(wanted: wanted))
    }
}

private struct FocusOnAppear: ViewModifier {
    let wanted: Bool
    @FocusState private var isFocused: Bool
    /// Only once: not again after a sheet above the field was closed.
    @State private var done = false

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .task {
                guard wanted, !done else { return }
                var held = 0
                for _ in 0..<InitialFocus.attempts {
                    try? await Task.sleep(for: .seconds(InitialFocus.interval))
                    if Task.isCancelled { return }
                    held = isFocused ? held + 1 : 0
                    if held >= InitialFocus.settled { break }
                    isFocused = true
                }
                done = true
            }
    }
}
