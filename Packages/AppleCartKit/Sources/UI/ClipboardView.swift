import AppKit
import ImageIO
import Core
import SwiftUI

public struct ClipboardView: View {
    let history: ClipboardHistory
    let close: () -> Void
    @State private var query = ""

    public init(history: ClipboardHistory, close: @escaping () -> Void) { self.history = history; self.close = close }

    public var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondary)
                    TextField("Search clips", text: $query).textFieldStyle(.plain).accessibilityLabel("Search clipboard history")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 11).frame(minHeight: 36)
                .panelSurface()
                // Pinned items stay. Erased items can be brought back with Undo for a few seconds; after that their screenshots leave the disk too.
                if history.items.contains(where: { !$0.pinned }) {
                    // No confirm sheet: a second window takes the click away from the panel, which closes it before the
                    // erase runs. Undo below covers a slip for a few seconds instead.
                    Button { history.clearAll() } label: {
                        Image(systemName: "trash").foregroundStyle(Palette.secondary).frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Erase unpinned clips").help("Erase unpinned clips")
                }
            }
            ScrollView {
                VStack(spacing: 8) {
                    if !history.lastDeleted.isEmpty, !history.lastDeleted.contains(where: { history.excluded.contains($0.sourceBundleID ?? "") }) {
                        HStack {
                            Text(history.lastDeleted.count == 1 ? "Clip deleted" : "\(history.lastDeleted.count) clips erased").font(.callout)
                            Spacer()
                            Button("Undo", action: history.undoDelete)
                        }.padding(.horizontal, 8)
                    }
                    if let s = history.status { Text(s).font(.callout).foregroundStyle(Palette.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                    let shown = history.search(query)
                    if shown.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "doc.on.clipboard").font(.system(size: 30)).foregroundStyle(Palette.secondary)
                            Text(query.isEmpty ? "Copied items will appear here." : "No matches.").hint()
                                .multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity, minHeight: 160)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                                if i > 0 { Divider() }
                                row(item)
                            }
                        }
                        .panelSurface()
                    }
                }
            }
        }
        .toolPage()
    }

    private func row(_ item: ClipItem) -> some View {
        HStack(spacing: 10) {
            // Picking an item only puts it back on the clipboard. It never types into the app in front.
            Button { if history.paste(item, andSend: false) { close() } } label: {
                HStack(spacing: 10) {
                    Image(systemName: item.kind == .url ? "link" : item.kind == .image ? "photo" : "text.alignleft")
                        .foregroundStyle(Palette.accent).frame(width: 26, height: 26)
                        .background(Palette.wash, in: RoundedRectangle(cornerRadius: 9)).accessibilityHidden(true)
                    preview(item)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Copies this item to the clipboard")
            if item.pinned { Image(systemName: "pin.fill").foregroundStyle(Palette.accent).accessibilityLabel("Pinned") }
            Menu {
                Button("Copy") { history.paste(item, andSend: false) }
                Button(item.pinned ? "Unpin" : "Pin") { history.togglePin(item) }
                if let src = item.sourceBundleID { Button("Never store from this app") { history.neverStore(from: src) } }
                Divider()
                Button("Delete", role: .destructive) { history.delete(item) }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("More actions")
        }
        .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 48)
        .contextMenu {
            Button("Copy") { history.paste(item, andSend: false) }
            Button(item.pinned ? "Unpin" : "Pin") { history.togglePin(item) }
            Button("Delete", role: .destructive) { history.delete(item) }
        }
    }

    @ViewBuilder
    private func preview(_ item: ClipItem) -> some View {
        switch item.kind {
        case .image:
            ClipThumbnail(url: history.imageURL(item))
        case .url, .text:
            VStack(alignment: .leading, spacing: 2) {
                Text(item.text ?? "").lineLimit(2).truncationMode(.tail).multilineTextAlignment(.leading)
                Text(item.copiedAt.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Palette.secondary)
            }
        }
    }
}

/// Decode a preview at display size, without retaining the whole screenshot in the list.
private struct ClipThumbnail: View {
    let url: URL?
    @State private var image: CGImage?
    @State private var loading = true

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityElement().accessibilityLabel("Copied image")
            } else if loading {
                ProgressView().controlSize(.small)
            } else {
                Label("Image unavailable", systemImage: "photo.badge.exclamationmark")
                    .foregroundStyle(Palette.secondary)
            }
        }
        .frame(maxWidth: 120, maxHeight: 60)
        .task(id: url) {
            loading = true
            image = nil
            let result = await Task.detached(priority: .utility) { [url] () -> CGImage? in
                guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                kCGImageSourceCreateThumbnailWithTransform: true,
                                                kCGImageSourceShouldCacheImmediately: true,
                                                kCGImageSourceThumbnailMaxPixelSize: 240]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            guard !Task.isCancelled else { return }
            image = result
            loading = false
        }
    }
}

public struct ScreenReadView: View {
    let reader: ScreenReader
    let start: () -> Void
    let openSettings: () -> Void

    public init(reader: ScreenReader, start: @escaping () -> Void, openSettings: @escaping () -> Void) {
        self.reader = reader; self.start = start; self.openSettings = openSettings
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    ToolHeading(title: "Copy text", symbol: "text.viewfinder", value: "⌃⌥⌘T")
                    Text("Select text in an image, video or window to copy it locally.").hint()
                    Button("Select an area", action: start).buttonStyle(ChipStyle(selected: true))
                    if reader.phase == .needsPermission {
                        Text("Screen Recording is off for Apple Cart. It is only used for the area you pick; nothing is recorded or saved.").foregroundStyle(Palette.secondary)
                        Button("Open Screen Recording settings", action: openSettings)
                    }
                    if reader.phase == .failed { Text("The screen could not be read. Try again.").foregroundStyle(Palette.secondary) }
                }
                .toolCard()
                result
            }
            .toolPage()
        }
    }

    @ViewBuilder private var result: some View {
        switch reader.last {
        case .text(let t): card("Copied", t)
        case .nothing: Text("No text found in that area.").foregroundStyle(Palette.secondary)
        default: EmptyView()
        }
    }

    private func card(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: "checkmark.circle").font(.system(size: 13, weight: .medium))
                Spacer()
                Button(role: .destructive, action: reader.deleteResult) {
                    Image(systemName: "trash").frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete result from this page")
                .help("Delete this result from the page. The clipboard and its history stay unchanged.")
            }
            Text(body).lineLimit(8).textSelection(.enabled)
        }
        .toolCard()
    }
}
