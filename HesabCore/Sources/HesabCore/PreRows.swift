import Foundation

// «ردیف صفر» (۰.۱ … ۰.۹) — owner's request 2026-12-27: a few rows that sit before row 1 of a ledger and are never
// counted with the ledger's expenses (no total, no commission, no تنخواه, no report or chart).
//
// They are kept inside the ledger's account object (`account.preRows`), not in `expenses`. Every total, the commission
// engine, the reports and the web app read `expenses`, so none of them can ever see these rows: nothing that already
// exists changes. They travel with the account in full and section backups (the section «دفتر حساب» holds `accounts`).
// Numbering: by date, then entry time (like the ledger), shown as ۰.۱, ۰.۲ … at most ۰.۹.

public enum PreRowOps {
    public static let key = "preRows"
    public static let maxCount = 9
    public static let fullMessage = "حداکثر ۹ ردیف صفر (۰.۱ تا ۰.۹) در هر دفتر می‌شود ثبت کرد."

    /// «۰.۳» for the third row
    public static func label(_ n: Int) -> String { Money.persianDigits("0." + String(n)) }

    /// the rows of one ledger in their order (date, then entry time)
    public static func rows(_ st: [String: JSONValue], accountId: String) -> [JSONValue] {
        guard let a = LedgerOps.array(st, "accounts").first(where: { $0["id"]?.idString == accountId }) else { return [] }
        return ExportBuilder.sorted(a[key]?.arrayValue ?? [])
    }

    public static func count(_ st: [String: JSONValue], accountId: String) -> Int { rows(st, accountId: accountId).count }

    /// only the description and the amount are required (category and subcategory are optional)
    static func missing(_ input: ExpenseInput) -> [String] {
        var m: [String] = []
        if input.desc.trimmingCharacters(in: .whitespaces).isEmpty { m.append("شرح") }
        if input.toman <= 0 { m.append("مبلغ") }
        return m
    }

    static func fill(_ row: inout [String: JSONValue], _ input: ExpenseInput) {
        row["desc"] = .string(input.desc.trimmingCharacters(in: .whitespaces))
        row["toman"] = .int(Int64(input.toman))
        row["date"] = LedgerOps.date(input.date)
        row["type"] = .string("expense")
        for (k, v) in [("category", input.category), ("subcategory", input.subcategory)] {
            let s = v.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { row.removeValue(forKey: k) } else { row[k] = .string(s) }
        }
        // the pay method is only written on the row: no check, no debt, no remembered card
        let method = (input.payMethod == .check || input.payMethod == .nasiyeh) ? PayMethod.hamrahbank : input.payMethod
        row["payMethod"] = .string(method.rawValue)
        if method.usesCard, let c = input.cardId, !c.isEmpty { row["cardId"] = .string(c) } else { row.removeValue(forKey: "cardId") }
    }

    static func update(_ state: [String: JSONValue], accountId: String,
                       _ f: (inout [JSONValue]) throws -> Void) throws -> [String: JSONValue] {
        var st = state
        var accounts = LedgerOps.array(st, "accounts")
        guard let i = accounts.firstIndex(where: { $0["id"]?.idString == accountId }), var a = accounts[i].objectValue else {
            throw LedgerError.notFound
        }
        var list = a[key]?.arrayValue ?? []
        try f(&list)
        if list.isEmpty { a.removeValue(forKey: key) } else { a[key] = .array(list) }
        accounts[i] = .object(a)
        st["accounts"] = .array(accounts)
        return st
    }

    public static func add(_ state: [String: JSONValue], _ input: ExpenseInput, ids: IdSource = .system)
        throws -> (state: [String: JSONValue], id: String) {
        let m = missing(input)
        guard m.isEmpty else { throw LedgerError.invalid(m) }
        guard count(state, accountId: input.accountId) < maxCount else { throw LedgerError.message(fullMessage) }
        let now = ids.nowMs()
        let id = ids.make("z", now)
        var row: [String: JSONValue] = ["id": .string(id), "accountId": .string(input.accountId), "ts": .int(Int64(now))]
        fill(&row, input)
        let st = try update(state, accountId: input.accountId) { $0.append(.object(row)) }
        return (st, id)
    }

    public static func edit(_ state: [String: JSONValue], accountId: String, id: String, _ input: ExpenseInput) throws -> [String: JSONValue] {
        let m = missing(input)
        guard m.isEmpty else { throw LedgerError.invalid(m) }
        return try update(state, accountId: accountId) { list in
            guard let i = list.firstIndex(where: { $0["id"]?.idString == id }), var row = list[i].objectValue else {
                throw LedgerError.notFound
            }
            fill(&row, input)
            list[i] = .object(row)
        }
    }

    public static func delete(_ state: [String: JSONValue], accountId: String, id: String) throws -> [String: JSONValue] {
        try update(state, accountId: accountId) { list in
            guard list.contains(where: { $0["id"]?.idString == id }) else { throw LedgerError.notFound }
            list.removeAll { $0["id"]?.idString == id }
        }
    }
}
