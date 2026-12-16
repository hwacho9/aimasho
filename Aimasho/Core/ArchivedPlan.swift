import Foundation

// Older diary files can contain a completed outing. Preserve its serialized fields on every save.
struct ArchivedPlan: Codable, Equatable {
    struct Option: Codable, Equatable {
        let day: Date
        let answers: [Int: Int]
    }
    struct Item: Codable, Equatable {
        let id: UUID
        let title: String
        let done: Bool
    }

    let id: UUID
    let step: Int
    let title: String
    let people: [Int]
    let options: [Option]
    let time: Date
    let pickedDay: Date?
    let guestName: String
    let station: Int
    let early: Int
    let tasks: [Item]
    let yen: Int
}
