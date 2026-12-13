import AppKit
import QuartzCore

@MainActor
final class NonActivatingDotPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class SubtleDotView: NSView {
    private let dotLayer = CALayer()
    private var currentDiameter: CGFloat = 4.5

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        dotLayer.backgroundColor = NSColor(srgbRed: 0.14, green: 0.56, blue: 1.0, alpha: 0.92).cgColor
        dotLayer.borderWidth = 0.5
        dotLayer.borderColor = NSColor(white: 1.0, alpha: 0.28).cgColor
        dotLayer.shadowColor = NSColor.black.cgColor
        dotLayer.shadowOpacity = 0.22
        dotLayer.shadowRadius = 1.2
        dotLayer.shadowOffset = CGSize(width: 0, height: -0.5)

        layer?.addSublayer(dotLayer)
        updateDotGeometry(diameter: currentDiameter)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateDotGeometry(diameter: CGFloat) {
        currentDiameter = diameter
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let x = (bounds.width - diameter) / 2.0
        let y = (bounds.height - diameter) / 2.0
        dotLayer.frame = CGRect(x: x, y: y, width: diameter, height: diameter)
        dotLayer.cornerRadius = diameter / 2.0
        CATransaction.commit()
    }
}

@MainActor
final class CaretDotHUD {
    static let shared = CaretDotHUD()

    private static let panelCanvasSize = NSSize(width: 10, height: 10)
    private static let defaultDotDiameter: CGFloat = 3.6
    private static let defaultMaxAlpha: CGFloat = 0.62

    private let panel: NonActivatingDotPanel
    private let dotView: SubtleDotView
    private var isShowing = false

    var isVisible: Bool {
        isShowing && panel.isVisible
    }

    private init() {
        let rect = NSRect(origin: .zero, size: Self.panelCanvasSize)
        panel = NonActivatingDotPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.sharingType = .none
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .transient,
            .ignoresCycle
        ]

        dotView = SubtleDotView(frame: rect)
        panel.contentView = dotView
    }

    func showOrMove(belowCaretCocoaPoint caretBottom: NSPoint) {
        let defaults = UserDefaults.standard
        let enabled = (defaults.object(forKey: "dotEnabled") as? Bool) ?? true
        guard enabled else {
            hide(immediately: true)
            return
        }

        let rawSize = (defaults.object(forKey: "dotSize") as? Double) ?? Double(Self.defaultDotDiameter)
        let diameter = CGFloat(min(8.0, max(2.5, rawSize)))
        dotView.updateDotGeometry(diameter: diameter)

        let rawOpacity = (defaults.object(forKey: "dotOpacity") as? Double) ?? Double(Self.defaultMaxAlpha)
        let targetAlpha = CGFloat(min(1.0, max(0.15, rawOpacity)))

        // Position the tiny dot ~2.2pt directly below the bottom tip of the blinking caret:
        let snapHalf: (CGFloat) -> CGFloat = { ($0 * 2.0).rounded() / 2.0 }
        let origin = NSPoint(
            x: snapHalf(caretBottom.x - (Self.panelCanvasSize.width / 2.0)),
            y: snapHalf(caretBottom.y - Self.panelCanvasSize.height + 0.8)
        )
        panel.setFrameOrigin(origin)

        if !isShowing || !panel.isVisible {
            isShowing = true
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = targetAlpha
            }
        } else if abs(panel.alphaValue - targetAlpha) > 0.02 {
            panel.alphaValue = targetAlpha
        }
    }

    func hide(immediately: Bool = false) {
        guard isShowing || panel.isVisible else { return }
        isShowing = false

        if immediately {
            panel.alphaValue = 0.0
            panel.orderOut(nil)
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.09
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShowing else { return }
                self.panel.orderOut(nil)
            }
        }
    }
}
