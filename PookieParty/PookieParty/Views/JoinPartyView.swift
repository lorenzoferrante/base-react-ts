//
//  JoinPartyView.swift
//  PookieParty
//
//  Created by Cursor on 3/16/26.
//

import SwiftUI

struct JoinPartyView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var partyAPIManager = PartyAPIManager.shared
    @State private var inviteText: String = ""
    @State private var isJoining = false
    @State private var joinErrorMessage: String?
    @State private var isPartyPlayerPresented = false

    var body: some View {
        Form {
            Section("Invite") {
                TextField("Paste a party code or link", text: $inviteText, axis: .vertical)
#if !os(macOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
#endif
                    .lineLimit(2 ... 4)

                Text("Paste the party code shared by the host, or paste any invite text that contains the code.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button {
                    Task {
                        await joinParty()
                    }
                } label: {
                    HStack {
                        Spacer()

                        if isJoining {
                            ProgressView()
                        } else {
                            Text("Join party")
                                .fontWeight(.semibold)
                        }

                        Spacer()
                    }
                }
                .disabled(isJoining || inviteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .navigationTitle("Join Party")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") {
                    dismiss()
                }
            }
        }
        .alert(
            "Unable to Join Party",
            isPresented: Binding(
                get: { joinErrorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        joinErrorMessage = nil
                    }
                }
            ),
            actions: {
                Button("OK", role: .cancel) {
                    joinErrorMessage = nil
                }
            },
            message: {
                Text(joinErrorMessage ?? "An unexpected error occurred.")
            }
        )
        .sheet(isPresented: $isPartyPlayerPresented, onDismiss: {
            dismiss()
        }) {
            PartyPlayerView()
#if os(macOS)
                .frame(minWidth: 860, minHeight: 720)
#endif
        }
    }

    @MainActor
    private func joinParty() async {
        guard !isJoining else {
            return
        }

        isJoining = true
        joinErrorMessage = nil

        do {
            try await partyAPIManager.joinParty(from: inviteText)
            isPartyPlayerPresented = true
        } catch {
            joinErrorMessage = error.localizedDescription
        }

        isJoining = false
    }
}

#Preview {
    NavigationStack {
        JoinPartyView()
    }
}
