import SwiftUI

extension View {
    /// Head buttons of a sheet: close on the left, checkmark on the right.
    /// Closing after a successful save is up to `onConfirm`, so that questions
    /// can come first.
    ///
    /// - Parameters:
    ///   - cancelTitle: what VoiceOver says for the close button.
    ///   - showsCancel: `false` for a pushed page, which has a back button.
    ///   - onCancel: replaces the plain dismiss, e.g. to ask about changes.
    ///   - onConfirm: without it there is no checkmark.
    func sheetToolbar(
        confirmTitle: LocalizedStringKey = "Speichern",
        canConfirm: Bool = true,
        cancelTitle: LocalizedStringKey = "Abbrechen",
        showsCancel: Bool = true,
        onCancel: (() -> Void)? = nil,
        onConfirm: (() -> Void)? = nil
    ) -> some View {
        modifier(SheetToolbar(
            confirmTitle: confirmTitle,
            canConfirm: canConfirm,
            cancelTitle: cancelTitle,
            showsCancel: showsCancel,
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
    let onCancel: (() -> Void)?
    let onConfirm: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.toolbar {
            if showsCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button(cancelTitle, systemImage: "xmark") {
                        if let onCancel {
                            onCancel()
                        } else {
                            dismiss()
                        }
                    }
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
