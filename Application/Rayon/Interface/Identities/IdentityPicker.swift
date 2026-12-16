//
//  IdentityPicker.swift
//  Rayon
//
//  The identity a new server signs in with, when none signs in on its own:
//  a Table on the Mac, a List on iPhone and iPad, and New Identity.
//

import RayonModule
import SwiftUI

struct IdentityPicker: View {
    /// Hears the identity chosen; nil when cancelled.
    let onComplete: (RDIdentity.ID?) -> Void

    @Environment(\.dismiss) private var dismiss
    private var store: RayonStore { .shared }
    @State private var selection: RDIdentity.ID?
    @State private var creating = false
    #if os(macOS)
        @State private var sortOrder = [KeyPathComparator(\RDIdentity.displayName, comparator: .localizedStandard)]
    #else
        @State private var sortOrder = [KeyPathComparator(\RDIdentity.username, comparator: .localizedStandard)]
    #endif

    var body: some View {
        identities
            .overlay {
                if !store.identities.contains(where: \.isSelectableForSSH) {
                    ContentUnavailableView {
                        Label("No identities yet", systemImage: "person")
                    } actions: {
                        Button("New Identity") { creating = true }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                        onComplete(nil)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Choose") {
                        dismiss()
                        onComplete(selection)
                    }
                    .disabled(selection == nil)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Identity", systemImage: "plus") { creating = true }
                }
            }
            .modalSheet("Choose Identity", width: 500, height: 360)
            .sheet(isPresented: $creating) {
                IdentityEditor(identity: nil) { created in selection = created }
            }
    }

    #if os(macOS)
        private var identities: some View {
            Table(store.identities.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.displayName, comparator: .localizedStandard) { identity in
                    Text(identity.displayName.isEmpty ? "No username" : "\(identity.displayName)")
                        .lineLimit(1)
                }
                .width(min: 95, ideal: 145)
                TableColumn("Username", value: \.username, comparator: .localizedStandard) { identity in
                    Text(identity.username.isEmpty ? "No username" : "\(identity.username)")
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
                .width(min: 75, ideal: 90)
                TableColumn("Authentication") { identity in
                    Text(identity.authDescription).lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 90, ideal: 145)
                TableColumn("Group", value: \.group, comparator: .localizedStandard) { identity in
                    Text(identity.group).lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: 80)
            }
            .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 1)
            )
        }
    #else
        private var identities: some View {
            List(store.identities.filter(\.isSelectableForSSH).sorted(using: sortOrder), selection: $selection) { identity in
                IdentityRow(identity: identity)
            }
            .environment(\.editMode, .constant(.active))
        }
    #endif
}
