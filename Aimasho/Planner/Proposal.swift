import SwiftUI

struct Proposal: View {
    @Binding var plan: MeetupPlan
    let lang: Language

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(lang("우리 언제 볼까?", "いつ会おうか？"))
                .font(.title.bold())
            Text(lang("함께할 친구와 날짜를 골라요. 여러 날을 제안해도 좋아요.",
                      "友だちと候補日を選ぼう。複数の日を提案できます。")).plannerHint()
            VStack(alignment: .leading, spacing: 12) {
                TextField(lang("약속 이름", "予定の名前"), text: $plan.title)
                    .font(.headline).textFieldStyle(.plain)
                    .accessibilityIdentifier("planner.title")
                    .onChange(of: plan.title) { _, text in plan.title = String(text.prefix(48)) }
                Divider()
                DatePicker(lang("만나는 시간", "集合時間"), selection: $plan.time, displayedComponents: .hourAndMinute)
                    .font(.subheadline)
                HStack(spacing: 6) {
                    ForEach(1...3, id: \.self) { person in
                        let isSelected = plan.people.contains(person)
                        Button { plan.togglePerson(person) } label: {
                            HStack(spacing: 3) {
                                AvatarView(person: person, size: 20)
                                Text(lang.name(person)).lineLimit(1).minimumScaleFactor(0.75)
                                Image(systemName: isSelected ? "checkmark" : "plus")
                                    .font(.caption2.bold())
                            }
                            .frame(maxWidth: .infinity)
                            .planChip(selected: isSelected)
                        }
                        .disabled(isSelected && plan.people.count == 2)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }.buttonStyle(.plain)
            }.plannerCard()
            DateOptions(plan: $plan, lang: lang)
            Text(lang("약속은 이 기기에 저장돼요. 투표와 이동 시간은 예시예요.",
                      "予定はこの端末だけに保存します。投票と移動時間にはサンプルを使います。")).plannerHint()
        }
    }
}

private struct DateOptions: View {
    @Binding var plan: MeetupPlan
    let lang: Language
    @State private var page: Date?
    private let calendar = Calendar(identifier: .gregorian)

    private var month: Date {
        let date = page ?? plan.options.first?.day ?? .now
        return calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    private var days: [Date] {
        let range = calendar.range(of: .day, in: .month, for: month) ?? 1..<2
        return range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
    }

    private func move(_ delta: Int) {
        page = calendar.date(byAdding: .month, value: delta, to: month)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { move(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 40, height: 35)
                }
                .disabled(month <= Date.now)
                .accessibilityLabel(lang("이전 달", "前の月"))
                Spacer()
                Text(month.formatted(Date.FormatStyle().year().month(.wide).locale(lang.locale)))
                    .font(.headline)
                Spacer()
                Button { move(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 40, height: 35)
                }
                .accessibilityLabel(lang("다음 달", "次の月"))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 3) {
                ForEach(Array(lang("일월화수목금토", "日月火水木金土")), id: \.self) { day in
                    Text(String(day)).font(.caption).foregroundStyle(Theme.muted)
                }
                ForEach(0..<(calendar.component(.weekday, from: month) - 1), id: \.self) { _ in
                    Color.clear.frame(height: 38)
                }
                ForEach(days, id: \.self) { date in
                    let active = plan.options.contains { calendar.isDate($0.day, inSameDayAs: date) }
                    Button { plan.toggleDay(date) } label: {
                        Text("\(calendar.component(.day, from: date))")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .foregroundStyle(active ? Color.white : Theme.ink)
                            .background { if active { Circle().fill(Theme.coral) } }
                            .overlay(alignment: .bottom) {
                                if calendar.isDateInToday(date) {
                                    Circle().fill(active ? Color.white : Theme.teal).frame(width: 4, height: 4)
                                        .offset(y: -4)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(lang.dayText(date))
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .disabled(!active && (date < calendar.startOfDay(for: .now) || plan.options.count >= MeetupPlan.limit))
                }
            }.buttonStyle(.plain)
            Divider()
            HStack {
                Text(lang("선택한 날짜", "候補日")).font(.subheadline.bold())
                Spacer()
                Text("\(plan.options.count) / \(MeetupPlan.limit)")
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            if plan.options.isEmpty {
                Text(lang("날짜를 하나 이상 골라주세요.", "日付を1つ以上選んでください。")).plannerHint()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(plan.options) { option in
                            Button { plan.toggleDay(option.day) } label: {
                                HStack(spacing: 5) {
                                    Text(lang.dayText(option.day))
                                    Image(systemName: "xmark").font(.caption2)
                                }.planChip(selected: true)
                            }.accessibilityLabel(lang.dayText(option.day) + lang(" 삭제", "を削除"))
                        }
                    }
                }.buttonStyle(.plain)
            }
        }
        .plannerCard()
    }
}
