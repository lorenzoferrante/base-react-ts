//
//  ContentView.swift
//  PookieParty
//
//  Created by Lorenzo Ferrante on 3/16/26.
//

import SwiftUI

struct ContentView: View {
    @State var apiManager = APIManager.shared
    
    @State private var showSettings: Bool = false
    @State private var showJoinParty: Bool = false
    
    @State private var statusColor: Color = .green
    @State private var statusImage: String = "network"
    
    var body: some View {
        NavigationStack {
            Group {
                if apiManager.isServerReachable {
                    MediaListView()
                } else {
                    ContentUnavailableView("The server is unreachable", systemImage: "network.slash")
                }
            }
            .navigationTitle("PookieParty")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button {
                        showJoinParty.toggle()
                    } label: {
                        Label("Join", systemImage: "person.badge.plus")
                    }
                }

                ToolbarItem(placement: .automatic) {
                    Button {
                        Task {
                            await doHealthyCheck()
                        }
                    } label: {
                        Image(systemName: statusImage)
                    }
                    .foregroundStyle(statusColor)
                    .accessibilityLabel("Check server status")
                }

                ToolbarItem(placement: .automatic) {
                    Button {
                        showSettings.toggle()
                    } label: {
                        Label("Settings", systemImage: "gear")
                    }
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
            }
#if os(macOS)
                .frame(width: 400, height: 300)
#endif
        }
        .sheet(isPresented: $showJoinParty) {
            NavigationStack {
                JoinPartyView()
            }
#if os(macOS)
                .frame(width: 460, height: 360)
#endif
        }
        .onAppear {
            Task {
                await doHealthyCheck()
            }
        }
    }
    
    private func doHealthyCheck() async -> Result<Bool, Error> {
        do {
            let isHealty = try await apiManager.healthCheck()
            if isHealty {
                statusColor = .green
                statusImage = "network"
                return .success(true)
            } else {
                statusColor = .red
                statusImage = "network.slash"
                return .failure(APIManagerError.serverError(statusCode: 400, message: ""))
            }
        } catch {
            statusColor = .red
            statusImage = "network.slash"
            print("Error: \(error.localizedDescription)")
            return .failure(error)
        }
    }
}

#Preview {
    ContentView()
        .frame(width: 450, height: 300)
}
