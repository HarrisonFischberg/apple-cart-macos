import Foundation
import Testing
@testable import Core

@MainActor
private final class FakeBoard: PasteboardAccess {
    var changeCount = 1
    var text: String?, image: Data?, types: [String] = [], source: String?, previous: String?
    var pastes = 0, canPaste = true, cleared = 0
    func snapshot() -> PasteboardSnapshot { .init(changeCount: changeCount, types: types, text: text, imageData: image, sourceBundleID: source, previousBundleID: previous) }
    func write(text: String) { self.text = text; image = nil; types = []; changeCount += 1 }
    func write(imageData: Data) { image = imageData; text = nil; changeCount += 1 }
    func clear() { text = nil; image = nil; cleared += 1; changeCount += 1 }
    func paste() -> Bool { pastes += 1; return canPaste }
    /// What another app does.
    func copy(_ t: String, types: [String] = [], from: String? = nil) { text = t; image = nil; self.types = types; source = from; changeCount += 1 }
}

private final class Clock: @unchecked Sendable { var t = Date(timeIntervalSince1970: 2_000_000) }

@MainActor
private func make(_ b: FakeBoard, clock: Clock = Clock(), sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in try await Task.sleep(for: .seconds(3600)) }) -> (ClipboardHistory, URL, UserDefaults) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clip-" + UUID().uuidString)
    let d = UserDefaults(suiteName: "clip-" + UUID().uuidString)!
    return (ClipboardHistory(pasteboard: b, folder: dir, defaults: d, now: { clock.t }, sleep: sleep), dir, d)
}

@MainActor
@Suite struct ClipboardTests {
    @Test func clockRollbackReordersCopiesAndPreservesPinnedSearchResults() async {
        let board = FakeBoard(), clock = Clock()
        let (history, dir, _) = make(board, clock: clock)
        defer { try? FileManager.default.removeItem(at: dir) }
        board.copy("match newest"); history.check()
        clock.t.addTimeInterval(-60)
        board.copy("match older"); history.check()
        history.togglePin(history.items[1])
        board.copy("other"); history.check()
        #expect(history.items.map(\.text) == ["match newest", "other", "match older"])
        #expect(history.search(" MATCH ").map(\.text) == ["match older", "match newest"])
        clock.t.addTimeInterval(8 * 86_400)
        board.copy("fresh"); history.check()
        #expect(history.items.map(\.text) == ["fresh", "match older"])
        await history.flush()
    }

    @Test func burstAndUndoSaveOnlyTheLatestState() async throws {
        let board = FakeBoard()
        let (history, dir, defaults) = make(board)
        defer { try? FileManager.default.removeItem(at: dir) }
        for i in 1...50 {
            board.copy("Synthetic clip \(i)")
            history.check()
            if i == 20 { await Task.yield() }
        }
        history.clearAll()
        history.undoDelete()
        history.togglePin(try #require(history.items.first))
        history.stop()
        await history.flush()
        let restored = ClipboardHistory(pasteboard: board, folder: dir, defaults: defaults)
        #expect(restored.items == history.items)
        #expect(restored.items.count == 50 && restored.items.first?.pinned == true)
    }

    @Test func failedReplacementRetainsReferencedScreenshot() async throws {
        let board = FakeBoard()
        let (history, dir, _) = make(board)
        defer { try? FileManager.default.removeItem(at: dir) }
        board.write(imageData: Data([1, 2, 3]))
        history.check()
        await history.flush()
        let item = try #require(history.items.first)
        let image = try #require(history.imageURL(item))
        let index = dir.appendingPathComponent("history.json")
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        history.delete(item)
        history.discardUndo()
        await history.flush()
        #expect(history.status?.contains("could not be saved") == true)
        #expect(FileManager.default.fileExists(atPath: image.path))
        // Restarting the watcher must not sweep a still-referenced image.
        history.start()
        history.stop()
        await history.flush()
        #expect(FileManager.default.fileExists(atPath: image.path))
        try FileManager.default.removeItem(at: index)
        await history.flush()
        #expect(history.status == nil)
        #expect(!FileManager.default.fileExists(atPath: image.path))
        let restored = try JSONDecoder().decode([ClipItem].self, from: Data(contentsOf: index))
        #expect(restored.isEmpty)
    }

    @Test func unreadableHistoryPreservesIndexAndImages() throws {
        let b = FakeBoard(); let (_, dir, defaults) = make(b)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let index = dir.appendingPathComponent("history.json")
        let image = dir.appendingPathComponent(UUID().uuidString + ".png")
        let bytes = Data("incomplete".utf8)
        try bytes.write(to: index)
        try bytes.write(to: image)
        let h = ClipboardHistory(pasteboard: b, folder: dir, defaults: defaults)
        h.start()
        b.copy("new"); h.check(); h.stop()
        #expect(!h.isPolling && h.status != nil)
        #expect(try Data(contentsOf: index) == bytes)
        #expect(try Data(contentsOf: image) == bytes)
    }

    @Test func textCopiesDoNotSweepTheDirectory() async throws {
        let b = FakeBoard(); let (h, dir, _) = make(b)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let image = dir.appendingPathComponent(UUID().uuidString + ".png")
        try Data([1]).write(to: image)
        b.copy("new"); h.check()
        #expect(FileManager.default.fileExists(atPath: image.path))
        await h.flush()
        h.start(); h.stop()
        #expect(!FileManager.default.fileExists(atPath: image.path))
    }

    @Test func storesTextAndLinksNewestFirstAndDedupes() {
        let b = FakeBoard(); let (h, _, _) = make(b)
        b.copy("hello"); h.check(); b.copy("https://a.example/x"); h.check(); b.copy("hello"); h.check()
        #expect(h.items.map(\.text) == ["hello", "https://a.example/x"] && h.items[1].kind == .url)
    }

    @Test func concealedTransientAndAutoGeneratedItemsAreNeverStored() {
        let b = FakeBoard(); let (h, _, _) = make(b)
        for t in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"] {
            b.copy("secret-\(t)", types: ["public.utf8-plain-text", t]); h.check()
        }
        #expect(h.items.isEmpty)
        b.copy("fine", types: ["public.utf8-plain-text"]); h.check()
        #expect(h.items.count == 1)
    }

    @Test func excludedAppsAreSkippedAndNeverStoreRemovesExisting() {
        let b = FakeBoard(); let (h, _, d) = make(b)
        b.copy("a", from: "com.bank"); h.check(); b.copy("b", from: "com.ok"); h.check()
        h.neverStore(from: "com.bank")
        #expect(h.items.map(\.text) == ["b"])
        b.copy("c", from: "com.bank"); h.check()
        #expect(h.items.count == 1)
        #expect(Set(d.stringArray(forKey: "clipboard.excluded") ?? []) == ["com.bank"])
        // Copied in the bank app, then switched to the browser before the next poll.
        b.previous = "com.bank"; b.copy("d", from: "com.browser"); h.check()
        #expect(h.items.count == 1)
    }

    @Test func retentionDropsOldItemsButPinnedStayAndEverythingPersists() async {
        let b = FakeBoard(); let clock = Clock(); let (h, dir, d) = make(b, clock: clock)
        b.copy("old"); h.check(); b.copy("pinned"); h.check()
        h.togglePin(h.items.first { $0.text == "pinned" }!)
        clock.t += 8 * 86_400
        b.copy("new"); h.check()
        #expect(Set(h.items.compactMap(\.text)) == ["pinned", "new"])
        await h.flush()
        let again = ClipboardHistory(pasteboard: b, folder: dir, defaults: d, now: { clock.t })
        #expect(Set(again.items.compactMap(\.text)) == ["pinned", "new"])
    }

    @Test func searchFindsTextAndPinnedComeFirst() {
        let b = FakeBoard(); let (h, _, _) = make(b)
        for t in ["alpha one", "beta two", "alpha three"] { b.copy(t); h.check() }
        h.togglePin(h.items.first { $0.text == "alpha one" }!)
        #expect(h.search("ALPHA").map(\.text) == ["alpha one", "alpha three"])
        #expect(h.search("").first?.text == "alpha one")
    }

    @Test func imagesAreFilesAndTheirFilesGoWhenPruned() async throws {
        let b = FakeBoard(); let clock = Clock(); let (h, dir, _) = make(b, clock: clock)
        b.image = Data(repeating: 7, count: 100); b.text = nil; b.changeCount += 1; h.check()
        let f = try #require(h.items.first?.imageFile)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(f).path))
        clock.t += 9 * 86_400; h.setRetention(7)
        await h.flush()
        #expect(h.items.isEmpty && !FileManager.default.fileExists(atPath: dir.appendingPathComponent(f).path))
    }

    @Test func deleteCanBeUndone() {
        let b = FakeBoard(); let (h, _, _) = make(b)
        b.copy("x"); h.check(); h.delete(h.items[0])
        #expect(h.items.isEmpty)
        h.undoDelete()
        #expect(h.items.count == 1)
    }

    @Test func deletedScreenshotLeavesDiskWhenUndoEndsOrToolStops() async throws {
        let b = FakeBoard(); let (h, dir, _) = make(b, sleep: { _ in })
        b.image = Data(repeating: 7, count: 100); b.changeCount += 1; h.check()
        let f = dir.appendingPathComponent(try #require(h.items.first?.imageFile)).path
        h.delete(h.items[0])
        #expect(FileManager.default.fileExists(atPath: f)) // Undo can still bring it back
        for _ in 0..<100 where !h.lastDeleted.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        await h.flush()
        #expect(h.lastDeleted.isEmpty && !FileManager.default.fileExists(atPath: f))

        let b2 = FakeBoard(); let (h2, dir2, _) = make(b2) // undo window never ends by itself here
        b2.image = Data(repeating: 7, count: 100); b2.changeCount += 1; h2.check()
        let f2 = dir2.appendingPathComponent(try #require(h2.items.first?.imageFile)).path
        h2.delete(h2.items[0]); h2.stop()
        await h2.flush()
        #expect(h2.lastDeleted.isEmpty && !FileManager.default.fileExists(atPath: f2))
    }

    @Test func linkCleanerRemovesTrackingOnly() {
        #expect(LinkCleaner.clean("https://a.com/p?id=3&utm_source=x&fbclid=abc") == "https://a.com/p?id=3")
        #expect(LinkCleaner.clean("https://a.com/p?utm_medium=y") == "https://a.com/p")
        #expect(LinkCleaner.clean("not a link utm_source=1") == "not a link utm_source=1")
        #expect(LinkCleaner.clean("https://a.com/?q=swift") == "https://a.com/?q=swift")
    }

    @Test func linkCleanerPreservesEncodedValuesAndQueryStructure() {
        let link = "https://a.example/p?code=A%2BB%2F%3D&tag=1&tag=2&flag&empty=&q=a%26b%3Dc#part"
        let tracked = link.replacingOccurrences(of: "&tag=1", with: "&%75TM_source=x&tag=1")
        #expect(LinkCleaner.clean(tracked) == link)
        #expect(LinkCleaner.clean(link) == link)
        #expect(LinkCleaner.clean("https://a.example/?") == "https://a.example/?")
        #expect(LinkCleaner.clean("https://a.example/?fbclid=z#part") == "https://a.example/#part")
    }

    @Test func cleaningSkipsClipboardWriteWhenThereAreNoTrackers() async {
        let b = FakeBoard(); let (h, dir, _) = make(b)
        defer { try? FileManager.default.removeItem(at: dir) }
        h.setCleanLinks(true)
        let link = "https://a.example/?q=C%2B%2B"
        b.copy(link)
        let count = b.changeCount
        h.check()
        await h.flush()
        #expect(b.changeCount == count && b.text == link && h.items.first?.text == link)
    }

    @Test func cleanLinksRewritesTheClipboardOnceWhenOn() {
        let b = FakeBoard(); let (h, _, _) = make(b)
        b.copy("https://a.com/p?utm_source=x"); h.check()
        #expect(h.items[0].text == "https://a.com/p?utm_source=x" && b.text == "https://a.com/p?utm_source=x")
        h.setCleanLinks(true)
        b.copy("https://b.com/p?gclid=1"); h.check()
        #expect(b.text == "https://b.com/p" && h.items[0].text == "https://b.com/p")
        h.check(); #expect(h.items.count == 2)
    }

    @Test func autoClearEmptiesTheClipboardOnlyIfNothingNewWasCopied() async throws {
        let b = FakeBoard(); let (h, _, _) = make(b, sleep: { _ in })
        h.setAutoClear(true)
        b.copy("secret", types: ["org.nspasteboard.ConcealedType"]); h.check()
        try await Task.sleep(for: .milliseconds(100))
        #expect(b.cleared == 1 && h.items.isEmpty)
        let b2 = FakeBoard(); let (h2, _, _) = make(b2, sleep: { _ in try await Task.sleep(for: .milliseconds(50)) })
        h2.setAutoClear(true)
        b2.copy("one"); h2.check(); b2.copy("two") // copied again before the timer ends
        try await Task.sleep(for: .milliseconds(200))
        #expect(b2.cleared == 0)
        // Screen lock clears only while the tool is on.
        let b3 = FakeBoard(); let (h3, _, _) = make(b3)
        h3.setAutoClear(true)
        h3.screenLocked(); #expect(b3.cleared == 0)
        h3.start(); h3.screenLocked(); #expect(b3.cleared == 1); h3.stop()
    }

    @Test func pollRunsOnlyWhileOnAndPasteReportsMissingAccessibility() {
        let b = FakeBoard(); let (h, _, _) = make(b)
        #expect(!h.isPolling); h.start(); #expect(h.isPolling); h.stop(); #expect(!h.isPolling)
        b.copy("x"); h.check()
        b.canPaste = false
        #expect(!h.paste(h.items[0]) && h.status?.contains("Accessibility") == true)
        b.copy("<b>rich</b>"); #expect(h.pastePlainCurrent() == false && b.text == "<b>rich</b>")
    }

    @Test func copyingAnItemNeverSendsAPaste() {
        let b = FakeBoard(); let (h, _, _) = make(b)
        b.copy("first"); h.check(); b.copy("second"); h.check()
        let first = h.items.first { $0.text == "first" }!
        #expect(h.paste(first, andSend: false))
        #expect(b.text == "first" && b.pastes == 0 && h.status == "Copied.")
    }

    @Test func copyingAnOlderItemMovesItToTheTop() {
        let b = FakeBoard(), clock = Clock(); let (h, _, _) = make(b, clock: clock)
        b.copy("first"); h.check(); clock.t += 1; b.copy("second"); h.check(); clock.t += 1
        #expect(h.search("").first?.text == "second")
        h.paste(h.items.first { $0.text == "first" }!, andSend: false)
        #expect(h.search("").map(\.text) == ["first", "second"] && h.items.count == 2)
    }
}

extension ClipboardTests {
    @Test func cleaningPreservesEscapedFieldsAndIsIdempotent() {
        for prefix in ["http", "HtTpS", "\u{2003}HTTPS", "\nhttp"] {
            for tracker in ["UTM_a", "%75tm_source", "fbclid", "gcl%69d"] {
                for value in ["%2B", "%26", "a+b", "%3d", "%2526", "", "%C3%A9"] {
                    let kept = "a=\(value)&a=2&bare"
                    let base = "\(prefix)://example.org/"
                    let link = "\(base)?\(tracker)=1&\(kept)&utm_end=2#part"
                    let cleaned = LinkCleaner.clean(link)
                    #expect(cleaned == base.trimmingCharacters(in: .whitespacesAndNewlines) + "?" + kept + "#part")
                    #expect(LinkCleaner.clean(cleaned) == cleaned)
                }
            }
        }
    }

    @Test func undoAfterRecopyKeepsLatestIdentityAndPin() async throws {
        for text in ["x", "é", "https://example.org/"] {
            for pinned in [false, true] {
                let b = FakeBoard()
                let (h, dir, defaults) = make(b)
                defer { try? FileManager.default.removeItem(at: dir) }
                b.copy(text); h.check()
                if pinned { h.togglePin(h.items[0]) }
                h.delete(h.items[0])
                b.copy(text, from: "new"); h.check()
                let id = try #require(h.items.first?.id)
                h.undoDelete()
                #expect(h.items.map(\.id) == [id])
                #expect(h.items.first?.pinned == pinned)
                await h.flush()
                #expect(ClipboardHistory(pasteboard: b, folder: dir, defaults: defaults).items == h.items)
            }
        }
    }
}

extension ClipboardTests {
    @Test func lengthLimitCountsGraphemesAfterTrimming() async {
        let b = FakeBoard()
        let (h, dir, _) = make(b)
        defer { try? FileManager.default.removeItem(at: dir) }
        for unit in ["a", "é", "e\u{301}", "👨‍👧"] {
            let accepted = String(repeating: unit, count: ClipboardHistory.maxTextLength)
            b.copy("\n" + accepted + " "); h.check()
            #expect(h.items.first?.text == accepted)
            let before = h.items
            b.copy(accepted + unit); h.check()
            #expect(h.items == before)
        }
        await h.flush()
    }
}

extension ClipboardTests {
    @Test func escapedOctetsSurviveTrackerRemovalByteForByte() {
        // Escaped delimiters and invalid UTF-8 octets are still legal URL data.
        let base = "https://example.org/a%2Fb?"
        let fragment = "#x%26utm_source=keep"
        for byte in UInt8.min...UInt8.max {
            for format in ["%%%02X", "%%%02x"] {
                let escape = String(format: format, Int(byte))
                let fields = ["k\(escape)=+\(escape)%2B", "", "k\(escape)=\(escape)=2", "flag"]
                let expected = base + fields.joined(separator: "&") + fragment
                for index in 0...fields.count {
                    var input = fields
                    input.insert("%46bClId=\(escape)", at: index)
                    let cleaned = LinkCleaner.clean(base + input.joined(separator: "&") + fragment)
                    #expect(cleaned.utf8.elementsEqual(expected.utf8))
                    #expect(LinkCleaner.clean(cleaned) == expected)
                }
            }
        }
    }
}
