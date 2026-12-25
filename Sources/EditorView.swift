import SwiftUI
import UniformTypeIdentifiers

/// Bearbeiten: links die Seiten, in der Mitte die gewählte Seite, rechts die Fotos
struct EditorView: View {
    @StateObject private var Model: EditorModel
    @StateObject private var Library = PhotoLibrary()
    @Environment(\.scenePhase) private var Phase
    @State private var ShowPhotos = true
    @State private var BookToExport: Book?

    init(_ Item: Book, Store: BookStore) {
        _Model = StateObject(wrappedValue: EditorModel(Item, Store: Store))
    }

    var body: some View {
        HStack(spacing: 0) {
            PageStripView(Model: Model)
                .frame(width: 176)
            Divider()
            PageCanvasView(Model: Model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if ShowPhotos {
                Divider()
                PhotoSidebarView(Library: Library, UsedAssets: Model.UsedAssets) { Model.UsePhoto($0) }
                    .frame(width: 250)
                    .transition(.move(edge: .trailing))
            }
        }
        .ignoresSafeArea(.keyboard)
        .navigationTitle(Model.Current.Title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    EndEditing()
                    Model.SaveNow()
                    BookToExport = Model.Current
                } label: {
                    Label("PDF erstellen", systemImage: "doc.richtext")
                }
                .accessibilityIdentifier("CreatePdf")
                Button {
                    withAnimation { ShowPhotos.toggle() }
                } label: {
                    Label("Fotoleiste", systemImage: "sidebar.trailing")
                }
            }
        }
        .sheet(item: $BookToExport) { Item in ExportView(Item: Item) }
        .alert("Hinweis", isPresented: Binding(get: { Model.ErrorText != nil }, set: { if !$0 { Model.ErrorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(Model.ErrorText ?? "")
        }
        .onAppear { Model.Open() }
        .task {
            Model.FindPlaces()
            await Library.Start()
        }
        .onChange(of: Phase) {
            if Phase == .active {
                Task { await Library.Start() }
            } else {
                Model.SaveNow()
            }
        }
        .onDisappear { Model.Close() }
    }
}

@MainActor
func EndEditing() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

/// Leiste links: Miniaturen mit Hinzufügen, Verschieben, Löschen
struct PageStripView: View {
    @ObservedObject var Model: EditorModel
    @State private var PageToDelete: BookPage?
    @State private var IsDropTarget = false

    var body: some View {
        VStack(spacing: 0) {
            // Oben, damit der Knopf auch bei eingeblendeter Tastatur erreichbar ist
            AddButton
                .padding(12)
            Divider()
            ScrollViewReader { Reader in
                List {
                    Row(Model.Current.Pages[0], 0)
                        .moveDisabled(true)
                    ForEach(Array(Model.Current.Pages.dropFirst())) { Page in
                        Row(Page, (Model.Current.Pages.firstIndex { $0.id == Page.id } ?? 0))
                            .swipeActions {
                                Button("Löschen", role: .destructive) { AskDelete(Page) }.tint(.red)
                            }
                    }
                    .onMove { Model.MovePages($0, $1) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onChange(of: Model.SelectedId) {
                    withAnimation { Reader.scrollTo(Model.SelectedId) }
                }
            }
            Divider()
            BottomBar
        }
        .background(Color(.secondarySystemBackground))
        .alert("Seite löschen?", isPresented: Binding(get: { PageToDelete != nil }, set: { if !$0 { PageToDelete = nil } }),
               presenting: PageToDelete) { Page in
            Button("Löschen", role: .destructive) { withAnimation { Model.DeletePage(Page.id) } }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text("Foto und Text dieser Seite werden aus dem Fotobuch entfernt.")
        }
    }

    private func Row(_ Page: BookPage, _ Index: Int) -> some View {
        let IsSelected = Page.id == Model.SelectedId
        return VStack(spacing: 5) {
            ThumbnailView(Page: Page, Format: Model.Current.Format, BookId: Model.Current.id,
                          Width: Model.Current.Format == .Portrait ? 116 : 144)
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(IsSelected ? Color.accentColor : .clear, lineWidth: 3))
            Text(Page.IsTitle ? "Titelseite" : "Seite \(Index + 1)")
                .font(.caption.weight(IsSelected ? .semibold : .regular))
                .foregroundStyle(IsSelected ? Color.accentColor : .secondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            EndEditing()
            Model.Select(Page.id)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("Page\(Index)")
        .id(Page.id)
        .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var AddButton: some View {
        Button {
            EndEditing()
            withAnimation { _ = Model.AddPage() }
        } label: {
            Label("Neue Seite", systemImage: "plus")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("AddPage")
        .scaleEffect(IsDropTarget ? 1.06 : 1)
        .onDrop(of: [AssetDrag.ContentType, .image], isTargeted: $IsDropTarget) { Model.HandleDrop($0, PageId: nil) }
    }

    private var BottomBar: some View {
        HStack {
            Button { withAnimation { Model.MoveSelected(-1) } } label: { Image(systemName: "arrow.up").frame(width: 18, height: 22) }
                .disabled(!Model.CanMoveSelected(-1))
                .accessibilityLabel("Seite nach oben")
            Spacer()
            Button { withAnimation { Model.MoveSelected(1) } } label: { Image(systemName: "arrow.down").frame(width: 18, height: 22) }
                .disabled(!Model.CanMoveSelected(1))
                .accessibilityLabel("Seite nach unten")
            Spacer()
            Button { AskDelete(Model.SelectedPage) } label: { Image(systemName: "trash").frame(width: 18, height: 22) }
                .tint(.red)
                .disabled(Model.SelectedPage.IsTitle)
                .accessibilityLabel("Seite löschen")
        }
        .buttonStyle(.bordered)
        .padding(12)
    }

    private func AskDelete(_ Page: BookPage) {
        EndEditing()
        // Leere Seiten ohne Rückfrage
        if Page.IsEmpty {
            withAnimation { Model.DeletePage(Page.id) }
        } else {
            PageToDelete = Page
        }
    }
}
