//
//  PartyPlayerView.swift
//  PookieParty
//
//  Created by Cursor on 3/16/26.
//

import AVKit
import SwiftUI

#if os(macOS)
import AppKit
#endif

struct PartyPlayerView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var apiManager = APIManager.shared
    @State private var partyAPIManager = PartyAPIManager.shared
    @State private var playbackObserver = PartyPlaybackControlObserver()
    @State private var subtitleController = PartySubtitleController()
    @State private var hasCleanedUp = false

    var body: some View {
        NavigationStack {
            Group {
                if let party = partyAPIManager.currentParty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            PartyVideoPlayer(player: apiManager.player, subtitleText: subtitleController.currentText)
                                .aspectRatio(16 / 9, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                                        .strokeBorder(.quaternary, lineWidth: 1)
                                }

                            GroupBox {
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(party.media.title)
                                        .font(.title2)
                                        .bold()

                                    Text(party.media.description.isEmpty
                                        ? "No description provided for this title."
                                        : party.media.description)
                                        .foregroundStyle(.secondary)

                                    if let inviteCode = partyAPIManager.currentInviteCode {
                                        Divider()

                                        LabeledContent("Party code") {
                                            Text(inviteCode)
                                                .font(.caption.monospaced())
                                                .multilineTextAlignment(.trailing)
                                                .textSelection(.enabled)
                                        }

                                        Text("Other devices can join by opening PookieParty and pasting this code in Join Party.")
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)

                                        if let inviteShareText = partyAPIManager.currentInviteShareText {
                                            ShareLink(item: inviteShareText) {
                                                Label("Share party invite", systemImage: "square.and.arrow.up")
                                                    .frame(maxWidth: .infinity)
                                            }
                                            .buttonStyle(.borderedProminent)
                                        }
                                    }
                                }
                            }

                            GroupBox("Room details") {
                                VStack(alignment: .leading, spacing: 12) {
                                    detailRow("Connection", value: connectionLabel)
                                    detailRow("Party ID", value: party.id)
                                    detailRow("Joined as", value: joinedDisplayName(in: party))
                                    detailRow("Playback", value: party.playback.paused ? "Paused" : "Playing")
                                    detailRow("Position", value: formattedDuration(party.playback.currentTime))
                                    detailRow("Last action", value: lastActionLabel(for: party))
                                    detailRow("Created", value: formattedDate(party.createdAt))
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            GroupBox("Participants") {
                                VStack(alignment: .leading, spacing: 12) {
                                    ForEach(party.participants) { participant in
                                        HStack {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(participant.displayName)
                                                    .fontWeight(.semibold)

                                                Text(formattedDate(participant.joinedAt))
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }

                                            Spacer()

                                            if participant.clientId == partyAPIManager.currentClientId {
                                                Text("You")
                                                    .font(.caption.weight(.semibold))
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 4)
                                                    .background(.tint.opacity(0.14), in: Capsule())
                                                    .foregroundStyle(.tint)
                                            }
                                        }

                                        if participant.id != party.participants.last?.id {
                                            Divider()
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(20)
                    }
                } else {
                    ContentUnavailableView(
                        "No Active Party",
                        systemImage: "person.3.sequence",
                        description: Text("Start a party from the media library to begin playback and share an invite link.")
                    )
                    .padding()
                }
            }
            .navigationTitle("Party Player")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        closePlayer()
                    }
                }

                if let inviteShareText = partyAPIManager.currentInviteShareText {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: inviteShareText) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
        .task {
            playbackObserver.start()
        }
        .task(id: partyAPIManager.currentParty?.media.id) {
            if let media = partyAPIManager.currentParty?.media {
                subtitleController.stop()
                await subtitleController.loadSubtitles(for: media)
            } else {
                subtitleController.stop()
            }
        }
        .task {
            await keepPlaybackAligned()
        }
        .onDisappear {
            cleanupIfNeeded()
        }
    }

    private var connectionLabel: String {
        switch partyAPIManager.streamConnectionState {
        case .idle:
            return "Idle"
        case .connecting:
            return "Connecting"
        case .connected:
            return "Live sync connected"
        case .disconnected:
            return "Disconnected"
        }
    }

    private func detailRow(_ title: String, value: String) -> some View {
        LabeledContent(title) {
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func joinedDisplayName(in party: PartyState) -> String {
        guard let currentClientId = partyAPIManager.currentClientId,
              let participant = party.participants.first(where: { $0.clientId == currentClientId }) else {
            return UserDefaults.standard.string(forKey: .USERNAME, default: "Guest")
        }

        return participant.displayName
    }

    private func lastActionLabel(for party: PartyState) -> String {
        if let lastActionBy = party.playback.lastActionBy, !lastActionBy.isEmpty {
            return "\(party.playback.lastAction.capitalized) by \(lastActionBy)"
        }

        return "Waiting for playback"
    }

    private func formattedDate(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private func formattedDuration(_ seconds: TimeInterval) -> String {
        let safeSeconds = max(0, Int(seconds.rounded()))
        let hours = safeSeconds / 3600
        let minutes = (safeSeconds % 3600) / 60
        let remainingSeconds = safeSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        }

        return String(format: "%02d:%02d", minutes, remainingSeconds)
    }

    private func closePlayer() {
        cleanupIfNeeded()
        dismiss()
    }

    private func cleanupIfNeeded() {
        guard !hasCleanedUp else {
            return
        }

        hasCleanedUp = true
        playbackObserver.stop()
        subtitleController.stop()
        partyAPIManager.leaveCurrentParty()
    }

    private func keepPlaybackAligned() async {
        while !Task.isCancelled {
            if let party = partyAPIManager.currentParty {
                apiManager.keepPlaybackAligned(
                    with: party.playback,
                    seekThreshold: party.playback.paused ? 0.35 : 0.75
                )
            }

            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
    }
}

private struct PartyVideoPlayer: View {
    let player: AVPlayer
    let subtitleText: String?

    var body: some View {
        PlatformPartyVideoPlayer(player: player, subtitleText: subtitleText)
    }
}

#if os(iOS)
private struct PlatformPartyVideoPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    let subtitleText: String?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = false
        context.coordinator.installOverlay(in: controller)
        context.coordinator.updateSubtitleText(subtitleText)
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player {
            controller.player = player
        }

        context.coordinator.installOverlay(in: controller)
        context.coordinator.updateSubtitleText(subtitleText)
    }

    final class Coordinator {
        private let hostingController = UIHostingController(rootView: PlayerSubtitleOverlay(text: nil))

        func installOverlay(in controller: AVPlayerViewController) {
            guard let overlayView = controller.contentOverlayView,
                  hostingController.view.superview == nil else {
                return
            }

            hostingController.view.backgroundColor = .clear
            hostingController.view.translatesAutoresizingMaskIntoConstraints = false
            overlayView.addSubview(hostingController.view)
            NSLayoutConstraint.activate([
                hostingController.view.leadingAnchor.constraint(equalTo: overlayView.leadingAnchor),
                hostingController.view.trailingAnchor.constraint(equalTo: overlayView.trailingAnchor),
                hostingController.view.topAnchor.constraint(equalTo: overlayView.topAnchor),
                hostingController.view.bottomAnchor.constraint(equalTo: overlayView.bottomAnchor)
            ])
        }

        func updateSubtitleText(_ text: String?) {
            hostingController.rootView = PlayerSubtitleOverlay(text: text)
        }
    }
}
#elseif os(macOS)
private struct PlatformPartyVideoPlayer: NSViewRepresentable {
    let player: AVPlayer
    let subtitleText: String?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.allowsPictureInPicturePlayback = true
        context.coordinator.installOverlay(in: view)
        context.coordinator.updateSubtitleText(subtitleText)
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }

        context.coordinator.installOverlay(in: nsView)
        context.coordinator.updateSubtitleText(subtitleText)
    }

    final class Coordinator {
        private let hostingView = NSHostingView(rootView: PlayerSubtitleOverlay(text: nil))

        func installOverlay(in playerView: AVPlayerView) {
            guard let overlayView = playerView.contentOverlayView,
                  hostingView.superview == nil else {
                return
            }

            hostingView.translatesAutoresizingMaskIntoConstraints = false
            hostingView.wantsLayer = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor
            overlayView.addSubview(hostingView)
            NSLayoutConstraint.activate([
                hostingView.leadingAnchor.constraint(equalTo: overlayView.leadingAnchor),
                hostingView.trailingAnchor.constraint(equalTo: overlayView.trailingAnchor),
                hostingView.topAnchor.constraint(equalTo: overlayView.topAnchor),
                hostingView.bottomAnchor.constraint(equalTo: overlayView.bottomAnchor)
            ])
        }

        func updateSubtitleText(_ text: String?) {
            hostingView.rootView = PlayerSubtitleOverlay(text: text)
        }
    }
}
#endif

private struct PlayerSubtitleOverlay: View {
    let text: String?

    var body: some View {
        VStack {
            Spacer()

            if let text, !text.isEmpty {
                Text(text)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.horizontal, 24)
                    .padding(.bottom, 18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
        .background(.clear)
    }
}

#Preview {
    PartyPlayerView()
}
