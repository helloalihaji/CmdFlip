import AVFAudio
import Foundation
import os

@MainActor
final class CuelumeAudio {
    enum Direction: String, CaseIterable {
        case forward
        case back
    }

    static let shared = CuelumeAudio()

    private static let supportedThemes: Set<String> = ["default", "mech", "bubble", "press"]
    private static let supportedFaVoices: Set<String> = ["glass", "bubble", "ping", "chime"]
    private static let poolSize = 2
    private static let logger = Logger(subsystem: "com.alireza.cmdflip", category: "CuelumeAudio")

    private var pools: [String: [AVAudioPlayer]] = [:]
    private var poolCursors: [String: Int] = [:]

    private init() {}

    func preload() {
        guard let soundsDir = Bundle.main.resourceURL?.appendingPathComponent("Sounds") else {
            Self.logger.error("Missing Bundle resourceURL for Cuelume sounds.")
            return
        }

        var keys: [String] = []
        for theme in Self.supportedThemes {
            for direction in Direction.allCases {
                keys.append("\(theme)-toggle-\(direction.rawValue)")
            }
        }
        for voice in Self.supportedFaVoices {
            keys.append("fa-\(voice)")
        }

        for key in keys {
            let fileURL = soundsDir.appendingPathComponent("\(key).wav")
            var players: [AVAudioPlayer] = []
            for _ in 0..<Self.poolSize {
                if let player = try? AVAudioPlayer(contentsOf: fileURL) {
                    player.prepareToPlay()
                    players.append(player)
                }
            }
            if !players.isEmpty {
                pools[key] = players
                poolCursors[key] = 0
            }
        }
    }

    func playLanguageSwitch(isPersianOrSecondary: Bool) {
        let defaults = UserDefaults.standard
        let isEnabled = (defaults.object(forKey: "enabled") as? Bool) ?? true
        guard isEnabled else { return }

        let rawVolume = (defaults.object(forKey: "volume") as? Double) ?? 1.0
        let volume = Float(min(1.0, max(0.0, rawVolume)))
        guard volume > 0 else { return }

        let key: String
        if isPersianOrSecondary {
            let requestedFa = defaults.string(forKey: "faVoice") ?? "glass"
            key = Self.supportedFaVoices.contains(requestedFa) ? "fa-\(requestedFa)" : "fa-glass"
        } else {
            let requestedTheme = defaults.string(forKey: "theme") ?? "mech"
            let theme = Self.supportedThemes.contains(requestedTheme) ? requestedTheme : "mech"
            key = "\(theme)-toggle-forward"
        }

        guard let players = pools[key], !players.isEmpty else { return }
        let idx = (poolCursors[key] ?? 0) % players.count
        poolCursors[key] = (idx + 1) % players.count

        let player = players[idx]
        if player.isPlaying {
            player.stop()
        }
        player.currentTime = 0
        player.volume = volume
        player.play()
    }
}
