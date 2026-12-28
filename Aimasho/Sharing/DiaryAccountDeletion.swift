import Foundation

struct DiaryDeletionAccount: Equatable, Sendable {
    let uid: String
    let appleUser: String?
}

struct DiaryAppleVerification: Sendable {
    let proof: AppleProof
    let code: String
}

// Replace the refresh credential with a non-secret receipt after remote success.
// If disk cleanup fails, retry only the local step, including after relaunch.
struct DiaryDeletionReceipt: Codable, Equatable, Sendable {
    let uid: String
    let manualRevocation: Bool
    struct Pending: Codable, Equatable, Sendable {
        let token: String
        let previous: String
    }
    var pending: Pending?
    private static let prefix = "aimasho.removed.v1:"

    static func read(_ saved: String?) throws -> Self? {
        guard let saved, saved.hasPrefix(prefix) else { return nil }
        return try JSONDecoder().decode(Self.self, from: Data(saved.dropFirst(prefix.count).utf8))
    }

    func encoded() throws -> String {
        Self.prefix + String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
    }
}

extension DiaryStore {
    func deleteAccount(_ account: DiaryDeletionAccount, verification: DiaryAppleVerification?) async throws {
        guard let client = service as? FirebaseDiaryService, !unreadable, !accountBusy, !changingBlocks else {
            throw AppleLoginError.busy
        }
        guard appleAccount?.user == account.appleUser,
              appleAccount == nil || appleAccount?.uid == account.uid,
              archive.books.compactMap({ $0.sharing?.userID }).allSatisfy({ $0 == account.uid })
        else { throw AppleLoginError.conflict }
        accountBusy = true
        defer { accountBusy = false; syncDriver.resume(self) }
        await syncDriver.suspend()
        await avatarWrite?.task.value
        let receipt = try await client.deleteAccount(account, verification: verification)
        try await finishAccountDeletion(receipt, client: client)
    }

    func resumeAccountCleanup() async throws {
        guard let client = service as? FirebaseDiaryService, !accountBusy,
              let receipt = try await client.deletionReceipt() else { return }
        accountBusy = true
        defer { accountBusy = false; syncDriver.resume(self) }
        await syncDriver.suspend()
        try await finishAccountDeletion(receipt, client: client)
    }

    private func finishAccountDeletion(_ receipt: DiaryDeletionReceipt, client: FirebaseDiaryService) async throws {
        let uid = receipt.uid
        let books = archive.books.filter { $0.sharing?.userID == uid }
        let contacts = Set(books.flatMap { $0.sharing?.people.values.map { $0 } ?? [] })
            .union(DiaryLocalPreferences.load(uid: uid).people.values)
        // commit deletes only JPEGs unreferenced by the remaining private diaries.
        if !books.isEmpty && !commit({ library in
            for book in books { library.remove(book.id) }
        }) { throw CocoaError(.fileWriteUnknown) }
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }

        let defaults = UserDefaults.diaryPreferences
        let unused = contacts.subtracting(archive.books.flatMap { $0.people + ($0.sharing?.pendingPeople ?? []) }).filter { $0 > 3 }
        for person in unused { defaults.removeObject(forKey: "diary.joinedPerson.\(person)") }
        let pins = defaults.string(forKey: "diary.pinnedCompanions")?.split(separator: ",") ?? []
        defaults.set(pins.filter { $0.split(separator: "-").compactMap { Int($0) }.allSatisfy { !unused.contains($0) } }
            .joined(separator: ","), forKey: "diary.pinnedCompanions")
        for key in ["diary.local.\(uid)", "diary.activity.read.\(uid)", "diary.notificationEnabled.\(uid)",
                    "diary.sharing.nickname", "diary.enteredAsGuest"] {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix("diary.sharing.attempt.") {
            if value as? String == uid { defaults.removeObject(forKey: key) }
        }
        DiaryProfile.cache(nil, uid: uid)
        DiaryProfile.clearAvatar(uid: uid)
        DiaryProfile.clearAvatar(uid: nil)
        clearBlockCache(uid: uid)
        PendingInvites.shared.clear()
        #if os(iOS)
        DiaryNotifications.shared.clearDeletedAccount()
        #endif
        try await client.forgetDeletedAccount(receipt)
        invitationBookID = nil
        restoreCursor = nil
        indexNeedsRetry = false
        syncIssues.removeAll()
        appleAccount = nil
        loadAvatar()
        deletionNotice = receipt
    }
}
