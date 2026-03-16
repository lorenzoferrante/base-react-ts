//
//  MediaRowView.swift
//  PookieParty
//
//  Created by Lorenzo Ferrante on 3/16/26.
//

import SwiftUI

struct MediaRowView: View {
    let media: MediaItem
    let tmdbAPI: TMDBAPI
    
    @State private var movieInfo: TMDBMovieInfo?
    @State private var lookupAttempted: Bool = false
    
    var body: some View {
        HStack(spacing: 12) {
            posterView
            
            VStack(alignment: .leading, spacing: 4) {
                Text(media.title)
                    .font(.headline)
                    .lineLimit(2)
                
                if let movieInfo {
                    if let releaseDate = movieInfo.releaseDate, !releaseDate.isEmpty {
                        Text(releaseDate)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    
                    if !movieInfo.overview.isEmpty {
                        Text(movieInfo.overview)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }
                else if lookupAttempted {
                    Text(media.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
        }
        .task(id: media.title) {
            await loadMovieInfo()
        }
    }
    
    @ViewBuilder
    private var posterView: some View {
        if let posterData = movieInfo?.posterData,
           let posterImage = PlatformImage(data: posterData) {
            Image(platformImage: posterImage)
                .resizable()
                .scaledToFit()
                .frame(width: 52, height: 78)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        else {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.secondary.opacity(0.15))
                .frame(width: 52, height: 78)
                .overlay {
                    Image(systemName: "film")
                        .foregroundStyle(.secondary)
                }
        }
    }
    
    private func loadMovieInfo() async {
        lookupAttempted = false
        
        do {
            movieInfo = try await tmdbAPI.movieInfo(for: media.title)
        }
        catch {
            movieInfo = nil
            print("TMDB lookup error for \(media.title): \(error.localizedDescription)")
        }
        
        lookupAttempted = true
    }
}

#Preview {
    @Previewable @State var tmdbAPI = TMDBAPI.shared
    let mediaItem = MediaItem(
        id: "aslakddjkljl",
        title: "Zootopia 2",
        description: "djfkljflj",
        createdAt: Date(),
        updatedAt: Date(),
        videoContentType: "",
        videoOriginalName: "",
        videoSize: 0, videoUrl: "",
        subtitleOriginalName: nil,
        subtitleUrl: nil)
    
    MediaRowView(media: mediaItem, tmdbAPI: tmdbAPI)
        .padding()
    #if os(macOS)
        .frame(width: 400, height: 150)
    #endif
}
