import Foundation
import Testing
@testable import Finance

@MainActor
struct FinancePercentTests {
    @Test func wholeSharesAlwaysAddUpToOneHundred() {
        #expect(FinancePercent.wholeShares(of: [8.6, 73.7, 17.7, 0]) == [8, 74, 18, 0])
        #expect(FinancePercent.wholeShares(of: [1, 1, 1]) == [34, 33, 33])
        #expect(FinancePercent.wholeShares(of: [0, 0]) == [0, 0])
        #expect(FinancePercent.wholeShares(of: []) == [])
    }

    @Test func percentagesAreRoundedAndNotCapped() {
        #expect(FinancePercent.whole(fraction: 1.8549) == "185\u{00A0}%")
        #expect(FinancePercent.whole(fraction: 0.996) == "100\u{00A0}%")
        #expect(FinancePercent.text(Decimal(string: "17.234")!) == "17,23\u{00A0}%")
        #expect(FinancePercent.text(5, signed: true) == "+5\u{00A0}%")
        #expect(FinancePercent.text(Decimal(string: "-0.001")!) == "0\u{00A0}%")
    }

    @Test func differencesBetweenPercentagesUsePoints() {
        #expect(FinancePercent.points(-24) == "-24 puntos")
        #expect(FinancePercent.points(1) == "+1 punto")
    }

    @Test func tinySharesAreNotShownAsZero() {
        #expect(FinancePercent.shareText(0, value: 7) == "<1\u{00A0}%")
        #expect(FinancePercent.shareText(0, value: 0) == "0\u{00A0}%")
    }

    @Test func onlyTheFirstLetterIsUppercased() {
        #expect("noviembre de 2026".sentenceCased == "Noviembre de 2026")
        #expect("".sentenceCased == "")
    }
}
