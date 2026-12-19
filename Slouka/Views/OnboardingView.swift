import SwiftUI

extension EnvironmentValues {
    @Entry var replayOnboarding: (() -> Void)? = nil
}

struct OnboardingView: View {
    let step: OnboardingManager.Step
    let hasDecks: Bool
    let next: () -> Void
    let skip: () -> Void

    private var prompt: (title: String, message: String, action: String) {
        switch step {
        case .welcome:
            return ("Вітаем у Sloŭka!", "Пройдзем шлях ад пошуку слова да першай практыкі.", "Пачаць знаёмства")
        case .decks:
            return ("Вашы калоды", hasDecks
                ? "Збірайце словы паводле тэмы, кнігі ці ўрока. Каб стварыць яшчэ адну калоду, націсніце на плюс."
                : "Націсніце на плюс і дайце калодзе назву, напрыклад «Мае першыя словы».", "Да пошуку")
        case .dictionary:
            return ("Знайдзіце слова", hasDecks
                ? "Увядзіце «яблык». Націсніце на плюс побач са словам, выберыце калоду і захавайце картку."
                : "Увядзіце «яблык», каб убачыць тлумачэнні. Каб захаваць слова, спачатку стварыце калоду ў раздзеле «Мае калоды».", "Да практыкі")
        case .practice:
            return ("Праверце сябе", "Узгадвайце слова або яго значэнне. Ад вашай ацэнкі залежыць, калі картка з’явіцца зноў.", "Далей")
        case .streak:
            return ("Падтрымлівайце агеньчык", "Паўтарайце словы штодня. Націсніце на агеньчык злева, каб убачыць каляндар. У наладах можна ўключыць напаміны.", "Гатова")
        }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            banner.fixedSize(horizontal: false, vertical: true)
            ScrollView { banner }
        }
        .frame(maxHeight: 180, alignment: .top)
    }

    private var banner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(prompt.title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(step.rawValue + 1) / \(OnboardingManager.Step.allCases.count)")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityLabel("Крок \(step.rawValue + 1) з \(OnboardingManager.Step.allCases.count)")
            }
            Text(prompt.message).font(.subheadline)
            ViewThatFits(in: .horizontal) {
                HStack { actions }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading) { actions }
            }
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
        .padding(.vertical, 4)
    }

    @ViewBuilder private var actions: some View {
        Button(prompt.action, action: next).buttonStyle(.borderedProminent)
        if step != .streak {
            Button("Прапусціць", action: skip).accessibilityLabel("Прапусціць знаёмства")
        }
    }
}
