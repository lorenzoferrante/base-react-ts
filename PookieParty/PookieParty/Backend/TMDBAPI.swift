//
//  TMDBAPI.swift
//  PookieParty
//
//  Created by Lorenzo Ferrante on 3/16/26.
//

import Foundation

enum TMDBAPIError: LocalizedError {
    case emptyTitle
    case invalidResponse
    case unauthorized
    case serverError(statusCode: Int, message: String)
    case posterUnavailable
    
    var errorDescription: String? {
        switch self {
        case .emptyTitle:
            return "Please provide a movie title."
        case .invalidResponse:
            return "TMDB returned an invalid response."
        case .unauthorized:
            return "TMDB authorization failed."
        case .serverError(_, let message):
            return message
        case .posterUnavailable:
            return "No poster is available for this movie."
        }
    }
}

struct TMDBMovieInfo: Identifiable, Equatable {
    let id: Int
    let title: String
    let originalTitle: String
    let overview: String
    let releaseDate: String?
    let popularity: Double
    let voteAverage: Double
    let posterPath: String?
    let posterData: Data?
    
    var posterURL: URL? {
        guard let posterPath else {
            return nil
        }
        return URL(string: "https://image.tmdb.org/t/p/w500\(posterPath)")
    }
}

private struct TMDBSearchResponse: Decodable {
    let results: [TMDBMovieResult]
}

private struct TMDBMovieResult: Decodable {
    let id: Int
    let title: String
    let originalTitle: String
    let overview: String
    let releaseDate: String?
    let popularity: Double
    let voteAverage: Double
    let posterPath: String?
    
    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case originalTitle = "original_title"
        case overview
        case releaseDate = "release_date"
        case popularity
        case voteAverage = "vote_average"
        case posterPath = "poster_path"
    }
}

private struct TMDBErrorResponse: Decodable {
    let statusMessage: String?
    
    private enum CodingKeys: String, CodingKey {
        case statusMessage = "status_message"
    }
}

@MainActor
@Observable
final class TMDBAPI {
    static let shared = TMDBAPI()
    
    private let accessToken = "eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiIzZjI0YTUyZDk1OWU4YjU1YzE2NDliNDcyZGJiNGEyNyIsIm5iZiI6MTM5Njg4MDMyOS4wLCJzdWIiOiI1MzQyYjNjOTBlMGEyNjc5YTcwMDQxMWUiLCJzY29wZXMiOlsiYXBpX3JlYWQiXSwidmVyc2lvbiI6MX0.TJWymyNHpN8B9XmnvaJTKBAaHSvkue9pELoNCReOYOU"
    private let apiBaseURL = URL(string: "https://api.themoviedb.org/3")!
    private let imageBaseURL = URL(string: "https://image.tmdb.org/t/p/w500")!
    
    let session: URLSession
    let decoder: JSONDecoder
    
    private(set) var currentMovie: TMDBMovieInfo?
    private(set) var isLoading: Bool = false
    private(set) var lastQuery: String = ""
    private(set) var cachedMoviesByTitle: [String: TMDBMovieInfo] = [:]
    private(set) var titlesWithoutMatch: Set<String> = []
    
    init(session: URLSession = .shared) {
        self.session = session
        self.decoder = JSONDecoder()
    }
    
    func movieInfo(for title: String, includePosterData: Bool = true) async throws -> TMDBMovieInfo? {
        let normalizedTitle = normalize(title)
        guard !normalizedTitle.isEmpty else {
            throw TMDBAPIError.emptyTitle
        }
        
        if let cachedMovie = cachedMoviesByTitle[normalizedTitle] {
            return cachedMovie
        }
        
        if titlesWithoutMatch.contains(normalizedTitle) {
            return nil
        }
        
        let movie = try await fetchMovieInfo(title: title, includePosterData: includePosterData)
        if let movie {
            cachedMoviesByTitle[normalizedTitle] = movie
        }
        else {
            titlesWithoutMatch.insert(normalizedTitle)
        }
        
        return movie
    }
    
    @discardableResult
    func fetchMovieInfo(title: String, includePosterData: Bool = true) async throws -> TMDBMovieInfo? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw TMDBAPIError.emptyTitle
        }
        
        isLoading = true
        lastQuery = trimmedTitle
        defer {
            isLoading = false
        }
        
        var components = URLComponents(
            url: apiBaseURL.appendingPathComponent("search/movie"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "query", value: trimmedTitle),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "language", value: "en-US"),
            URLQueryItem(name: "page", value: "1")
        ]
        
        guard let url = components?.url else {
            throw TMDBAPIError.invalidResponse
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        
        let (data, response) = try await session.data(for: request)
        let httpResponse = try validatedResponse(response)
        
        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            throw try decodeError(statusCode: httpResponse.statusCode, data: data)
        }
        
        let searchResponse = try decoder.decode(TMDBSearchResponse.self, from: data)
        guard let bestMatch = bestMatch(for: trimmedTitle, in: searchResponse.results) else {
            currentMovie = nil
            return nil
        }
        
        let posterData = includePosterData
            ? try await fetchPosterData(forPosterPath: bestMatch.posterPath)
            : nil
        
        let movieInfo = TMDBMovieInfo(
            id: bestMatch.id,
            title: bestMatch.title,
            originalTitle: bestMatch.originalTitle,
            overview: bestMatch.overview,
            releaseDate: bestMatch.releaseDate,
            popularity: bestMatch.popularity,
            voteAverage: bestMatch.voteAverage,
            posterPath: bestMatch.posterPath,
            posterData: posterData
        )
        
        cachedMoviesByTitle[normalize(trimmedTitle)] = movieInfo
        titlesWithoutMatch.remove(normalize(trimmedTitle))
        currentMovie = movieInfo
        return movieInfo
    }
    
    func fetchPosterData(for movie: TMDBMovieInfo) async throws -> Data {
        guard let posterPath = movie.posterPath else {
            throw TMDBAPIError.posterUnavailable
        }
        
        if let posterData = movie.posterData {
            return posterData
        }
        
        guard let data = try await fetchPosterData(forPosterPath: posterPath) else {
            throw TMDBAPIError.posterUnavailable
        }
        
        return data
    }
    
    func posterURL(for movie: TMDBMovieInfo) -> URL? {
        guard let posterPath = movie.posterPath else {
            return nil
        }
        
        return imageBaseURL.appendingPathComponent(posterPath.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }
    
    private func fetchPosterData(forPosterPath posterPath: String?) async throws -> Data? {
        guard let posterPath else {
            return nil
        }
        
        let normalizedPath = posterPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let request = URLRequest(url: imageBaseURL.appendingPathComponent(normalizedPath))
        let (data, response) = try await session.data(for: request)
        let httpResponse = try validatedResponse(response)
        
        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            throw try decodeError(statusCode: httpResponse.statusCode, data: data)
        }
        
        return data
    }
    
    private func bestMatch(for title: String, in results: [TMDBMovieResult]) -> TMDBMovieResult? {
        let normalizedTitle = normalize(title)
        
        return results
            .sorted { lhs, rhs in
                let lhsScore = rankingScore(for: lhs, normalizedTitle: normalizedTitle)
                let rhsScore = rankingScore(for: rhs, normalizedTitle: normalizedTitle)
                if lhsScore == rhsScore {
                    return lhs.popularity > rhs.popularity
                }
                return lhsScore > rhsScore
            }
            .first
    }
    
    private func rankingScore(for movie: TMDBMovieResult, normalizedTitle: String) -> Int {
        let normalizedMovieTitle = normalize(movie.title)
        let normalizedOriginalTitle = normalize(movie.originalTitle)
        
        if normalizedMovieTitle == normalizedTitle || normalizedOriginalTitle == normalizedTitle {
            return 4
        }
        
        if normalizedMovieTitle.hasPrefix(normalizedTitle) || normalizedOriginalTitle.hasPrefix(normalizedTitle) {
            return 3
        }
        
        if normalizedMovieTitle.contains(normalizedTitle) || normalizedOriginalTitle.contains(normalizedTitle) {
            return 2
        }
        
        return 1
    }
    
    private func normalize(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private func validatedResponse(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw TMDBAPIError.invalidResponse
        }
        
        return httpResponse
    }
    
    private func decodeError(statusCode: Int, data: Data) throws -> TMDBAPIError {
        if statusCode == 401 {
            return .unauthorized
        }
        
        if let payload = try? decoder.decode(TMDBErrorResponse.self, from: data),
           let statusMessage = payload.statusMessage,
           !statusMessage.isEmpty {
            return .serverError(statusCode: statusCode, message: statusMessage)
        }
        
        return .serverError(
            statusCode: statusCode,
            message: HTTPURLResponse.localizedString(forStatusCode: statusCode).capitalized
        )
    }
}
