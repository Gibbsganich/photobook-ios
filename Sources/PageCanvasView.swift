import SwiftUI

/// Mitte: die gewählte Seite in Originalproportionen, Text direkt bearbeitbar
struct PageCanvasView: View {
    @ObservedObject var Model: EditorModel
    @State private var KeyboardTop: CGFloat = .infinity
    /// Unterkante des Cursors, gemessen ab Oberkante des Textfelds
    @State private var CaretBottom: CGFloat = 0
    @State private var IsDropTarget = false

    private let Padding: CGFloat = 20

    var body: some View {
        GeometryReader { Proxy in
            let Layout = PageLayout(Model.SelectedPage, Model.Current.Format)
            let Scale = max(0.1, min((Proxy.size.width - 2 * Padding) / Layout.Size.width,
                                     (Proxy.size.height - 2 * Padding) / Layout.Size.height))
            let PageHeight = Layout.Size.height * Scale
            let Frame = Proxy.frame(in: .global)
            let PageTop = Frame.minY + (Proxy.size.height - PageHeight) / 2
            let TextTop = PageTop + Layout.TextRect.minY * Scale
            // Bei eingeblendeter Tastatur rutscht die Seite hoch: höchstens bis zum Seitenende, möglichst mit
            // sichtbarem Textanfang, immer aber so weit, dass der Cursor über der Tastatur steht
            let Longest = max(0, PageTop + PageHeight + 8 - KeyboardTop)
            let ToTextStart = max(0, TextTop - Frame.minY - 50)
            let ToCaret = TextTop + CaretBottom + 30 - KeyboardTop
            let Shift = min(Longest, max(ToTextStart, ToCaret))
            PageView(Layout, Scale)
                .frame(width: Layout.Size.width * Scale, height: PageHeight)
                .position(x: Proxy.size.width / 2, y: Proxy.size.height / 2 - Shift)
        }
        .clipped()
        .background {
            Color(.systemGray5)
                .ignoresSafeArea(edges: .bottom)
                .onTapGesture { EndEditing() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { Note in
            guard let Frame = Note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // Schwebende (kleine) Tastaturen verdecken die Seite kaum und werden ignoriert
            let IsDocked = Frame.width >= UIScreen.main.bounds.width - 1
            withAnimation(.easeOut(duration: 0.25)) { KeyboardTop = IsDocked ? Frame.minY : .infinity }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.25)) { KeyboardTop = .infinity }
        }
    }

    private func PageView(_ Layout: PageLayout, _ Scale: CGFloat) -> some View {
        let Page = Layout.Page
        let TextArea = Layout.TextRect
        let Fitted = Layout.FittedText
        let Info = Layout.InfoText
        let HintColor = Layout.IsTextOnPhoto ? Color.white.opacity(0.75) : Color.gray.opacity(0.6)
        return ZStack(alignment: .topLeading) {
            Color.white
                .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                .onTapGesture { EndEditing() }

            PhotoArea(Page, Scale)
                .Place(Layout.PhotoRect, Scale)

            if Layout.HasShade || (Page.IsTitle && Layout.IsTextOnPhoto) {
                LinearGradient(colors: [.black.opacity(0), .black.opacity(PageLayout.ShadeStrength)], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
                    .Place(Layout.ShadeRect, Scale)
            }

            if !Info.isEmpty {
                Text(Info)
                    .font(Font(PageLayout.BodyFont(Layout.InfoPointSize * Scale) as CTFont))
                    .foregroundStyle(Color(Layout.InfoColor))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                    .Place(Layout.InfoRect, Scale)
                    .accessibilityIdentifier("InfoLine")
            }

            if Layout.HasText {
                ZStack(alignment: Page.IsTitle ? .top : .topLeading) {
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(HintColor.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .padding(-5)
                    if Page.Content.isEmpty {
                        Text(Page.IsTitle ? "Titel eingeben" : "Kommentar eingeben")
                            .font(Font(Layout.TextFont(Fitted.PointSize * Scale) as CTFont))
                            .foregroundStyle(HintColor)
                            .allowsHitTesting(false)
                    }
                    PageTextView(Content: Page.Content,
                                 TextFont: Layout.TextFont(Fitted.PointSize * Scale),
                                 TextColor: Layout.TextColor,
                                 Centered: Page.IsTitle,
                                 CanScroll: !Layout.TextGrowsUp,
                                 OnChange: { Model.SetContent($0, PageId: Page.id) },
                                 OnCaret: { NewBottom in withAnimation(.easeOut(duration: 0.2)) { CaretBottom = NewBottom } })
                }
                .id(Page.id)
                .Place(TextArea, Scale)

                if !Fitted.Fits {
                    Label("Der Text ist zu lang für die Seite und wird im PDF gekürzt.", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.orange, in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .Place(CGRect(x: 0, y: TextArea.minY - 40, width: Layout.Size.width, height: 30), Scale)
                }
            }
        }
        .overlay {
            if IsDropTarget { Rectangle().strokeBorder(Color.accentColor, lineWidth: 4) }
        }
        .environment(\.colorScheme, .light)
        .onDrop(of: [AssetDrag.ContentType, .image], isTargeted: $IsDropTarget) { Model.HandleDrop($0, PageId: Page.id) }
    }

    @ViewBuilder
    private func PhotoArea(_ Page: BookPage, _ Scale: CGFloat) -> some View {
        let IsLoading = Model.LoadingPages.contains(Page.id)
        ZStack {
            if let Photo = Page.Photo {
                PagePhotoView(Url: BookStore.PhotoUrl(Model.Current.id, Photo.FileName))
                    .contextMenu {
                        Button("Foto entfernen", systemImage: "trash", role: .destructive) { Model.RemovePhoto(Page.id) }
                    }
                    .accessibilityIdentifier("PagePhoto")
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(white: 0.96))
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.gray.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                if !IsLoading {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.badge.plus").font(.system(size: 40))
                        Text("Foto von rechts hierher ziehen oder rechts antippen")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.gray)
                    .padding()
                }
            }
            if IsLoading {
                ProgressView()
                    .controlSize(.large)
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}

private extension View {
    /// Setzt ein Element an seine Stelle auf der Seite (Angaben in PDF-Punkten)
    func Place(_ Rect: CGRect, _ Scale: CGFloat) -> some View {
        frame(width: Rect.width * Scale, height: Rect.height * Scale)
            .offset(x: Rect.minX * Scale, y: Rect.minY * Scale)
    }
}

/// Lädt und zeigt ein Foto aus dem Fotobuch
struct PagePhotoView: View {
    let Url: URL
    var MaxPixel: CGFloat = 2400
    @State private var Picture: UIImage?
    @State private var Failed = false

    var body: some View {
        ZStack {
            Color(white: 0.93)
            if let Picture {
                // Füllt den Fotobereich; im Querformat können schmale Streifen links und rechts wegfallen
                Color.clear.overlay { Image(uiImage: Picture).resizable().scaledToFill() }
            } else if Failed {
                Label("Foto fehlt", systemImage: "exclamationmark.triangle").foregroundStyle(.gray)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .task(id: Url) {
            let (Url, MaxPixel) = (Url, MaxPixel)
            let Result = await Task.detached(priority: .userInitiated) {
                PageRenderer.LoadImage(Url, MaxPixel: MaxPixel)
            }.value
            if Task.isCancelled { return }
            Picture = Result
            Failed = Result == nil
        }
    }
}

/// Textfeld ohne Innenabstand, damit der Umbruch genau dem PDF entspricht
struct PageTextView: UIViewRepresentable {
    let Content: String
    let TextFont: UIFont
    let TextColor: UIColor
    let Centered: Bool
    let CanScroll: Bool
    let OnChange: (String) -> Void
    var OnCaret: (CGFloat) -> Void = { _ in }
    var OnFocus: (Bool) -> Void = { _ in }
    var Identifier = "PageText"

    /// Wird irgendwo gerade getippt?
    private static weak var ActiveField: UITextView?
    static var IsEditing: Bool { ActiveField?.isFirstResponder ?? false }

    func makeCoordinator() -> Coordinator { Coordinator(OnChange, OnCaret) }

    func makeUIView(context: Context) -> UITextView {
        let Field = UITextView()
        Field.delegate = context.coordinator
        Field.backgroundColor = .clear
        Field.isScrollEnabled = CanScroll
        Field.textAlignment = Centered ? .center : .left
        Field.textContainerInset = .zero
        Field.textContainer.lineFragmentPadding = 0
        Field.adjustsFontForContentSizeCategory = false
        // Fotos sollen auch über dem Textfeld auf die Seite fallen
        for Interaction in Field.interactions where Interaction is UIDropInteraction {
            Field.removeInteraction(Interaction)
        }
        return Field
    }

    func updateUIView(_ Field: UITextView, context: Context) {
        context.coordinator.OnChange = OnChange
        context.coordinator.OnCaret = OnCaret
        context.coordinator.OnFocus = OnFocus
        Field.accessibilityIdentifier = Identifier
        if Field.font != TextFont { Field.font = TextFont }
        if Field.textColor != TextColor {
            Field.textColor = TextColor
            Field.tintColor = TextColor == .white ? .white : nil
        }
        // Während der Eingabe ist das Textfeld maßgeblich, sonst könnten bei schnellem Tippen Zeichen verloren gehen
        if !Field.isFirstResponder && Field.text != Content { Field.text = Content }
    }

    /// Die Größe gibt immer die Seite vor
    func sizeThatFits(_ Proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let Width = Proposal.width, let Height = Proposal.height else { return nil }
        return CGSize(width: Width, height: Height)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var OnChange: (String) -> Void
        var OnCaret: (CGFloat) -> Void
        var OnFocus: (Bool) -> Void = { _ in }
        private var LastBottom: CGFloat = -1

        init(_ OnChange: @escaping (String) -> Void, _ OnCaret: @escaping (CGFloat) -> Void) {
            self.OnChange = OnChange
            self.OnCaret = OnCaret
        }

        func textViewDidChange(_ textView: UITextView) {
            OnChange(textView.text)
            ReportCaret(textView)
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            PageTextView.ActiveField = textView
            OnFocus(true)
            ReportCaret(textView)
        }

        func textViewDidEndEditing(_ textView: UITextView) { OnFocus(false) }
        func textViewDidChangeSelection(_ textView: UITextView) { ReportCaret(textView) }

        /// Erst nach dem Umbruch steht die Cursorposition fest
        private func ReportCaret(_ Field: UITextView) {
            DispatchQueue.main.async { [weak self, weak Field] in
                guard let self, let Field, Field.isFirstResponder, let Range = Field.selectedTextRange else { return }
                let Bottom = Field.caretRect(for: Range.end).maxY - Field.contentOffset.y
                guard Bottom.isFinite, abs(Bottom - self.LastBottom) > 1 else { return }
                self.LastBottom = Bottom
                self.OnCaret(Bottom)
            }
        }
    }
}
