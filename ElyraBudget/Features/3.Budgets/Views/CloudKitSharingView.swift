import CloudKit
import os
import SwiftData
import SwiftUI

#if os(iOS)
import UIKit

struct CloudKitSharingView: View {
    let group: BudgetGroup
    /// Move an area owned by somebody else to this account first.
    var takeOverOwnership = false

    @Environment(\.modelContext) private var modelContext

    @State private var share: CKShare?
    @State private var errorMessage: String?
    @State private var isPreparingShare = false

    var body: some View {
        Group {
            if let share {
                CloudKitShareController(
                    share: share,
                    title: group.name,
                    errorMessage: $errorMessage
                )
            } else if isPreparingShare {
                ProgressView("Freigabe wird vorbereitet …")
            } else {
                ContentUnavailableView {
                    Label("Freigabe konnte nicht vorbereitet werden", systemImage: "exclamationmark.icloud")
                } description: {
                    Text("Prüfe deine iCloud-Verbindung und versuche es erneut.")
                } actions: {
                    Button("Erneut versuchen") {
                        prepareShare()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .task {
            prepareShare()
        }
        .alert("Bereich konnte nicht geteilt werden", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Unbekannter Fehler")
        }
    }

    private func prepareShare() {
        guard !isPreparingShare else { return }
        isPreparingShare = true
        errorMessage = nil

        Task {
            do {
                if takeOverOwnership {
                    try await CloudKitSharedAreaService.shared.beginOwnershipTransfer(
                        group: group,
                        modelContext: modelContext
                    )
                }
                share = try await CloudKitSharedAreaService.shared.prepareShare(for: group)
            } catch {
                errorMessage = CloudKitSharedAreaService.userMessage(for: error, groupID: nil)
            }
            isPreparingShare = false
        }
    }
}

private struct CloudKitShareController: UIViewControllerRepresentable {
    let share: CKShare
    let title: String
    @Binding var errorMessage: String?

    func makeCoordinator() -> Coordinator {
        Coordinator(title: title, errorMessage: $errorMessage)
    }

    func makeUIViewController(context: Context) -> UICloudSharingController {
        let controller = UICloudSharingController(
            share: share,
            container: CKContainer(identifier: CloudKitSharedAreaService.containerIdentifier)
        )
        controller.delegate = context.coordinator
        controller.availablePermissions = [.allowPrivate, .allowReadWrite]
        return controller
    }

    func updateUIViewController(_ uiViewController: UICloudSharingController, context: Context) {}

    final class Coordinator: NSObject, UICloudSharingControllerDelegate {
        let title: String
        let errorMessage: Binding<String?>

        init(title: String, errorMessage: Binding<String?>) {
            self.title = title
            self.errorMessage = errorMessage
        }

        private let logger = Logger(
            subsystem: "de.pasukistudio.elyrabudget",
            category: "CloudKit"
        )

        func cloudSharingController(
            _ csc: UICloudSharingController,
            failedToSaveShareWithError error: Error
        ) {
            logger.error("CloudKit share could not be saved: \(error.localizedDescription, privacy: .public)")
            DispatchQueue.main.async { [errorMessage] in
                errorMessage.wrappedValue = error.localizedDescription
            }
        }

        func itemTitle(for csc: UICloudSharingController) -> String? {
            title
        }
    }
}
#endif

#if os(macOS)
struct CloudKitSharingView: View {
    let group: BudgetGroup
    /// Move an area owned by somebody else to this account first.
    var takeOverOwnership = false

    @Environment(\.modelContext) private var modelContext

    @State private var shareURL: URL?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.2.circle")
                .font(.system(size: 42))
                .foregroundStyle(Color.accentColor)
            Text("Bereich teilen")
                .font(.title2.bold())
            Text("Bereite einen CloudKit-Link für „\(group.name)“ vor.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            if let shareURL {
                ShareLink(item: shareURL) {
                    Label("Einladungslink teilen", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Freigabe vorbereiten") {
                    Task {
                        do {
                            if takeOverOwnership {
                                try await CloudKitSharedAreaService.shared.beginOwnershipTransfer(
                                    group: group,
                                    modelContext: modelContext
                                )
                            }
                            let share = try await CloudKitSharedAreaService.shared.prepareShare(for: group)
                            shareURL = share.url
                        } catch {
                            errorMessage = CloudKitSharedAreaService.userMessage(for: error, groupID: nil)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(32)
        .frame(minWidth: 340, minHeight: 240)
        .alert("Bereich konnte nicht geteilt werden", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Unbekannter Fehler")
        }
    }
}
#endif
