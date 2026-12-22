import AppKit
import Foundation
import Testing
@testable import Core

private func textImage(_ s: String) -> CGImage {
    let size = NSSize(width: 600, height: 120)
    let img = NSImage(size: size)
    img.lockFocus()
    NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
    (s as NSString).draw(at: NSPoint(x: 20, y: 30), withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
    img.unlockFocus()
    return img.cgImage(forProposedRect: nil, context: nil, hints: nil)!
}

@MainActor private final class FakePicker: RegionSelecting {
    var region: ScreenRegion? = ScreenRegion(displayID: 1, rect: CGRect(x: 0, y: 0, width: 50, height: 50))
    func pickRegion() async -> ScreenRegion? { region }
}
@MainActor private final class FakeCapture: ScreenCapturing {
    var image: CGImage = textImage("x"); var error: CaptureFailure?
    func capture(_ r: ScreenRegion) async throws -> CGImage { if let error { throw error }; return image }
}
private struct FakeRecognizer: ImageRecognizing {
    var t = ""
    func text(in image: CGImage) async -> String { t }
}
@MainActor private final class Board: PasteboardAccess {
    var changeCount = 0, text: String?
    func snapshot() -> PasteboardSnapshot { .init(changeCount: changeCount, text: text) }
    func write(text: String) { self.text = text; changeCount += 1 }
    func write(imageData: Data) {}; func clear() { text = nil }; func paste() -> Bool { true }
}

@MainActor
@Suite struct ScreenReadingTests {
    @Test func visionReadsTextOffline() async {
        let t = await VisionRecognizer().text(in: textImage("Hello Apple Cart"))
        #expect(t.contains("Hello") && t.contains("Cart"), "got: \(t)")
    }

    @Test func textIsCopiedAndToasted() async {
        let b = Board(); var toasts: [String] = []
        let r = ScreenReader(picker: FakePicker(), capturer: FakeCapture(), recognizer: FakeRecognizer(t: " hi there \n"), pasteboard: b, toast: { toasts.append($0) })
        await r.run()
        #expect(b.text == "hi there" && r.last == .text("hi there") && toasts == ["Copied text."] && r.phase == .idle)
    }

    @Test func deletingResultLeavesTheClipboardAlone() async {
        let capture = FakeCapture()
        for result in ["hello", "", "  ", "🖥️\n東京"] {
            for replace in [false, true] {
                let b = Board()
                let r = ScreenReader(picker: FakePicker(), capturer: capture, recognizer: FakeRecognizer(t: result),
                                     pasteboard: b, toast: { _ in })
                await r.run()
                let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
                #expect(r.last == (trimmed.isEmpty ? .nothing : .text(trimmed)))
                if replace { b.write(text: "newer copy") }
                let count = b.changeCount, text = b.text
                for _ in 0..<2 {
                    r.deleteResult()
                    #expect(r.last == nil && b.text == text && b.changeCount == count)
                }
            }
        }
    }

    @Test func nothingFoundLeavesTheClipboardAlone() async {
        let b = Board(); b.text = "keep"; var toasts: [String] = []
        let r = ScreenReader(picker: FakePicker(), capturer: FakeCapture(), recognizer: FakeRecognizer(), pasteboard: b, toast: { toasts.append($0) })
        await r.run()
        #expect(r.last == .nothing && b.text == "keep" && toasts == ["No text found."])
    }

    @Test func cancelledPickDoesNothingAndDeniedPermissionShowsTheFix() async {
        let b = Board(); let p = FakePicker(); let c = FakeCapture(); var toasts: [String] = []
        let r = ScreenReader(picker: p, capturer: c, recognizer: FakeRecognizer(t: "x"), pasteboard: b, toast: { toasts.append($0) })
        p.region = nil; await r.run()
        #expect(r.phase == .idle && toasts.isEmpty && b.text == nil)
        p.region = ScreenRegion(displayID: 1, rect: .init(x: 0, y: 0, width: 9, height: 9)); c.error = .notAllowed
        await r.run()
        #expect(r.phase == .needsPermission && toasts == ["Screen Recording is off for Apple Cart."] && b.text == nil)
    }
}
