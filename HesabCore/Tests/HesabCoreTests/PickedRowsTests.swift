import XCTest
@testable import HesabCore

/// The transactions card's «انتخاب»: the calculator on picked rows, and deleting several rows at once.
final class PickedRowsTests: XCTestCase {
    func row(_ id: String, _ d: Int, _ t: Int, _ extra: [String: JSONValue] = [:]) -> JSONValue {
        .object(["id": .string(id), "accountId": .string("a"), "desc": .string(id), "toman": .int(Int64(t)),
                 "date": .object(["jy": .int(1405), "jm": .int(8), "jd": .int(Int64(d))]), "ts": .int(Int64(d))].merging(extra) { _, b in b })
    }
    var small: [String: JSONValue] {
        ["expenses": .array([
            row("e1", 1, 100), row("t1", 2, 5_000, ["type": .string("tankhah")]), row("e2", 3, 200),
            row("r1", 4, 1_000, ["reward": .bool(true)]), row("c1", 5, 30, ["commissionSettlementId": .string("s")]),
            row("e3", 6, 400), row("x", 7, 9_999, ["accountId": .string("other")]),
        ])]
    }
    let order = ["e1", "t1", "e2", "r1", "c1", "e3"]

    /// picking a run of rows gives exactly what «جمع ردیف‌ها» gives for that run
    func testContiguousPicksEqualRangeSum() {
        for a in 1...order.count {
            for b in a...order.count {
                let ids = Set(order[(a - 1)...(b - 1)])
                XCTAssertEqual(LedgerOps.pickedSum(small, accountId: "a", rowIds: ids),
                               LedgerOps.rangeSum(small, accountId: "a", from: a, to: b), "\(a)…\(b)")
            }
        }
    }

    func testContiguousPicksEqualRangeSumOnALargeLedger() {
        let st = SyntheticLedger.make(rows: 3_000, seed: 7)
        let acc = "acc2"
        let rows = (st["expenses"]?.arrayValue ?? []).filter { $0["accountId"]?.idString == acc }
        XCTAssertGreaterThan(rows.count, 100)
        // the row order of the ledger, as the app numbers it
        let sorted = rows.enumerated().sorted { x, y in
            let dx = ImportAnalyzer.date(x.element["date"]), dy = ImportAnalyzer.date(y.element["date"])
            if dx != dy { return dx < dy }
            let tx = x.element["ts"]?.intValue ?? 0, ty = y.element["ts"]?.intValue ?? 0
            if tx != ty { return tx < ty }
            return x.offset < y.offset
        }.map { $0.element["id"]?.idString ?? "" }
        for (a, b) in [(1, sorted.count), (5, 60), (100, 101), (sorted.count, sorted.count), (37, 250)] {
            XCTAssertEqual(LedgerOps.pickedSum(st, accountId: acc, rowIds: Set(sorted[(a - 1)...(b - 1)])),
                           LedgerOps.rangeSum(st, accountId: acc, from: a, to: b), "\(a)…\(b)")
        }
    }

    func testScatteredPicks() {
        let s = LedgerOps.pickedSum(small, accountId: "a", rowIds: ["e1", "r1", "e3", "t1", "x", "missing"])
        XCTAssertEqual(s.rowCount, 4)             // «x» is another ledger, «missing» does not exist
        XCTAssertEqual(s.expenses, 500); XCTAssertEqual(s.expenseCount, 2)
        XCTAssertEqual(s.rewards, 1_000)
        XCTAssertEqual(s.tankhah, 5_000)
        XCTAssertEqual(s.commissionPaid, 0)
        XCTAssertEqual(s.from, 1); XCTAssertEqual(s.to, 6)
        XCTAssertEqual(s.firstDesc, "e1"); XCTAssertEqual(s.lastDesc, "e3")
        let none = LedgerOps.pickedSum(small, accountId: "a", rowIds: [])
        XCTAssertEqual(none.rowCount, 0); XCTAssertEqual(none.expenses, 0)
    }

    /// the calculator's commission uses the app's own rounding
    func testCalculatorCommission() {
        XCTAssertEqual(LedgerOps.calculatorCommission(base: 1_234_567, percent: 10), 123_457)
        XCTAssertEqual(LedgerOps.calculatorCommission(base: 1_000_000, percent: 7.5), 75_000)
        XCTAssertEqual(LedgerOps.calculatorCommission(base: 999, percent: 12.5), Money.jsRound(999 * 12.5 / 100))
        XCTAssertEqual(LedgerOps.calculatorCommission(base: 1_000_000, percent: 0), 0)
        XCTAssertEqual(LedgerOps.calculatorCommission(base: 0, percent: 10), 0)
    }

    /// deleting several rows at once = deleting them one by one; the other rows are untouched
    func testDeleteSeveralEqualsOneByOne() throws {
        let ids = ["e2", "r1", "e3"]
        var oneByOne = small
        for id in ids { oneByOne = try LedgerOps.deleteExpense(oneByOne, id: id) }
        let together = try LedgerOps.deleteExpenses(small, ids: ids)
        XCTAssertEqual(together, oneByOne)
        let left = (together["expenses"]?.arrayValue ?? []).compactMap { $0["id"]?.idString }
        XCTAssertEqual(left, ["e1", "t1", "c1", "x"])
    }
}
