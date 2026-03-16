//
//  MediaListView.swift
//  PookieParty
//
//  Created by Lorenzo Ferrante on 3/16/26.
//

import SwiftUI

struct MediaListView: View {
    @State var apiManager = APIManager.shared
    @State var tmdbAPI = TMDBAPI.shared
    
    var body: some View {
        ScrollView {
            ForEach(apiManager.availableMedia) { media in
                MediaRowView(media: media, tmdbAPI: tmdbAPI)
            }
        }
        .onAppear() {
            Task {
                do {
                    try await apiManager.fetchMediaLibrary()
                } catch {
                    print("Error: \(error.localizedDescription)")
                }
            }
        }
    }
}

#Preview {
    @Previewable @State var apiManager = APIManager.shared
    MediaListView(apiManager: apiManager)
        .onAppear {
            Task {
                do {
                    try await apiManager.fetchMediaLibrary()
                } catch {
                    print(error)
                }
            }
        }
}
