import SwiftUI
import PDFKit
import UniformTypeIdentifiers

/// Fertiges PDF ansehen, sichern und teilen
struct ExportView: View {
    let Item: Book
    @Environment(\.dismiss) private var Dismiss
    @AppStorage("PdfQuality") private var Quality = PdfQuality.Print
    @State private var PdfUrl: URL?
    @State private var FileSize = ""
    @State private var ErrorText: String?
    @State private var ShowSave = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Picker("Qualität", selection: $Quality) {
                        ForEach(PdfQuality.allCases) { Option in Text(Option.Title).tag(Option) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)
                    Spacer()
                    Text(FileSize).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding()
                Divider()
                if let PdfUrl {
                    PdfPreview(Url: PdfUrl).ignoresSafeArea(edges: .bottom)
                } else if let ErrorText {
                    ContentUnavailableView("PDF konnte nicht erstellt werden", systemImage: "exclamationmark.triangle", description: Text(ErrorText))
                } else {
                    ProgressView("PDF wird erstellt …").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(Item.Title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { Dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { ShowSave = true } label: { Label("In Dateien sichern", systemImage: "folder") }
                        .disabled(PdfUrl == nil)
                    if let PdfUrl {
                        ShareLink(item: PdfUrl) { Label("Teilen", systemImage: "square.and.arrow.up") }
                    }
                }
            }
        }
        .presentationSizing(Large: true)
        .task(id: Quality) { await CreatePdf() }
        .fileExporter(isPresented: $ShowSave, document: PdfUrl.map(PdfFile.init), contentType: .pdf, defaultFilename: Item.PdfName) { Result in
            if case .failure(let Failure) = Result { SaveError = Failure.localizedDescription }
        }
        .alert("PDF konnte nicht gesichert werden", isPresented: Binding(get: { SaveError != nil }, set: { if !$0 { SaveError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(SaveError ?? "")
        }
    }

    @State private var SaveError: String?

    private func CreatePdf() async {
        PdfUrl = nil
        ErrorText = nil
        FileSize = ""
        let (Item, Quality) = (Item, Quality)
        do {
            let Result = try await Task.detached(priority: .userInitiated) {
                try PdfExporter.Export(Item, Quality: Quality)
            }.value
            if Task.isCancelled { return }
            let Bytes = (try? Result.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            FileSize = Int64(Bytes).formatted(.byteCount(style: .file).locale(Locale(identifier: "de_DE")))
            PdfUrl = Result
        } catch {
            if !Task.isCancelled { ErrorText = error.localizedDescription }
        }
    }
}

private extension View {
    /// Großes Fenster auf dem iPad (ab iPadOS 18)
    @ViewBuilder
    func presentationSizing(Large: Bool) -> some View {
        if #available(iOS 18.0, *), Large {
            self.presentationSizing(.page)
        } else {
            self
        }
    }
}

private struct PdfPreview: UIViewRepresentable {
    let Url: URL

    func makeUIView(context: Context) -> PDFView {
        let Preview = PDFView()
        Preview.autoScales = true
        Preview.backgroundColor = .systemGray5
        return Preview
    }

    func updateUIView(_ Preview: PDFView, context: Context) {
        if Preview.document?.documentURL != Url { Preview.document = PDFDocument(url: Url) }
    }
}

/// Übergibt die fertige PDF-Datei an „In Dateien sichern“
private struct PdfFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let Url: URL

    init(_ Url: URL) { self.Url = Url }

    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: Url)
    }
}
