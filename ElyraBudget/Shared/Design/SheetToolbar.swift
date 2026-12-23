import SwiftUI

extension View {
    /// Head buttons of a sheet: close on the left, checkmark on the right.
    /// Closing after a successful save is up to `onConfirm`, so that questions
    /// can come first.
    ///
    /// - Parameters:
    ///   - cancelTitle: what VoiceOver says for the close button.
    ///   - showsCancel: `false` for a pushed page, which has a back button.
    ///   - values: the fields of an editor. Once they differ from those it
    ///     opened with, closing asks first: by button, back or swipe.
    ///   - holdsOpen: a swipe closes nothing, even without a change.
    ///   - closeWarning: what closing throws away besides the input. With it
    ///     the close button asks even without a change. Needs `values`.
    ///   - onCancel: replaces the plain dismiss.
    ///   - onConfirm: without it there is no checkmark.
    func sheetToolbar(
        confirmTitle: LocalizedStringKey = "Speichern",
        canConfirm: Bool = true,
        cancelTitle: LocalizedStringKey = "Abbrechen",
        showsCancel: Bool = true,
        values: EditorValues? = nil,
        holdsOpen: Bool = false,
        closeWarning: LocalizedStringKey? = nil,
        onCancel: (() -> Void)? = nil,
        onConfirm: (() -> Void)? = nil
    ) -> some View {
        modifier(SheetToolbar(
            confirmTitle: confirmTitle,
            canConfirm: canConfirm,
            cancelTitle: cancelTitle,
            showsCancel: showsCancel,
            values: values,
            holdsOpen: holdsOpen,
            closeWarning: closeWarning,
            onCancel: onCancel,
            onConfirm: onConfirm
        ))
    }
}

private struct SheetToolbar: ViewModifier {
    let confirmTitle: LocalizedStringKey
    let canConfirm: Bool
    let cancelTitle: LocalizedStringKey
    let showsCancel: Bool
    let values: EditorValues?
    let holdsOpen: Bool
    let closeWarning: LocalizedStringKey?
    let onCancel: (() -> Void)?
    let onConfirm: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.captureClose) private var captureClose
    /// Kept from the first time the editor was drawn.
    @State private var opened: EditorValues?
    /// Set while the question is up.
    @State private var closing: Closing?

    private enum Closing {
        /// By the close or back button: this page only.
        case page
        /// By a swipe: the whole sheet, also the one around a pushed editor.
        case sheet
    }

    init(
        confirmTitle: LocalizedStringKey,
        canConfirm: Bool,
        cancelTitle: LocalizedStringKey,
        showsCancel: Bool,
        values: EditorValues?,
        holdsOpen: Bool,
        closeWarning: LocalizedStringKey?,
        onCancel: (() -> Void)?,
        onConfirm: (() -> Void)?
    ) {
        self.confirmTitle = confirmTitle
        self.canConfirm = canConfirm
        self.cancelTitle = cancelTitle
        self.showsCancel = showsCancel
        self.values = values
        self.holdsOpen = holdsOpen
        self.closeWarning = closeWarning
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        _opened = State(initialValue: values)
    }

    private var hasChanges: Bool {
        opened != values
    }

    /// A pushed page whose system back button would not ask.
    private var replacesBack: Bool {
        !showsCancel && hasChanges
    }

    func body(content: Content) -> some View {
        if values == nil {
            bar(content)
        } else {
            bar(content)
                .navigationBarBackButtonHidden(replacesBack)
                .interactiveDismissDisabled(hasChanges || holdsOpen)
                .onDismissAttempt {
                    if hasChanges { closing = .sheet }
                }
                .alert(
                    closeWarning == nil ? Text("Änderungen verwerfen?") : Text("Verwerfen?"),
                    isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }),
                    presenting: closing
                ) { closing in
                    Button("Verwerfen", role: .destructive) { discard(closing) }
                    Button("Weiter bearbeiten", role: .cancel) {}
                } message: { _ in
                    if let closeWarning {
                        Text(closeWarning)
                    }
                }
        }
    }

    private func bar(_ content: Content) -> some View {
        content.toolbar {
            if showsCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button(cancelTitle, systemImage: "xmark") {
                        if hasChanges || closeWarning != nil {
                            closing = .page
                        } else {
                            close()
                        }
                    }
                }
            } else if replacesBack {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Zurück", systemImage: "chevron.backward") { closing = .page }
                }
            }
            if let onConfirm {
                ToolbarItem(placement: .confirmationAction) {
                    confirmButton(onConfirm)
                        .disabled(!canConfirm)
                }
            }
        }
    }

    private func close() {
        if let onCancel {
            onCancel()
        } else {
            dismiss()
        }
    }

    private func discard(_ closing: Closing) {
        if closing == .sheet, let captureClose {
            captureClose.action()
        } else {
            close()
        }
    }

    @ViewBuilder
    private func confirmButton(_ action: @escaping () -> Void) -> some View {
        if #available(iOS 26.0, *) {
            Button(confirmTitle, systemImage: "checkmark", role: .confirm, action: action)
        } else {
            Button(confirmTitle, systemImage: "checkmark", action: action)
                .fontWeight(.semibold)
        }
    }
}
