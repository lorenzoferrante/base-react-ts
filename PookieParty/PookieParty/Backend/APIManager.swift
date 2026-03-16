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
    private(set) var isApplyingSynchronizedPlaybackUpdate: Bool = false
    
    let session: URLSession
    let defaults: UserDefaults
    let decoder: JSONDecoder
    let encoder: JSONEncoder

    private var synchronizedPlaybackResetTask: Task<Void, Never>?
    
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
        synchronizedPlaybackResetTask?.cancel()
        isApplyingSynchronizedPlaybackUpdate = false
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
        player.timeControlStatus == .paused
    }

    var synchronizedPlaybackSettlingDelay: TimeInterval {
#if os(iOS)
        1.2
#else
        0.8
#endif
    }
    
    func expectedPlaybackTime(for playback: PartyPlaybackState, now: TimeInterval = Date().timeIntervalSince1970) -> TimeInterval {
        let baseTime = max(0, playback.currentTime)
        guard !playback.paused else {
            return baseTime
        }

        let elapsedSeconds = max(0, now - (playback.updatedAt / 1000))
        return baseTime + elapsedSeconds
    }

    func synchronizePlayback(with playback: PartyPlaybackState) {
        let targetTime = expectedPlaybackTime(for: playback)
        let difference = abs(currentPlaybackTime - targetTime)
        if difference > 0.75 {
            let target = CMTime(seconds: targetTime, preferredTimescale: 600)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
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

    func keepPlaybackAligned(
        with playback: PartyPlaybackState,
        seekThreshold: TimeInterval = 0.75,
        resetDelay: TimeInterval? = nil
    ) {
        guard playbackNeedsCorrection(playback, seekThreshold: seekThreshold) else {
            return
        }

        applySynchronizedPlaybackUpdate(resetDelay: resetDelay ?? synchronizedPlaybackSettlingDelay) {
            synchronizePlayback(with: playback)
        }
    }

    func applySynchronizedPlaybackUpdate(
        resetDelay: TimeInterval? = nil,
        _ updates: () throws -> Void
    ) rethrows {
        synchronizedPlaybackResetTask?.cancel()
        isApplyingSynchronizedPlaybackUpdate = true

        defer {
            synchronizedPlaybackResetTask = Task { @MainActor [weak self] in
                let delay = max(resetDelay ?? self?.synchronizedPlaybackSettlingDelay ?? 0, 0)
                let nanoseconds = UInt64(delay * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanoseconds)
                self?.isApplyingSynchronizedPlaybackUpdate = false
                self?.synchronizedPlaybackResetTask = nil
            }
        }

        try updates()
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
        let request = try makeRequest(
            path: path,
            method: method,
            queryItems: queryItems,
            body: encodedBody
        )
        return try await send(request: request)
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

    private func playbackNeedsCorrection(
        _ playback: PartyPlaybackState,
        seekThreshold: TimeInterval
    ) -> Bool {
        if isPlayerPaused != playback.paused {
            return true
        }

        let expectedTime = expectedPlaybackTime(for: playback)
        return abs(currentPlaybackTime - expectedTime) > seekThreshold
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
