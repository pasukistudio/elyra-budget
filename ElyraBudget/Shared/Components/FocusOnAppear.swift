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
    /// The same as a time. A field that had the focus this long and loses it
    /// was closed or left, however few checks a busy main thread got to.
    static let settleTime = Duration.seconds(interval * Double(settled))

    enum Step: Equatable {
        /// The field has the focus: count it and look again.
        case hold
        /// Nothing to decide now: look again.
        case wait
        /// Ask for the focus.
        case ask
        /// The person went to another field: the request is over.
        case stop
    }

    /// What a field that wants the focus does next. `current` is the text input
    /// that has the keyboard in the key window, `initial` the one that had it
    /// when the field came on screen and does not count.
    static func step(focused: Bool, inKeyWindow: Bool, current: AnyObject?, initial: AnyObject?) -> Step {
        if focused { return .hold }
        // The first responder found is the key window's. While another window
        // is key it says nothing about this one, and asking would take the
        // focus from a field the person chose here.
        guard inKeyWindow else { return .wait }
        if let current, current !== initial { return .stop }
        return .ask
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
    private var focusedSince: ContinuousClock.Instant?
    /// The focus stayed long enough; nothing is asked for any more.
    private var isRequestOver = false

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became, focusedSince == nil { focusedSince = .now }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let had = isFirstResponder
        let resigned = super.resignFirstResponder()
        if had, resigned, let focusedSince {
            if focusedSince.duration(to: .now) >= InitialFocus.settleTime { isRequestOver = true }
            self.focusedSince = nil
        }
        return resigned
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, focusesOnAppear else { return }
        focusesOnAppear = false
        takeFocus(attemptsLeft: InitialFocus.attempts, held: 0, initial: UIResponder.focusedTextInput)
    }

    private func takeFocus(attemptsLeft: Int, held: Int, initial: UIResponder?) {
        guard attemptsLeft > 0, held < InitialFocus.settled, !isRequestOver else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + InitialFocus.interval) { [weak self] in
            guard let self, !isRequestOver else { return }
            // Off screen for a moment: nothing to ask for until it is back.
            let step = window.map {
                InitialFocus.step(
                    focused: self.isFirstResponder,
                    inKeyWindow: $0.isKeyWindow,
                    current: UIResponder.focusedTextInput,
                    initial: initial
                )
            } ?? .wait
            switch step {
            case .stop: return
            case .ask: _ = becomeFirstResponder()
            case .hold, .wait: break
            }
            takeFocus(attemptsLeft: attemptsLeft - 1, held: step == .hold ? held + 1 : 0, initial: initial)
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
        private var ownSince: ContinuousClock.Instant?

        func editingBegan(in field: AnyObject) {
            if asked, own == nil {
                own = field
            } else if field !== own {
                isOver = true
            }
            if field === own { ownSince = .now }
        }

        func editingEnded(in field: AnyObject) {
            guard field === own, let ownSince else { return }
            if ownSince.duration(to: .now) >= InitialFocus.settleTime { isOver = true }
            self.ownSince = nil
        }
    }

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) {
                if wanted, let field = $0.object as AnyObject? { request.editingBegan(in: field) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) {
                if wanted, let field = $0.object as AnyObject? { request.editingEnded(in: field) }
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
