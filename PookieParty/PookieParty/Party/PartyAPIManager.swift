//
//  PartyAPIManager.swift
//  PookieParty
//
//  Created by Lorenzo Ferrante on 3/16/26.
//

import Combine
import Foundation
import AVFoundation
import SwiftUI

enum PartyControlAction: String, Codable {
    case play
    case pause
    case seek
}

enum PartyStreamConnectionState: String {
    case idle
    case connecting
    case connected
    case disconnected
}

enum PartyAPIManagerError: LocalizedError {
    case missingParty
    case missingClientId
    
    var errorDescription: String? {
        switch self {
        case .missingParty:
            return "There is no active party selected."
        case .missingClientId:
            return "Join a party before opening the event stream or sending controls."
        }
    }
}

struct PartyParticipant: Identifiable, Codable, Equatable {
    let clientId: String
    let displayName: String
    let joinedAt: Date
    
    var id: String {
        clientId
    }
}

struct PartyPlaybackState: Codable, Equatable {
    let paused: Bool
    let currentTime: TimeInterval
    let updatedAt: TimeInterval
    let lastAction: String
    let lastActionBy: String?
}

struct PartyState: Identifiable, Codable, Equatable {
    let id: String
    let createdAt: Date
    let updatedAt: Date
    let media: MediaItem
    let playback: PartyPlaybackState
    let participants: [PartyParticipant]
}

struct JoinedParty: Codable, Equatable {
    let clientId: String
    let party: PartyState
}

private struct PartyResponse: Codable {
    let party: PartyState
}

private struct CreatePartyRequest: Encodable {
    let mediaId: String
}

private struct JoinPartyRequest: Encodable {
    let displayName: String
}

private struct PlaybackControlRequest: Encodable {
    let clientId: String
    let action: String
    let currentTime: TimeInterval
    let paused: Bool?
}

@MainActor @Observable
final class PartyAPIManager {
    static let shared = PartyAPIManager()
    
    private(set) var currentParty: PartyState?
    private(set) var currentClientId: String?
    private(set) var streamConnectionState: PartyStreamConnectionState = .idle
    private(set) var lastStreamError: String?
    
    private let apiManager: APIManager
    private let defaults: UserDefaults
    
    private var streamTask: Task<Void, Never>?
    
    init(defaults: UserDefaults = .standard) {
        self.apiManager = APIManager.shared
        self.defaults = defaults
    }
    
    @discardableResult
    func createParty(mediaId: String) async throws -> PartyState {
        let response: PartyResponse = try await apiManager.send(
            path: "/api/parties",
            method: "POST",
            body: CreatePartyRequest(mediaId: mediaId)
        )
        
        try applyAuthoritativeParty(response.party)
        return response.party
    }
    
    @discardableResult
    func joinParty(
        partyId: String,
        displayName: String? = nil,
        autoConnect: Bool = true
    ) async throws -> JoinedParty {
        let request = JoinPartyRequest(displayName: resolvedDisplayName(from: displayName))
        let joinedParty: JoinedParty = try await apiManager.send(
            path: "/api/parties/\(escapedPathComponent(partyId))/join",
            method: "POST",
            body: request
        )
        
        currentClientId = joinedParty.clientId
        try applyAuthoritativeParty(joinedParty.party)
        
        if autoConnect {
            connectEventStream(partyId: joinedParty.party.id, clientId: joinedParty.clientId)
        }
        
        return joinedParty
    }
    
    func connectEventStream(partyId: String? = nil, clientId: String? = nil) {
        let resolvedPartyId = partyId ?? currentParty?.id
        let resolvedClientId = clientId ?? currentClientId
        
        guard let resolvedPartyId else {
            streamConnectionState = .disconnected
            lastStreamError = PartyAPIManagerError.missingParty.localizedDescription
            return
        }
        
        guard let resolvedClientId else {
            streamConnectionState = .disconnected
            lastStreamError = PartyAPIManagerError.missingClientId.localizedDescription
            return
        }
        
        disconnectEventStream(shouldResetState: false)
        streamConnectionState = .connecting
        lastStreamError = nil
        
        do {
            var request = try apiManager.makeRequest(
                path: "/api/parties/\(escapedPathComponent(resolvedPartyId))/events",
                method: "GET",
                queryItems: [
                    URLQueryItem(name: "clientId", value: resolvedClientId)
                ]
            )
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            
            streamTask = Task { [weak self] in
                await self?.consumeEventStream(request)
            }
        }
        catch {
            streamConnectionState = .disconnected
            lastStreamError = error.localizedDescription
        }
    }
    
    func disconnectEventStream(shouldResetState: Bool = true) {
        streamTask?.cancel()
        streamTask = nil
        
        if shouldResetState {
            streamConnectionState = .idle
        }
    }
    
    @discardableResult
    func sendPlaybackControl(
        action: PartyControlAction,
        currentTime: TimeInterval? = nil,
        paused: Bool? = nil
    ) async throws -> PartyState {
        guard let partyId = currentParty?.id else {
            throw PartyAPIManagerError.missingParty
        }
        
        guard let clientId = currentClientId else {
            throw PartyAPIManagerError.missingClientId
        }
        
        let request = PlaybackControlRequest(
            clientId: clientId,
            action: action.rawValue,
            currentTime: currentTime ?? apiManager.currentPlaybackTime,
            paused: action == .seek
                ? (paused ?? apiManager.isPlayerPaused)
                : paused
        )
        
        let response: PartyResponse = try await apiManager.send(
            path: "/api/parties/\(escapedPathComponent(partyId))/control",
            method: "POST",
            body: request
        )
        
        try applyAuthoritativeParty(response.party)
        return response.party
    }
    
    @discardableResult
    func play() async throws -> PartyState {
        try await sendPlaybackControl(
            action: .play,
            currentTime: apiManager.currentPlaybackTime
        )
    }
    
    @discardableResult
    func pause() async throws -> PartyState {
        try await sendPlaybackControl(
            action: .pause,
            currentTime: apiManager.currentPlaybackTime
        )
    }
    
    @discardableResult
    func seek(to time: TimeInterval, paused: Bool? = nil) async throws -> PartyState {
        try await sendPlaybackControl(
            action: .seek,
            currentTime: time,
            paused: paused ?? apiManager.isPlayerPaused
        )
    }
    
    private func consumeEventStream(_ request: URLRequest) async {
        do {
            let (bytes, response) = try await apiManager.session.bytes(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw APIManagerError.invalidResponse
            }
            
            guard (200 ..< 300).contains(httpResponse.statusCode) else {
                var responseData = Data()
                for try await byte in bytes {
                    if responseData.count >= 16_384 {
                        break
                    }
                    responseData.append(byte)
                }
                throw apiManager.error(fromStatusCode: httpResponse.statusCode, data: responseData)
            }
            
            streamConnectionState = .connected
            var payloadLines: [String] = []
            
            for try await line in bytes.lines {
                if Task.isCancelled {
                    return
                }
                
                if line.hasPrefix(":") {
                    continue
                }
                
                if line.isEmpty {
                    try consumeBufferedEvent(lines: &payloadLines)
                    continue
                }
                
                if line.hasPrefix("data:") {
                    var payload = String(line.dropFirst(5))
                    if payload.hasPrefix(" ") {
                        payload.removeFirst()
                    }
                    payloadLines.append(payload)
                }
            }
            
            try consumeBufferedEvent(lines: &payloadLines)
            if !Task.isCancelled {
                streamConnectionState = .disconnected
            }
        }
        catch is CancellationError {
            streamConnectionState = .idle
        }
        catch {
            streamConnectionState = .disconnected
            lastStreamError = error.localizedDescription
        }
    }
    
    private func consumeBufferedEvent(lines: inout [String]) throws {
        guard !lines.isEmpty else {
            return
        }
        
        let data = Data(lines.joined(separator: "\n").utf8)
        lines.removeAll()
        
        let partyState = try apiManager.decoder.decode(PartyState.self, from: data)
        try applyAuthoritativeParty(partyState)
    }
    
    private func applyAuthoritativeParty(_ party: PartyState) throws {
        currentParty = party
        
        let needsFreshPlayerItem = apiManager.currentMedia?.id != party.media.id
            || apiManager.player.currentItem == nil
        if needsFreshPlayerItem {
            try apiManager.preparePlayer(for: party.media)
        }
        
        apiManager.synchronizePlayback(with: party.playback)
    }
    
    private func resolvedDisplayName(from explicitValue: String?) -> String {
        let candidate = (explicitValue?.isEmpty == false
            ? explicitValue
            : defaults.string(forKey: .USERNAME))
            .map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            } ?? ""
        
        if candidate.isEmpty {
            return "Guest"
        }
        
        return String(candidate.prefix(40))
    }
    
    private func escapedPathComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}
