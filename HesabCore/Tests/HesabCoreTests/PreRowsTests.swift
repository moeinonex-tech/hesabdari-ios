import XCTest
@testable import HesabCore

/// «ردیف صفر» (۰.۱ … ۰.۹): rows before row 1 that are never counted with the ledger's expenses.
final class PreRowsTests: XCTestCase {
    let acc = "acc2"
    /// ids and entry times go up by one for every row (one counter per test)
    lazy var fixed: IdSource = {
        let c = PreRowsCounter()
        return IdSource(nowMs: { c.next() }, random5: { "abcde" })
    }()

    func input(_ desc: String, _ toman: Int, _ d: JalaliDate, cat: String = "", pay: PayMethod = .hamrahbank) -> ExpenseInput {
        ExpenseInput(accountId: acc, isTankhah: false, desc: desc, category: cat, subcategory: "", toman: toman, date: d,
                     payMethod: pay, cardId: nil, partyId: nil)
    }

    /// everything the app shows or prints for a ledger, apart from the zero rows themselves
    struct Snapshot: Equatable {
        var summary: AccountImportSummary
        var tankhah: TankhahRemaining?
        var open: [OpenRow]
        var all: RowRangeSum
        var chart: Int
        var excelTotal: [ExportCell]
        var expenses: [JSONValue]
    }

    func snapshot(_ st: [String: JSONValue]) -> Snapshot {
        let a = st["accounts"]!.arrayValue!.first { $0["id"]?.idString == acc }!
        let rows = ExportBuilder.ledger(st, accountId: acc, range: nil)
        let n = ImportAnalyzer.accountSummary(a, expenses: st["expenses"]?.arrayValue ?? []).rows
        return Snapshot(summary: ImportAnalyzer.accountSummary(a, expenses: st["expenses"]?.arrayValue ?? []),
                        tankhah: AccountOps.tankhahRemaining(st, accountId: acc),
                        open: LedgerOps.openCommissionRows(st, accountId: acc),
                        all: LedgerOps.rangeSum(st, accountId: acc, from: 1, to: n),
                        chart: ReportCharts.ledgerExpenses(st, accountId: acc).reduce(0) { $0 + $1.1 },
                        excelTotal: rows.last!, expenses: st["expenses"]?.arrayValue ?? [])
    }

    func testZeroRowsChangeNoTotalCommissionOrReport() throws {
        let base = SyntheticLedger.make(rows: 400, seed: 11)
        let before = snapshot(base)
        XCTAssertGreaterThan(before.summary.expenseTotal, 0)
        var st = base
        st = try PreRowOps.add(st, input("سه", 3_000_000, JalaliDate(jy: 1405, jm: 3, jd: 1)), ids: fixed).state
        st = try PreRowOps.add(st, input("یک", 1_000_000, JalaliDate(jy: 1404, jm: 1, jd: 1), cat: "مصالح"), ids: fixed).state
        st = try PreRowOps.add(st, input("دو", 2_000_000, JalaliDate(jy: 1404, jm: 6, jd: 1), pay: .pos), ids: fixed).state
        XCTAssertEqual(snapshot(st), before, "a zero row changed a total, the commission, a chart or the ledger rows")

        // numbered by date: ۰.۱ ۰.۲ ۰.۳
        let rows = PreRowOps.rows(st, accountId: acc)
        XCTAssertEqual(rows.map { $0["desc"]?.stringValue }, ["یک", "دو", "سه"])
        XCTAssertEqual(PreRowOps.label(1), "۰.۱")
        XCTAssertEqual(PreRowOps.label(9), "۰.۹")
        XCTAssertNil(PreRowOps.rows(st, accountId: "acc1").first, "another ledger has none")

        // Excel: first, before row 1, marked; the total line is the same
        let x = ExportBuilder.ledger(st, accountId: acc, range: nil)
        XCTAssertEqual(x[1][1], .text("ردیف ۰.۱ — جزو جمع نیست"))
        XCTAssertEqual(x[3][1], .text("ردیف ۰.۳ — جزو جمع نیست"))
        XCTAssertEqual(x[1][4], .number(1_000_000))
        XCTAssertEqual(x.count, ExportBuilder.ledger(base, accountId: acc, range: nil).count + 3)
        XCTAssertEqual(x.last, before.excelTotal)
    }

    func testAPaymentAfterZeroRowsIsTheSame() throws {
        let base = SyntheticLedger.make(rows: 300, seed: 5)
        var withZero = base
        withZero = try PreRowOps.add(withZero, input("قبل", 50_000_000, JalaliDate(jy: 1404, jm: 1, jd: 1)), ids: fixed).state
        let d = JalaliDate(jy: 1405, jm: 9, jd: 20)
        let a = try LedgerOps.settleCommission(base, accountId: acc, amount: 1_000_000, date: d, ids: fixed).state
        let b = try LedgerOps.settleCommission(withZero, accountId: acc, amount: 1_000_000, date: d, ids: fixed).state
        func settlement(_ st: [String: JSONValue]) -> JSONValue? {
            st["accounts"]?.arrayValue?.first { $0["id"]?.idString == acc }?["commissionSettlements"]?.arrayValue?.last
        }
        XCTAssertEqual(settlement(a)?["calculatedAmount"], settlement(b)?["calculatedAmount"])
        XCTAssertEqual(settlement(a)?["remainingForStage"], settlement(b)?["remainingForStage"])
        XCTAssertEqual(PreRowOps.count(b, accountId: acc), 1, "the payment keeps the zero rows")
    }

    func testAtMostNineAndRequiredFields() throws {
        var st = SyntheticLedger.make(rows: 100, seed: 2)
        for i in 1...9 { st = try PreRowOps.add(st, input("ردیف \(i)", i * 1000, JalaliDate(jy: 1404, jm: 1, jd: i)), ids: fixed).state }
        XCTAssertThrowsError(try PreRowOps.add(st, input("دهم", 1000, JalaliDate(jy: 1404, jm: 2, jd: 1)), ids: fixed)) {
            XCTAssertEqual(($0 as? LedgerError)?.message, PreRowOps.fullMessage)
        }
        var other = SyntheticLedger.make(rows: 100, seed: 2)
        XCTAssertThrowsError(try PreRowOps.add(other, input("", 1000, JalaliDate(jy: 1404, jm: 1, jd: 1)), ids: fixed))
        XCTAssertThrowsError(try PreRowOps.add(other, input("بدون مبلغ", 0, JalaliDate(jy: 1404, jm: 1, jd: 1)), ids: fixed))
        // check / nasiyeh never make a reminder here: stored as همراه‌بانک
        other = try PreRowOps.add(other, input("چک", 1000, JalaliDate(jy: 1404, jm: 1, jd: 1), pay: .check), ids: fixed).state
        XCTAssertEqual(PreRowOps.rows(other, accountId: acc).first?["payMethod"], .string("hamrahbank"))
        XCTAssertEqual(other["reminderChecks"], SyntheticLedger.make(rows: 100, seed: 2)["reminderChecks"])
    }

    func testEditAndDelete() throws {
        var st = SyntheticLedger.make(rows: 100, seed: 3)
        let r = try PreRowOps.add(st, input("الف", 1000, JalaliDate(jy: 1404, jm: 1, jd: 1)), ids: fixed)
        st = r.state
        st = try PreRowOps.edit(st, accountId: acc, id: r.id, input("ب", 2500, JalaliDate(jy: 1404, jm: 2, jd: 2), cat: "حمل"))
        let row = PreRowOps.rows(st, accountId: acc).first
        XCTAssertEqual(row?["desc"], .string("ب")); XCTAssertEqual(row?["toman"], .int(2500))
        XCTAssertEqual(row?["category"], .string("حمل")); XCTAssertEqual(row?["id"], .string(r.id))
        st = try PreRowOps.delete(st, accountId: acc, id: r.id)
        XCTAssertEqual(PreRowOps.count(st, accountId: acc), 0)
        XCTAssertNil(st["accounts"]?.arrayValue?.first { $0["id"]?.idString == acc }?[PreRowOps.key], "no empty list left behind")
        XCTAssertThrowsError(try PreRowOps.delete(st, accountId: acc, id: r.id))
    }

    /// the ledger section backup carries them (they live in `accounts`)
    func testSectionBackupKeepsThem() throws {
        var st = SyntheticLedger.make(rows: 100, seed: 4)
        st = try PreRowOps.add(st, input("پیش", 7000, JalaliDate(jy: 1404, jm: 1, jd: 1)), ids: fixed).state
        let data = try SectionBackup.build(st, .ledger, todayText: "۱ دی ۱۴۰۵")
        let parsed = try SectionBackup.parse(data, .ledger).get()
        let back = SectionBackup.apply(SyntheticLedger.make(rows: 100, seed: 4), .ledger, parsed)
        XCTAssertEqual(PreRowOps.rows(back, accountId: acc), PreRowOps.rows(st, accountId: acc))
    }
}

private final class PreRowsCounter: @unchecked Sendable {
    private var n = 1_800_000_000_000
    private let lock = NSLock()
    func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
}
