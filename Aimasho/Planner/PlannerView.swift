import SwiftUI

struct PlannerView: View {
    let lang: Language
    let people: [Int]
    let onComplete: (MeetupPlan) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var saved: PendingPlans
    @State private var plan: MeetupPlan
    @State private var showList: Bool
    @State private var deleteRequest: MeetupPlan?

    init(lang: Language, people: [Int], onComplete: @escaping (MeetupPlan) -> Bool) {
        self.lang = lang
        self.people = people
        self.onComplete = onComplete
        let drafts = PendingPlans(defaults: .diaryPreferences)
        _saved = State(initialValue: drafts)
        _showList = State(initialValue: !drafts.items.isEmpty)
        _plan = State(initialValue: Self.newPlan(lang, people))
    }

    private static func newPlan(_ lang: Language, _ people: [Int]) -> MeetupPlan {
        MeetupPlan(title: lang("우리 또 만나는 날", "また会う日"), people: people, tasks: [
            lang("역 앞에서 만나기", "駅前で待ち合わせ"),
            lang("같이 밥 먹기", "一緒にごはん"),
            lang("오늘의 한 장 남기기", "今日の一枚を撮る")
        ])
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if showList {
                        plans
                    } else {
                        progress
                        switch plan.step {
                        case .create: Proposal(plan: $plan, lang: lang)
                        case .vote: BallotView(plan: $plan, lang: lang)
                        case .place: ChoosePlace(plan: $plan, lang: lang)
                        case .outing: PlanDay(plan: $plan, lang: lang)
                        }
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .id(showList ? -1 : plan.step.rawValue)
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper)
            .safeAreaInset(edge: .bottom) { nextButton }
            .navigationTitle(showList ? lang("내 약속", "予定一覧") : plan.step.title(lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("닫기", "閉じる")) { dismiss() }
                }
                if !showList && !saved.items.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showList = true } label: {
                            Label(lang("약속 목록", "予定一覧"), systemImage: "list.bullet")
                        }
                    }
                }
            }
            .confirmationDialog(lang("이 약속을 삭제할까요?", "この予定を削除しますか？"),
                isPresented: Binding(get: { deleteRequest != nil }, set: { if !$0 { deleteRequest = nil } }),
                titleVisibility: .visible, presenting: deleteRequest) { item in
                Button(lang("삭제", "削除"), role: .destructive) { saved.remove(item.id) }
                Button(lang("취소", "キャンセル"), role: .cancel) {}
            } message: { item in Text(item.title) }
        }
        .foregroundStyle(Theme.ink)
        .environment(\.locale, lang.locale)
        .tint(Theme.coral)
        .onChange(of: plan) { _, updated in
            if !showList { saved.save(updated) }
        }
        #if os(macOS)
        .frame(minWidth: 415, idealWidth: 455, minHeight: 520, idealHeight: 735)
        #endif
    }

    private var plans: some View {
        Group {
            Text(lang("이 기기에 저장한 약속이에요. 모임을 마치면 사진 일기로 옮겨요.",
                      "この端末の予定です。会った後は写真日記に残せます。"))
                .plannerHint()
            ForEach(saved.items) { item in
                HStack(spacing: 8) {
                    Button {
                        plan = item
                        showList = false
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.title.isEmpty ? lang("새 약속", "新しい予定") : item.title)
                                .font(.headline).lineLimit(2)
                            HStack {
                                Text(item.step.title(lang)).foregroundStyle(Theme.teal).bold()
                                if item.step != .create, let meeting = item.meeting {
                                    Text(lang.meetingText(meeting)).foregroundStyle(Theme.muted)
                                }
                            }.font(.caption)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    Button { deleteRequest = item } label: {
                        Image(systemName: "trash").foregroundStyle(Theme.muted).frame(width: 36, height: 44)
                    }.accessibilityLabel(lang("약속 삭제", "予定を削除"))
                }.buttonStyle(.plain).plannerCard()
            }
        }
    }

    private var progress: some View {
        HStack(spacing: 8) {
            if let previous = MeetupPlan.Step(rawValue: plan.step.rawValue - 1) {
                Button {
                    plan.step = previous
                } label: {
                    Label(lang("이전", "戻る"), systemImage: "chevron.left")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 34)
                }.buttonStyle(.plain)
            }
            Spacer()
            Text("\(plan.step.rawValue + 1) / 4").font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
            ForEach(MeetupPlan.Step.allCases, id: \.rawValue) { stage in
                Capsule()
                    .fill(stage.rawValue <= plan.step.rawValue ? Theme.coral : Theme.muted.opacity(0.20))
                    .frame(width: 15, height: 4)
            }
        }
    }

    private var actionName: String {
        if showList { return lang("새 약속 만들기", "新しい予定を作る") }
        switch plan.step {
        case .create: return lang("친구들과 투표하기", "みんなで投票する")
        case .vote: return lang("날짜 확정하고 장소 고르기", "日程を決めて場所を選ぶ")
        case .place: return lang("이 역에서 만나기", "この駅で会う")
        case .outing: return lang("모임 마치고 사진 일기 쓰기", "予定を終えて写真日記を作る")
        }
    }

    private func proceed() {
        if showList {
            plan = Self.newPlan(lang, people)
            showList = false
            return
        }
        switch plan.step {
        case .create: plan.startVoting()
        case .vote:
            plan.pickedDay = plan.choice?.day
            plan.station = plan.recommendedStation
            plan.step = .place
        case .place: plan.step = .outing
        case .outing:
            guard plan.meeting != nil else { return }
            if onComplete(plan) { saved.remove(plan.id) }
        }
    }

    private var nextButton: some View {
        let disabled = !showList && (!plan.ready || (plan.step != .create && plan.meeting == nil))
        return Button(action: proceed) {
            Label(actionName, systemImage: showList ? "plus" : plan.step == .outing ? "camera" : "arrow.right")
                .font(.headline).foregroundStyle(.white)
                .frame(maxWidth: 488, minHeight: 50)
                .background(Theme.coral, in: Capsule())
        }
        .accessibilityIdentifier("planner.next")
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.46 : 1)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }
}

extension MeetupPlan.Step {
    func title(_ lang: Language) -> String {
        switch self {
        case .create: lang("날짜 제안", "日程の提案")
        case .vote: lang("친구 투표", "みんなで投票")
        case .place: lang("장소 선택", "待ち合わせ")
        case .outing: lang("만나는 날", "当日")
        }
    }
}

extension MeetupPlan {
    func name(_ person: Int, _ lang: Language) -> String {
        person == people.dropFirst().first && !guestName.isEmpty ? guestName : lang.name(person)
    }
}

extension Language {
    func dayText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle().month(.defaultDigits).day().weekday(.abbreviated).locale(locale))
    }

    func meetingText(_ date: Date) -> String { dayText(date) + " · " + clockText(date) }

    func clockText(_ date: Date) -> String {
        let calendar = Calendar.current
        return String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }

    func departureText(_ date: Date, meeting: Date) -> String {
        (Calendar.current.isDate(date, inSameDayAs: meeting) ? "" : self("전날 ", "前日 ")) + clockText(date)
    }
}

extension View {
    func plannerCard(highlighted: Bool = false) -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(highlighted ? Theme.coral : Theme.muted.opacity(0.15),
                                  lineWidth: highlighted ? 1.6 : 1)
            }
    }

    func plannerHint() -> some View {
        font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    func planChip(selected: Bool) -> some View {
        font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? Theme.teal : Theme.muted)
            .padding(.horizontal, 10)
            .frame(minHeight: 38)
            .background(selected ? Theme.teal.opacity(0.12) : Theme.muted.opacity(0.08), in: Capsule())
    }
}
