//
//  PartyPlaybackControlObserver.swift
//  PookieParty
//
//  Created by Cursor on 3/16/26.
//

import AVFoundation
import Foundation

@MainActor
@Observable
final class PartyPlaybackControlObserver {
    private let apiManager: APIManager
    private let partyAPIManager: PartyAPIManager

    private var timeControlStatusObservation: NSKeyValueObservation?
    private var timeJumpObserver: NSObjectProtocol?
    private var seekDebounceTask: Task<Void, Never>?
    private var monitoringTask: Task<Void, Never>?

    private var hasStarted = false
    private var isSendingControl = false
    private var lastObservedTimeControlStatus: AVPlayer.TimeControlStatus?

    init() {
        self.apiManager = .shared
        self.partyAPIManager = .shared
    }

    init(
        apiManager: APIManager,
        partyAPIManager: PartyAPIManager
    ) {
        self.apiManager = apiManager
        self.partyAPIManager = partyAPIManager
    }

    func start() {
        guard !hasStarted else {
            return
        }

        hasStarted = true
        lastObservedTimeControlStatus = apiManager.player.timeControlStatus

        timeControlStatusObservation = apiManager.player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                await self?.handleTimeControlStatusChanged()
            }
        }

        timeJumpObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.timeJumpedNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                await self?.handleTimeJump(notification: notification)
            }
        }

        monitoringTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                await self.syncLocalPlaybackToParty()
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
    }

    func stop() {
        hasStarted = false
        timeControlStatusObservation?.invalidate()
        timeControlStatusObservation = nil

        if let timeJumpObserver {
            NotificationCenter.default.removeObserver(timeJumpObserver)
            self.timeJumpObserver = nil
        }

        seekDebounceTask?.cancel()
        seekDebounceTask = nil
        monitoringTask?.cancel()
        monitoringTask = nil
        isSendingControl = false
        lastObservedTimeControlStatus = nil
    }

    private var canSendPlaybackControl: Bool {
        hasStarted
            && !apiManager.isApplyingSynchronizedPlaybackUpdate
            && partyAPIManager.currentParty != nil
            && partyAPIManager.currentClientId != nil
            && apiManager.player.currentItem != nil
    }

    private func handleTimeControlStatusChanged() async {
        let currentStatus = apiManager.player.timeControlStatus
        defer {
            lastObservedTimeControlStatus = currentStatus
        }

        guard canSendPlaybackControl else {
            return
        }

        guard let lastObservedTimeControlStatus,
              lastObservedTimeControlStatus != currentStatus else {
            return
        }

        do {
            if currentStatus == .paused,
               lastObservedTimeControlStatus != .paused {
                try await partyAPIManager.pause()
            } else if currentStatus != .paused,
                      lastObservedTimeControlStatus == .paused {
                try await partyAPIManager.play()
            }
        } catch {
            print("Failed to send playback state change: \(error.localizedDescription)")
        }
    }

    private func handleTimeJump(notification: Notification) async {
        guard let currentItem = apiManager.player.currentItem,
              let jumpedItem = notification.object as? AVPlayerItem,
              jumpedItem === currentItem else {
            return
        }

        guard canSendPlaybackControl else {
            return
        }

        seekDebounceTask?.cancel()
        seekDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self, self.canSendPlaybackControl else {
                return
            }

            do {
                try await self.partyAPIManager.seek(
                    to: self.apiManager.currentPlaybackTime,
                    paused: self.apiManager.isPlayerPaused
                )
            } catch {
                print("Failed to send seek event: \(error.localizedDescription)")
            }
        }
    }

    private func syncLocalPlaybackToParty() async {
        guard canSendPlaybackControl,
              !isSendingControl,
              let party = partyAPIManager.currentParty else {
            return
        }

        let localPaused = apiManager.isPlayerPaused
        let localTime = apiManager.currentPlaybackTime
        let expectedPartyTime = apiManager.expectedPlaybackTime(for: party.playback)

        if localPaused != party.playback.paused {
            await sendControl(errorPrefix: "Failed to sync playback state") { [self] in
                if localPaused {
                    try await self.partyAPIManager.pause()
                } else {
                    try await self.partyAPIManager.play()
                }
            }
            return
        }

        let threshold = localPaused ? 0.35 : 0.8
        guard abs(localTime - expectedPartyTime) > threshold else {
            return
        }

        await sendControl(errorPrefix: "Failed to sync seek state") { [self] in
            try await self.partyAPIManager.seek(to: localTime, paused: localPaused)
        }
    }

    private func sendControl(
        errorPrefix: String,
        operation: @escaping @MainActor () async throws -> PartyState
    ) async {
        guard !isSendingControl else {
            return
        }

        isSendingControl = true
        defer {
            isSendingControl = false
        }

        do {
            _ = try await operation()
        } catch {
            print("\(errorPrefix): \(error.localizedDescription)")
        }
    }
}
