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

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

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
    case invalidInvite
    
    var errorDescription: String? {
        switch self {
        case .missingParty:
            return "There is no active party selected."
        case .missingClientId:
            return "Join a party before opening the event stream or sending controls."
        case .invalidInvite:
            return "Enter a valid party code or invite link."
        }
    }
}

private enum PartyEventStreamError: LocalizedError {
    case ended

    var errorDescription: String? {
        switch self {
        case .ended:
            return "The party event stream ended."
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

private struct LeavePartyRequest: Encodable {
    let clientId: String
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
    private var shouldMaintainEventStream = false
    private var lifecycleObservers: [NSObjectProtocol] = []
    
    init(defaults: UserDefaults = .standard) {
        self.apiManager = APIManager.shared
        self.defaults = defaults
        registerLifecycleObservers()
    }

    var currentInviteURL: URL? {
        guard let partyId = currentParty?.id else {
            return nil
        }

        return inviteURL(for: partyId)
    }

    var currentInviteCode: String? {
        currentParty?.id
    }

    var currentInviteShareText: String? {
        guard let partyId = currentParty?.id else {
            return nil
        }

        return """
        Join my PookieParty session.
        Open the app and enter this party code:
        \(partyId)
        """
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

    @discardableResult
    func createAndJoinParty(
        for media: MediaItem,
        displayName: String? = nil
    ) async throws -> JoinedParty {
        leaveCurrentParty(resetPlayer: true)

        let createdParty = try await createParty(mediaId: media.id)
        return try await joinParty(
            partyId: createdParty.id,
            displayName: displayName,
            autoConnect: true
        )
    }

    @discardableResult
    func joinParty(
        from inviteInput: String,
        displayName: String? = nil
    ) async throws -> JoinedParty {
        leaveCurrentParty(resetPlayer: true)

        let partyId = try resolvePartyID(from: inviteInput)
        return try await joinParty(
            partyId: partyId,
            displayName: displayName,
            autoConnect: true
        )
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

        shouldMaintainEventStream = true
        cancelEventStreamTask(shouldResetState: false)
        streamConnectionState = .connecting
        lastStreamError = nil

        streamTask = Task { [weak self] in
            await self?.runEventStreamLoop(
                partyId: resolvedPartyId,
                clientId: resolvedClientId
            )
        }
    }
    
    func disconnectEventStream(shouldResetState: Bool = true) {
        shouldMaintainEventStream = false
        cancelEventStreamTask(shouldResetState: shouldResetState)
    }

    private func cancelEventStreamTask(shouldResetState: Bool) {
        streamTask?.cancel()
        streamTask = nil
        
        if shouldResetState {
            streamConnectionState = .idle
        }
    }

    func leaveCurrentParty(resetPlayer: Bool = true) {
        let partyId = currentParty?.id
        let clientId = currentClientId

        disconnectEventStream()
        currentParty = nil
        currentClientId = nil
        lastStreamError = nil

        if resetPlayer {
            apiManager.resetPlayer()
        }

        guard let partyId, let clientId else {
            return
        }

        Task {
            do {
                let _: PartyResponse = try await apiManager.send(
                    path: "/api/parties/\(escapedPathComponent(partyId))/leave",
                    method: "POST",
                    body: LeavePartyRequest(clientId: clientId)
                )
            } catch {
                print("Party leave error: \(error.localizedDescription)")
            }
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
    
    private func consumeEventStream(_ request: URLRequest) async throws {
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
        lastStreamError = nil
        var payloadLines: [String] = []
        
        for try await line in bytes.lines {
            try Task.checkCancellation()
            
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
        throw PartyEventStreamError.ended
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

        try apiManager.applySynchronizedPlaybackUpdate {
            let needsFreshPlayerItem = apiManager.currentMedia?.id != party.media.id
                || apiManager.player.currentItem == nil
            if needsFreshPlayerItem {
                try apiManager.preparePlayer(for: party.media)
            }

            apiManager.synchronizePlayback(with: party.playback)
        }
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

    private func runEventStreamLoop(partyId: String, clientId: String) async {
        var reconnectDelay: TimeInterval = 1

        while shouldRetryEventStream(partyId: partyId, clientId: clientId), !Task.isCancelled {
            do {
                let request = try makeEventStreamRequest(
                    partyId: partyId,
                    clientId: clientId
                )
                try await consumeEventStream(request)
                reconnectDelay = 1
            } catch is CancellationError {
                return
            } catch {
                lastStreamError = error.localizedDescription
            }

            guard shouldRetryEventStream(partyId: partyId, clientId: clientId),
                  !Task.isCancelled else {
                break
            }

            streamConnectionState = .disconnected

            let nanoseconds = UInt64(reconnectDelay * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            reconnectDelay = min(reconnectDelay * 2, 10)

            if shouldRetryEventStream(partyId: partyId, clientId: clientId) {
                streamConnectionState = .connecting
            }
        }
    }

    private func makeEventStreamRequest(partyId: String, clientId: String) throws -> URLRequest {
        var request = try apiManager.makeRequest(
            path: "/api/parties/\(escapedPathComponent(partyId))/events",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "clientId", value: clientId)
            ]
        )
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        return request
    }

    private func shouldRetryEventStream(partyId: String, clientId: String) -> Bool {
        shouldMaintainEventStream
            && currentParty?.id == partyId
            && currentClientId == clientId
    }

    private func resumeEventStreamIfNeeded() {
        guard shouldMaintainEventStream,
              currentParty != nil,
              currentClientId != nil,
              streamConnectionState != .connected,
              streamConnectionState != .connecting else {
            return
        }

        connectEventStream()
    }

    private func registerLifecycleObservers() {
#if os(iOS)
        let notifications = [
            UIApplication.willEnterForegroundNotification,
            UIApplication.didBecomeActiveNotification
        ]
#elseif os(macOS)
        let notifications = [
            NSApplication.didBecomeActiveNotification
        ]
#else
        let notifications: [NSNotification.Name] = []
#endif

        for name in notifications {
            let observer = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.resumeEventStreamIfNeeded()
                }
            }
            lifecycleObservers.append(observer)
        }
    }

    private func inviteURL(for partyId: String) -> URL? {
        try? apiManager.url(for: "/party/\(escapedPathComponent(partyId))")
    }

    private func resolvePartyID(from inviteInput: String) throws -> String {
        let trimmedInput = inviteInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty else {
            throw PartyAPIManagerError.invalidInvite
        }

        if isValidPartyID(trimmedInput) {
            return trimmedInput
        }

        if let url = URL(string: trimmedInput) {
            let pathComponents = url.pathComponents.filter { component in
                component != "/"
            }
            if let partyId = pathComponents.reversed().first(where: isValidPartyID) {
                return partyId
            }
        }

        if let partyId = firstMatchingPartyID(in: trimmedInput) {
            return partyId
        }

        throw PartyAPIManagerError.invalidInvite
    }

    private func isValidPartyID(_ candidate: String) -> Bool {
        UUID(uuidString: candidate) != nil
    }

    private func firstMatchingPartyID(in value: String) -> String? {
        let pattern = #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        guard let match = regex.firstMatch(in: value, range: range),
              let matchRange = Range(match.range, in: value) else {
            return nil
        }

        return String(value[matchRange])
    }
}
