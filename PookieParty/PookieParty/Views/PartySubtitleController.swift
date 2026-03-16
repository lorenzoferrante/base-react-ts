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
    private var lastLoggedCueText: String?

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

        let subtitleURL: URL
        do {
            guard let resolvedURL = try apiManager.subtitleURL(for: media) else {
                log("No subtitle URL configured for media \(media.id).")
                return
            }
            subtitleURL = resolvedURL
        } catch {
            log("Failed to build subtitle URL for media \(media.id): \(error.localizedDescription)")
            return
        }

        log("Subtitle download URL: \(subtitleURL.absoluteString)")

        do {
            let (data, response) = try await apiManager.session.data(from: subtitleURL)
            if let httpResponse = response as? HTTPURLResponse {
                log("Subtitle fetch status: \(httpResponse.statusCode)")
                guard (200 ..< 300).contains(httpResponse.statusCode) else {
                    return
                }
            }

            guard let content = String(data: data, encoding: .utf8) else {
                log("Subtitle payload for media \(media.id) was not valid UTF-8.")
                return
            }

            cues = parseWebVTT(content)
            log("Subtitle parse result count: \(cues.count)")
            ensureTimeObserver()
            updateCurrentText()
        } catch {
            log("Subtitle load error: \(error.localizedDescription)")
        }
    }

    func stop() {
        if let timeObserverToken {
            apiManager.player.removeTimeObserver(timeObserverToken)
            self.timeObserverToken = nil
        }

        cues = []
        currentText = nil
        lastLoggedCueText = nil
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
        let nextText = cues.first(where: { cue in
            currentTime >= cue.start && currentTime <= cue.end
        })?.text
        if nextText != currentText {
            logCurrentCueSelection(nextText, at: currentTime)
        }
        currentText = nextText
    }

    private func parseWebVTT(_ content: String) -> [Cue] {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        if !lines.isEmpty {
            lines[0] = lines[0].replacingOccurrences(of: "\u{feff}", with: "")
        }

        var cues: [Cue] = []
        var index = 0

        if index < lines.count,
           trimmedCueLine(lines[index]).hasPrefix("WEBVTT") {
            index += 1
        }

        while index < lines.count {
            let line = trimmedCueLine(lines[index])
            if line.isEmpty {
                index += 1
                continue
            }

            if isMetadataBlock(line) {
                index += 1
                while index < lines.count && !trimmedCueLine(lines[index]).isEmpty {
                    index += 1
                }
                continue
            }

            var timingLine = line
            if !timingLine.contains("-->") {
                index += 1
                guard index < lines.count else {
                    break
                }

                timingLine = trimmedCueLine(lines[index])
                guard timingLine.contains("-->") else {
                    continue
                }
            }

            index += 1
            var textLines: [String] = []
            while index < lines.count {
                let textLine = trimmedCueLine(lines[index])
                if textLine.isEmpty {
                    break
                }
                textLines.append(textLine)
                index += 1
            }

            if let cue = parseCue(timingLine: timingLine, textLines: textLines) {
                cues.append(cue)
            }
        }

        return cues
    }

    private func parseCue(timingLine: String, textLines: [String]) -> Cue? {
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

    private func trimmedCueLine(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isMetadataBlock(_ value: String) -> Bool {
        value == "STYLE"
            || value == "REGION"
            || value == "NOTE"
            || value.hasPrefix("NOTE ")
    }

    private func logCurrentCueSelection(_ text: String?, at currentTime: TimeInterval) {
        guard text != lastLoggedCueText else {
            return
        }

        if let text, !text.isEmpty {
            log("Current cue @ \(String(format: "%.2f", currentTime))s: \(text)")
        } else {
            log("Current cue cleared @ \(String(format: "%.2f", currentTime))s")
        }

        lastLoggedCueText = text
    }

    private func log(_ message: String) {
        print("PartySubtitleController: \(message)")
    }
}
