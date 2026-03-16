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
    
    @State var searchTerm: String = ""
    
    private let cardSpacing: CGFloat = 20
    
    var body: some View {
        ScrollView {
            LazyVGrid(columns: adaptiveColumns, spacing: cardSpacing) {
                ForEach(filteredMedia) { media in
                    MediaRowView(media: media, tmdbAPI: tmdbAPI)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .searchable(text: $searchTerm, prompt: "Search a movie")
        .onAppear {
            Task {
                do {
                    try await apiManager.fetchMediaLibrary()
                } catch {
                    print("Error: \(error.localizedDescription)")
                }
            }
        }
    }

    private var adaptiveColumns: [GridItem] {
        [
            GridItem(.adaptive(minimum: 280, maximum: 420), spacing: cardSpacing, alignment: .top)
        ]
    }

    private var filteredMedia: [MediaItem] {
        let normalizedQuery = searchTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedQuery.isEmpty else {
            return apiManager.availableMedia
        }

        return apiManager.availableMedia.filter { media in
            media.title.localizedCaseInsensitiveContains(normalizedQuery)
                || media.description.localizedCaseInsensitiveContains(normalizedQuery)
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
#if os(macOS)
        .frame(width: 600, height: 700)
#endif
}
