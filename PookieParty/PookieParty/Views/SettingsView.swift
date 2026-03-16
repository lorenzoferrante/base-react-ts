//
//  SettingsView.swift
//  PookieParty
//
//  Created by Lorenzo Ferrante on 3/16/26.
//

import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) var dismiss
    
    let defaults: UserDefaults = UserDefaults.standard
    
    @State var alertTitle: String = ""
    @State private var isAlertPresented: Bool = false
    
    @State private var serverURL: String = ""
    @State private var username: String = ""
    
    var body: some View {
        Form {
            Section("Information") {
                LabeledContent("Server URL") {
                    TextField("https://example.com", text: $serverURL)
#if !os(macOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
#endif
                }

                LabeledContent("Username") {
                    TextField("Your name", text: $username)
#if !os(macOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
#endif
                }
            }
        }
        .navigationTitle("Settings")
#if !os(macOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
        .onAppear {
            loadUserDefaults()
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") {
                    dismiss()
                }
            }

            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    saveUserDefaults()
                }
            }
        }
        .alert(alertTitle, isPresented: $isAlertPresented) {
            Button("OK") {
                dismiss()
            }
        }
    }
    
    private func loadUserDefaults() {
        serverURL = defaults.string(forKey: .SERVER_URL)
        username = defaults.string(forKey: .USERNAME)
    }
    
    private func saveUserDefaults() {
        defaults.setValue(serverURL, forKey: .SERVER_URL)
        defaults.setValue(username, forKey: .USERNAME)
        alertTitle = "Settings saved!"
        isAlertPresented.toggle()
    }
}

#Preview {
    SettingsView()
#if os(macOS)
        .frame(width: 400, height: 350)
#endif
}
