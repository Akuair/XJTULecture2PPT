import PDFKit
import UIKit
import XCTest
@testable import XJTULecturePDF

final class HandoutTests: XCTestCase {
    func testPDFContainsSelectableTextFromBothRecordingsInOrder() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &page, nil))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).image { renderer in
            UIColor.white.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        }
        let frame = try XCTUnwrap(image.cgImage)
        Handout.append(frame, lines: ["第一节 高等数学", "Linear Algebra"], title: "Recording A", seconds: 6, to: pdf)
        Handout.append(frame, lines: ["第二节 概率论", "Probability"], title: "Recording B", seconds: 12, to: pdf)
        pdf.closePDF()

        let document = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(document.pageCount, 2)
        let firstPage = try XCTUnwrap(document.page(at: 0))
        let first = try XCTUnwrap(firstPage.selection(for: NSRange(location: 0, length: firstPage.numberOfCharacters))?.string)
        let secondPage = try XCTUnwrap(document.page(at: 1))
        let second = try XCTUnwrap(secondPage.selection(for: NSRange(location: 0, length: secondPage.numberOfCharacters))?.string)
        XCTAssertTrue(first.contains("Linear Algebra"))
        XCTAssertTrue(first.filter { !$0.isWhitespace }.contains("高等数学"))
        XCTAssertTrue(second.contains("Probability"))
        XCTAssertTrue(second.filter { !$0.isWhitespace }.contains("概率论"))
    }
}
