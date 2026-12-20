import SwiftUI
import QuickLook
import UniformTypeIdentifiers

private struct PreviewController: UIViewControllerRepresentable {
    let url: URL
    final class Source: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
    func makeCoordinator() -> Source { Source(url: url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
}

private struct FileShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct DocumentLabel: View {
    let name: String
    let size: Int
    let origin: String
    private var symbol: String {
        let ext = (name as NSString).pathExtension
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .pdf) { return "doc.richtext" }
            if type.conforms(to: .image) { return "photo" }
            if type.conforms(to: .movie) { return "film" }
            if type.conforms(to: .audio) { return "waveform" }
            if type.conforms(to: .spreadsheet) { return "tablecells" }
        }
        return "doc.text"
    }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.tint)
                .frame(width: 42, height: 46)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: name).font(.subheadline.weight(.medium)).lineLimit(2).truncationMode(.middle)
                Text(verbatim: origin + " · " + ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                    .font(.caption).lineLimit(1).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.contentShape(Rectangle())
    }
}

private struct FilePinButton: View {
    @EnvironmentObject private var shelf: FileShelf
    let file: Enclosure
    let source: String
    @State private var fingerprint: String?
    @State private var working = false
    @State private var error: String?
    private var pin: FilePin? { fingerprint.flatMap { shelf.pin(for: $0) } }
    var body: some View {
        Button {
            guard !working, let fingerprint else { return }
            working = true
            Task {
                defer { working = false }
                do {
                    if let pin { try shelf.unpin(pin) }
                    else { try await shelf.add(file, source: source, fingerprint: fingerprint) }
                } catch { self.error = error.localizedDescription }
            }
        } label: {
            if working { ProgressView() }
            else { Image(systemName: pin == nil ? "pin" : "pin.fill").frame(width: 40, height: 44) }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(pin == nil ? "Pin file" : "Unpin file")
        .accessibilityValue(file.safeName)
        .disabled(working || fingerprint == nil)
        .task(id: file.id) {
            fingerprint = nil
            let value = await Task.detached(priority: .utility) { file.fingerprint }.value
            if !Task.isCancelled { fingerprint = value }
        }
        .alert("Couldn’t update pinned files", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }
}

struct AttachmentRow: View {
    let file: Enclosure
    var origin = "Tap to preview"
    @State private var preview = false
    var body: some View {
        HStack(spacing: 6) {
            Button { preview = true } label: {
                DocumentLabel(name: file.safeName, size: file.bytes.count, origin: origin)
            }.buttonStyle(.plain).accessibilityHint("Opens a preview with sharing and save options.")
            FilePinButton(file: file, source: "Mail")
        }
        .sheet(isPresented: $preview) { DocumentPreview(file: file, source: "Mail") }
    }
}

/// The viewer gets a protected temporary copy, never a writable URL into a provider or the pin store.
private final class PreviewCopy {
    let folder: URL
    let url: URL
    init(_ file: Enclosure) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("BuddhaPreview-" + UUID().uuidString, isDirectory: true)
        url = folder.appendingPathComponent(file.safeName)
        try FilePinStorage.createDirectory(folder)
        do { try file.bytes.write(to: url, options: [.atomic, .completeFileProtection]) }
        catch { try? FileManager.default.removeItem(at: folder); throw error }
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
}

private struct DocumentPreview: View {
    @Environment(\.dismiss) private var dismiss
    let file: Enclosure
    let source: String
    @State private var preview: PreviewCopy?
    @State private var error: String?
    @State private var sharing = false
    @State private var exporting = false

    var body: some View {
        NavigationStack {
            Group {
                if let preview {
                    if QLPreviewController.canPreview(preview.url as NSURL) {
                        PreviewController(url: preview.url)
                    } else {
                        ContentUnavailableView("Preview unavailable", systemImage: "doc",
                            description: Text("Save the file or share it with an app that can open this format."))
                    }
                } else if let error {
                    ContentUnavailableView("Couldn’t open file", systemImage: "doc", description: Text(error))
                } else { ProgressView("Preparing preview…") }
            }
            .navigationTitle(file.safeName).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { FilePinButton(file: file, source: source) }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Save to Files", systemImage: "square.and.arrow.down") { exporting = true }
                        .labelStyle(.titleAndIcon)
                    Spacer()
                    Button("Share", systemImage: "square.and.arrow.up") { sharing = true }
                        .labelStyle(.titleAndIcon).disabled(preview == nil)
                }
            }
        }
        .task(id: file.id) {
            do { preview = try await Task.detached(priority: .userInitiated) { try PreviewCopy(file) }.value }
            catch { self.error = error.localizedDescription }
        }
        .sheet(isPresented: $sharing) { if let preview { FileShareSheet(url: preview.url) } }
        .fileExporter(isPresented: $exporting, document: SavedAttachment(file.bytes), contentType: .data,
                      defaultFilename: file.safeName) { result in
            if case .failure(let failure) = result { error = failure.localizedDescription }
        }
        .alert("Couldn’t save file", isPresented: .init(get: { error != nil && preview != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }
}

struct MailFilesView: View {
    @EnvironmentObject private var shelf: FileShelf
    @EnvironmentObject private var store: InboxStore
    @Environment(\.dismiss) private var dismiss
    var attach: ((Enclosure) throws -> Void)? = nil
    @State private var picker = false
    @State private var viewing: Enclosure?
    @State private var origin = "Files"
    @State private var loading = false
    @State private var error: String?
    private var attachments: [Message] { store.visible.filter { !$0.partial && !$0.files.isEmpty } }

    var body: some View {
        NavigationStack {
            List {
                if let error = shelf.loadError { Text(error).foregroundStyle(.secondary) }
                if attach == nil {
                    Section {
                        Button { picker = true } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Browse iCloud Drive & Files").font(.headline)
                                    Text("Choose a file to preview or pin.").font(.subheadline).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "icloud").font(.title3) }
                            .padding(.vertical, 6)
                        }
                    } footer: {
                        Text("In Browse, choose iCloud Drive, On My iPhone or another storage provider. Only files you select are opened.")
                    }
                }
                Section {
                    if shelf.pins.isEmpty {
                        Label("Tap the pin beside a mail attachment or in a file preview to keep it here.", systemImage: "pin")
                            .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
                    }
                    ForEach(shelf.pins) { pin in
                        HStack {
                            Button { open(pin) } label: {
                                DocumentLabel(name: pin.name, size: pin.size, origin: pin.source)
                            }.buttonStyle(.plain)
                            if attach == nil {
                                Button {
                                    do { try shelf.unpin(pin) } catch { self.error = error.localizedDescription }
                                } label: { Image(systemName: "pin.fill").frame(width: 40, height: 44) }
                                .buttonStyle(.borderless).accessibilityLabel("Unpin file").accessibilityValue(pin.name)
                            } else { Image(systemName: "plus.circle").foregroundStyle(.tint).allowsHitTesting(false) }
                        }
                    }
                } header: { Text("Pinned files") } footer: {
                    Text(store.demo ? "Preview pins disappear when you exit sample mail." :
                        "Pins are private copies for this account on this iPhone. Unpinning removes the copy and leaves the original untouched.")
                }
                if attach == nil && !attachments.isEmpty {
                    Section {
                        ForEach(attachments) { message in
                            ForEach(message.files) { file in AttachmentRow(file: file, origin: message.label) }
                        }
                    } header: { Text("Downloaded attachments") } footer: {
                        Text("From the messages in this view. Open a message to download its full attachments.")
                    }
                }
            }
            .disabled(loading)
            .overlay { if loading { ProgressView("Opening file…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
            .navigationTitle(attach == nil ? "Files" : "Attach a pinned file")
            .navigationBarTitleDisplayMode(attach == nil ? .large : .inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(attach == nil ? "Done" : "Cancel") { dismiss() }.disabled(loading) } }
        }
        .interactiveDismissDisabled(loading)
        .fileImporter(isPresented: $picker, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else {
                if case .failure(let failure) = result { error = failure.localizedDescription }
                return
            }
            loading = true
            Task {
                defer { loading = false }
                do {
                    origin = "Files"
                    viewing = try await Task.detached(priority: .userInitiated) { try Enclosure.importFile(url) }.value
                } catch { self.error = error.localizedDescription }
            }
        }
        .sheet(item: $viewing) { file in DocumentPreview(file: file, source: origin) }
        .alert("Couldn’t open file", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func open(_ pin: FilePin) {
        guard !loading else { return }
        loading = true
        Task {
            defer { loading = false }
            do {
                let file = try await shelf.open(pin)
                if let attach { try attach(file); dismiss() }
                else { origin = pin.source; viewing = file }
            } catch { self.error = error.localizedDescription }
        }
    }
}
