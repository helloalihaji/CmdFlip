import AppKit
import Carbon
import CoreGraphics
import IOKit.hidsystem
import QuartzCore
import os

@MainActor
enum InputSourceSwitcher {
    struct LanguageInfo {
        let id: String
        let isEnglish: Bool
        let isRTL: Bool
    }

    private static let logger = Logger(
        subsystem: "com.alireza.cmdflip",
        category: "InputSource"
    )

    static func currentLanguageInfo() -> LanguageInfo {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return LanguageInfo(id: "com.apple.keylayout.US", isEnglish: true, isRTL: false)
        }
        return languageInfo(for: current)
    }

    static func selectNext() {
        let filter: [CFString: Any] = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!,
            kTISPropertyInputSourceIsSelectCapable: true,
            kTISPropertyInputSourceIsEnabled: true
        ]

        guard
            let cfArray = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue(),
            let sources = cfArray as? [TISInputSource],
            sources.count >= 2
        else {
            logger.error("Fewer than 2 selectable keyboard input sources available.")
            return
        }

        let currentID = (TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()).flatMap(sourceID) ?? ""
        let currentIndex = sources.firstIndex { sourceID($0) == currentID } ?? 0
        let nextIndex = (currentIndex + 1) % sources.count
        let nextSource = sources[nextIndex]
        let nextInfo = languageInfo(for: nextSource)

        let status = TISSelectInputSource(nextSource)
        if status == noErr {
            let isSecondary = !nextInfo.isEnglish
            CuelumeAudio.shared.playLanguageSwitch(isPersianOrSecondary: isSecondary)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            InputCaretInspector.shared.handleInputSourceSwitched(isEnglish: nextInfo.isEnglish)

            logger.info("Switched input source to \(nextInfo.id, privacy: .public)")
        } else {
            logger.error("TISSelectInputSource failed with OSStatus \(status)")
        }
    }

    private static func languageInfo(for source: TISInputSource) -> LanguageInfo {
        let id = sourceID(source) ?? ""
        let lowerID = id.lowercased()
        let primaryLang = (firstLanguageCode(source) ?? "").lowercased()

        if lowerID.contains("persian") || primaryLang == "fa"
            || lowerID.contains("arabic") || primaryLang == "ar"
            || primaryLang == "he" || primaryLang == "ur" {
            return LanguageInfo(id: id, isEnglish: false, isRTL: true)
        }

        let isEnglish = id.hasSuffix(".US")
            || id.hasSuffix(".ABC")
            || lowerID.contains(".british")
            || lowerID.contains(".australian")
            || lowerID.contains(".canadian")
            || primaryLang.hasPrefix("en")

        return LanguageInfo(id: id, isEnglish: isEnglish, isRTL: false)
    }

    private static func sourceID(_ source: TISInputSource) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }

    private static func firstLanguageCode(_ source: TISInputSource) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages),
              let langs = Unmanaged<CFArray>.fromOpaque(ptr).takeUnretainedValue() as? [String] else {
            return nil
        }
        return langs.first
    }
}

@MainActor
final class RightCommandDetector {
    private static let rightCommandKeyCode: UInt16 = 54
    private static let maxHoldDuration: TimeInterval = 0.30

    private static let disallowedModifiers: NSEvent.ModifierFlags = [
        .shift, .option, .control, .function
    ]
    private static let leftCmdMask = NSEvent.ModifierFlags.RawValue(NX_DEVICELCMDKEYMASK)
    private static let rightCmdMask = NSEvent.ModifierFlags.RawValue(NX_DEVICERCMDKEYMASK)

    private var rightCmdDownTime: TimeInterval?
    private var globalMonitor: Any?

    func start() {
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleFlagsChanged(event)
            }
        }
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        let flags = event.modifierFlags
        let rawFlags = flags.rawValue

        if !flags.intersection(Self.disallowedModifiers).isEmpty
            || (rawFlags & Self.leftCmdMask) != 0
            || NSEvent.pressedMouseButtons != 0
            || event.keyCode != Self.rightCommandKeyCode {
            rightCmdDownTime = nil
            return
        }

        let isRightCmdDown = (rawFlags & Self.rightCmdMask) != 0 || flags.contains(.command)

        if isRightCmdDown {
            if rightCmdDownTime == nil {
                rightCmdDownTime = CACurrentMediaTime()
            }
        } else {
            guard let downTime = rightCmdDownTime else { return }
            rightCmdDownTime = nil

            let holdDuration = CACurrentMediaTime() - downTime
            if holdDuration <= Self.maxHoldDuration,
               !Self.hadNonModifierActivity(withinLast: holdDuration + 0.002) {
                InputSourceSwitcher.selectNext()
            }
        }
    }

    private static func hadNonModifierActivity(withinLast window: TimeInterval) -> Bool {
        let trackedTypes: [CGEventType] = [
            .keyDown,
            .leftMouseDown,
            .rightMouseDown,
            .otherMouseDown,
            .scrollWheel
        ]
        for type in trackedTypes {
            let elapsed = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type)
            if elapsed >= 0, elapsed <= window {
                return true
            }
        }
        return false
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let detector = RightCommandDetector()
    private var activityToken: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        ProcessInfo.processInfo.disableAutomaticTermination("Global Right-Command listener")
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Low-latency Right-Command language switch listener"
        )
        CuelumeAudio.shared.preload()
        InputCaretInspector.shared.start()
        detector.start()
    }
}

@main
@MainActor
enum CmdFlipApp {
    private static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}
