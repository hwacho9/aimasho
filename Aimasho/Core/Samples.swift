import Foundation

extension DiaryBook {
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
            15: moment("신발 벗고 바다로", "靴を脱いで海へ", 0, "파도 피하다 유이만 다 젖음…", "波から逃げたのに、ゆいだけびしょぬれ…", "shell"),
            17: moment("한 정거장 더 걷자", "あと一駅だけ歩こう", 2, "다음 여름에도 여기서 만나자!", "来年の夏も、ここで会おうね！", "heart", 0.8, 0.8)
        ]
        var cafe = DiaryBook(title: "점심시간의 작은 휴가", japanese: "お昼休みの小さな旅",
                             date: date(7, 10, 12), people: [0, 2], isSample: true)
        cafe.add([DiaryPhoto(source: "soda", minute: 760, person: 0, isPick: true), DiaryPhoto(source: "pudding", minute: 762, person: 2, isPick: true)])
        cafe.scenes[12] = moment("오늘은 크림소다", "今日はクリームソーダ", 2, "내 건 메론 맛!", "私のはメロン味！", "soda")
        return [outing, cafe]
    }
}
