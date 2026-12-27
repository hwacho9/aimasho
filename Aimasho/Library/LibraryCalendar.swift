import SwiftUI

struct LibraryCalendar: View {
    let lang: Language
    let index: LibraryIndex
    @Binding var month: Date
    @Binding var selected: Date?
    var onOpen: ((Date, [DiaryBook]) -> Void)? = nil
    private let calendar = Calendar(identifier: .gregorian)

    private var weekdays: [String] {
        var localized = calendar
        localized.locale = lang.locale
        return localized.shortStandaloneWeekdaySymbols
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                arrow(-1)
                Text(month.formatted(.dateTime.year().month(.wide).locale(lang.locale)))
                    .font(.system(.headline, design: .rounded).weight(.heavy))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityIdentifier("library.month")
                arrow(1)
                Spacer(minLength: 0)
                Button {
                    DiaryAnalytics.shared.action(.calendarToday)
                    month = .now
                    selected = onOpen == nil ? calendar.startOfDay(for: month) : nil
                } label: {
                    Text(lang("오늘", "今日", "Today")).font(.subheadline.bold()).foregroundStyle(Theme.teal)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Theme.linen, in: Capsule())
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("library.today")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                ForEach(weekdays, id: \.self) { name in
                    Text(name).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                        .padding(.bottom, 5).accessibilityHidden(true)
                }
                ForEach(0..<index.leadingBlanks, id: \.self) { _ in Color.clear }
                ForEach(index.dates, id: \.self) { date in
                    dayButton(date, books: index.byDay[calendar.startOfDay(for: date)] ?? [])
                }
            }
        }
        .padding(.horizontal, 9).padding(.top, 4).padding(.bottom, 12)
        .background {
            RoundedRectangle(cornerRadius: 18).fill(.white)
                .shadow(color: Theme.binding.opacity(0.07), radius: 4, y: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.ink.opacity(0.09)))
        .buttonStyle(.plain)
    }

    private func arrow(_ shift: Int) -> some View {
        Button {
            guard let start = calendar.dateInterval(of: .month, for: month)?.start,
                  let target = calendar.date(byAdding: .month, value: shift, to: start) else { return }
            DiaryAnalytics.shared.action(shift < 0 ? .calendarPreviousMonth : .calendarNextMonth)
            month = target
            selected = nil
        } label: {
            Image(systemName: shift < 0 ? "chevron.left" : "chevron.right")
                .font(.callout.bold()).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(shift < 0 ? lang("이전 달", "前の月", "Previous month") : lang("다음 달", "次の月", "Next month"))
        .accessibilityIdentifier(shift < 0 ? "library.previousMonth" : "library.nextMonth")
    }

    private func dayButton(_ date: Date, books: [DiaryBook]) -> some View {
        let active = selected.map { calendar.isDate(date, inSameDayAs: $0) } ?? false
        let today = calendar.isDateInToday(date)
        let number = calendar.component(.day, from: date)
        let cover = books.lazy.compactMap(\.libraryCover).first
        return Button {
            if let onOpen {
                onOpen(date, books)
            } else {
                DiaryAnalytics.shared.action(active ? .calendarClearDay : .calendarSelectDay)
                selected = active ? nil : date
            }
        } label: {
            ZStack {
                if !books.isEmpty {
                    LibraryThumbnail(source: cover, compact: true)
                } else if active || today {
                    (today ? Theme.coral : Theme.teal).opacity(0.10)
                }
                Text("\(number)")
                    .font(.system(.footnote, design: .rounded).weight(today ? .heavy : .semibold))
                    .foregroundStyle(!books.isEmpty || today ? .white : Theme.ink)
                    .frame(minWidth: today ? 26 : 21, minHeight: today ? 26 : 21)
                    .background(today ? Theme.coral : !books.isEmpty ? .black.opacity(0.52) : .clear, in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: books.isEmpty ? .center : .bottomLeading)
                    .padding(1)
                if books.count > 1 {
                    Image(systemName: "square.stack.fill")
                        .font(.system(size: 10)).foregroundStyle(.white)
                        .shadow(color: .black, radius: 1)
                        .padding(4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 58)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay {
                if active || today {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(active ? Theme.teal : Theme.coral, lineWidth: active ? 2.5 : 1)
                }
            }
            .padding(2).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel((today ? lang("오늘, ", "今日、", "Today, ") : "")
                            + date.formatted(.dateTime.month().day().weekday().locale(lang.locale)))
        .accessibilityValue(lang("일기 \(books.count)개", "日記\(books.count)件",
                                 lang.count(books.count, "diary", "diaries")))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("library.day.\(number)")
    }
}

struct LibraryThumbnail: View {
    let source: String?
    var compact = false
    @State private var image: Image?

    var body: some View {
        Theme.linen
            .overlay {
                if let image {
                    image.resizable().scaledToFit()
                } else {
                    PaperTexture(grid: true)
                    Image(systemName: "book.closed")
                        .font(compact ? .caption : .title)
                        .foregroundStyle(Theme.teal.opacity(0.65))
                }
            }
            .clipped()
            .task(id: source) {
                image = nil
                guard let source else { return }
                let preview = await Self.thumbnail(source)
                if !Task.isCancelled { image = preview }
            }
            .accessibilityHidden(true)
    }

    private nonisolated static func thumbnail(_ source: String) async -> Image? {
        PhotoFiles.preview(source)
    }
}
