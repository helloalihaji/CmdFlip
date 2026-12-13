import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import QuartzCore
import os

private func axObserverCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    let name = notification as String
    let shouldHideFirst = name == (kAXWindowMovedNotification as String)
        || name == (kAXWindowResizedNotification as String)
        || name == (kAXUIElementDestroyedNotification as String)

    MainActor.assumeIsolated {
        if shouldHideFirst {
            CaretDotHUD.shared.hide(immediately: true)
            InputCaretInspector.shared.scheduleCaretRefresh(delay: 0.05)
        } else {
            InputCaretInspector.shared.scheduleCaretRefresh(delay: 0.012)
        }
    }
}

@MainActor
final class InputCaretInspector {
    static let shared = InputCaretInspector()

    private static let logger = Logger(subsystem: "com.alireza.cmdflip", category: "CaretInspector")
    private static let axTimeoutSeconds: Float = 0.05
    private static let maxDragBeforeHide: CGFloat = 6.0

    private let systemWideElement = AXUIElementCreateSystemWide()
    private var enabledManualAXPIDs: Set<pid_t> = []

    private var observedPID: pid_t = 0
    private var axObserver: AXObserver?

    private var mouseDownCocoaPoint: NSPoint = .zero

    private var mouseMonitor: Any?
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?
    private var inputSourceObserver: NSObjectProtocol?

    private var refreshWorkItem: DispatchWorkItem?
    private var scrollSettleWorkItem: DispatchWorkItem?
    private var englishSyncTimer: Timer?
    private var trustPollTimer: Timer?
    private var isTrusted = false
    private var isScrolling = false

    private init() {}

    func start() {
        AXUIElementSetMessagingTimeout(systemWideElement, Self.axTimeoutSeconds)

        mouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleMouseEvent(event)
            }
        }

        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleCaretRefresh(delay: 0.014)
            }
        }

        scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScrollEvent()
            }
        }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleFrontmostAppChanged()
            }
        }

        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let isEnglish = InputSourceSwitcher.currentLanguageInfo().isEnglish
                self.handleInputSourceSwitched(isEnglish: isEnglish)
            }
        }

        if AXIsProcessTrusted() {
            activateAccessibilityTracking()
        } else {
            let shouldPrompt = (UserDefaults.standard.object(forKey: "promptAccessibility") as? Bool) ?? true
            if shouldPrompt {
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
            Self.logger.info("Waiting for Accessibility permission to enable English caret dot.")
            startTrustPolling()
        }
    }

    func handleInputSourceSwitched(isEnglish: Bool) {
        if !isEnglish {
            refreshWorkItem?.cancel()
            stopEnglishSyncTimer()
            CaretDotHUD.shared.hide(immediately: true)
        } else if isTrusted {
            ensureEnglishSyncTimer()
            scheduleCaretRefresh(delay: 0.01)
        }
    }

    private func startTrustPolling() {
        trustPollTimer?.invalidate()
        trustPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard AXIsProcessTrusted() else { return }
                self?.activateAccessibilityTracking()
            }
        }
    }

    private func activateAccessibilityTracking() {
        guard !isTrusted else { return }
        isTrusted = true
        trustPollTimer?.invalidate()
        trustPollTimer = nil
        Self.logger.info("Accessibility trusted; persistent English caret dot active.")
        attachObserverToFrontmostApp()
        if InputSourceSwitcher.currentLanguageInfo().isEnglish {
            ensureEnglishSyncTimer()
        }
        scheduleCaretRefresh(delay: 0.03)
    }

    private func handleFrontmostAppChanged() {
        CaretDotHUD.shared.hide(immediately: true)
        guard AXIsProcessTrusted() else { return }
        if !isTrusted {
            activateAccessibilityTracking()
        } else {
            attachObserverToFrontmostApp()
            scheduleCaretRefresh(delay: 0.04)
        }
    }

    private func attachObserverToFrontmostApp() {
        if let oldObserver = axObserver {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(oldObserver),
                .commonModes
            )
            axObserver = nil
            observedPID = 0
        }

        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let pid = app.processIdentifier
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { return }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, Self.axTimeoutSeconds)

        if !enabledManualAXPIDs.contains(pid) {
            _ = AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            enabledManualAXPIDs.insert(pid)
        }

        var newObserver: AXObserver?
        guard AXObserverCreate(pid, axObserverCallback, &newObserver) == .success,
              let observer = newObserver else {
            return
        }

        let notifications: [CFString] = [
            kAXFocusedUIElementChangedNotification as CFString,
            kAXSelectedTextChangedNotification as CFString,
            kAXValueChangedNotification as CFString,
            kAXWindowMovedNotification as CFString,
            kAXWindowResizedNotification as CFString,
            kAXUIElementDestroyedNotification as CFString
        ]
        for notif in notifications {
            _ = AXObserverAddNotification(observer, appElement, notif, nil)
        }

        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(observer),
            .commonModes
        )
        axObserver = observer
        observedPID = pid
    }

    private func handleMouseEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            mouseDownCocoaPoint = NSEvent.mouseLocation
            if AXIsProcessTrusted() {
                if !isTrusted {
                    activateAccessibilityTracking()
                } else if observedPID != (NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0) {
                    attachObserverToFrontmostApp()
                }
            }
            scheduleCaretRefresh(delay: 0.025)

        case .leftMouseDragged:
            let dragPoint = NSEvent.mouseLocation
            if hypot(dragPoint.x - mouseDownCocoaPoint.x, dragPoint.y - mouseDownCocoaPoint.y) > Self.maxDragBeforeHide {
                CaretDotHUD.shared.hide(immediately: true)
            }

        case .leftMouseUp:
            scheduleCaretRefresh(delay: 0.025)

        default:
            break
        }
    }

    private func handleScrollEvent() {
        isScrolling = true
        CaretDotHUD.shared.hide(immediately: true)
        scrollSettleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isScrolling = false
                self.refreshCaretDotNow()
            }
        }
        scrollSettleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
    }

    func scheduleCaretRefresh(delay: TimeInterval) {
        refreshWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.refreshCaretDotNow()
            }
        }
        refreshWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func refreshCaretDotNow() {
        guard !isScrolling else { return }

        guard AXIsProcessTrusted() else {
            isTrusted = false
            CaretDotHUD.shared.hide(immediately: true)
            stopEnglishSyncTimer()
            startTrustPolling()
            return
        }

        guard InputSourceSwitcher.currentLanguageInfo().isEnglish else {
            CaretDotHUD.shared.hide(immediately: true)
            stopEnglishSyncTimer()
            return
        }

        ensureEnglishSyncTimer()

        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        if frontPID > 0 && frontPID != observedPID && frontPID != ProcessInfo.processInfo.processIdentifier {
            attachObserverToFrontmostApp()
        }

        guard let input = AXInputHelpers.resolveSystemFocusedEditableInput(systemWide: systemWideElement),
              let caretBottom = AXInputHelpers.exactBlinkingCaretCocoaPoint(for: input) else {
            CaretDotHUD.shared.hide()
            return
        }

        CaretDotHUD.shared.showOrMove(belowCaretCocoaPoint: caretBottom)
    }

    private func ensureEnglishSyncTimer() {
        guard englishSyncTimer == nil else { return }
        englishSyncTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshCaretDotNow()
            }
        }
    }

    private func stopEnglishSyncTimer() {
        englishSyncTimer?.invalidate()
        englishSyncTimer = nil
    }
}
