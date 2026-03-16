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
        ScrollView {
            Form {
                Section("Information") {
                    LabeledContent {
                        TextField("", text: $serverURL)
                    } label: {
                        Text("Server URL")
                            .bold()
                    }
                    
                    LabeledContent {
                        TextField("", text: $username)
                    } label: {
                        Text("Username")
                            .bold()
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Settings")
        .onAppear {
            loadUserDefaults()
        }
        .toolbar {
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
