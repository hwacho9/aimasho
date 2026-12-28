import XCTest
@testable import Aimasho

final class DiaryLegalTests: XCTestCase {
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
