import SwiftUI

extension MeetupPlan.Station {
    func name(_ lang: Language) -> String {
        switch self {
        case .sannomiya: lang("산노미야역", "三ノ宮駅")
        case .motomachi: lang("모토마치역", "元町駅")
        case .kobe: lang("고베역", "神戸駅")
        }
    }
}

struct ChoosePlace: View {
    @Binding var plan: MeetupPlan
    let lang: Language

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(lang("어디서 만날까?", "どこで会う？")).font(.title.bold())
            if let meeting = plan.meeting {
                Label(lang.meetingText(meeting), systemImage: "calendar").font(.subheadline.bold())
            }
            Text(lang("이동 시간 차이가 가장 작은 역을 추천해요. 역과 소요 시간은 고베 지역의 예시예요.",
                      "移動時間の差が最も小さい駅をおすすめします。神戸の駅と所要時間の例です。"))
                .plannerHint()
            ForEach(MeetupPlan.Station.allCases, id: \.self) { station in
                Button { plan.station = station } label: {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Image(systemName: "tram.fill").foregroundStyle(Theme.teal)
                            Text(station.name(lang)).font(.headline)
                            if station == plan.recommendedStation {
                                Text(lang("추천", "おすすめ"))
                                    .font(.caption.bold()).foregroundStyle(Theme.teal)
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .background(Theme.teal.opacity(0.09), in: Capsule())
                            }
                            Spacer()
                            Image(systemName: plan.station == station ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(plan.station == station ? Theme.coral : Theme.muted)
                        }
                        HStack {
                            ForEach(plan.attendees, id: \.self) { id in
                                HStack(spacing: 3) {
                                    AvatarView(person: id, size: 20)
                                    Text("\(station.minutes(for: id))" + lang("분", "分"))
                                        .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.8)
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(plan.name(id, lang) + " \(station.minutes(for: id))" + lang("분", "分"))
                            }
                        }
                    }.plannerCard(highlighted: station == plan.station)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(station == plan.station ? .isSelected : [])
            }
        }
    }
}

struct PlanDay: View {
    @Binding var plan: MeetupPlan
    let lang: Language
    @State private var newTask = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if let meeting = plan.meeting {
                MeetingHeader(plan: plan, lang: lang, meeting: meeting)
                departures(meeting)
            }
            checklist
            splitBill
        }
    }

    private func departures(_ meeting: Date) -> some View {
        let arrival = meeting.addingTimeInterval(-60 * Double(plan.early))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(lang("함께 도착하기", "到着をそろえる")).font(.headline)
                Spacer()
                Picker(lang("도착 여유 시간", "到着の余裕"), selection: $plan.early) {
                    ForEach([0, 5, 10, 15], id: \.self) { n in
                        Text(n == 0 ? lang("정시", "時間ぴったり") : "\(n)" + lang("분 전", "分前")).tag(n)
                    }
                }.pickerStyle(.menu).labelsHidden()
            }
            Text(lang.departureText(arrival, meeting: meeting) + lang(" 도착 · 예상 이동 시간은 예시예요.", " 到着・所要時間は一例です。"))
                .plannerHint()
            ForEach(plan.attendees, id: \.self) { person in
                let time = plan.departure(for: person, meeting: meeting)
                HStack {
                    AvatarView(person: person, size: 26)
                    Text(plan.name(person, lang)).lineLimit(1)
                    Spacer()
                    Text("\(plan.station.minutes(for: person))" + lang("분 이동", "分移動"))
                        .font(.caption).foregroundStyle(Theme.muted)
                    Text(lang.departureText(time, meeting: meeting) + lang(" 출발", " 出発"))
                        .font(.subheadline.bold().monospacedDigit()).foregroundStyle(Theme.teal)
                }
            }
        }.plannerCard()
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(lang("오늘 할 일", "今日の予定")).font(.headline)
                Spacer()
                Text("\(plan.tasks.filter(\.done).count) / \(plan.tasks.count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            ForEach($plan.tasks) { $item in
                HStack {
                    Button { item.done.toggle() } label: {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(item.done ? Theme.teal : Theme.muted)
                            .frame(width: 26, height: 35)
                    }
                    .accessibilityLabel(item.title + (item.done ? lang(" 완료 취소", "を未完了にする") : lang(" 완료", "を完了する")))
                    TextField(lang("할 일", "予定"), text: $item.title)
                        .strikethrough(item.done).foregroundStyle(item.done ? Theme.muted : Theme.ink)
                    Button {
                        let id = item.id
                        plan.tasks.removeAll { $0.id == id }
                    } label: {
                        Image(systemName: "minus.circle").foregroundStyle(Theme.muted)
                            .frame(width: 26, height: 35)
                    }.accessibilityLabel(item.title + lang(" 삭제", "を削除"))
                }
            }
            Divider()
            HStack {
                TextField(lang("할 일 추가", "予定を追加"), text: $newTask).onSubmit { addTask() }
                Button { addTask() } label: {
                    Image(systemName: "plus.circle.fill").foregroundStyle(Theme.coral).frame(width: 30, height: 36)
                }
                .accessibilityLabel(lang("할 일 추가", "予定を追加"))
                .disabled(newTask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.buttonStyle(.plain).textFieldStyle(.plain).plannerCard()
    }

    private func addTask() {
        let title = newTask.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { plan.tasks.append(.init(title: title)) }
        newTask = ""
    }

    private var splitBill: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(lang("나눠 내기", "割り勘")).font(.headline)
            HStack {
                Text(lang("합계", "合計"))
                Spacer()
                Text("¥").foregroundStyle(Theme.muted)
                TextField("0", text: Binding(
                    get: { plan.yen == 0 ? "" : String(plan.yen) },
                    set: { value in
                        let normalized = value.precomposedStringWithCompatibilityMapping
                            .filter { !$0.isWhitespace && !",¥".contains($0) }
                        if normalized.isEmpty { plan.yen = 0 }
                        if let yen = Int(normalized), (0...99_999_999).contains(yen) { plan.yen = yen }
                    }
                ))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                .frame(maxWidth: 150)
                .accessibilityLabel(lang("합계 엔", "合計金額・円"))
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            }
            ExpenseShares(plan: plan, lang: lang)
        }.plannerCard()
    }
}

private struct MeetingHeader: View {
    let plan: MeetupPlan
    let lang: Language
    let meeting: Date

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 7) {
                Text(plan.title).font(.title2.bold())
                Label(lang.meetingText(meeting), systemImage: "calendar")
                Label(plan.station.name(lang), systemImage: "mappin.and.ellipse")
            }.font(.subheadline)
            Spacer()
            StickerImage(kind: "train").frame(width: 70, height: 70).rotationEffect(.degrees(-8))
        }
    }
}

private struct ExpenseShares: View {
    let plan: MeetupPlan
    let lang: Language

    var body: some View {
        ForEach(plan.attendees, id: \.self) { person in
            HStack {
                AvatarView(person: person, size: 24)
                Text(plan.name(person, lang))
                Spacer()
                Text("¥" + plan.share(for: person).formatted()).monospacedDigit().bold()
            }.font(.subheadline)
        }
    }
}

struct PlanSummaryView: View {
    let plan: MeetupPlan
    let lang: Language
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let meeting = plan.meeting {
                        MeetingHeader(plan: plan, lang: lang, meeting: meeting)
                    }
                    if !plan.tasks.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(lang("그날의 일정", "あの日の予定")).font(.headline)
                            ForEach(plan.tasks) { item in
                                Label(item.title, systemImage: item.done ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(item.done ? Theme.teal : Theme.muted)
                                    .accessibilityValue(item.done ? lang("완료", "完了") : lang("미완료", "未完了"))
                            }
                        }.plannerCard()
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(lang("나눠 내기", "割り勘"))
                            Spacer()
                            Text("¥" + plan.yen.formatted()).monospacedDigit()
                        }.font(.headline)
                        Divider()
                        ExpenseShares(plan: plan, lang: lang)
                    }.plannerCard()
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(18)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.paper)
            .navigationTitle(lang("약속 기록", "予定の記録"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("닫기", "閉じる")) { dismiss() }
                }
            }
        }
        .foregroundStyle(Theme.ink)
        .tint(Theme.coral)
        .environment(\.locale, lang.locale)
        .diarySheet()
    }
}
