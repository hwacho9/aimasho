import XCTest
@testable import Aimasho

final class DiaryLegalTests: XCTestCase {
    func testBothRequiredVersionsAndTheAccountMustMatch() throws {
        let suite = "test.diary.consent." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let current = DiaryConsentReceipt(appleUID: "A")
        current.save(in: defaults)
        XCTAssertEqual(DiaryConsentReceipt.load(from: defaults), current)
        XCTAssertTrue(current.isCurrent(for: "A"))
        XCTAssertFalse(current.isCurrent(for: nil))
        XCTAssertFalse(current.isCurrent(for: "B"))
        XCTAssertFalse(DiaryConsentReceipt(termsVersion: "old", appleUID: nil).isCurrent(for: nil))
        XCTAssertFalse(DiaryConsentReceipt(collectionVersion: "old", appleUID: "A").isCurrent(for: "A"))
        defaults.set(Data("invalid".utf8), forKey: DiaryConsentReceipt.key)
        XCTAssertNil(DiaryConsentReceipt.load(from: defaults))
    }

    func testEachDocumentIsBundledInEveryAppLanguage() {
        for document in DiaryLegalDocument.allCases {
            var headings = Set<String>()
            for lang in Language.allCases {
                let articles = document.articles(lang)
                XCTAssertGreaterThanOrEqual(articles.count, 8, "\(document) \(lang)")
                XCTAssertEqual(Set(articles.map(\.heading)).count, articles.count)
                XCTAssertTrue(articles.allSatisfy { !$0.body.isEmpty && !$0.body.contains("〔") })
                if let first = articles.first { headings.insert(first.heading) }
            }
            XCTAssertEqual(headings.count, Language.allCases.count)
        }
    }
}

// Existing tests inject an already authorized fake transport. Consent flow tests
// pass their own isolated preference domain to exercise real receipt persistence.
extension DiaryStore {
    convenience init(disk: DiaryDisk, service: (any DiaryService)?) {
        self.init(disk: disk, service: service, consentPreferences: nil)
    }
}
