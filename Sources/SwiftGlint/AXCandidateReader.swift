import ApplicationServices
import Foundation
import SwiftGlintCore

actor AXCandidateReader {
    private var host: Target?
    private var inputMethod: Target?

    func snapshot(hostPID: pid_t?, inputMethodPID: pid_t?, hovering pointer: CGPoint?) -> CandidateSnapshot? {
        if host?.pid != hostPID { host = hostPID.map(Target.init(pid:)) }
        if inputMethod?.pid != inputMethodPID { inputMethod = inputMethodPID.map(Target.init(pid:)) }
        // Apple's InputMethodCandidateList is typically attached to the editor's AX window tree.
        return host?.snapshot(standalone: false, pointer: pointer)
            ?? inputMethod?.snapshot(standalone: true, pointer: pointer)
    }

    private final class Target {
        let pid: pid_t
        let application: AXUIElement
        private var cached: (root: AXUIElement, list: AXUIElement)?

        init(pid: pid_t) {
            self.pid = pid
            application = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(application, 0.045)
        }

        func snapshot(standalone: Bool, pointer: CGPoint?) -> CandidateSnapshot? {
            let end = ProcessInfo.processInfo.systemUptime + 0.028
            var roots = Accessibility.elements(kAXWindowsAttribute, of: application, limit: 16)
            if roots.isEmpty { roots = [application] }
            if let cached, roots.contains(where: { CFEqual($0, cached.root) }),
               let candidate = read(list: cached.list, root: cached.root, pointer: pointer) {
                return candidate
            }
            cached = nil

            var nodes = roots.map { (element: $0, root: $0, depth: 0) }
            var index = 0
            while index < nodes.count, index < 56, ProcessInfo.processInfo.systemUptime < end {
                let (element, root, depth) = nodes[index]
                index += 1
                let identifier = Accessibility.string(kAXIdentifierAttribute, of: element)?.lowercased()
                if identifier?.contains("inputmethodcandidate") == true
                    || identifier?.contains("imecandidate") == true
                    || isCandidateRole(element, standalone: standalone) {
                    if let candidate = read(list: element, root: root, pointer: pointer) {
                        cached = (root, element)
                        return candidate
                    }
                }
                if depth < 5, nodes.count < 56 {
                    let children = Accessibility.elements(kAXChildrenAttribute, of: element, limit: depth == 0 ? 16 : 8)
                    nodes.append(contentsOf: children.map { ($0, root, depth + 1) })
                }
            }
            return nil
        }

        private func isCandidateRole(_ element: AXUIElement, standalone: Bool) -> Bool {
            guard let role = Accessibility.string(kAXRoleAttribute, of: element) else { return false }
            if role == "AXCandidateList" { return true }
            if standalone { return ["AXList", "AXTable", "AXCollectionList", "AXMenu"].contains(role) }
            return false
        }

        private func read(list: AXUIElement, root: AXUIElement, pointer: CGPoint?) -> CandidateSnapshot? {
            guard !Accessibility.flag("AXHidden", of: root), !Accessibility.flag("AXHidden", of: list),
                  !Accessibility.flag(kAXMinimizedAttribute, of: root) else { return nil }
            let selectedChildren = Accessibility.elements(kAXSelectedChildrenAttribute, of: list, limit: 4)
            let selectedRows = selectedChildren.isEmpty
                ? Accessibility.elements(kAXSelectedRowsAttribute, of: list, limit: 4) : []
            var children: [AXUIElement]?
            func visibleChildren() -> [AXUIElement] {
                if let children { return children }
                let visible = Accessibility.elements(kAXVisibleChildrenAttribute, of: list, limit: 96)
                let items = visible.isEmpty ? Accessibility.elements(kAXChildrenAttribute, of: list, limit: 96) : visible
                children = items
                return items
            }

            var selected = selectedChildren.first ?? selectedRows.first
            if selected == nil {
                selected = visibleChildren().first { Accessibility.flag(kAXSelectedAttribute, of: $0) }
            }
            guard let selected else { return nil }

            let visibleItems = visibleChildren().filter { !Accessibility.flag("AXHidden", of: $0) }
            guard let bounds = CandidateBounds.frame(
                visibleItems: visibleItems.compactMap(Accessibility.frame),
                selectedItem: Accessibility.flag("AXHidden", of: selected) ? nil : Accessibility.frame(of: selected),
                containers: [Accessibility.frame(of: list), Accessibility.frame(of: root)].compactMap { $0 }
            ) else { return nil }
            let mainTop = CGDisplayBounds(CGMainDisplayID()).maxY
            var highlighted = selected
            if let pointer {
                let point = CGPoint(x: pointer.x, y: mainTop - pointer.y)
                if bounds.contains(point), let hovered = visibleItems.first(where: {
                    Accessibility.frame(of: $0)?.contains(point) == true
                }), candidateText(of: hovered) != nil {
                    highlighted = hovered
                }
            }
            guard let text = candidateText(of: highlighted) else { return nil }
            let appKitFrame = CGRect(x: bounds.minX, y: mainTop - bounds.maxY, width: bounds.width, height: bounds.height)
            return CandidateSnapshot(text: text, windowFrame: appKitFrame, processID: pid)
        }

        private func candidateText(of element: AXUIElement, depth: Int = 0) -> String? {
            for attribute in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] {
                guard let raw = Accessibility.string(attribute, of: element) else { continue }
                var text = LookupText.trimmed(raw)
                let afterNumber = text.drop(while: \.isNumber)
                if afterNumber.count != text.count,
                   let separator = afterNumber.first, separator.isWhitespace || "、.．)）:".contains(separator) {
                    text = String(afterNumber.drop(while: { $0.isWhitespace || "、.．)）:".contains($0) }))
                }
                if text.count <= LookupText.maximumLength, LookupText.containsChinese(text), !text.contains(where: \.isNewline) {
                    return text
                }
            }
            guard depth < 2 else { return nil }
            for child in Accessibility.elements(kAXChildrenAttribute, of: element, limit: 6) {
                if let text = candidateText(of: child, depth: depth + 1) { return text }
            }
            return nil
        }
    }
}
