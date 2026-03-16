//
//  PartySubtitleController.swift
//  PookieParty
//
//  Created by Cursor on 3/16/26.
//

import AVFoundation
import Foundation

@MainActor
@Observable
final class PartySubtitleController {
    private struct Cue: Equatable {
        let start: TimeInterval
        let end: TimeInterval
        let text: String
    }

    private let apiManager: APIManager

    private var cues: [Cue] = []
    private var timeObserverToken: Any?
    private var currentMediaID: String?

    private(set) var currentText: String?

    init(apiManager: APIManager = .shared) {
        self.apiManager = apiManager
    }

    func loadSubtitles(for media: MediaItem) async {
        guard currentMediaID != media.id else {
            ensureTimeObserver()
            updateCurrentText()
            return
        }

        stop()
        currentMediaID = media.id

        guard let subtitleURL = try? apiManager.subtitleURL(for: media) else {
            return
        }

        do {
            let (data, _) = try await apiManager.session.data(from: subtitleURL)
            guard let content = String(data: data, encoding: .utf8) else {
                return
            }

            cues = parseWebVTT(content)
            ensureTimeObserver()
            updateCurrentText()
        } catch {
            print("Subtitle load error: \(error.localizedDescription)")
        }
    }

    func stop() {
        if let timeObserverToken {
            apiManager.player.removeTimeObserver(timeObserverToken)
            self.timeObserverToken = nil
        }

        cues = []
        currentText = nil
        currentMediaID = nil
    }

    private func ensureTimeObserver() {
        guard timeObserverToken == nil else {
            return
        }

        let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
        timeObserverToken = apiManager.player.addPeriodicTimeObserver(
            forInterval: interval,
            queue: .main
        ) { [weak self] _ in
            self?.updateCurrentText()
        }
    }

    private func updateCurrentText() {
        let currentTime = apiManager.currentPlaybackTime
        currentText = cues.first(where: { cue in
            currentTime >= cue.start && currentTime <= cue.end
        })?.text
    }

    private func parseWebVTT(_ content: String) -> [Cue] {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let blocks = normalized
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return blocks.compactMap(parseCueBlock)
    }

    private func parseCueBlock(_ block: String) -> Cue? {
        let lines = block
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard !lines.isEmpty else {
            return nil
        }

        let timingLineIndex = lines.firstIndex(where: { $0.contains("-->") }) ?? -1
        guard timingLineIndex >= 0 else {
            return nil
        }

        let timingLine = lines[timingLineIndex]
        let textLines = Array(lines[(timingLineIndex + 1)...])
        let timingParts = timingLine.components(separatedBy: "-->")
        guard timingParts.count == 2,
              let start = parseTimestamp(timingParts[0]),
              let end = parseTimestamp(timingParts[1]) else {
            return nil
        }

        let text = textLines
            .joined(separator: "\n")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else {
            return nil
        }

        return Cue(start: start, end: end, text: text)
    }

    private func parseTimestamp(_ rawValue: String) -> TimeInterval? {
        let trimmed = rawValue
            .components(separatedBy: " ")
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let components = trimmed.components(separatedBy: ":")
        guard components.count == 2 || components.count == 3 else {
            return nil
        }

        let hours: Double
        let minutes: Double
        let seconds: Double

        if components.count == 3 {
            hours = Double(components[0]) ?? 0
            minutes = Double(components[1]) ?? 0
            seconds = Double(components[2].replacingOccurrences(of: ",", with: ".")) ?? 0
        } else {
            hours = 0
            minutes = Double(components[0]) ?? 0
            seconds = Double(components[1].replacingOccurrences(of: ",", with: ".")) ?? 0
        }

        return (hours * 3600) + (minutes * 60) + seconds
    }
}
