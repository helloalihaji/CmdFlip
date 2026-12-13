import AppKit
import ApplicationServices
import Foundation

@MainActor
enum AXInputHelpers {
    private static let nonTextInteractiveRoles: Set<String> = [
        "AXButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXMenu",
        "AXCheckBox", "AXRadioButton", "AXSlider", "AXScrollBar", "AXTabGroup",
        "AXToolbar", "AXLink", "AXIncrementor", "AXColorWell", "AXDisclosureTriangle"
    ]

    private static let stopWalkRoles: Set<String> = [
        "AXWindow", "AXApplication", "AXMenuBar", "AXScrollArea",
        "AXTable", "AXOutline", "AXList", "AXSheet", "AXDrawer"
    ]

    static func primaryScreenHeight() -> CGFloat {
        let primary = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        return primary?.frame.height ?? 0
    }

    static func quartzToCocoa(_ point: CGPoint) -> NSPoint {
        NSPoint(x: point.x, y: primaryScreenHeight() - point.y)
    }

    static func stringAttribute(_ element: AXUIElement, _ attr: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
              let str = value as? String else {
            return nil
        }
        return str
    }

    static func boolAttribute(_ element: AXUIElement, _ attr: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
              let num = value as? Bool else {
            return nil
        }
        return num
    }

    static func elementAttribute(_ element: AXUIElement, _ attr: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
              let ref = value,
              CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return nil
        }
        return (ref as! AXUIElement)
    }

    static func childrenElements(_ element: AXUIElement, maxCount: Int = 6) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let arr = value as? [AXUIElement] else {
            return []
        }
        return Array(arr.prefix(maxCount))
    }

    static func isAttributeSettable(_ element: AXUIElement, _ attr: String) -> Bool {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, attr as CFString, &settable) == .success else {
            return false
        }
        return settable.boolValue
    }

    static func cfRangeAttribute(_ element: AXUIElement, _ attr: String) -> CFRange? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success,
              let val = ref,
              CFGetTypeID(val) == AXValueGetTypeID() else {
            return nil
        }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue((val as! AXValue), .cfRange, &range) else {
            return nil
        }
        return range
    }

    static func quartzFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let pRef = posRef, CFGetTypeID(pRef) == AXValueGetTypeID(),
              let sRef = sizeRef, CFGetTypeID(sRef) == AXValueGetTypeID() else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue((pRef as! AXValue), .cgPoint, &pt),
              AXValueGetValue((sRef as! AXValue), .cgSize, &sz),
              sz.width > 0, sz.height > 0 else {
            return nil
        }
        return CGRect(origin: pt, size: sz)
    }

    static func isStrictlyEditableInput(_ element: AXUIElement) -> Bool {
        guard let role = stringAttribute(element, kAXRoleAttribute) else { return false }
        if nonTextInteractiveRoles.contains(role) || stopWalkRoles.contains(role) || role == "AXImage" {
            return false
        }

        let subrole = stringAttribute(element, kAXSubroleAttribute)
        if subrole == "AXSecureTextField" {
            return true
        }

        if let explicitEditable = boolAttribute(element, "AXEditable") {
            if !explicitEditable {
                return false
            }
            if role == "AXWebArea" {
                return true
            }
            return role == "AXTextField" || role == "AXTextArea" || role == "AXSearchField"
                || role == "AXComboBox" || role == "AXGroup" || role == "AXStaticText"
        }

        if elementAttribute(element, "AXEditableAncestor") != nil
            || elementAttribute(element, "AXHighestEditableAncestor") != nil {
            return role != "AXWebArea"
        }

        if role == "AXSearchField" || subrole == "AXSearchField" || role == "AXComboBox"
            || role == "AXTextField" || role == "AXTextArea" {
            return isAttributeSettable(element, kAXValueAttribute)
                || isAttributeSettable(element, kAXSelectedTextAttribute)
        }

        if role == "AXGroup" {
            return isAttributeSettable(element, kAXValueAttribute)
        }

        return false
    }

    static func resolveSystemFocusedEditableInput(systemWide: AXUIElement) -> AXUIElement? {
        guard let sysFocused = elementAttribute(systemWide, kAXFocusedUIElementAttribute) else {
            return nil
        }

        var current: AXUIElement? = sysFocused
        for _ in 0...4 {
            guard let el = current else { break }
            if let role = stringAttribute(el, kAXRoleAttribute) {
                if nonTextInteractiveRoles.contains(role) {
                    return nil
                }
                if isStrictlyEditableInput(el) {
                    return el
                }
                if let editableRoot = elementAttribute(el, "AXHighestEditableAncestor")
                    ?? elementAttribute(el, "AXEditableAncestor"),
                   isStrictlyEditableInput(editableRoot) {
                    return editableRoot
                }
                if stopWalkRoles.contains(role) || role == "AXWebArea" {
                    break
                }
            }
            current = elementAttribute(el, kAXParentAttribute)
        }
        return nil
    }

    // MARK: - Caret Coordinate Resolution

    static func exactBlinkingCaretCocoaPoint(for element: AXUIElement) -> NSPoint? {
        let selRange = cfRangeAttribute(element, kAXSelectedTextRangeAttribute)
        if let selRange, selRange.length > 0 {
            return nil
        }
        if let selText = stringAttribute(element, kAXSelectedTextAttribute), !selText.isEmpty {
            return nil
        }

        let elementFrame = quartzFrame(of: element)
            ?? elementAttribute(element, "AXHighestEditableAncestor").flatMap { quartzFrame(of: $0) }

        // 1. Native layout-engine TextMarkerRange (WebKit, Chromium/Electron, Rich Text)
        if let mRect = rawBoundsFromTextMarkers(element) {
            if isStandardCaretRect(mRect, maxAllowedWidth: 12.0),
               isInsideFrameIfKnown(CGPoint(x: mRect.midX, y: mRect.maxY), frame: elementFrame) {
                let x = mRect.width <= 3.0 ? mRect.midX : mRect.minX
                return quartzToCocoa(CGPoint(x: x, y: mRect.maxY))
            }
            if isZeroHeightInsertionPoint(mRect, inside: elementFrame), let frame = elementFrame {
                let bottomY = min(frame.maxY - 2.0, mRect.origin.y + 15.0)
                return quartzToCocoa(CGPoint(x: mRect.origin.x, y: bottomY))
            }
        }

        // 2. UTF-16 CFRange bounds (AppKit NSTextField/NSTextView, Safari, Chrome, Telegram)
        if let selRange {
            let caretPos = max(0, selRange.location)

            if let zeroRect = rawBoundsForCFRange(element, CFRange(location: caretPos, length: 0)) {
                if isStandardCaretRect(zeroRect, maxAllowedWidth: 12.0),
                   isInsideFrameIfKnown(CGPoint(x: zeroRect.midX, y: zeroRect.maxY), frame: elementFrame) {
                    return quartzToCocoa(CGPoint(x: zeroRect.midX, y: zeroRect.maxY))
                }
                if isZeroHeightInsertionPoint(zeroRect, inside: elementFrame), let frame = elementFrame {
                    let bottomY = min(frame.maxY - 2.0, zeroRect.origin.y + 15.0)
                    return quartzToCocoa(CGPoint(x: zeroRect.origin.x, y: bottomY))
                }
            }

            let nsText = (stringAttribute(element, kAXValueAttribute) ?? "") as NSString
            if caretPos > 0 {
                let hasCharAtPrev = caretPos <= nsText.length
                let prevUnit: unichar = hasCharAtPrev ? nsText.character(at: caretPos - 1) : 32
                let isNewline = (prevUnit == 10 || prevUnit == 13)

                if isNewline {
                    if caretPos < nsText.length,
                       let nextRect = rawBoundsForCFRange(element, CFRange(location: caretPos, length: 1)),
                       isStandardCaretRect(nextRect, maxAllowedWidth: 80.0) {
                        let x = isRTLCodeUnit(nsText.character(at: caretPos)) ? nextRect.maxX : nextRect.minX
                        return quartzToCocoa(CGPoint(x: x, y: nextRect.maxY))
                    }
                    if let prevRect = rawBoundsForCFRange(element, CFRange(location: caretPos - 1, length: 1)),
                       prevRect.height >= 4.0 || (elementFrame != nil) {
                        let leftX = (elementFrame?.minX ?? prevRect.minX) + 11.0
                        let stepY = max(16.0, prevRect.height)
                        let maxBottom = (elementFrame?.maxY ?? .greatestFiniteMagnitude) - 2.0
                        let nextLineY = min(maxBottom, max(prevRect.maxY, elementFrame?.minY ?? 0) + stepY)
                        return quartzToCocoa(CGPoint(x: leftX, y: nextLineY))
                    }
                } else if let prevRect = rawBoundsForCFRange(element, CFRange(location: caretPos - 1, length: 1)),
                          isStandardCaretRect(prevRect, maxAllowedWidth: 80.0),
                          isInsideFrameIfKnown(CGPoint(x: prevRect.maxX, y: prevRect.maxY), frame: elementFrame) {
                    let x = isRTLCodeUnit(prevUnit) ? prevRect.minX : prevRect.maxX
                    return quartzToCocoa(CGPoint(x: x, y: prevRect.maxY))
                }
            } else if nsText.length > 0,
                      let firstRect = rawBoundsForCFRange(element, CFRange(location: 0, length: 1)),
                      isStandardCaretRect(firstRect, maxAllowedWidth: 80.0),
                      isInsideFrameIfKnown(CGPoint(x: firstRect.minX, y: firstRect.maxY), frame: elementFrame) {
                let x = isRTLCodeUnit(nsText.character(at: 0)) ? firstRect.maxX : firstRect.minX
                return quartzToCocoa(CGPoint(x: x, y: firstRect.maxY))
            }
        }

        // 3. Pre-typing empty / custom focused input anchor (shows dot immediately before first keystroke!)
        guard let frame = elementFrame, frame.width >= 20.0, frame.height >= 14.0 else {
            return nil
        }

        for child in childrenElements(element, maxCount: 6) {
            if stringAttribute(child, kAXRoleAttribute) == "AXStaticText",
               let pFrame = quartzFrame(of: child),
               frame.insetBy(dx: -4.0, dy: -4.0).contains(pFrame.origin),
               pFrame.height >= 10.0, pFrame.height <= 42.0 {
                let bottomY = min(pFrame.maxY, pFrame.minY + 20.0)
                return quartzToCocoa(CGPoint(x: pFrame.minX, y: bottomY))
            }
        }

        let role = stringAttribute(element, kAXRoleAttribute) ?? ""
        let subrole = stringAttribute(element, kAXSubroleAttribute) ?? ""
        let isSearch = (role == "AXSearchField" || subrole == "AXSearchField")

        if frame.height <= 46.0 {
            let x = frame.minX + (isSearch ? 28.0 : 10.0)
            let y = frame.midY + min(9.0, frame.height * 0.27)
            return quartzToCocoa(CGPoint(x: x, y: y))
        } else {
            let x = frame.minX + 12.0
            let y = min(frame.maxY - 3.0, frame.minY + 24.0)
            return quartzToCocoa(CGPoint(x: x, y: y))
        }
    }

    // MARK: - Private Geometry Helpers

    private static func isStandardCaretRect(_ rect: CGRect, maxAllowedWidth: CGFloat) -> Bool {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite else {
            return false
        }
        if rect.origin.x == 0 && rect.origin.y == 0 && rect.size.width == 0 {
            return false
        }
        return rect.size.width <= maxAllowedWidth && rect.size.height >= 4.0 && rect.size.height <= 140.0
    }

    private static func isZeroHeightInsertionPoint(_ rect: CGRect, inside frame: CGRect?) -> Bool {
        guard let frame,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              (rect.origin.x != 0 || rect.origin.y != 0),
              rect.size.width <= 4.0,
              rect.size.height >= 0.0 && rect.size.height < 4.0 else {
            return false
        }
        return frame.insetBy(dx: -8.0, dy: -8.0).contains(rect.origin)
    }

    private static func isInsideFrameIfKnown(_ point: CGPoint, frame: CGRect?) -> Bool {
        guard let frame else { return true }
        return frame.insetBy(dx: -24.0, dy: -24.0).contains(point)
    }

    private static func isRTLCodeUnit(_ unit: unichar) -> Bool {
        (0x0590...0x08FF).contains(unit) || (0xFB50...0xFEFF).contains(unit)
    }

    private static func rawBoundsForCFRange(_ element: AXUIElement, _ range: CFRange) -> CGRect? {
        var mutable = range
        guard let rangeVal = AXValueCreate(.cfRange, &mutable) else { return nil }
        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeVal,
            &boundsRef
        ) == .success,
              let bRef = boundsRef,
              CFGetTypeID(bRef) == AXValueGetTypeID() else {
            return nil
        }
        var rect = CGRect.zero
        return AXValueGetValue((bRef as! AXValue), .cgRect, &rect) ? rect : nil
    }

    private static func rawBoundsFromTextMarkers(_ element: AXUIElement) -> CGRect? {
        var markerRangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            "AXSelectedTextMarkerRange" as CFString,
            &markerRangeRef
        ) == .success,
              let markerRange = markerRangeRef else {
            return nil
        }
        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            "AXBoundsForTextMarkerRange" as CFString,
            markerRange,
            &boundsRef
        ) == .success,
              let bRef = boundsRef,
              CFGetTypeID(bRef) == AXValueGetTypeID() else {
            return nil
        }
        var rect = CGRect.zero
        return AXValueGetValue((bRef as! AXValue), .cgRect, &rect) ? rect : nil
    }
}
