//
//  APIManager.swift
//  PookieParty
//
//  Created by Lorenzo Ferrante on 3/16/26.
//

import AVFoundation
import Combine
import Foundation

enum APIManagerError: LocalizedError {
    case emptyBaseURL
    case invalidBaseURL(String)
    case invalidResponse
    case serverError(statusCode: Int, message: String)
    case decodingFailed
    
    var errorDescription: String? {
        switch self {
        case .emptyBaseURL:
            return "Please configure a server URL in Settings."
        case .invalidBaseURL(let value):
            return "The server URL is invalid: \(value)"
        case .invalidResponse:
            return "The server returned an invalid response."
        case .serverError(_, let message):
            return message
        case .decodingFailed:
            return "The server response could not be decoded."
        }
    }
}

struct MediaItem: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let description: String
    let createdAt: Date
    let updatedAt: Date
    let videoContentType: String
    let videoOriginalName: String
    let videoSize: Int
    let videoUrl: String
    let subtitleOriginalName: String?
    let subtitleUrl: String?
}

private struct HealthResponse: Decodable {
    let ok: Bool
}

private struct MediaLibraryResponse: Decodable {
    let media: [MediaItem]
}

private struct APIErrorResponse: Decodable {
    let error: String
}

@MainActor @Observable
final class APIManager {
    static let shared = APIManager()
    
    private(set) var availableMedia: [MediaItem] = []
    private(set) var isServerReachable: Bool = false
    private(set) var currentMedia: MediaItem?
    private(set) var player: AVPlayer
    
    let session: URLSession
    let defaults: UserDefaults
    let decoder: JSONDecoder
    let encoder: JSONEncoder
    
    init(session: URLSession = .shared, defaults: UserDefaults = .standard) {
        self.session = session
        self.defaults = defaults
        self.player = AVPlayer()
        self.decoder = APIManager.makeJSONDecoder()
        self.encoder = APIManager.makeJSONEncoder()
    }
    
    var configuredServerURLString: String {
        defaults.string(forKey: .SERVER_URL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    func healthCheck() async throws -> Bool {
        let response: HealthResponse = try await send(path: "/api/health")
        isServerReachable = response.ok
        return response.ok
    }
    
    @discardableResult
    func fetchMediaLibrary() async throws -> [MediaItem] {
        let response: MediaLibraryResponse = try await send(path: "/api/media")
        availableMedia = response.media
        return response.media
    }
    
    func videoStreamURL(for media: MediaItem) throws -> URL {
        try url(for: media.videoUrl)
    }
    
    func videoStreamURL(for mediaId: String) throws -> URL {
        try url(for: "/api/media/\(escapedPathComponent(mediaId))/video")
    }
    
    func subtitleURL(for media: MediaItem) throws -> URL? {
        guard let subtitleUrl = media.subtitleUrl else {
            return nil
        }
        return try url(for: subtitleUrl)
    }
    
    func playerItem(for media: MediaItem) throws -> AVPlayerItem {
        AVPlayerItem(url: try videoStreamURL(for: media))
    }
    
    func preparePlayer(for media: MediaItem, autoPlay: Bool = false) throws {
        let item = try playerItem(for: media)
        currentMedia = media
        player.replaceCurrentItem(with: item)
        
        if autoPlay {
            player.play()
        }
        else {
            player.pause()
        }
    }
    
    func resetPlayer() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentMedia = nil
    }
    
    var currentPlaybackTime: TimeInterval {
        let seconds = player.currentTime().seconds
        guard seconds.isFinite else {
            return 0
        }
        return max(0, seconds)
    }
    
    var isPlayerPaused: Bool {
        player.timeControlStatus != .playing
    }
    
    func synchronizePlayback(with playback: PartyPlaybackState) {
        let difference = abs(currentPlaybackTime - playback.currentTime)
        if difference > 0.75 {
            let targetTime = CMTime(seconds: playback.currentTime, preferredTimescale: 600)
            player.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        
        if playback.paused {
            if !isPlayerPaused {
                player.pause()
            }
        }
        else if isPlayerPaused {
            player.play()
        }
    }
    
    @discardableResult
    func makeRequest(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        contentType: String = "application/json; charset=utf-8"
    ) throws -> URLRequest {
        var request = URLRequest(url: try url(for: path, queryItems: queryItems))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        
        return request
    }
    
    func send<Response: Decodable>(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem] = [],
        body: Data? = nil
    ) async throws -> Response {
        let request = try makeRequest(
            path: path,
            method: method,
            queryItems: queryItems,
            body: body
        )
        return try await send(request: request)
    }
    
    func send<RequestBody: Encodable, Response: Decodable>(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = [],
        body: RequestBody
    ) async throws -> Response {
        let encodedBody = try encoder.encode(body)
        return try await send(
            path: path,
            method: method,
            queryItems: queryItems,
            body: encodedBody
        )
    }
    
    func send<Response: Decodable>(request: URLRequest) async throws -> Response {
        let (data, response) = try await session.data(for: request)
        let httpResponse = try validatedResponse(response)
        
        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            throw error(fromStatusCode: httpResponse.statusCode, data: data)
        }
        
        do {
            return try decoder.decode(Response.self, from: data)
        }
        catch {
            throw APIManagerError.decodingFailed
        }
    }
    
    func resolvedBaseURL() throws -> URL {
        let configuredValue = configuredServerURLString
        guard !configuredValue.isEmpty else {
            throw APIManagerError.emptyBaseURL
        }
        
        let normalizedValue: String
        if configuredValue.lowercased().hasPrefix("http://") || configuredValue.lowercased().hasPrefix("https://") {
            normalizedValue = configuredValue
        }
        else {
            normalizedValue = "https://\(configuredValue)"
        }
        
        guard let url = URL(string: normalizedValue) else {
            throw APIManagerError.invalidBaseURL(configuredValue)
        }
        
        return url
    }
    
    func url(for path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        if let absoluteURL = URL(string: path), absoluteURL.scheme != nil {
            guard queryItems.isEmpty else {
                var components = URLComponents(url: absoluteURL, resolvingAgainstBaseURL: false)
                let existingQueryItems = components?.queryItems ?? []
                components?.queryItems = existingQueryItems + queryItems
                guard let url = components?.url else {
                    throw APIManagerError.invalidBaseURL(path)
                }
                return url
            }
            
            return absoluteURL
        }
        
        let baseURL = try resolvedBaseURL()
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw APIManagerError.invalidBaseURL(baseURL.absoluteString)
        }
        
        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch (basePath.isEmpty, endpointPath.isEmpty) {
        case (true, true):
            components.path = "/"
        case (true, false):
            components.path = "/\(endpointPath)"
        case (false, true):
            components.path = "/\(basePath)"
        case (false, false):
            components.path = "/\(basePath)/\(endpointPath)"
        }
        
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        
        guard let url = components.url else {
            throw APIManagerError.invalidBaseURL(baseURL.absoluteString)
        }
        
        return url
    }
    
    func error(fromStatusCode statusCode: Int, data: Data) -> APIManagerError {
        if let payload = try? decoder.decode(APIErrorResponse.self, from: data) {
            return .serverError(statusCode: statusCode, message: payload.error)
        }
        
        return .serverError(
            statusCode: statusCode,
            message: HTTPURLResponse.localizedString(forStatusCode: statusCode).capitalized
        )
    }
    
    private func validatedResponse(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIManagerError.invalidResponse
        }
        
        return httpResponse
    }
    
    private func escapedPathComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
    
    private static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let dateString = try container.decode(String.self)
            
            if let date = Self.fractionalDateFormatter.date(from: dateString) ?? Self.standardDateFormatter.date(from: dateString) {
                return date
            }
            
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO-8601 date string: \(dateString)"
            )
        }
        return decoder
    }
    
    private static func makeJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }
    
    private static let fractionalDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    
    private static let standardDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}
