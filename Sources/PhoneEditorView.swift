import SwiftUI
import PhotosUI

/// Bearbeiten auf dem iPhone: je Seite bildschirmfüllend oben das Foto mit den Bilddetails, darunter der Text.
/// Das PDF entsteht trotzdem im normalen Seitenaufbau.
struct PhoneEditorView: View {
    @StateObject private var Model: EditorModel
    @StateObject private var Finder = LocationFinder()
    @Environment(\.scenePhase) private var Phase
    @Environment(\.openURL) private var OpenUrl
    @State private var FocusedPage: UUID?
    @State private var ShowLibrary = false
    @State private var ShowCamera = false
    @State private var ShowPages = false
    @State private var ShowCameraDenied = false
    @State private var PickedItems: [PhotosPickerItem] = []
    @State private var PageToDelete: BookPage?
    @State private var BookToExport: Book?

    init(_ Item: Book, Store: BookStore) {
        _Model = StateObject(wrappedValue: EditorModel(Item, Store: Store))
    }

    var body: some View {
        TabView(selection: Binding(get: { Model.SelectedId }, set: { Model.Select($0) })) {
            ForEach(Array(Model.Current.Pages.enumerated()), id: \.element.id) { Index, Page in
                PhonePageView(Model: Model,
                              Page: Page,
                              IsNear: abs(Index - Model.SelectedIndex) <= 1,
                              FocusedPage: $FocusedPage,
                              OnLibrary: { ShowLibrary = true },
                              OnCamera: OpenCamera)
                    .tag(Page.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if FocusedPage == nil { BottomBar } else { DoneBar }
        }
        .background(Color(.systemBackground))
        .navigationTitle(Model.Current.Title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    EndEditing()
                    ShowLibrary = true
                } label: {
                    Label("Aus Mediathek wählen", systemImage: "photo.on.rectangle")
                }
                .accessibilityIdentifier("PickPhotos")
                Button(action: OpenCamera) { Label("Foto aufnehmen", systemImage: "camera") }
                    .accessibilityIdentifier("TakePhoto")
            }
        }
        .photosPicker(isPresented: $ShowLibrary, selection: $PickedItems, maxSelectionCount: 50,
                      selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current)
        .onChange(of: PickedItems) {
            guard !PickedItems.isEmpty else { return }
            Model.AddPicked(PickedItems)
            PickedItems = []
        }
        .fullScreenCover(isPresented: $ShowCamera, onDismiss: { Finder.StopSoon() }) {
            CameraView { Picture in UseCapture(Picture) }
                .ignoresSafeArea()
        }
        .sheet(isPresented: $ShowPages) { PhonePagesView(Model: Model) }
        .sheet(item: $BookToExport) { Item in ExportView(Item: Item) }
        .alert("Kein Zugriff auf die Kamera", isPresented: $ShowCameraDenied) {
            Button("Einstellungen öffnen") {
                if let Target = URL(string: UIApplication.openSettingsURLString) { OpenUrl(Target) }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Bitte in den Einstellungen den Zugriff auf die Kamera erlauben.")
        }
        .alert("Hinweis", isPresented: Binding(get: { Model.ErrorText != nil }, set: { if !$0 { Model.ErrorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(Model.ErrorText ?? "")
        }
        .DeletePageAlert($PageToDelete, Model)
        .onChange(of: Model.SelectedId) { EndEditing() }
        .onChange(of: Phase) { if Phase != .active { Model.SaveNow() } }
        .onAppear { Model.Open() }
        .task { Model.FindPlaces() }
        .onDisappear {
            Finder.Stop()
            Model.Close()
        }
    }

    /// Über der Tastatur
    private var DoneBar: some View {
        HStack {
            Spacer()
            Button("Fertig") { EndEditing() }
                .fontWeight(.semibold)
                .padding(.horizontal, 18)
                .frame(height: 40)
        }
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var BottomBar: some View {
        HStack(spacing: 0) {
            BarButton("Seitenübersicht", "square.grid.2x2") { ShowPages = true }
            BarButton("Seite löschen", "trash") {
                let Page = Model.SelectedPage
                if Page.IsEmpty { withAnimation { Model.DeletePage(Page.id) } } else { PageToDelete = Page }
            }
            .disabled(Model.SelectedPage.IsTitle)
            Text(Model.SelectedPage.IsTitle ? "Titelseite" : "Seite \(Model.SelectedIndex + 1) von \(Model.Current.Pages.count)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("PageNumber")
            BarButton("PDF erstellen", "square.and.arrow.up") {
                Model.SaveNow()
                BookToExport = Model.Current
            }
            BarButton("Neue Seite", "plus.circle.fill") { withAnimation { _ = Model.AddPage() } }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func BarButton(_ Title: String, _ Symbol: String, _ Action: @escaping () -> Void) -> some View {
        Button(action: Action) {
            Label(Title, systemImage: Symbol)
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(width: 48, height: 44)
                .contentShape(Rectangle())
        }
    }

    private func OpenCamera() {
        EndEditing()
        Task {
            // Erst nach dem Standort fragen, damit sich die Abfrage nicht über die Kamera legt
            await Finder.Start()
            #if targetEnvironment(simulator)
            UseCapture(CameraView.SamplePicture())
            #else
            if await CameraView.HasAccess() { ShowCamera = true } else { ShowCameraDenied = true }
            #endif
        }
    }

    private func UseCapture(_ Picture: UIImage) {
        let TakenAt = Date()
        Model.AddCapture(Picture, TakenAt: TakenAt) { await Finder.Current() }
    }
}

/// Eine Seite auf dem iPhone
private struct PhonePageView: View {
    @ObservedObject var Model: EditorModel
    let Page: BookPage
    /// Nur die gewählte Seite und ihre Nachbarn halten ihr Foto im Speicher
    let IsNear: Bool
    @Binding var FocusedPage: UUID?
    let OnLibrary: () -> Void
    let OnCamera: () -> Void

    var body: some View {
        GeometryReader { Proxy in
            let IsTyping = FocusedPage == Page.id
            VStack(spacing: 0) {
                PhotoPart(Fit(Proxy.size.width, Proxy.size.height * (IsTyping ? 0.4 : 0.62)))
                TextPart
            }
            .animation(.easeOut(duration: 0.2), value: IsTyping)
        }
    }

    /// Größtmöglich, ohne etwas vom Foto abzuschneiden
    private func Fit(_ Width: CGFloat, _ MaxHeight: CGFloat) -> CGSize {
        var Aspect: CGFloat = 4 / 3
        if let Photo = Page.Photo, Photo.PixelWidth > 0, Photo.PixelHeight > 0 {
            Aspect = CGFloat(Photo.PixelWidth) / CGFloat(Photo.PixelHeight)
        }
        let Height = max(1, min(Width / Aspect, MaxHeight))
        return CGSize(width: Height * Aspect, height: Height)
    }

    private func PhotoPart(_ Size: CGSize) -> some View {
        ZStack {
            Color(.secondarySystemBackground)
            if let Photo = Page.Photo {
                Group {
                    if IsNear {
                        PagePhotoView(Url: BookStore.PhotoUrl(Model.Current.id, Photo.FileName), MaxPixel: 1800)
                    } else {
                        Color(.systemGray5)
                    }
                }
                .contextMenu {
                    Button("Foto entfernen", systemImage: "trash", role: .destructive) { Model.RemovePhoto(Page.id) }
                }
                .accessibilityIdentifier("PagePhoto")
                .overlay(alignment: .bottom) { if FocusedPage != Page.id { Details } }
                .frame(width: Size.width, height: Size.height)
            } else if !Model.LoadingPages.contains(Page.id) {
                HStack(spacing: 16) {
                    SourceButton("Mediathek", "photo.on.rectangle", OnLibrary)
                    SourceButton("Kamera", "camera", OnCamera)
                }
            }
            if Model.LoadingPages.contains(Page.id) {
                ProgressView()
                    .controlSize(.large)
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Size.height)
    }

    private func SourceButton(_ Title: String, _ Symbol: String, _ Action: @escaping () -> Void) -> some View {
        Button(action: Action) {
            VStack(spacing: 8) {
                Image(systemName: Symbol).font(.system(size: 30))
                Text(Title).font(.subheadline)
            }
            .frame(width: 120, height: 96)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    /// Bilddetails am unteren Rand auf dem Foto
    @ViewBuilder
    private var Details: some View {
        let Info = PageLayout(Page, Model.Current.Format).InfoText
        if !Info.isEmpty {
            Text(Info)
                .font(.caption)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
                .padding(.top, 28)
                .padding(.bottom, 9)
                .frame(maxWidth: .infinity)
                .background {
                    LinearGradient(colors: [.black.opacity(0), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                }
                .allowsHitTesting(false)
                .accessibilityIdentifier("InfoLine")
        }
    }

    @ViewBuilder
    private var TextPart: some View {
        let Layout = PageLayout(Page, Model.Current.Format)
        let Font = UIFont.preferredFont(forTextStyle: Page.IsTitle ? .title1 : .body)
        if Layout.HasText {
            VStack(spacing: 0) {
                if !Layout.FittedText.Fits {
                    Label("Der Text ist zu lang für die PDF-Seite und wird dort gekürzt.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(Color.orange)
                }
                // Gleiches Textfeld wie auf dem iPad: der TextEditor von SwiftUI verliert hier beim Tippen Zeichen
                PageTextView(Content: Page.Content,
                             TextFont: Font,
                             TextColor: .label,
                             Centered: Page.IsTitle,
                             CanScroll: true,
                             OnChange: { Model.SetContent($0, PageId: Page.id) },
                             OnFocus: { HasFocus in
                                 if HasFocus { FocusedPage = Page.id } else if FocusedPage == Page.id { FocusedPage = nil }
                             },
                             Identifier: Model.SelectedId == Page.id ? "PageText" : "OtherText")
                    .overlay(alignment: Page.IsTitle ? .top : .topLeading) {
                        if Page.Content.isEmpty {
                            Text(Page.IsTitle ? "Titel eingeben" : "Text eingeben")
                                .font(SwiftUI.Font(Font as CTFont))
                                .foregroundStyle(.tertiary)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
            }
            .frame(maxHeight: .infinity)
        } else {
            Spacer(minLength: 0)
        }
    }
}

/// Übersicht: Seiten antippen, verschieben, löschen
private struct PhonePagesView: View {
    @ObservedObject var Model: EditorModel
    @Environment(\.dismiss) private var Dismiss
    @State private var PageToDelete: BookPage?

    var body: some View {
        NavigationStack {
            List {
                Row(Model.Current.Pages[0], 0)
                ForEach(Array(Model.Current.Pages.dropFirst())) { Page in
                    Row(Page, Model.Current.Pages.firstIndex { $0.id == Page.id } ?? 0)
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Löschen") {
                                if Page.IsEmpty { withAnimation { Model.DeletePage(Page.id) } } else { PageToDelete = Page }
                            }
                            .tint(.red)
                        }
                }
                .onMove { Model.MovePages($0, $1) }
            }
            .listStyle(.plain)
            .navigationTitle("Seiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { Dismiss() } }
            }
            .DeletePageAlert($PageToDelete, Model)
        }
    }

    private func Row(_ Page: BookPage, _ Index: Int) -> some View {
        Button {
            Model.Select(Page.id)
            Dismiss()
        } label: {
            HStack(spacing: 14) {
                ThumbnailView(Page: Page, Format: Model.Current.Format, BookId: Model.Current.id,
                              Width: Model.Current.Format == .Portrait ? 60 : 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Page.IsTitle ? "Titelseite" : "Seite \(Index + 1)").font(.headline)
                    if !Page.Content.isEmpty { Text(Page.Content).font(.subheadline).lineLimit(2) }
                    if let Info = Page.Photo?.InfoText, !Page.IsTitle, !Info.isEmpty {
                        Text(Info).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("Row\(Index)")
    }
}

private extension View {
    func DeletePageAlert(_ Page: Binding<BookPage?>, _ Model: EditorModel) -> some View {
        alert("Seite löschen?", isPresented: Binding(get: { Page.wrappedValue != nil }, set: { if !$0 { Page.wrappedValue = nil } }),
              presenting: Page.wrappedValue) { Item in
            Button("Löschen", role: .destructive) { withAnimation { Model.DeletePage(Item.id) } }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text("Foto und Text dieser Seite werden aus dem Fotobuch entfernt.")
        }
    }
}
