import Foundation

enum DiaryReportReason: String, CaseIterable, Codable {
    case harassment, inappropriate, privacy, spam, other

    func title(_ lang: Language) -> String {
        switch self {
        case .harassment: lang("괴롭힘 또는 협박", "嫌がらせ・脅迫", "Harassment or threats")
        case .inappropriate: lang("부적절한 사진 또는 글", "不適切な写真・文章", "Inappropriate photos or text")
        case .privacy: lang("개인정보 또는 권리 침해", "プライバシー・権利の侵害", "Privacy or rights violation")
        case .spam: lang("스팸 또는 사칭", "スパム・なりすまし", "Spam or impersonation")
        case .other: lang("기타", "その他", "Other")
        }
    }

    static func validDetails(_ details: String) -> Bool {
        details.count <= 500 && details.utf8.count <= 8192
    }
}

extension FirebaseDiaryService {
    private struct SafetyRequest: Encodable {
        let action: String
        var id: UUID?
        var targetUID: String?
        var reason: DiaryReportReason?
        var details: String?
    }

    func reportUser(id: UUID, targetUID: String, uid: String, reason: DiaryReportReason, details: String) async throws {
        struct Receipt: Decodable { let reported: Bool }
        let text = details.trimmingCharacters(in: .whitespacesAndNewlines)
        guard targetUID != uid, !targetUID.isEmpty, DiaryReportReason.validDetails(text)
        else { throw DiaryServiceError.invalidRequest }
        let request = SafetyRequest(action: "reportUser", id: id, targetUID: targetUID, reason: reason,
                                    details: text.isEmpty ? nil : text)
        let receipt: Receipt = try await send(request, expectedUID: uid)
        guard receipt.reported else { throw DiaryServiceError.invalidResponse }
    }

    func blockedUsers(uid: String) async throws -> [SharedMember] {
        try await blocks(SafetyRequest(action: "blockedUsers"), uid: uid)
    }

    func changeBlock(targetUID: String, uid: String, in diary: UUID?) async throws -> [SharedMember] {
        guard targetUID != uid, !targetUID.isEmpty else { throw DiaryServiceError.invalidRequest }
        let action = diary == nil ? "unblockUser" : "blockUser"
        let list = try await blocks(SafetyRequest(action: action, id: diary, targetUID: targetUID), uid: uid)
        guard list.contains(where: { $0.uid == targetUID }) == (diary != nil) else {
            throw DiaryServiceError.invalidResponse
        }
        return list
    }

    private func blocks(_ request: SafetyRequest, uid: String) async throws -> [SharedMember] {
        struct ListReply: Decodable { let blocked: [SharedMember] }
        let reply: ListReply = try await send(request, expectedUID: uid)
        guard Set(reply.blocked.map(\.uid)).count == reply.blocked.count,
              reply.blocked.allSatisfy({ !$0.uid.isEmpty && $0.uid != uid && !$0.name.isEmpty })
        else { throw DiaryServiceError.invalidResponse }
        return reply.blocked
    }
}

// Keep a per-account offline filter. The full archive stays intact for guests
// who have no cloud recovery index. Never send pending edits while hidden.
private struct DiaryBlockCache: Codable {
    let members: [SharedMember]
    let deniedDiaries: Set<UUID>
    static func key(_ uid: String) -> String { "diary.blocked.\(uid)" }
}

extension DiaryStore {
    func loadBlockCache() {
        blockGeneration &+= 1
        let saved = avatarOwnerID.flatMap { UserDefaults.diaryPreferences.data(forKey: DiaryBlockCache.key($0)) }
            .flatMap { try? JSONDecoder().decode(DiaryBlockCache.self, from: $0) }
        blockedUsers = saved?.members ?? []
        deniedDiaryIDs = saved?.deniedDiaries ?? []
    }

    func clearBlockCache(uid: String) {
        UserDefaults.diaryPreferences.removeObject(forKey: DiaryBlockCache.key(uid))
        if avatarOwnerID == uid { loadBlockCache() }
    }

    func isHiddenByBlock(_ book: DiaryBook) -> Bool {
        guard let shared = book.sharing else { return false }
        return isBlocked(shared.base, uid: shared.userID)
    }

    func isBlocked(_ snapshot: SharedSnapshot, uid: String) -> Bool {
        guard uid == avatarOwnerID else { return false }
        return deniedDiaryIDs.contains(snapshot.id) ||
            snapshot.members.contains { member in blockedUsers.contains { $0.uid == member.uid } }
    }

    private func saveBlockCache(uid: String) {
        let value = DiaryBlockCache(members: blockedUsers, deniedDiaries: deniedDiaryIDs)
        UserDefaults.diaryPreferences.set(try? JSONEncoder().encode(value), forKey: DiaryBlockCache.key(uid))
    }

    func rememberBlockedDiary(_ id: UUID, uid: String) {
        guard uid == avatarOwnerID else { return }
        deniedDiaryIDs.insert(id)
        saveBlockCache(uid: uid)
    }

    private func acceptBlocks(_ members: [SharedMember], uid: String) async {
        guard members != blockedUsers || (!deniedDiaryIDs.isEmpty && members.isEmpty) else { return }
        let hidden = Set(archive.books.filter(isHiddenByBlock).map(\.id))
        let blocked = Set(members.map(\.uid))
        let removed = blockedUsers.contains { !blocked.contains($0.uid) }
        if members.isEmpty || removed {
            deniedDiaryIDs.removeAll()
        }
        blockedUsers = members
        saveBlockCache(uid: uid)
        for book in archive.books {
            guard let shared = book.sharing, shared.userID == uid else { continue }
            for (member, person) in shared.people where blocked.contains(member) { avatars[person] = nil }
            if isHiddenByBlock(book) {
                if invitationBookID == book.id { invitationBookID = nil }
                syncIssues[book.id] = nil
            }
        }
        syncDriver.refreshAfterUnblocking(hidden, store: self)
        // This device may have skipped a diary during an earlier Apple
        // restore. Retry the index for both local and remote unblocks.
        if removed, appleAccount?.uid == uid, appleAccount?.needsLogin == false {
            restoreCursor = nil
            do { _ = try await restoreAppleBooks() }
            catch { if appleAccount?.uid == uid { indexNeedsRetry = true } }
        }
    }

    func refreshBlockedUsers() async throws {
        // Opening Settings must never create a guest account.
        guard let client = service as? FirebaseDiaryService, let uid = avatarOwnerID,
              sharingAvailable, !unreadable, !changingBlocks else { return }
        blockGeneration &+= 1
        let generation = blockGeneration
        let members = try await client.blockedUsers(uid: uid)
        guard generation == blockGeneration, avatarOwnerID == uid, !Task.isCancelled else { return }
        await acceptBlocks(members, uid: uid)
    }

    private func verifyMember(_ targetUID: String, in id: UUID, uid: String) throws {
        guard let shared = book(id)?.sharing, shared.userID == uid, uid != targetUID,
              shared.base.members.contains(where: { $0.uid == targetUID }) else {
            throw DiaryServiceError.forbidden
        }
    }

    func sendReport(id: UUID, targetUID: String, uid: String, reason: DiaryReportReason, details: String) async throws {
        guard let client = service as? FirebaseDiaryService, uid == activityUID, !unreadable else {
            throw DiaryServiceError.authentication
        }
        try verifyMember(targetUID, in: id, uid: uid)
        try await client.reportUser(id: id, targetUID: targetUID, uid: uid, reason: reason, details: details)
    }

    // The diary is required for a new block. Unblocking only needs the stored UID.
    func changeBlock(targetUID: String, uid: String, in diary: UUID?) async throws {
        guard let client = service as? FirebaseDiaryService, uid == activityUID, !unreadable, !changingBlocks else {
            throw DiaryServiceError.authentication
        }
        if let diary { try verifyMember(targetUID, in: diary, uid: uid) }
        else if !blockedUsers.contains(where: { $0.uid == targetUID }) { throw DiaryServiceError.forbidden }
        changingBlocks = true
        defer { changingBlocks = false }
        blockGeneration &+= 1
        let generation = blockGeneration
        let members = try await client.changeBlock(targetUID: targetUID, uid: uid, in: diary)
        guard generation == blockGeneration, uid == avatarOwnerID else { throw DiaryServiceError.authentication }
        await acceptBlocks(members, uid: uid)
    }
}
