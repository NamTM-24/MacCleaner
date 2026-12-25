import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// One step into an item: the item itself, a folder in it, or a file.
struct Place: Identifiable {
    let title: String
    let paths: [String]
    let isFile: Bool
    /// The item, on the first step only.
    var item: Item?

    var id: String { title + paths.joined(separator: "\n") }

    init(item: Item) {
        title = item.title
        paths = item.paths
        self.item = item
        isFile = item.paths.count == 1 && !Self.isFolder(item.paths[0])
    }

    init(entry: Preview.Entry) {
        title = entry.name
        paths = [entry.path]
        isFile = !entry.isFolder
    }

    private static func isFolder(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }
}

struct PreviewPage: View {
    let place: Place
    let onExplain: (String, [Item]) -> Void
    let onBack: () -> Void
    let onOpen: (Place) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Back", systemImage: "chevron.left", action: onBack)
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                VStack(alignment: .leading, spacing: 0) {
                    FittingText(full: place.title, shorter: Shorten.title(place.title), lines: 2).font(.headline)
                    FittingText(full: location, shorter: place.paths.count == 1 ? Shorten.path(location) : [])
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Show in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(place.paths.map { URL(filePath: $0) })
                }
                .help("Show in Finder")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .padding(.horizontal, 16).padding(.vertical, 12)
            if let item = place.item {
                WarningButton(text: item.rule.note, isSerious: item.isSerious, isWarning: item.canBeDeleted) { onExplain(item.title, [item]) }.font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.bottom, 12)
            }
            Divider()
            if place.isFile {
                FilePreview(path: place.paths[0])
            } else {
                FolderPreview(paths: place.paths, onOpen: onOpen)
            }
        }
    }

    private var location: String {
        place.paths.count == 1 ? (place.paths[0] as NSString).abbreviatingWithTildeInPath : "\(place.paths.count) places"
    }
}

private struct FolderPreview: View {
    let paths: [String]
    let onOpen: (Place) -> Void
    @State private var entries: [Preview.Entry] = []
    @State private var total: Int?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(entries) { entry in
                    Button { onOpen(Place(entry: entry)) } label: { row(entry) }.buttonStyle(.plain)
                }
                if let total, total > entries.count {
                    Text("and \((total - entries.count).formatted()) smaller")
                        .font(.callout).foregroundStyle(.secondary).padding(8)
                }
            }
            .padding(.vertical, 8)
        }
        .overlay {
            if total == nil {
                ProgressView().controlSize(.small).transition(.opacity)
            } else if entries.isEmpty {
                Text("Empty, or macOS does not let the app look inside").foregroundStyle(.secondary).transition(.opacity)
            }
        }
        .task {
            let found = await Preview.entries(of: paths)
            withAnimation(.smooth) {
                entries = found.largest
                total = found.total
            }
        }
    }

    private func row(_ entry: Preview.Entry) -> some View {
        HStack(spacing: 8) {
            Image(systemName: entry.isFolder ? "folder" : "doc").foregroundStyle(.secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                FittingText(full: entry.name, shorter: Shorten.fileName(entry.name), lines: 2)
                Text(entry.modified, format: .dateTime.day().month().year().hour().minute())
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(entry.size.bytes).monospacedDigit()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 16)
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .contentShape(.rect)
    }
}

private struct FilePreview: View {
    let path: String
    @State private var content: Preview.Content?
    @State private var picture: CGImage?

    var body: some View {
        ScrollView {
            Group {
                switch content {
                case .text(let text, let isWhole):
                    VStack(alignment: .leading, spacing: 8) {
                        Text(text.isEmpty ? "Empty file" : text)
                            .font(.callout.monospaced().weight(.medium)).textSelection(.enabled)
                        if !isWhole { Text("Only the first lines are shown").font(.callout).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                case .binary:
                    if let picture {
                        Image(picture, scale: 2, label: Text("Picture of the file")).resizable().scaledToFit()
                            .frame(maxHeight: 400).transition(.opacity)
                    } else {
                        Text("Not a text file").foregroundStyle(.secondary)
                    }
                case .unreadable:
                    Text("macOS does not let the app read this file").foregroundStyle(.secondary)
                case nil:
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .task {
            let path = path
            let found = await Task.detached { Preview.content(of: path) }.value
            withAnimation(.smooth) { content = found }
            guard found == .binary else { return }
            let request = QLThumbnailGenerator.Request(fileAt: URL(filePath: path), size: CGSize(width: 400, height: 400),
                                                       scale: 2, representationTypes: .thumbnail)
            // Test recordings have no file extension, so the type comes from the content.
            if let type = await Task.detached(operation: { Preview.mediaType(of: path) }).value {
                request.contentType = UTType(type)
            }
            let thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
            withAnimation(.smooth) { picture = thumbnail }
        }
    }
}
