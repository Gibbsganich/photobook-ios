import SwiftUI

/// Startseite: Liste der Fotobücher
struct BookListView: View {
    @EnvironmentObject private var Store: BookStore
    @State private var Path: [UUID] = []
    @State private var BookToDelete: Book?
    @State private var BookToShare: Book?

    var body: some View {
        NavigationStack(path: $Path) {
            Group {
                if Store.Books.isEmpty {
                    ContentUnavailableView {
                        Label("Noch keine Fotobücher", systemImage: "book.closed")
                    } description: {
                        Text("Lege dein erstes Fotobuch an.")
                    } actions: {
                        Menu("Neues Fotobuch") { FormatButtons }
                            .menuStyle(.button)
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    BookList
                }
            }
            .navigationTitle("Fotobücher")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu { FormatButtons } label: { Label("Neu", systemImage: "plus") }
                        .accessibilityIdentifier("NewBook")
                }
            }
            .navigationDestination(for: UUID.self) { BookId in
                if let Item = Store.Find(BookId) {
                    EditorView(Item, Store: Store)
                }
            }
        }
        .sheet(item: $BookToShare) { Item in ExportView(Item: Item) }
        .alert("Fotobuch löschen?", isPresented: Binding(get: { BookToDelete != nil }, set: { if !$0 { BookToDelete = nil } }),
               presenting: BookToDelete) { Item in
            Button("Löschen", role: .destructive) { Store.Delete(Item) }
            Button("Abbrechen", role: .cancel) {}
        } message: { Item in
            Text("„\(Item.Title)“ wird endgültig gelöscht. Die Fotos in deiner Mediathek bleiben erhalten.")
        }
        .alert("Hinweis", isPresented: Binding(get: { Store.ErrorText != nil }, set: { if !$0 { Store.ErrorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(Store.ErrorText ?? "")
        }
    }

    private var BookList: some View {
        List {
            Section {
                ForEach(Store.Books) { Item in
                    BookRow(Item: Item,
                            OnEdit: { Path = [Item.id] },
                            OnShare: { BookToShare = Item },
                            OnDelete: { BookToDelete = Item })
                }
            } footer: {
                Text("Version \(AppInfo.Version)").frame(maxWidth: .infinity).padding(.top, 12)
            }
        }
    }

    /// Auswahl des Formats beim Anlegen
    private var FormatButtons: some View {
        ForEach(PageFormat.allCases) { Format in
            Button {
                if let Item = Store.Create(Format) { Path = [Item.id] }
            } label: {
                Label(Format.Title, systemImage: Format.Symbol)
            }
        }
    }
}

private struct BookRow: View {
    let Item: Book
    let OnEdit: () -> Void
    let OnShare: () -> Void
    let OnDelete: () -> Void

    var body: some View {
        HStack(spacing: 20) {
            Button(action: OnEdit) {
                HStack(spacing: 20) {
                    ThumbnailView(Page: Item.Pages[0], Format: Item.Format, BookId: Item.id,
                                  Width: Item.Format == .Portrait ? 110 : 150)
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                        .frame(width: 150)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Item.Title).font(.title2.weight(.semibold)).lineLimit(2)
                        Text("\(Item.Format.Title) · \(Item.PageCountText)").foregroundStyle(.secondary)
                        Text("Geändert am \(Item.ModifiedAt.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "de_DE"))))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                Button(action: OnEdit) { Label("Bearbeiten", systemImage: "pencil").frame(width: 26, height: 28) }
                Button(action: OnShare) { Label("Teilen", systemImage: "square.and.arrow.up").frame(width: 26, height: 28) }
                Button(role: .destructive, action: OnDelete) { Label("Löschen", systemImage: "trash").frame(width: 26, height: 28) }
                    .tint(.red)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .padding(.vertical, 10)
    }
}
