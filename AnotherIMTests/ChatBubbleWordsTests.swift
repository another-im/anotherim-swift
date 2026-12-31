import SwiftUI
import XCTest
@testable import AnotherIM

/// The time at the end of a bubble's words: on their last line where it fits, else under it.
@MainActor
final class ChatBubbleWordsTests: XCTestCase {
    private let time = CGSize(width: 60, height: 13)
    private var line: CGFloat { size(Text(verbatim: "Норма").font(SharedStyle.Fonts.messageText), .infinity).height }
    private let long = "Здравствуйте, Мартин Алексеевич! Пишу вам с дачи: забор стоит, крыжовник пошёл, а норму опять привезли вчерашнюю"

    func testTheTimeIsOnAShortLineAndTheBubbleGrowsForIt() {
        let words = width(of: "Норма")
        let bubble = size(bubble("Норма"), 300)
        XCTAssertEqual(bubble.width, words + SharedStyle.Bubble.gap + time.width, accuracy: 1)
        XCTAssertEqual(bubble.height, line, accuracy: 0.5)
    }

    func testTheTimeGoesUnderALineThatLeavesItNoRoom() {
        let limit = width(of: "Стул молчит") + SharedStyle.Bubble.gap + time.width
        XCTAssertEqual(size(bubble("Стул молчит"), limit).height, line, accuracy: 0.5)
        let under = size(bubble("Стул молчит"), limit - 2)
        XCTAssertEqual(under.height, line + time.height, accuracy: 0.5)
        XCTAssertEqual(under.width, width(of: "Стул молчит"), accuracy: 1)
    }

    /// at every width the time is where the last line, as SwiftUI breaks it, leaves it room
    func testTheTimeFollowsTheLastOfManyLines() {
        var on = 0, under = 0
        for limit in stride(from: CGFloat(180), through: 460, by: 7) {
            let words = size(text(long), limit)
            let bubble = size(bubble(long), limit)
            let extra = bubble.height - words.height
            if extra < 1 { on += 1 } else { under += 1 }
            XCTAssertTrue(abs(extra) < 0.5 || abs(extra - time.height) < 0.5, "\(limit): \(extra)")
            XCTAssertLessThanOrEqual(bubble.width, limit + 0.5)
            // laid again in the width it took, it is the same
            XCTAssertEqual(size(self.bubble(long), bubble.width).height, bubble.height, accuracy: 0.5, "\(limit)")
        }
        XCTAssertGreaterThan(on, 0)
        XCTAssertGreaterThan(under, 0)
    }

    func testTheBubbleGrowsForALastLineLongerThanTheRest() {
        let body = "Да\nСтул молчит"
        XCTAssertEqual(size(bubble(body), 300).width, width(of: "Стул молчит") + SharedStyle.Bubble.gap + time.width, accuracy: 1)
        XCTAssertEqual(size(bubble(body), 300).height, size(text(body), 300).height, accuracy: 0.5)
    }

    func testALastLineReadFromTheRightKeepsTheTimeUnderIt() {
        for body in ["שלום", "Норма\nשלום", "مرحبا"] {
            XCTAssertEqual(size(bubble(body), 300).height, size(text(body), 300).height + time.height, accuracy: 0.5, body)
        }
        XCTAssertEqual(size(bubble("שלום\nНорма"), 300).height, size(text("שלום\nНорма"), 300).height, accuracy: 0.5)
    }

    /// the bold and the code of a line are measured in their own faces
    func testALineOfManyFacesIsMeasuredInThem() {
        var bold = AttributedString("Норма сдана полностью ")
        bold.inlinePresentationIntent = .stronglyEmphasized
        var code = AttributedString("git push")
        code.inlinePresentationIntent = .code
        let line = bold + code
        let faces = ChatLastLine.Faces(words: SharedStyle.Fonts.messageTextUIFont, code: SharedStyle.Fonts.messageCodeUIFont)
        let end = ChatLastLine.end(of: AttributedString("Да\n") + line, within: 400, faces)
        XCTAssertEqual(end ?? 0, size(Text(MessageStyling.faced(line)).font(SharedStyle.Fonts.messageText), .infinity).width, accuracy: 1)
    }

    /// a block counts by its whole width
    func testABlockAtTheEndKeepsTheTimeBesideIt() {
        func height(_ limit: CGFloat) -> CGFloat {
            size(ChatBubbleWords(tail: .block, lastLine: ChatLastLine()) {
                Color.clear.frame(width: 100, height: 40)
                Color.clear.frame(width: time.width, height: time.height)
            }, limit).height
        }
        XCTAssertEqual(height(100 + SharedStyle.Bubble.gap + time.width), 40)
        XCTAssertEqual(height(150), 40 + time.height)
    }

    private func bubble(_ body: String) -> some View {
        ChatBubbleWords(tail: .words(AttributedString(body)), lastLine: ChatLastLine()) {
            text(body)
            Color.clear.frame(width: time.width, height: time.height)
        }
    }

    private func text(_ body: String) -> some View {
        ChatStyledText(text: AttributedString(body), color: .primary)
    }

    private func width(of words: String) -> CGFloat { size(text(words), .infinity).width }

    private func size(_ view: some View, _ width: CGFloat) -> CGSize {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: .infinity))
    }
}
