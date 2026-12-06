import Foundation

// Ledger changes on the stored JSON state. Every function returns a NEW state; the caller saves it in one
// transaction (or discards it). Records have exactly the shape the web app writes, so backups stay
// compatible in both directions.
//
// Web sources (app.html): form submit (new/edit expense), commSettleBtn (commission payment),
// list delete (+ undo), addIncomeFromCommissionSettlement, syncIncomeForCommissionSettlement,
// addCategoryIfNew / addSubcategoryIfNew / addIncomeSubcategoryIfNew, applyPayMethodToExpense,
// withEditUnlock / isDateEditLocked.

public struct IdSource: Sendable {
    public var nowMs: @Sendable () -> Int
    public var random5: @Sendable () -> String

    public init(nowMs: @escaping @Sendable () -> Int, random5: @escaping @Sendable () -> String) {
        self.nowMs = nowMs; self.random5 = random5
    }

    /// Same scheme as the web app: prefix + Date.now() + 5 random base-36 chars.
    public static let system = IdSource(
        nowMs: { Int(Date().timeIntervalSince1970 * 1000) },
        random5: {
            let chars = Array("0123456789abcdefghijklmnopqrstuvwxyz")
            return String((0..<5).map { _ in chars[Int.random(in: 0..<chars.count)] })
        })

    func make(_ prefix: String, _ now: Int) -> String { prefix + String(now) + random5() }
}

public enum PayMethod: String, CaseIterable, Sendable {
    case hamrahbank, pos, cash, transfer, check, nasiyeh, branch

    public var title: String {
        switch self {
        case .hamrahbank: return "همراه‌بانک"
        case .pos: return "پوز"
        case .cash: return "نقدی"
        case .transfer: return "حواله به حساب"
        case .check: return "چک"
        case .nasiyeh: return "نسیه"
        case .branch: return "شعبه بانک"
        }
    }

    /// Methods offered in the forms. Check and nasiyeh create linked reminder records (ReminderOps).
    /// Tankhah checks and branch details are kept when present on old rows.
    public static func available(forTankhah: Bool) -> [PayMethod] {
        // web: for تنخواه «چک» is a plain option (a received check, recorded only — no expense row)
        forTankhah ? [.transfer, .cash, .check] : [.hamrahbank, .pos, .check, .cash, .nasiyeh]
    }

    public static func defaultFor(tankhah: Bool) -> PayMethod { tankhah ? .transfer : .hamrahbank }

    public var usesCard: Bool { self == .hamrahbank || self == .pos || self == .transfer }
}

/// One «قلم» of a multi-item invoice (web makeMultiItemController row: category, subcategory, amount, optional desc).
public struct ExpenseItem: Sendable, Equatable {
    public var category: String
    public var subcategory: String
    public var toman: Int
    public var desc: String
    public init(category: String = "", subcategory: String = "", toman: Int = 0, desc: String = "") {
        self.category = category; self.subcategory = subcategory; self.toman = toman; self.desc = desc
    }
}

/// web «فاکتور چندقلمی»: one row (one payment) with items[]; total = sum, the row's own category/subcategory only when
/// every item shares it (distinctNonEmpty length 1).
public enum MultiItem {
    public static let maxCount = 20

    public static func missing(desc: String, _ items: [ExpenseItem], catTitle: String = "نوع هزینه") -> [String] {
        var m: [String] = []
        if desc.trimmingCharacters(in: .whitespaces).isEmpty { m.append("شرح") }
        for (i, it) in items.enumerated() {
            let n = " قلم " + Money.persianDigits(i + 1)
            if it.category.trimmingCharacters(in: .whitespaces).isEmpty { m.append(catTitle + n) }
            if it.subcategory.trimmingCharacters(in: .whitespaces).isEmpty { m.append("زیردسته" + n) }
            if it.toman <= 0 { m.append("مبلغ" + n) }
        }
        return m
    }

    static func distinctNonEmpty(_ a: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for v in a { let t = v.trimmingCharacters(in: .whitespaces); if !t.isEmpty, seen.insert(t).inserted { out.append(t) } }
        return out
    }

    /// writes toman / category / subcategory / items[] on the row exactly like the web
    static func apply(_ row: inout [String: JSONValue], _ items: [ExpenseItem]) {
        let total = items.reduce(0) { $0 + $1.toman }
        row["toman"] = .int(Int64(total))
        let cats = distinctNonEmpty(items.map(\.category)), subs = distinctNonEmpty(items.map(\.subcategory))
        if cats.count == 1 { row["category"] = .string(cats[0]) } else { row.removeValue(forKey: "category") }
        if subs.count == 1 { row["subcategory"] = .string(subs[0]) } else { row.removeValue(forKey: "subcategory") }
        // web stores the trimmed values (it.category = input.value.trim())
        row["items"] = .array(items.map { it in
            .object(["category": .string(it.category.trimmingCharacters(in: .whitespaces)),
                     "subcategory": .string(it.subcategory.trimmingCharacters(in: .whitespaces)),
                     "toman": .int(Int64(it.toman)), "desc": .string(it.desc.trimmingCharacters(in: .whitespaces))])
        })
    }

    /// stored items[] → editable items
    public static func items(of row: JSONValue) -> [ExpenseItem] {
        (row["items"]?.arrayValue ?? []).map {
            ExpenseItem(category: $0["category"]?.stringValue ?? "", subcategory: $0["subcategory"]?.stringValue ?? "",
                        toman: ImportAnalyzer.toman($0), desc: $0["desc"]?.stringValue ?? "")
        }
    }
}

public struct ExpenseInput: Sendable {
    public var accountId: String
    public var isTankhah: Bool
    public var desc: String
    public var category: String
    public var subcategory: String
    public var toman: Int
    public var date: JalaliDate
    public var payMethod: PayMethod
    public var cardId: String?
    public var partyId: String?
    /// more than one = a multi-item invoice (expense only, never tankhah)
    public var items: [ExpenseItem] = []
    /// a commission payment edited without touching its pay method (it had none): leave it without one
    public var keepPayMethod = false
    /// تنخواه received by check: the check(s) this row is paid with (web formCheckId / formCheckIds)
    public var checkIds: [String] = []
    /// پاداش: the employer's bonus to the contractor — a ledger expense that never enters the commission base
    public var isReward = false
    public var isMulti: Bool { !isTankhah && !isReward && items.count > 1 }
    public static let rewardCategory = "پاداش"

    public init(accountId: String, isTankhah: Bool, desc: String, category: String, subcategory: String,
                toman: Int, date: JalaliDate, payMethod: PayMethod, cardId: String?, partyId: String?) {
        self.accountId = accountId; self.isTankhah = isTankhah; self.desc = desc; self.category = category
        self.subcategory = subcategory; self.toman = toman; self.date = date; self.payMethod = payMethod
        self.cardId = cardId; self.partyId = partyId
    }

    /// Web required fields: tankhah → party + amount; expense → desc, category, subcategory, amount.
    public var missingFields: [String] {
        if isMulti { return MultiItem.missing(desc: desc, items) }
        var m: [String] = []
        if isTankhah {
            if (partyId ?? "").isEmpty { m.append("طرف حساب") }
        } else if isReward {
            // only the amount: the category is «پاداش», the description is optional
        } else {
            if desc.trimmingCharacters(in: .whitespaces).isEmpty { m.append("شرح") }
            if category.trimmingCharacters(in: .whitespaces).isEmpty { m.append("نوع هزینه") }
            if subcategory.trimmingCharacters(in: .whitespaces).isEmpty { m.append("زیردسته") }
        }
        if toman <= 0 { m.append("مبلغ") }
        return m
    }
}

public enum LedgerError: Error, Equatable, Sendable, LocalizedError {
    case notFound
    case linkedRow(String)
    case invalid([String])
    case noAmount
    case commissionIncome
    case message(String)

    public var message: String {
        switch self {
        case .notFound: return "این ردیف پیدا نشد."
        case .linkedRow(let kind): return "این ردیف به \(kind) وصل است. ویرایش، وصول یا حذفش را از بخش «یادآوری‌ها» انجام دهید تا هر دو با هم درست بمانند."
        case .invalid(let fields): return "این موارد را پر کنید: " + fields.joined(separator: "، ")
        case .noAmount: return "مبلغ پرداخت را وارد کنید."
        case .commissionIncome: return "این درآمد از پرداخت کمیسیون آمده و از همان ردیف در دفتر حساب ویرایش یا حذف می‌شود."
        case .message(let m): return m
        }
    }

    /// so `error.localizedDescription` shows the Persian text instead of «LedgerError error 2»
    public var errorDescription: String? { message }
}

public enum LedgerOps {

    // MARK: JSON helpers

    static func date(_ d: JalaliDate) -> JSONValue {
        .object(["jy": .int(Int64(d.jy)), "jm": .int(Int64(d.jm)), "jd": .int(Int64(d.jd))])
    }

    static func array(_ st: [String: JSONValue], _ key: String) -> [JSONValue] { st[key]?.arrayValue ?? [] }

    /// web addCategoryIfNew (trimmed, compared trimmed)
    static func addCategoryIfNew(_ st: inout [String: JSONValue], list key: String, _ cat: String) {
        let c = cat.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty else { return }
        var list = array(st, key)
        if !list.contains(where: { ($0.stringValue ?? "").trimmingCharacters(in: .whitespaces) == c }) {
            list.append(.string(c))
            st[key] = .array(list)
        }
        // a name the owner removed and now uses again is a real category again (suggestions may offer it)
        if key.hasSuffix("Categories") {
            let rk = String(key.dropLast("Categories".count)) + "CategoryRedirects"
            if var red = st[rk]?.objectValue, red[c] != nil { red.removeValue(forKey: c); st[rk] = .object(red) }
        }
    }

    /// web addSubcategoryIfNew / addIncomeSubcategoryIfNew
    static func addSubcategoryIfNew(_ st: inout [String: JSONValue], map key: String, category: String, _ sub: String) {
        let s = sub.trimmingCharacters(in: .whitespaces)
        guard !category.isEmpty, !s.isEmpty else { return }
        var map = st[key]?.objectValue ?? [:]
        var list = map[category]?.arrayValue ?? []
        if !list.contains(where: { ($0.stringValue ?? "").trimmingCharacters(in: .whitespaces) == s }) {
            list.append(.string(s))
            map[category] = .array(list)
            st[key] = .object(map)
        }
    }

    // MARK: add / edit

    /// New ledger row (expense or tankhah) — web form submit, new-row branch.
    public static func addExpense(_ state: [String: JSONValue], _ input: ExpenseInput, ids: IdSource = .system)
        throws -> (state: [String: JSONValue], id: String) {
        let missing = input.missingFields
        guard missing.isEmpty else { throw LedgerError.invalid(missing) }
        var st = state
        var input = input
        if input.isReward { input = rewardShape(input) }
        if !input.isTankhah && !input.isReward { learn(&st, input) }
        if input.isReward { addCategoryIfNew(&st, list: "ledgerCategories", ExpenseInput.rewardCategory) }
        let now = ids.nowMs()
        let id = ids.make("e", now)
        var row: [String: JSONValue] = [
            "id": .string(id), "accountId": .string(input.accountId),
            "desc": .string(input.desc), "toman": .int(Int64(input.toman)), "date": date(input.date),
            "ts": .int(Int64(now)), "type": .string(input.isTankhah ? "tankhah" : "expense")
        ]
        let cat = input.category.trimmingCharacters(in: .whitespaces)
        if !cat.isEmpty { row["category"] = .string(input.category) }
        if !input.isTankhah && !input.subcategory.isEmpty { row["subcategory"] = .string(input.subcategory) }
        if input.isTankhah, let p = input.partyId, !p.isEmpty { row["partyId"] = .string(p) }
        if input.isReward { row["reward"] = .bool(true) }
        if input.isMulti { MultiItem.apply(&row, input.items) }
        applyPayMethod(&row, &st, input)
        var rows = array(st, "expenses")
        rows.append(.object(row))
        st["expenses"] = .array(rows)
        return (st, id)
    }

    /// Edit — web form submit, edit branch. Commission rows keep settlement and income in sync, and an amount
    /// change recomputes the balance of that payment and every later one (D16).
    public static func editExpense(_ state: [String: JSONValue], id: String, _ input: ExpenseInput) throws -> [String: JSONValue] {
        var st = state
        var rows = array(st, "expenses")
        guard let i = rows.firstIndex(where: { $0["id"]?.idString == id }), var row = rows[i].objectValue else {
            throw LedgerError.notFound
        }
        if let kind = linkedKind(rows[i]) { throw LedgerError.linkedRow(kind) }
        let isCommission = row["commissionSettlementId"]?.idString != nil
        // a commission payment row: only amount and date are editable (its text is generated)
        var input = input
        if isCommission {
            // every field can be edited; empty ones keep what the row had
            if input.desc.trimmingCharacters(in: .whitespaces).isEmpty { input.desc = row["desc"]?.stringValue ?? "" }
            if input.category.trimmingCharacters(in: .whitespaces).isEmpty { input.category = row["category"]?.stringValue ?? "کمیسیون" }
            if input.subcategory.trimmingCharacters(in: .whitespaces).isEmpty { input.subcategory = row["subcategory"]?.stringValue ?? "تسویه" }
            input.isTankhah = false
            input.isReward = false
            input.items = []
        }
        if input.isReward { input = rewardShape(input); input.isTankhah = false }
        let missing = input.missingFields
        guard missing.isEmpty else { throw LedgerError.invalid(missing) }
        if !input.isTankhah && !input.isReward { learn(&st, input) }
        if input.isReward { addCategoryIfNew(&st, list: "ledgerCategories", ExpenseInput.rewardCategory) }

        let oldToman = ImportAnalyzer.toman(rows[i])
        row["desc"] = .string(input.desc)
        row["toman"] = .int(Int64(input.toman))
        row["date"] = date(input.date)
        row["type"] = .string(input.isTankhah ? "tankhah" : "expense")
        let cat = input.category.trimmingCharacters(in: .whitespaces)
        if cat.isEmpty { row.removeValue(forKey: "category") } else { row["category"] = .string(input.category) }
        if !input.isTankhah && !input.subcategory.isEmpty { row["subcategory"] = .string(input.subcategory) } else { row.removeValue(forKey: "subcategory") }
        if input.isTankhah, let p = input.partyId, !p.isEmpty { row["partyId"] = .string(p) } else { row.removeValue(forKey: "partyId") }
        if input.isReward { row["reward"] = .bool(true) } else { row.removeValue(forKey: "reward") }
        // web: an invoice edited through the single fields becomes a single row; edited as multi it keeps its items
        if input.isMulti { row.removeValue(forKey: "partyId"); MultiItem.apply(&row, input.items) } else { row.removeValue(forKey: "items") }
        if !(isCommission && input.keepPayMethod) { applyPayMethod(&row, &st, input) }
        rows[i] = .object(row)
        st["expenses"] = .array(rows)

        guard isCommission, let sid = row["commissionSettlementId"]?.idString,
              let accId = row["accountId"]?.idString else { return st }

        // settlement + income sync (web)
        var accounts = array(st, "accounts")
        if let ai = accounts.firstIndex(where: { $0["id"]?.idString == accId }), var acc = accounts[ai].objectValue {
            var sets = acc["commissionSettlements"]?.arrayValue ?? []
            if let si = sets.firstIndex(where: { $0["id"]?.idString == sid }), var s = sets[si].objectValue {
                s["toman"] = .int(Int64(input.toman)); s["date"] = date(input.date)
                sets[si] = .object(s)
                acc["commissionSettlements"] = .array(sets)
                accounts[ai] = .object(acc)
                st["accounts"] = .array(accounts)
            }
        }
        var incomes = array(st, "incomes")
        for j in incomes.indices where incomes[j]["commissionSettlementId"]?.idString == sid {
            if var inc = incomes[j].objectValue {
                inc["toman"] = .int(Int64(input.toman)); inc["date"] = date(input.date)
                incomes[j] = .object(inc)
            }
        }
        st["incomes"] = .array(incomes)

        if oldToman != input.toman { st = recomputeBalances(st, accountId: accId, editedRowId: id, oldState: state, newToman: input.toman, newDate: input.date) }
        return st
    }

    /// D16: recompute with the engine, then write the balance fields and the row texts back to JSON.
    static func recomputeBalances(_ st: [String: JSONValue], accountId: String, editedRowId: String,
                                  oldState: [String: JSONValue], newToman: Int, newDate: JalaliDate) -> [String: JSONValue] {
        var st = st
        guard let accBefore = array(oldState, "accounts").first(where: { $0["id"]?.idString == accountId }) else { return st }
        var L = ImportAnalyzer.ledger(account: accBefore, expenses: array(oldState, "expenses"))
        L.edit(key: editedRowId, toman: newToman, date: newDate)
        let byKey = Dictionary(L.settlements.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let descByRow = Dictionary(L.rows.map { ($0.key, $0.desc) }, uniquingKeysWith: { a, _ in a })

        var accounts = array(st, "accounts")
        if let ai = accounts.firstIndex(where: { $0["id"]?.idString == accountId }), var acc = accounts[ai].objectValue {
            var sets = acc["commissionSettlements"]?.arrayValue ?? []
            for k in sets.indices {
                guard var s = sets[k].objectValue, let sid = s["id"]?.idString, let n = byKey[sid], let ba = n.balanceAfter else { continue }
                let changed = s["remainingForStage"]?.intValue != n.remainingForStage || s["isFull"]?.boolValue != n.isFull
                    || s["balanceAfter"]?.intValue != ba
                if changed {
                    s["remainingForStage"] = .int(Int64(n.remainingForStage))
                    s["isFull"] = .bool(n.isFull)
                    s["balanceAfter"] = .int(Int64(ba))
                    sets[k] = .object(s)
                }
            }
            acc["commissionSettlements"] = .array(sets)
            accounts[ai] = .object(acc)
            st["accounts"] = .array(accounts)
        }
        var rows = array(st, "expenses")
        for k in rows.indices {
            guard rows[k]["accountId"]?.idString == accountId, rows[k]["commissionSettlementId"]?.idString != nil,
                  let rid = rows[k]["id"]?.idString, let d = descByRow[rid], var o = rows[k].objectValue else { continue }
            if o["desc"]?.stringValue != d { o["desc"] = .string(d); rows[k] = .object(o) }
        }
        st["expenses"] = .array(rows)
        return st
    }

    // MARK: delete

    /// Web list delete: removes the row; a commission row also removes its settlement and the linked income.
    /// Undo = keep the previous state and save it again (exact restore).
    public static func deleteExpense(_ state: [String: JSONValue], id: String) throws -> [String: JSONValue] {
        var st = state
        var rows = array(st, "expenses")
        guard let i = rows.firstIndex(where: { $0["id"]?.idString == id }) else { throw LedgerError.notFound }
        if let kind = linkedKind(rows[i]) { throw LedgerError.linkedRow(kind) }
        let item = rows[i]
        rows = rows.filter { $0["id"]?.idString != id }
        st["expenses"] = .array(rows)
        if let sid = item["commissionSettlementId"]?.idString {
            let accId = item["accountId"]?.idString
            st["accounts"] = .array(array(st, "accounts").map { a in
                guard a["id"]?.idString == accId, var o = a.objectValue else { return a }
                o["commissionSettlements"] = .array((o["commissionSettlements"]?.arrayValue ?? []).filter { $0["id"]?.idString != sid })
                return .object(o)
            })
            st["incomes"] = .array(array(st, "incomes").filter { $0["commissionSettlementId"]?.idString != sid })
        }
        return st
    }

    /// a reward row: category «پاداش», a description even when none is typed, one item, never a check / nasiyeh row
    static func rewardShape(_ i: ExpenseInput) -> ExpenseInput {
        var i = i
        i.isTankhah = false
        i.items = []
        i.category = ExpenseInput.rewardCategory
        if i.desc.trimmingCharacters(in: .whitespaces).isEmpty { i.desc = "پاداش کارفرما" }
        return i
    }

    // MARK: commission payment

    /// Web commSettleBtn with the approved rules (coverage by entry order, running balance).
    public static func settleCommission(_ state: [String: JSONValue], accountId: String, amount: Int, date: JalaliDate,
                                        upTo: String? = nil, payMethod: PayMethod? = nil, cardId: String? = nil,
                                        ids: IdSource = .system) throws -> (state: [String: JSONValue], settlementId: String) {
        guard amount > 0 else { throw LedgerError.noAmount }
        var st = state
        var accounts = array(st, "accounts")
        guard let ai = accounts.firstIndex(where: { $0["id"]?.idString == accountId }), var acc = accounts[ai].objectValue else {
            throw LedgerError.notFound
        }
        let now = ids.nowMs()
        let settleId = ids.make("s", now).dropLast(1).description      // web: 4 random chars for settlements
        let expenseId = ids.make("e", now)

        var L = ImportAnalyzer.ledger(account: accounts[ai], expenses: array(st, "expenses"))
        L.visibleNumbers = true
        let s = L.settle(key: settleId, amount: amount, date: date, ts: now, upTo: upTo)
        let desc = L.rows.last?.desc ?? ""

        var sets = acc["commissionSettlements"]?.arrayValue ?? []
        sets.append(.object([
            "id": .string(settleId), "toman": .int(Int64(amount)), "date": self.date(date), "ts": .int(Int64(now)),
            "expenseId": .string(expenseId), "calculatedAmount": .int(Int64(s.calculatedAmount)),
            "remainingForStage": .int(Int64(s.remainingForStage)), "isFull": .bool(s.isFull),
            "balanceAfter": .int(Int64(s.balanceAfter ?? 0))
        ].merging(s.covered.map { ["coveredExpenseIds": .array($0.map { .string($0) })] } ?? [:]) { a, _ in a }))
        acc["commissionSettlements"] = .array(sets)
        accounts[ai] = .object(acc)
        st["accounts"] = .array(accounts)

        addCategoryIfNew(&st, list: "ledgerCategories", "کمیسیون")
        var rows = array(st, "expenses")
        var crow: [String: JSONValue] = [
            "id": .string(expenseId), "accountId": .string(accountId), "type": .string("expense"),
            "desc": .string(desc), "category": .string("کمیسیون"), "toman": .int(Int64(amount)),
            "date": self.date(date), "ts": .int(Int64(now)), "commissionSettlementId": .string(settleId)
        ]
        if let m = payMethod {
            crow["payMethod"] = .string(m.rawValue)
            if m.usesCard, let c = cardId, !c.isEmpty { crow["cardId"] = .string(c) }
        }
        rows.append(.object(crow))
        st["expenses"] = .array(rows)

        // income (web addIncomeFromCommissionSettlement)
        let name = acc["name"]?.stringValue ?? ""
        // in the personal incomes a commission is «مدیریت پیمان ساختمان» (the ledger row keeps «کمیسیون»)
        addCategoryIfNew(&st, list: "incomeCategories", commissionIncomeCategory)
        addSubcategoryIfNew(&st, map: "incomeSubcategories", category: commissionIncomeCategory, name)
        var incomes = array(st, "incomes")
        incomes.append(.object([
            "id": .string(ids.make("i", now)), "desc": .string("دریافت کمیسیون از " + name), "toman": .int(Int64(amount)),
            "date": self.date(date), "ts": .int(Int64(now)), "category": .string(commissionIncomeCategory), "subcategory": .string(name),
            "accountId": .string("personal"), "accountName": .string(name), "source": .string("commission"),
            "commissionSettlementId": .string(settleId)
        ]))
        st["incomes"] = .array(incomes)
        return (st, settleId)
    }

    /// The rows still waiting for commission in one ledger, numbered like the ledger list, with the running commission.
    public static func openCommissionRows(_ state: [String: JSONValue], accountId: String) -> [OpenRow] {
        guard let acc = array(state, "accounts").first(where: { $0["id"]?.idString == accountId }) else { return [] }
        var L = ImportAnalyzer.ledger(account: acc, expenses: array(state, "expenses"))
        L.visibleNumbers = true
        return L.openRows()
    }

    /// category of the personal income a commission payment creates (the user's choice for a construction contractor)
    public static let commissionIncomeCategory = "مدیریت پیمان ساختمان"

    /// earlier commission incomes (category «کمیسیون») move to «مدیریت پیمان ساختمان»; only incomes linked to a
    /// commission payment, nothing in the ledgers. Returns nil when nothing needs changing.
    public static func migrateCommissionIncomes(_ state: [String: JSONValue]) -> [String: JSONValue]? {
        var st = state
        var changed = false
        var incomes = array(st, "incomes")
        for i in incomes.indices {
            guard var o = incomes[i].objectValue, o["commissionSettlementId"]?.idString != nil,
                  o["category"]?.stringValue == "کمیسیون" else { continue }
            o["category"] = .string(commissionIncomeCategory)
            incomes[i] = .object(o)
            changed = true
            let sub = o["subcategory"]?.stringValue ?? ""
            addCategoryIfNew(&st, list: "incomeCategories", commissionIncomeCategory)
            if !sub.isEmpty { addSubcategoryIfNew(&st, map: "incomeSubcategories", category: commissionIncomeCategory, sub) }
        }
        guard changed else { return nil }
        st["incomes"] = .array(incomes)
        return st
    }

    // MARK: edit lock (web withEditUnlock)

    /// Locked when a password is set, the session is not unlocked, and the row's own date is 8+ days ago.
    public static func isEditLocked(rowDate: JalaliDate, today: JalaliDate, password: String?, sessionUnlocked: Bool) -> Bool {
        guard let p = password, !p.isEmpty, !sessionUnlocked else { return false }
        let diff = Jalali.j2d(today.jy, today.jm, today.jd) - Jalali.j2d(rowDate.jy, rowDate.jm, rowDate.jd)
        return diff >= 8
    }

    /// Unlock lasts 15 minutes (web).
    public static let unlockSeconds: TimeInterval = 15 * 60

    // MARK: private

    static func linkedKind(_ row: JSONValue) -> String? {
        guard let kind = row["linked"]?["kind"]?.stringValue else { return nil }
        switch kind {
        case "check": return "چک"
        case "debt": return "بدهی/نسیه"
        default: return "بخش دیگری"
        }
    }

    static func learn(_ st: inout [String: JSONValue], _ input: ExpenseInput) {
        if input.isMulti {
            for it in input.items {
                let c = it.category.trimmingCharacters(in: .whitespaces), s = it.subcategory.trimmingCharacters(in: .whitespaces)
                let d = it.desc.trimmingCharacters(in: .whitespaces).isEmpty ? input.desc : it.desc
                addCategoryIfNew(&st, list: "ledgerCategories", c)
                Learning.learnCategory(&st, .ledger, desc: d, category: c)
                if !c.isEmpty && !s.isEmpty {
                    addSubcategoryIfNew(&st, map: "ledgerSubcategories", category: c, s)
                    Learning.learnSubcategory(&st, .ledger, category: c, desc: d, sub: s)
                }
            }
            return
        }
        addCategoryIfNew(&st, list: "ledgerCategories", input.category)
        Learning.learnCategory(&st, .ledger, desc: input.desc, category: input.category)
        if !input.category.isEmpty && !input.subcategory.isEmpty {
            addSubcategoryIfNew(&st, map: "ledgerSubcategories", category: input.category, input.subcategory)
            Learning.learnSubcategory(&st, .ledger, category: input.category, desc: input.desc, sub: input.subcategory)
        }
    }

    /// web applyPayMethodToExpense (methods available in this version)
    static func applyPayMethod(_ row: inout [String: JSONValue], _ st: inout [String: JSONValue], _ input: ExpenseInput) {
        row["payMethod"] = .string(input.payMethod.rawValue)
        let prevCheck = row["checkId"], prevChecks = row["checkIds"]
        for k in ["cardId", "bankName", "branchName", "checkId", "checkIds"] { row.removeValue(forKey: k) }
        if input.isTankhah && input.payMethod == .check {
            if !input.checkIds.isEmpty {
                row["checkId"] = .string(input.checkIds[0])
                row["checkIds"] = .array(input.checkIds.map { .string($0) })
            } else {
                // editing a تنخواه that is already paid by check keeps its link
                if let p = prevCheck { row["checkId"] = p }
                if let p = prevChecks { row["checkIds"] = p }
            }
        }
        if input.payMethod.usesCard, let c = input.cardId, !c.isEmpty {
            row["cardId"] = .string(c)
            if input.payMethod == .hamrahbank {
                var m = st["lastCardByAccount"]?.objectValue ?? [:]
                m[input.accountId] = .string(c)
                st["lastCardByAccount"] = .object(m)
            }
        }
    }
}

// MARK: - row range calculator (ledger card «جمع ردیف‌ها»)

/// Sum of a ledger between two row numbers (the numbers shown in the ledger list: date, entry time, entry order;
/// تنخواه rows are numbered too). Only adds up what is there — no commission is calculated.
public struct RowRangeSum: Equatable, Sendable {
    public var from: Int
    public var to: Int
    public var rowCount: Int
    /// ordinary expense rows (and invoices), without rewards, commission payments and تنخواه
    public var expenses: Int
    public var expenseCount: Int
    public var rewards: Int
    public var rewardCount: Int
    public var commissionPaid: Int
    public var commissionCount: Int
    public var tankhah: Int
    public var tankhahCount: Int
    public var firstDesc: String
    public var lastDesc: String
}

extension LedgerOps {
    /// number of rows of a ledger (the last row number)
    public static func rowCount(_ state: [String: JSONValue], accountId: String) -> Int {
        array(state, "expenses").filter { $0["accountId"]?.idString == accountId }.count
    }

    public static func rangeSum(_ state: [String: JSONValue], accountId: String, from: Int, to: Int) -> RowRangeSum {
        let mine = array(state, "expenses").filter { $0["accountId"]?.idString == accountId }
        let sorted = mine.enumerated().sorted { a, b in
            let da = ImportAnalyzer.date(a.element["date"]), db = ImportAnalyzer.date(b.element["date"])
            if da != db { return da < db }
            let ta = a.element["ts"]?.intValue ?? 0, tb = b.element["ts"]?.intValue ?? 0
            if ta != tb { return ta < tb }
            return a.offset < b.offset
        }.map(\.element)
        let lo = max(1, min(from, to)), hi = min(sorted.count, max(from, to))
        var r = RowRangeSum(from: lo, to: hi, rowCount: 0, expenses: 0, expenseCount: 0, rewards: 0, rewardCount: 0,
                            commissionPaid: 0, commissionCount: 0, tankhah: 0, tankhahCount: 0, firstDesc: "", lastDesc: "")
        guard lo <= hi else { return r }
        let slice = sorted[(lo - 1)...(hi - 1)]
        for e in slice {
            let t = ImportAnalyzer.toman(e)
            if e["type"]?.stringValue == "tankhah" { r.tankhah += t; r.tankhahCount += 1 }
            else if e["commissionSettlementId"]?.idString != nil || ImportAnalyzer.isManualCommission(e) { r.commissionPaid += t; r.commissionCount += 1 }
            else if e["reward"]?.isTruthy ?? false { r.rewards += t; r.rewardCount += 1 }
            else { r.expenses += t; r.expenseCount += 1 }
        }
        r.rowCount = slice.count
        func d(_ e: JSONValue?) -> String {
            let s = (e?["desc"]?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
            return s.isEmpty ? (e?["type"]?.stringValue == "tankhah" ? "تنخواه" : "—") : s
        }
        r.firstDesc = d(slice.first); r.lastDesc = d(slice.last)
        return r
    }
}

extension LedgerOps {
    /// The ledger card's calculator on rows picked one by one (the transactions card's «انتخاب»): the same
    /// classification as `rangeSum` (expenses, rewards, commission payments and تنخواه apart), on any set of rows.
    /// from / to are the smallest and largest row numbers picked. Read-only.
    public static func pickedSum(_ state: [String: JSONValue], accountId: String, rowIds: Set<String>) -> RowRangeSum {
        let mine = array(state, "expenses").filter { $0["accountId"]?.idString == accountId }
        let sorted = mine.enumerated().sorted { a, b in
            let da = ImportAnalyzer.date(a.element["date"]), db = ImportAnalyzer.date(b.element["date"])
            if da != db { return da < db }
            let ta = a.element["ts"]?.intValue ?? 0, tb = b.element["ts"]?.intValue ?? 0
            if ta != tb { return ta < tb }
            return a.offset < b.offset
        }.map(\.element)
        var r = RowRangeSum(from: 0, to: 0, rowCount: 0, expenses: 0, expenseCount: 0, rewards: 0, rewardCount: 0,
                            commissionPaid: 0, commissionCount: 0, tankhah: 0, tankhahCount: 0, firstDesc: "", lastDesc: "")
        var picked: [(Int, JSONValue)] = []
        for (i, e) in sorted.enumerated() where e["id"]?.idString.map(rowIds.contains) == true { picked.append((i + 1, e)) }
        guard let first = picked.first, let last = picked.last else { return r }
        for (_, e) in picked {
            let t = ImportAnalyzer.toman(e)
            if e["type"]?.stringValue == "tankhah" { r.tankhah += t; r.tankhahCount += 1 }
            else if e["commissionSettlementId"]?.idString != nil || ImportAnalyzer.isManualCommission(e) { r.commissionPaid += t; r.commissionCount += 1 }
            else if e["reward"]?.isTruthy ?? false { r.rewards += t; r.rewardCount += 1 }
            else { r.expenses += t; r.expenseCount += 1 }
        }
        r.from = first.0; r.to = last.0; r.rowCount = picked.count
        func d(_ e: JSONValue) -> String {
            let s = (e["desc"]?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
            return s.isEmpty ? (e["type"]?.stringValue == "tankhah" ? "تنخواه" : "—") : s
        }
        r.firstDesc = d(first.1); r.lastDesc = d(last.1)
        return r
    }

    /// commission at a chosen percent on an amount — the calculator's preview, with the app's own rounding
    /// (the same `Money.jsRound` as the commission of a ledger). Nothing is saved.
    public static func calculatorCommission(base: Int, percent: Double) -> Int {
        guard base > 0, percent > 0 else { return 0 }
        return Money.jsRound(Double(base) * percent / 100)
    }
}

extension LedgerOps {
    /// Several rows deleted in one change (one save, one undo): each one exactly as `deleteExpense` deletes it.
    public static func deleteExpenses(_ state: [String: JSONValue], ids: [String]) throws -> [String: JSONValue] {
        var s = state
        for id in ids { s = try deleteExpense(s, id: id) }
        return s
    }
}
