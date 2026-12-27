import Foundation

extension DiaryBook {
    // Only bundled captions carry a Japanese translation. Editing a caption clears
    // that marker, so older archives can show English without translating user text.
    private static let englishCaptions = [
        "夏の終わり、鎌倉": "Late summer in Kamakura",
        "海が見える席": "A seat by the sea",
        "3人とも窓側に座りたくて 笑": "We all wanted the window seat lol",
        "プリンを3人で": "One pudding, three spoons",
        "さくらんぼはじゃんけんで決めた": "We played rock paper scissors for the cherry",
        "靴を脱いで海へ": "Barefoot on the beach",
        "波から逃げたのにびしょぬれ…": "Tried to dodge the waves. Got soaked anyway…",
        "あと一駅だけ歩こう": "One more stop on foot",
        "来年の夏も、ここで会おうね！": "Same place next summer!",
        "お昼休みの小さな旅": "A lunch break getaway",
        "今日はクリームソーダ": "Cream soda today",
        "私のはメロン味！": "I got melon!"
    ]

    func localized(_ lang: Language) -> DiaryBook {
        guard isSample, lang != .ko else { return self }
        func caption(_ original: String, _ japanese: String?) -> String {
            guard let japanese else { return original }
            return lang(original, japanese, Self.englishCaptions[japanese] ?? original)
        }
        var copy = self
        copy.title = caption(title, japanese)
        copy.scenes = scenes.mapValues { scene in
            var scene = scene
            scene.title = caption(scene.title, scene.japanese)
            scene.notes = scene.notes.map { note in
                var note = note
                note.body = caption(note.body, note.japanese)
                return note
            }
            return scene
        }
        return copy
    }

    static var samples: [DiaryBook] {
        func date(_ month: Int, _ day: Int, _ hour: Int) -> Date {
            Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: month, day: day, hour: hour)) ?? Date()
        }
        func moment(_ title: String, _ ja: String, _ by: Int, _ body: String, _ jp: String,
                    _ sticker: String, _ x: Double = 0.46, _ y: Double = 0.82) -> DiaryScene {
            DiaryScene(title: title, japanese: ja, notes: [DiaryNote(person: by, body: body, japanese: jp)],
                       stickers: [DiarySticker(kind: sticker, x: x, y: y)])
        }
        var outing = DiaryBook(title: "여름의 끝, 가마쿠라", japanese: "夏の終わり、鎌倉",
                               date: date(8, 29, 10), people: [0, 1, 2], isSample: true)
        outing.add([
            DiaryPhoto(source: "crossing", minute: 618, person: 1, isPick: true),
            DiaryPhoto(source: "friends", minute: 932, person: 0, isPick: true),
            DiaryPhoto(source: "window", minute: 622, person: 0),
            DiaryPhoto(source: "soda", minute: 760, person: 2, isPick: true),
            DiaryPhoto(source: "pudding", minute: 762, person: 1),
            DiaryPhoto(source: "shell", minute: 938, person: 2),
            DiaryPhoto(source: "shadows", minute: 1036, person: 2),
            DiaryPhoto(source: "beach", minute: 1049, person: 1),
        ])
        outing.scenes = [
            10: moment("바다가 보이는 자리", "海が見える席", 1, "셋 다 창가에 앉겠다고 ㅋㅋ", "3人とも窓側に座りたくて 笑", "train"),
            12: moment("푸딩 하나, 스푼 세 개", "プリンを3人で", 2, "체리는 가위바위보로 정했어", "さくらんぼはじゃんけんで決めた", "cherry", 0.53),
            15: moment("신발 벗고 바다로", "靴を脱いで海へ", 0, "파도 피하다 다 젖음…", "波から逃げたのにびしょぬれ…", "shell"),
            17: moment("한 정거장 더 걷자", "あと一駅だけ歩こう", 2, "다음 여름에도 여기서 만나자!", "来年の夏も、ここで会おうね！", "heart", 0.8, 0.8)
        ]
        var cafe = DiaryBook(title: "점심시간의 작은 휴가", japanese: "お昼休みの小さな旅",
                             date: date(7, 10, 12), people: [0, 2], isSample: true)
        cafe.add([DiaryPhoto(source: "soda", minute: 760, person: 0, isPick: true), DiaryPhoto(source: "pudding", minute: 762, person: 2, isPick: true)])
        cafe.scenes[12] = moment("오늘은 크림소다", "今日はクリームソーダ", 2, "내 건 메론 맛!", "私のはメロン味！", "soda")
        return [outing, cafe]
    }
}

extension DiaryArchive {
    /// Older versions saved the two built-in examples alongside the user's books.
    /// Hide untouched copies, but keep any photos, annotations and decorations accessible.
    mutating func keepEditedExamples() {
        guard books.contains(where: \.isSample) else { return }
        let templates = DiaryBook.samples
        let lang = UserDefaults.diaryPreferences.string(forKey: "diary.language")
            .flatMap(Language.init(rawValue:)) ?? .system
        for index in books.indices where books[index].isSample {
            var book = books[index]
            book.replaceOriginalExampleCaption()
            guard !templates.contains(where: { $0.sameContents(as: book) }) else { continue }
            book = book.localized(lang)
            book.isSample = false
            books[index] = book
        }
    }
}

private extension DiaryBook {
    /// Only the original bilingual caption contains the former demo name.
    /// A user edit clears the translation and must never be rewritten.
    mutating func replaceOriginalExampleCaption() {
        guard let note = scenes[15]?.notes.first, note.body == "파도 피하다 유이만 다 젖음…",
              note.japanese == "波から逃げたのに、ゆいだけびしょぬれ…" else { return }
        scenes[15]?.notes[0].body = "파도 피하다 다 젖음…"
        scenes[15]?.notes[0].japanese = "波から逃げたのにびしょぬれ…"
    }

    /// Every installation generated fresh UUIDs and used the device's time zone.
    func sameContents(as saved: DiaryBook) -> Bool {
        guard title == saved.title, photos.count == saved.photos.count else { return false }
        var template = self
        template.id = saved.id
        template.date = saved.date
        for index in photos.indices { template.photos[index].id = saved.photos[index].id }
        for (hour, var scene) in scenes {
            guard let other = saved.scenes[hour], scene.notes.count == other.notes.count,
                  scene.stickers.count == other.stickers.count else { return false }
            for index in scene.notes.indices { scene.notes[index].id = other.notes[index].id }
            for index in scene.stickers.indices { scene.stickers[index].id = other.stickers[index].id }
            template.scenes[hour] = scene
        }
        return template == saved
    }
}
