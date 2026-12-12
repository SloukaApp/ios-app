import SwiftUI
import CoreMotion

struct PracticeHomeView: View {
    @Environment(\.libraryRowColor) private var rowColor
    private var opening = OpeningTransition()
    let library: LibraryManager
    @State private var selection = ""
    @State private var mode = PracticeMode.forward
    @State private var run: PracticeManager?
    @State private var active = false
    @State private var state = ActionState()
    @AppStorage("flameMode") private var flame = "dynamic"
    @AppStorage("flameTransitions") private var flameTransitions = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var deck: Deck? {
        library.decks.first { $0.id == selection } ?? library.decks.first { ($0.cardCounts?.due ?? 0) + ($0.cardCounts?.new ?? 0) > 0 } ?? library.decks.first
    }
    private var key: String { "practice.\(library.account.id)" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    FlameView(mode: flame, transitions: flameTransitions, reduceMotion: reduceMotion)
                    Text("0 day streak").font(.subheadline.weight(.medium))
                }
                VStack(alignment: .leading, spacing: 16) {
                    Label("Practice", systemImage: "rectangle.stack").font(.title2.bold())
                    if let deck {
                        Picker("Deck", selection: Binding(get: { deck.id }, set: { selection = $0 })) {
                            ForEach(library.decks) { Text($0.name).tag($0.id) }
                        }.pickerStyle(.menu).padding(.horizontal, -8)
                        let counts = deck.cardCounts ?? CardCounts()
                        Text("\(counts.due) due · \(counts.new) new").font(.subheadline).foregroundStyle(.secondary)
                        Picker("Direction", selection: $mode) {
                            ForEach(PracticeMode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented)
                        Button {
                            run = PracticeManager(library: library, deck: deck.id, mode: mode)
                        } label: {
                            Text(active ? "Continue practice" : "Start practice").frame(maxWidth: .infinity)
                        }.primaryActionStyle().controlSize(.large)
                            .opensScreen("practice", in: opening.match)
                    } else { Text("Create a deck to start practicing.").foregroundStyle(.secondary) }
                }
                .padding(22).frame(maxWidth: .infinity, alignment: .leading)
                .background(rowColor.map(AnyShapeStyle.init) ?? AnyShapeStyle(.regularMaterial), in: RoundedRectangle(cornerRadius: 22))
                ActionFeedback(state: state)
            }
            .frame(maxWidth: 520)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .background(alignment: .topTrailing) { TiltPattern().allowsHitTesting(false) }
        .onAppear {
            selection = UserDefaults.standard.string(forKey: key + ".deck") ?? ""
            mode = PracticeMode(rawValue: UserDefaults.standard.string(forKey: key + ".mode") ?? "") ?? .forward
        }
        .onChange(of: selection) { _, id in UserDefaults.standard.set(id, forKey: key + ".deck") }
        .onChange(of: mode) { _, value in UserDefaults.standard.set(value.rawValue, forKey: key + ".mode") }
        .task(id: [deck?.id ?? "", mode.rawValue]) { checkRun() }
        .fullScreenCover(item: $run, onDismiss: {
            checkRun()
            Task { await state.perform { try await library.refreshDecks() } }
        }) { PracticeRunView(manager: $0).openedFrom("practice", in: opening.match) }
    }

    private func checkRun() {
        guard let deck else {
            active = false
            return
        }
        let manager = PracticeManager(library: library, deck: deck.id, mode: mode)
        do {
            try manager.restore()
            active = manager.progress.map { $0.session.finishedAt == nil || !$0.pending.isEmpty } ?? false
        } catch { state.error = error.localizedDescription }
    }
}

extension PracticeManager: Identifiable {}

private struct PracticeRunView: View {
    let manager: PracticeManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state = ActionState()
    @State private var currentId: String?
    @State private var revealed = false
    @State private var finishing = false
    @State private var loaded = false

    private var session: PracticeSession? { manager.progress?.session }
    private var card: PracticeCard? { session?.cards.first { $0.id == currentId } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let card, let content = card.content {
                        let forward = manager.mode == .forward
                        let meanings = content.definitions.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
                        let definitions = meanings.nonblank ?? "No meaning available"
                        Text("\((session?.cards.firstIndex { $0.id == card.id } ?? 0) + 1) / \(session?.cards.count ?? 0)")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        FlipCard(front: forward ? content.word : definitions, back: forward ? definitions : content.word,
                                 revealed: revealed, reduceMotion: reduceMotion)
                            .id(card.id)
                            .transition(reduceMotion ? .opacity : .offset(x: 36).combined(with: .opacity))
                        let grade = card.grade ?? manager.progress?.pending[card.id]?.grade
                        if let grade {
                            Text("Rating: \(grade.title)").font(.subheadline)
                            if !revealed { Button("Show answer") { revealed = true }.secondaryActionStyle() }
                            if card.grade != nil {
                                Button("Next") { withAnimation(.easeOut(duration: reduceMotion ? 0.14 : 0.3)) { advance() } }.primaryActionStyle().disabled(state.busy)
                            } else {
                                Text("Your rating is waiting to sync.").font(.caption)
                                Button("Retry rating") { rate(card, grade) }.disabled(state.busy)
                            }
                        } else {
                            VStack(spacing: 0) {
                                Text("How well did you remember?").font(.headline)
                                    .frame(maxWidth: .infinity).padding()
                                    .accessibilityHeading(.h2)
                                ForEach(Grade.allCases, id: \.self) { grade in
                                    Divider()
                                    Button { rate(card, grade) } label: {
                                        Text(grade.title).frame(maxWidth: .infinity, minHeight: 46)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless).disabled(state.busy)
                                }
                            }
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                            .accessibilityElement(children: .contain)
                        }
                    } else if loaded, let session {
                        Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(Color.accentColor)
                        Text(session.finishedAt == nil ? "No available cards" : "Practice complete").font(.title2.bold())
                        Text("You remembered \(session.successful) of \(session.answered) cards.")
                        Button("Back to Home") { dismiss() }.primaryActionStyle()
                    } else if loaded {
                        ContentUnavailableView("No cards are due", systemImage: "checkmark.circle")
                        Button("Back to Home") { dismiss() }
                    }
                    ActionFeedback(state: state)
                    if state.error != nil && currentId == nil { Button("Try again") { Task { await open() } } }
                }.frame(maxWidth: 520).padding().frame(maxWidth: .infinity)
            }
            .navigationTitle("Practice")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(state.busy) }
                ToolbarItem(placement: .primaryAction) {
                    if let session, session.finishedAt == nil {
                        Button("Finish") { finishing = true }.disabled(state.busy || manager.progress?.pending.isEmpty == false)
                    }
                }
            }
            .confirmationDialog("Finish this practice session?", isPresented: $finishing, titleVisibility: .visible) {
                Button("Finish session") {
                    Task {
                        await state.perform {
                            try await manager.finish()
                            advance()
                        }
                    }
                }
            }
            .task { await open() }
        }
    }

    private func rate(_ card: PracticeCard, _ grade: Grade) {
        Task { await state.perform { try await manager.rate(card, grade: grade) } }
    }

    private func open() async {
        await state.perform {
            try await manager.open()
            loaded = true
            advance()
        }
    }

    private func advance() {
        revealed = false
        currentId = session?.nextCard?.id
        if currentId == nil, let pending = manager.progress?.pending.keys.first {
            currentId = session?.cards.first { $0.id == pending && $0.available }?.id
        }
    }
}
