import SwiftUI

struct CardsTab: View {
    let library: LibraryManager
    @Binding var selected: String
    let visibleTab: Bool
    private var deck: Deck? { library.decks.first { $0.id == selected } ?? library.decks.first }

    var body: some View {
        if let deck {
            VStack(spacing: 0) {
                Picker("Калода", selection: Binding(get: { deck.id }, set: { selected = $0 })) {
                    ForEach(library.decks) { Text($0.name).tag($0.id) }
                }.pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                CardsView(library: library, deck: deck, visibleTab: visibleTab).id(deck.id)
            }
        } else {
            ContentUnavailableView("Пакуль няма калод", systemImage: "rectangle.stack", description: Text("Стварыце калоду на ўкладцы «Мае калоды»."))
        }
    }
}

private struct CardsView: View {
    var opening = OpeningTransition()
    let library: LibraryManager
    let deck: Deck
    let visibleTab: Bool
    @State private var editorSource = "new"
    @State private var editor: CardEditor?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var detail: Card?
    @State private var deletion: Card?
    @State private var state = ActionState()
    @State private var hasLoaded = false

    private var cards: [Card] { library.cards[deck.id] ?? [] }

    var body: some View {
        LibraryList {
            ForEach(cards) { card in
                CardDetailView(library: library, deck: deck, summary: card, expanded: detail?.id == card.id) {
                    detail = detail?.id == card.id ? nil : card
                }
                .contextMenu { actions(card) }
                .swipeActions { actions(card) }
                .opensScreen("card." + card.id, in: opening.match)
            }
            if state.error != nil {
                ActionFeedback(state: state)
                Button("Паспрабаваць яшчэ раз") { Task { await load() } }
            } else if cards.isEmpty && hasLoaded {
                Text("У калодзе пакуль няма картак. Націсніце «+», каб дадаць першую.").foregroundStyle(.secondary)
            }
        }
        .task(id: visibleTab) { if visibleTab { await load() } }
        .refreshable { await load() }
        .contentMargins(.bottom, 72, for: .scrollContent)
        .overlay {
            if cards.isEmpty && !hasLoaded && state.busy {
                ProgressView().accessibilityLabel("Загрузка")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            CreateButton(title: "Дадаць картку", opening: opening.match) {
                editorSource = "new"
                editor = CardEditor(deck: deck.id)
            }
        }
        .adaptiveSheet(item: $editor) { item in
            CardEditorView(editor: item, library: library)
                .openedFrom(editorSource, in: opening.match)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: cards.map(\.id))
        .alert("Выдаліць картку?", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { card in
            Button("Выдаліць", role: .destructive) { Task { await state.perform { try await library.deleteCard(card, deck: deck.id) } } }
            Button("Скасаваць", role: .cancel) {}
        } message: { card in Text("Картка «\(card.word)» будзе выдалена з гэтай калоды.") }
    }

    @ViewBuilder private func actions(_ card: Card) -> some View {
        Button("Выдаліць", systemImage: "trash", role: .destructive) { deletion = card }
        Button("Змяніць", systemImage: "pencil") {
            Task {
                await state.perform {
                    let stored = try library.cachedCard(card.id, deck: deck.id)
                    let details: Card
                    if let stored { details = stored }
                    else { details = try await library.fetchCard(card.id, deck: deck.id) }
                    editorSource = "card." + card.id
                    editor = CardEditor(deck: deck.id, card: details)
                }
            }
        }
    }

    private func load() async {
        await state.perform {
            try library.restoreCards(in: deck.id)
            try await library.refreshCards(in: deck.id)
            hasLoaded = true
        }
    }
}

private struct CardDetailView: View {
    var opening = OpeningTransition()
    let library: LibraryManager
    let deck: Deck
    let summary: Card
    let expanded: Bool
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var detail: Card?
    @State private var editor: CardEditor?
    @State private var loading = false
    @State private var error: String?
    @State private var revision = 0

    private var visible: Bool { expanded && (detail != nil || error != nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack {
                    Text(summary.word).font(.system(.headline, design: .serif))
                    Spacer()
                    if summary.isNew { Text("Новая").font(.caption).foregroundStyle(.secondary) }
                    ZStack {
                        if loading && expanded { ProgressView().controlSize(.small).accessibilityLabel("Загрузка") }
                        else {
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                .rotationEffect(.degrees(expanded ? 90 : 0)).foregroundStyle(.secondary)
                        }
                    }.frame(width: 22, height: 22)
                }
                .frame(minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Разгорнута" : "Згорнута")
            RibbonLayout(progress: visible ? 1 : 0) {
                details.padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            }
            .clipped().allowsHitTesting(visible).accessibilityHidden(!visible)
        }
        .animation(reduced ? nil : .smooth(duration: 0.32), value: visible)
        .animation(reduced ? nil : .easeInOut(duration: 0.22), value: expanded)
        .task(id: expanded ? revision : nil) {
            guard expanded else { return }
            await load()
        }
        .adaptiveSheet(item: $editor, onDismiss: { revision += 1 }) {
            CardEditorView(editor: $0, library: library).openedFrom("edit", in: opening.match)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let detail {
                ForEach(Array((detail.meanings ?? []).enumerated()), id: \.element.id) { i, meaning in
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Значэнне \(i + 1)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(meaning.definition)
                        ForEach(meaning.examples) { Text($0.text).italic().font(.callout) }
                        if let dictionary = meaning.dictionaryName { Text(dictionary).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if let note = detail.note?.nonblank { LabeledContent("Асабістая нататка", value: note).font(.callout) }
                if !detail.isNew {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Прагрэс").font(.headline)
                        if let count = detail.repetitions { LabeledContent("Паспяховых адказаў запар", value: String(count)) }
                        if let days = detail.interval, days > 0 { LabeledContent("Інтэрвал у днях", value: String(days)) }
                        if let first = reviewDate(detail.learnedAt) { LabeledContent("Першы поспех", value: first) }
                        if let next = reviewDate(detail.nextReviewAt) { LabeledContent("Наступны паўтор", value: next) }
                    }.font(.callout)
                }
                Button("Змяніць картку", systemImage: "pencil") { editor = CardEditor(deck: deck.id, card: detail) }
                    .buttonStyle(.borderless)
                    .opensScreen("edit", in: opening.match)
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.secondary)
                Button("Паўтарыць") { revision += 1 }.buttonStyle(.borderless)
            }
        }
    }

    private func reviewDate(_ value: String?) -> String? {
        guard let value,
              let date = (try? Date(value, strategy: .iso8601)) ??
                (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        else { return nil }
        return date.formatted(.dateTime.day().month().year().hour().minute().locale(Locale(identifier: "be_BY")))
    }

    private func load() async {
        error = nil
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        do {
            if let cached = try library.cachedCard(summary.id, deck: deck.id) { detail = cached }
            let card = try await library.fetchCard(summary.id, deck: deck.id)
            try Task.checkCancellation()
            detail = card
        } catch {
            if !Task.isCancelled { self.error = error.userMessage }
        }
    }
}

// Lay the text out at its final width and reveal it from the top without reflow.
private struct RibbonLayout: Layout {
    var progress: CGFloat
    var animatableData: CGFloat { get { progress } set { progress = newValue } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let natural = subviews.first?.sizeThatFits(.init(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: natural.width, height: natural.height * progress)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .init(width: bounds.width, height: nil))
    }
}
