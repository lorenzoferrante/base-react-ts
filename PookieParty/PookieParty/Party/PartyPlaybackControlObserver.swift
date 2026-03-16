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

    private var hasStarted = false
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
}
