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

    /// The person went to another field: the request is over. `initial` had the
    /// focus before and does not count.
    @MainActor
    static func isTakenByAnother(initial: UIResponder?, focused: Bool) -> Bool {
        guard !focused, let current = UIResponder.focusedTextInput else { return false }
        return current !== initial
    }
}

extension UIResponder {
    private static weak var reported: UIResponder?

    /// The text field or view that has the keyboard, if any.
    @MainActor
    static var focusedTextInput: UIResponder? {
        reported = nil
        // Sent without a target, an action goes to the first responder.
        UIApplication.shared.sendAction(#selector(reportAsFirst), to: nil, from: nil, for: nil)
        return reported is UITextInput ? reported : nil
    }

    @objc private func reportAsFirst() {
        UIResponder.reported = self
    }
}

/// A text field that opens the keyboard by itself once it is on screen.
final class FocusingTextField: UITextField {
    var focusesOnAppear = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, focusesOnAppear else { return }
        focusesOnAppear = false
        takeFocus(attemptsLeft: InitialFocus.attempts, held: 0, initial: UIResponder.focusedTextInput)
    }

    private func takeFocus(attemptsLeft: Int, held: Int, initial: UIResponder?) {
        guard attemptsLeft > 0, held < InitialFocus.settled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + InitialFocus.interval) { [weak self] in
            guard let self else { return }
            let focused = isFirstResponder
            guard !InitialFocus.isTakenByAnother(initial: initial, focused: focused) else { return }
            if !focused, window != nil { becomeFirstResponder() }
            takeFocus(attemptsLeft: attemptsLeft - 1, held: focused ? held + 1 : 0, initial: initial)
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
    @State private var request = Request()

    /// A class, so that the loop and the notification see the same at once.
    private final class Request {
        var asked = false
        /// The field behind this view, once it has the keyboard.
        weak var own: AnyObject?
        /// Only once: not again after a sheet above the field was closed, and
        /// not after the person went to another field.
        var isOver = false

        func editingBegan(in field: AnyObject) {
            if asked, own == nil {
                own = field
            } else if field !== own {
                isOver = true
            }
        }
    }

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) {
                if wanted, let field = $0.object as AnyObject? { request.editingBegan(in: field) }
            }
            .task {
                guard wanted, !request.isOver else { return }
                var held = 0
                for _ in 0..<InitialFocus.attempts {
                    try? await Task.sleep(for: .seconds(InitialFocus.interval))
                    if Task.isCancelled { return }
                    held = isFocused ? held + 1 : 0
                    if request.isOver || held >= InitialFocus.settled { break }
                    request.asked = true
                    isFocused = true
                }
                request.isOver = true
            }
    }
}
