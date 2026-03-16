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
    @State private var partyAPIManager = PartyAPIManager.shared
    @State private var isCreatingParty: Bool = false
    @State private var isPartyPlayerPresented: Bool = false
    @State private var partyCreationErrorMessage: String?

    private let cornerRadius: CGFloat = 34

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            posterView

            LinearGradient(
                colors: [
                    .clear,
                    .black.opacity(0.08),
                    .black.opacity(0.38),
                    .black.opacity(0.82),
                    .black
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 18) {
                Spacer(minLength: 0)

                VStack(alignment: .leading, spacing: 6) {
                    Text(displayTitle)
                        .font(.title2)
                        .bold()
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    if let releaseYear {
                        Text(releaseYear)
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.8))
                    }

                    Text(displayOverview)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(4)
                }

                Button {
                    Task {
                        await startParty()
                    }
                } label: {
                    if isCreatingParty {
                        HStack(spacing: 10) {
                            ProgressView()
                                .tint(.white)

                            Text("Starting...")
                                .foregroundStyle(.white)
                                .bold()
                        }
                    } else {
                        Label("Start party", systemImage: "popcorn")
                            .background(.clear)
                            .foregroundStyle(.white)
                            .imageScale(.large)
                            .bold()
                    }
                }
                #if os(iOS)
                .padding([.top, .bottom], 8)
                .padding([.leading, .trailing])
                #endif
                .tint(.green)
                .glassEffect(.clear.interactive().tint(.green))
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(isCreatingParty)
            }
            .padding(28)
        }
        .aspectRatio(0.72, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .frame(maxWidth: 400)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: media.title) {
            await loadMovieInfo()
        }
        .sheet(isPresented: $isPartyPlayerPresented) {
            PartyPlayerView()
#if os(macOS)
                .frame(minWidth: 860, minHeight: 720)
#endif
        }
        .alert(
            "Unable to Start Party",
            isPresented: Binding(
                get: { partyCreationErrorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        partyCreationErrorMessage = nil
                    }
                }
            ),
            actions: {
                Button("OK", role: .cancel) {
                    partyCreationErrorMessage = nil
                }
            },
            message: {
                Text(partyCreationErrorMessage ?? "An unexpected error occurred.")
            }
        )
    }

    @ViewBuilder
    private var posterView: some View {
        if let posterData = movieInfo?.posterData,
           let posterImage = PlatformImage(data: posterData) {
            Image(platformImage: posterImage)
                .resizable()
                .scaledToFill()
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.31, green: 0.33, blue: 0.38),
                    Color(red: 0.16, green: 0.17, blue: 0.21),
                    .black
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
                .overlay {
                    Image(systemName: "film.stack")
                        .font(.system(size: 42, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8))
                }
        }
    }

    private var displayTitle: String {
        movieInfo?.title ?? media.title
    }

    private var displayOverview: String {
        if let overview = movieInfo?.overview,
           !overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return overview
        }

        let fallbackDescription = media.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fallbackDescription.isEmpty {
            return fallbackDescription
        }

        return lookupAttempted ? "Ready to kick off a new watch party." : "Loading details..."
    }

    private var releaseYear: String? {
        guard let releaseDate = movieInfo?.releaseDate?.trimmingCharacters(in: .whitespacesAndNewlines),
              !releaseDate.isEmpty else {
            return nil
        }

        return String(releaseDate.prefix(4))
    }

    private func loadMovieInfo() async {
        lookupAttempted = false

        do {
            movieInfo = try await tmdbAPI.movieInfo(for: media.title)
        } catch {
            movieInfo = nil
            print("TMDB lookup error for \(media.title): \(error.localizedDescription)")
        }

        lookupAttempted = true
    }

    @MainActor
    private func startParty() async {
        guard !isCreatingParty else {
            return
        }

        isCreatingParty = true
        partyCreationErrorMessage = nil

        do {
            try await partyAPIManager.createAndJoinParty(for: media)
            isPartyPlayerPresented = true
        } catch {
            partyCreationErrorMessage = error.localizedDescription
        }

        isCreatingParty = false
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
        .frame(width: 500, height: 600)
#endif
}
