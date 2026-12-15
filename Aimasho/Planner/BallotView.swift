import SwiftUI

struct BallotView: View {
    @Binding var plan: MeetupPlan
    let lang: Language
    @State private var guest = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(plan.title).font(.title2.bold()).frame(maxWidth: .infinity, alignment: .leading)
                Button { guest = true } label: {
                    Label(lang("초대장 보기", "招待状を見る"), systemImage: "paperplane")
                        .planChip(selected: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("planner.invitation")
            }
            Text(lang("예시 응답이에요. 기호를 눌러 답을 바꾸고, 왼쪽 날짜를 눌러 선택하세요.",
                      "回答例です。記号で回答を切り替え、左の日付を押して選べます。")).plannerHint()
            VStack(spacing: 10) {
                HStack(spacing: 15) {
                    ForEach(MeetupPlan.Answer.allCases, id: \.self) { answer in
                        Label(answer.label(lang), systemImage: answer.symbol)
                            .font(.caption.bold()).foregroundStyle(answer.tint)
                    }
                }
                VStack(spacing: 6) {
                    HStack(spacing: 0) {
                        Text(lang("날짜", "候補日")).font(.caption).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 5)
                        ForEach(plan.people, id: \.self) { id in
                            VStack(spacing: 4) {
                                AvatarView(person: id, size: 27)
                                Text(plan.name(id, lang)).font(.caption2).lineLimit(1)
                            }.frame(width: 44)
                        }
                    }
                    ForEach(plan.options) { option in
                        let selected = option.day == plan.choice?.day
                        HStack(spacing: 0) {
                            Button { plan.pickedDay = option.day } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(lang.dayText(option.day)).font(.subheadline.bold())
                                    HStack(spacing: 3) {
                                        Text(lang.clockText(plan.time))
                                        if plan.best?.day == option.day {
                                            Text(lang("추천", "おすすめ")).foregroundStyle(Theme.teal).bold()
                                        }
                                    }.font(.caption2)
                                }
                                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                .padding(.leading, 5)
                                .lineLimit(1).minimumScaleFactor(0.67)
                                .contentShape(Rectangle())
                            }.accessibilityAddTraits(selected ? .isSelected : [])
                            ForEach(plan.people, id: \.self) { person in
                                let answer = option.answers[person] ?? .maybe
                                Button { plan.cycleVote(day: option.day, person: person) } label: {
                                    VoteMark(answer: answer).frame(width: 44, height: 50)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel(lang.dayText(option.day) + " " + plan.name(person, lang))
                                .accessibilityValue(answer.label(lang))
                            }
                        }
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Theme.coral.opacity(0.10))
                                    .stroke(Theme.coral, lineWidth: 1.4)
                            }
                        }
                    }
                }.buttonStyle(.plain)
            }.plannerCard()
            if let meeting = plan.meeting {
                Label(lang.meetingText(meeting), systemImage: "calendar.badge.checkmark")
                    .font(.headline).foregroundStyle(Theme.teal)
            } else {
                Text(lang("나와 친구 한 명 이상이 가능하거나 미정인 날을 골라주세요.",
                          "自分と友だち1人以上が参加か未定の日を選んでください。"))
                    .font(.subheadline).foregroundStyle(Theme.coral)
            }
        }
        .sheet(isPresented: $guest) {
            GuestResponse(plan: $plan, lang: lang)
                .diarySheet()
        }
    }
}

private extension MeetupPlan.Answer {
    var symbol: String {
        switch self {
        case .yes: "circle"
        case .maybe: "triangle"
        case .no: "xmark"
        }
    }
    var tint: Color {
        switch self {
        case .yes: Theme.teal
        case .maybe: Color(red: 0.65, green: 0.41, blue: 0.02)
        case .no: Theme.coral
        }
    }
    func label(_ lang: Language) -> String {
        switch self {
        case .yes: lang("가능", "参加")
        case .maybe: lang("미정", "未定")
        case .no: lang("불가", "欠席")
        }
    }
}

private struct VoteMark: View {
    let answer: MeetupPlan.Answer
    var body: some View {
        Image(systemName: answer.symbol)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(answer.tint)
            .frame(width: 31, height: 31)
            .background(answer.tint.opacity(0.11), in: Circle())
    }
}

private struct GuestResponse: View {
    enum Stage { case invitation, reply, review, preview }

    @Binding var plan: MeetupPlan
    let lang: Language
    @Environment(\.dismiss) private var dismiss
    @State private var stage = Stage.invitation
    @State private var name: String
    @State private var answers: [Date: MeetupPlan.Answer]

    init(plan: Binding<MeetupPlan>, lang: Language) {
        _plan = plan
        self.lang = lang
        let data = plan.wrappedValue
        let guest = data.people.dropFirst().first ?? 1
        _name = State(initialValue: data.name(guest, lang))
        var initial: [Date: MeetupPlan.Answer] = [:]
        if !data.guestName.isEmpty {
            for option in data.options { initial[option.day] = option.answers[guest] }
        }
        _answers = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(plan.title).font(.title.bold())
                    Label(lang("초대장 미리보기예요. 초대나 응답이 전송되지 않아요.",
                               "招待状のプレビューです。招待や回答は送信されません。"),
                          systemImage: "envelope.open").plannerHint()
                    switch stage {
                    case .invitation:
                        VStack(alignment: .leading, spacing: 9) {
                            Text(lang("가능한 날짜를 알려줘!", "都合のいい日を教えてね！")).font(.headline)
                            ForEach(plan.options) { day in
                                Label(lang.meetingText(plan.date(on: day.day)), systemImage: "calendar")
                            }
                        }.plannerCard()
                        TextField(lang("친구 닉네임", "ニックネーム"), text: $name)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: name) { _, value in name = String(value.prefix(16)) }
                        primary(lang("친구로 참여하기", "友だちとして参加")) { stage = .reply }
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    case .reply, .review:
                        Text(stage == .reply ? lang("날짜마다 답을 골라주세요", "日付ごとに回答してください") :
                                lang("답을 남겼어요. 아직 확정 전이에요.", "回答しました。日程はまだ未確定です。"))
                            .font(.headline)
                        replies
                        if stage == .reply {
                            primary(lang("응답 제출하기", "回答を記録する")) {
                                if plan.submitGuest(name: name, answers: answers) { stage = .review }
                            }.disabled(answers.count != plan.options.count)
                        } else {
                            if plan.sharedWithGuest != nil {
                                primary(lang("확정 후 모습 보기", "確定後の例を見る")) { stage = .preview }
                            } else {
                                Text(lang("주최자와 겹치는 날이 없어요.", "幹事と予定が合う日がありません。")).plannerHint()
                            }
                            Button(lang("응답 수정", "回答を変更")) { stage = .reply }
                            Button(lang("주최자 투표 보기", "幹事の投票画面へ")) { dismiss() }
                        }
                    case .preview:
                        preview
                        Button(lang("응답으로 돌아가기", "回答に戻る")) { stage = .review }
                        primary(lang("주최자 투표 보기", "幹事の投票画面へ")) { dismiss() }
                    }
                }
                .frame(maxWidth: 480, alignment: .leading)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .id(stage)
            .background(Theme.paper)
            .navigationTitle(lang("초대장", "招待状"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang("닫기", "閉じる")) { dismiss() }
                }
            }
        }.tint(Theme.coral)
    }

    private var replies: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.headline)
            ForEach(plan.options) { day in
                HStack {
                    Text(lang.dayText(day.day)).font(.subheadline.weight(.medium))
                    Spacer()
                    if stage == .reply {
                        ForEach(MeetupPlan.Answer.allCases, id: \.self) { answer in
                            Button { answers[day.day] = answer } label: {
                                VStack(spacing: 3) {
                                    VoteMark(answer: answer)
                                    Text(answer.label(lang)).font(.caption2)
                                }
                                .padding(4)
                                .overlay {
                                    if answers[day.day] == answer {
                                        RoundedRectangle(cornerRadius: 11).stroke(answer.tint, lineWidth: 2)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(lang.dayText(day.day) + " " + answer.label(lang))
                            .accessibilityAddTraits(answers[day.day] == answer ? .isSelected : [])
                        }
                    } else if let answer = answers[day.day] {
                        VoteMark(answer: answer)
                        Text(answer.label(lang)).font(.caption)
                    }
                }
            }
        }.plannerCard()
    }

    @ViewBuilder private var preview: some View {
        if let day = plan.sharedWithGuest, let id = plan.people.dropFirst().first {
            let meeting = plan.date(on: day.day)
            let departure = plan.departure(for: id, meeting: meeting)
            VStack(alignment: .leading, spacing: 14) {
                Text(lang("주최자가 확정한 뒤의 예시예요.", "幹事が確定した後の表示例です。")).plannerHint()
                Label(lang.meetingText(meeting), systemImage: "calendar")
                Label(plan.station.name(lang), systemImage: "mappin.and.ellipse")
                Label("\(name) · \(lang.departureText(departure, meeting: meeting)) " + lang("출발", "出発"),
                      systemImage: "tram.fill").font(.headline)
            }.plannerCard()
        }
    }

    private func primary(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text).frame(maxWidth: .infinity) }.buttonStyle(ActionPill())
    }
}
