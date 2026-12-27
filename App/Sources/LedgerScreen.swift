import SwiftUI
import UIKit
import Charts
import UniformTypeIdentifiers
import HesabCore

struct LedgerRowLine: View {
    let row: LedgerRowVM
    let color: Color?
    var subtitle: String? = nil
    /// the transactions card: category / subcategory as coloured tags, pay method with its icon
    var detailed = false
    @Environment(\.theme) private var t

    var body: some View {
        if detailed { detailedBody } else { compactBody }
    }

    private var dot: Color {
        if row.isPre { return t.soft }
        switch row.kind {
        // a commission row looks the same whether the app made it (payment) or it was entered by hand:
        // the colour of the «کمیسیون» category, purple when it has none
        case .commission: return color ?? .purple
        case .tankhah: return t.success
        case .reward: return t.reward
        case .expense: return color ?? (row.category.trimmingCharacters(in: .whitespaces) == "کمیسیون" ? .purple : t.accent)
        }
    }
    private var amountColor: Color {
        row.isPre ? t.soft : (row.kind == .tankhah ? t.success : (row.kind == .reward ? t.reward : t.ink))
    }

    private var detailedBody: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(dot).frame(width: 10, height: 10).padding(.top, 5)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.desc.isEmpty ? "—" : row.desc).font(AppFont.medium(14)).foregroundStyle(t.ink).lineLimit(1)
                HStack(spacing: 5) {
                    if row.isPre {
                        CategoryTag(text: "ردیف صفر · جزو جمع نیست", color: t.soft)
                        if !row.category.isEmpty { CategoryTag(text: row.category, color: t.soft, light: true) }
                    } else if row.kind == .tankhah {
                        CategoryTag(text: "تنخواه", color: t.success)
                    } else if row.kind == .reward {
                        CategoryTag(text: "پاداش", color: t.reward)
                        CategoryTag(text: "بدون کمیسیون", color: t.reward, light: true)
                    } else {
                        if !row.category.isEmpty { CategoryTag(text: row.category, color: dot) }
                        if !row.subcategory.isEmpty { CategoryTag(text: row.subcategory, color: dot, light: true) }
                    }
                    if row.itemCount > 1 { InvoiceTag(count: row.itemCount) }
                }
                .lineLimit(1)
                HStack(spacing: 6) {
                    Text("#" + row.numberText).monospacedDigit()
                    Text(row.date)
                    PayGlyph(method: row.payMethod)
                    if row.isLinked { Image(systemName: "link").font(.system(size: 10)) }
                }
                .font(AppFont.caption).foregroundStyle(t.soft).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Money.persianDigits(Money.format(row.toman)))
                .font(AppFont.bold(14))
                .foregroundStyle(amountColor)
                .padding(.top, 1)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private var compactBody: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(dot)
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.desc.isEmpty ? "—" : row.desc).font(AppFont.medium(14)).foregroundStyle(t.ink).lineLimit(1)
                HStack(spacing: 6) {
                    if let s = subtitle, !s.isEmpty { Text(s) }
                    if row.itemCount > 1 { InvoiceTag(count: row.itemCount) }
                    if !row.category.isEmpty { Text(row.category) }
                    Text(row.date)
                    if let p = payTitle(row.payMethod) { Text("· " + p) }
                    if row.kind == .tankhah { Text("تنخواه").foregroundStyle(t.success) }
                    if row.kind == .reward { Text("پاداش · بدون کمیسیون").foregroundStyle(t.reward) }
                    if row.isPre { Text("ردیف " + row.numberText + " · جزو جمع نیست") }
                    if row.isLinked { Image(systemName: "link") }
                }
                .font(AppFont.caption)
                .foregroundStyle(t.soft)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Money.persianDigits(Money.format(row.toman)))
                .font(AppFont.bold(14))
                .foregroundStyle(amountColor)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}


// MARK: - ledger

enum LedgerSheet: Identifiable {
    case new, edit(LedgerRowVM), settle, duplicate(LedgerRowVM)
    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let r): return "edit-" + r.rowId
        case .duplicate(let r): return "dup-" + r.rowId
        case .settle: return "settle"
        }
    }
}

struct LedgerHomeView: View {
    @ObservedObject var model: AppModel
    @Binding var sheet: LedgerSheet?
    @Environment(\.theme) private var t
    @State private var selected: String?
    @State private var pendingLocked: (() -> Void)?
    @State private var budgetAccount: String?
    @State private var showManage = false
    @State private var showPartyReport = false
    @State private var showIncome = false
    @State private var incomeSheet: PersonalSheet?
    @State private var editingCards = false
    @State private var showPassword = false
    @State private var password = ""
    // «انتخاب» in the transactions card: picked rows (ids, in the order picked), the calculator on them, bulk delete
    @State private var picked: [String] = []
    @State private var showCalc = false
    @State private var confirmBulkDelete = false
    @State private var pendingDeleteIds: [String] = []
    @State private var deleteCountdown: Int?
    @State private var deleteTask: Task<Void, Never>?

    private var accountId: String? { model.activeAccountId }

    var body: some View {
        let account = model.accounts.first { $0.id == accountId }
        PageScrollView(tab: .ledger) {
            VStack(alignment: .leading, spacing: 16) {   // not Lazy: a lazy stack kept the old height after a page switch
                HStack(alignment: .top) {
                    ScreenHeader(title: "دفتر حساب", subtitle: account?.name ?? "")
                    // ledger management opens from the «+» next to the ledger names (one button per job)
                    if account != nil && !showIncome { DeckEditButton(editing: $editingCards).padding(.top, 8) }
                }

                HScroll {
                    HStack(spacing: 8) {
                        ForEach(model.accounts) { a in
                            let on = a.id == accountId
                            Button {
                                Haptics.tap()
                                model.selectAccount(a.id)
                            } label: {
                                Text(a.name)
                                    .font(AppFont.bold(14))
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .foregroundStyle(on ? t.onAccent : t.ink)
                                    .background(on ? t.accent : t.card.opacity(0.7), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Button {
                            Haptics.tap()
                            showManage = true
                        } label: {
                            Image(systemName: "plus")
                                .font(AppFont.bold(14))
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .foregroundStyle(t.accent)
                                .background(t.card.opacity(0.7), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if account != nil {
                    Segmented(selection: $showIncome.animation(.snappy), [(false, "هزینه و تنخواه"), (true, "درآمد این دفتر")])
                }

                if let a = account, showIncome {
                    ledgerIncome(a)
                }

                if let a = account, !showIncome {
                    CardDeck(page: "ledger", editing: $editingCards, cards: ledgerCards(a))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .background(AppBackground())
        .scrollsToTopOnDockTap(.ledger)
        .pageSwipe(.ledger, $showIncome, [false, true], enabled: account != nil)
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if !picked.isEmpty && deleteCountdown == nil, let a = account, !showIncome { selectionBar(a) }
                UndoBanner(model: model)
            }
            .padding(.bottom, AppShell.dockClearance)
            .animation(.snappy, value: picked.isEmpty)
        }
        .overlay { if let n = deleteCountdown { deleteCountdownView(n) } }
        .alert("حذف " + Money.persianDigits(pendingDeleteIds.count) + " ردیف؟", isPresented: $confirmBulkDelete) {
            Button("حذف", role: .destructive) { startDeleteCountdown() }
            Button("انصراف", role: .cancel) { pendingDeleteIds = [] }
        } message: {
            Text(bulkDeleteMessage)
        }
        .sheet(isPresented: $showCalc) {
            Themed {
                NavigationStack {
                    ScrollView {
                        if let a = account {
                            PickedCalculatorView(model: model, accountId: a.id, picked: picked, accountPercent: a.percent)
                                .padding(16)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .background(AppBackground())
                    .navigationTitle("ماشین حساب")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        // a plain toolbar button: iOS draws the one glass circle itself (a custom round button inside
                        // it was drawn as a circle in a circle)
                        ToolbarItem(placement: .confirmationAction) {
                            Button { showCalc = false } label: { Image(systemName: "checkmark") }
                                .accessibilityLabel("بستن")
                                .accessibilityIdentifier("calc.close")
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .onChange(of: accountId) { _, _ in clearPicked() }
        .onChange(of: model.stateVersion) { _, _ in
            // rows deleted elsewhere (or by undo) leave the selection
            guard !picked.isEmpty, let id = accountId else { return }
            let alive = Set(model.rows(accountId: id).map(\.rowId))
            if picked.contains(where: { !alive.contains($0) }) { picked.removeAll { !alive.contains($0) } }
        }
        .onDisappear { cancelDeleteCountdown(); clearPicked() }
        .sheet(item: Binding(get: { budgetAccount.map { IdBox(id: $0) } }, set: { budgetAccount = $0?.id })) { b in
            NavigationStack {
                BudgetEditor(title: "بودجه‌ی دفتر", current: model.budget(accountId: b.id)) { _ = model.setAccountBudget(b.id, $0) }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showManage) {
            Themed {
                NavigationStack {
                    AccountManageView(model: model, accountId: accountId) { id in model.selectAccount(id) }
                }
            }
        }
        .sheet(isPresented: $showPartyReport) {
            Themed { NavigationStack { if let id = accountId { TankhahPartyReportView(model: model, accountId: id) } } }
        }
        .sheet(item: $incomeSheet) { s in
            Themed {
                NavigationStack {
                    switch s {
                    case .editIncome(let r): IncomeFormView(model: model, editing: r)
                    default: IncomeFormView(model: model, editing: nil, presetLink: accountId)
                    }
                }
            }
        }
        .onChange(of: model.accounts.map(\.id)) { _, ids in
            _ = ids
        }
        .sheet(item: $sheet) { s in
            Themed {
                NavigationStack {
                    if let id = accountId {
                        switch s {
                        case .new: ExpenseFormView(model: model, accountId: id, editing: nil)
                        case .edit(let r): ExpenseFormView(model: model, accountId: id, editing: r)
                        case .duplicate(let r): ExpenseFormView(model: model, accountId: id, editing: nil, template: r)
                        case .settle: SettleView(model: model, accountId: id)
                        }
                    }
                }
            }
        }
        .alert("این رکورد قدیمیه", isPresented: $showPassword) {
            SecureField("رمز", text: $password)
            Button("تأیید") {
                if model.unlock(password: password) {
                    let action = pendingLocked
                    pendingLocked = nil
                    action?()
                } else {
                    model.errorMessage = "رمز اشتباهه"
                }
                password = ""
            }
            Button("انصراف", role: .cancel) { pendingLocked = nil; password = "" }
        } message: {
            Text("این رکورد مربوط به بیش از ۸ روز پیشه. برای ویرایش یا حذفش، رمز رو وارد کن.")
        }
    }

    @ViewBuilder
    private func ledgerIncome(_ a: AccountImportSummary) -> some View {
        let rows = model.ledgerIncomeRows(a.id)
        let total = rows.reduce(0) { $0 + $1.toman }
        VStack(alignment: .leading, spacing: 10) {
            Text("جمع درآمدهای این دفتر").font(AppFont.regular(13)).foregroundStyle(t.soft)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                FxNumber(total) { Money.persianDigits(Money.format($0)) }.font(AppFont.heavy(30))
                    .foregroundStyle(t.success).contentTransition(.numericText())
                Text("تومان").font(AppFont.regular(13)).foregroundStyle(t.soft)
            }
            Button {
                incomeSheet = .newIncome
            } label: {
                Label("ثبت درآمد برای این دفتر", systemImage: "plus")
                    .font(AppFont.bold(15)).frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
        }
        .glassCard()
        if rows.isEmpty {
            VStack(spacing: 4) {
                Text("هنوز درآمدی برای این حساب ثبت نشده").font(AppFont.regular(14))
                Text("اولین درآمدِ این حساب رو با دکمه‌ی بالا ثبت کن").font(AppFont.caption)
            }
            .foregroundStyle(t.soft).frame(maxWidth: .infinity).padding(30)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(rows) { r in
                    SimpleRowLine(row: r, income: true, color: model.categoryColor(r.category))
                        .contentShape(Rectangle())
                        .onTapGesture { openIncome(r) }
                        .contextMenu {
                            Button { openIncome(r) } label: { Label("ویرایش", systemImage: "pencil") }
                            Button(role: .destructive) {
                                if r.isCommission { model.errorMessage = LedgerError.commissionIncome.message }
                                else if model.deleteIncome(r.rowId) { Haptics.warning() }
                            } label: { Label("حذف", systemImage: "trash") }
                        }
                    if r.id != rows.last?.id { Divider().opacity(0.5) }
                }
            }
            .glassCard()
        }
    }

    private func openIncome(_ r: SimpleRowVM) {
        if r.isCommission { model.errorMessage = LedgerError.commissionIncome.message; return }
        incomeSheet = .editIncome(r)
    }

    /// the expense side of a ledger as movable / removable cards
    private func ledgerCards(_ a: AccountImportSummary) -> [DeckCard] {
        var cards: [DeckCard] = []
        cards.append(DeckCard("hero", "جمع هزینه‌ها و ثبت", "sum") {
            // commission rows of this ledger (the automatic payments, and any row filed under «کمیسیون»)
            let commission = model.rows(accountId: a.id)
                .filter { $0.kind == .commission || ($0.kind == .expense && $0.category.trimmingCharacters(in: .whitespaces) == "کمیسیون") }
                .reduce(0) { $0 + $1.toman }
            LedgerHero(account: a, budget: model.budget(accountId: a.id), commission: commission,
                       tankhah: AccountOps.tankhahRemaining(model.state, accountId: a.id),
                       onBudget: { budgetAccount = a.id }) { sheet = .new }
        })
        if a.commissionEnabled || a.percent != 0 {
            cards.append(DeckCard("commission", "کمیسیون", "percent") {
                CommissionCard(account: a, open: LedgerOps.openCommissionRows(model.state, accountId: a.id),
                               pdf: { await model.commissionPDF(accountId: a.id) }) { sheet = .settle }
            })
        }
        cards.append(DeckCard("rangeSum", "جمع ردیف‌ها (ماشین حساب)", "plus.forwardslash.minus") {
            RangeSumCard(model: model, accountId: a.id)
        })
        if model.hasTankhah(a.id) {
            cards.append(DeckCard("tankhah", "تنخواه به تفکیک طرف حساب", "person.2") {
                TankhahPartyCard(model: model, accountId: a.id) { showPartyReport = true }
            })
        }
        let items = model.statItems("expenses", accountId: a.id)
        let slices = model.breakdown(items, kind: .expense)
        let subs = model.breakdown(items, kind: .expense, sub: true)
        let colors = model.colorMap(slices)
        if !slices.isEmpty {
            cards.append(DeckCard("categories", "تفکیک دسته‌ها", "chart.pie") { CategoryChartCard(slices: slices, subs: subs, model: model, scope: a.name, items: items) })
        }
        if !subs.isEmpty {
            cards.append(DeckCard("subcategories", "تفکیک زیردسته‌ها", "chart.bar") { SubcategoryChartCard(slices: subs, model: model, scope: a.name, items: items) })
        }
        // every row, newest first; 5 visible, the rest scroll inside the card or unfold. The «ردیف صفر» rows (۰.۱ …)
        // come last, under their own label, after row 1 (they are before it), and count in no month sum.
        let main = Array(model.rows(accountId: a.id).reversed())
        let pre = Array(model.preRows(accountId: a.id).reversed())
        let all = main + pre
        cards.append(DeckCard("transactions", "تراکنش‌ها", "list.bullet.rectangle") {
            RowsCard(title: "تراکنش‌ها",
                     total: Fmt.count(main.count) + " ردیف" + (pre.isEmpty ? "" : " + " + Fmt.count(pre.count) + " ردیف صفر"),
                     rows: all, date: \.dateValue,
                     amount: { $0.kind == .tankhah || $0.isPre ? 0 : $0.toman }, empty: "هنوز تراکنشی ثبت نشده",
                     export: { await model.ledgerPDF(accountId: a.id, range: nil, withBudget: false,
                                                     fileName: Self.rowsPDFName(a.name)) },
                     tail: (label: "ردیف‌های صفر — جزو جمع نیستند", isTail: { (r: LedgerRowVM) in r.isPre })) { r in
                ledgerRow(r, colors)
            }
        })
        return cards
    }

    /// «ردیف هزینه های پروژه کوچه وصال تا ۲۳ آبان ۱۴۰۵» (no characters a file name cannot hold; a ledger already
    /// called «پروژه …» does not repeat the word)
    static func rowsPDFName(_ ledger: String) -> String {
        var safe = ledger.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        // «پروژه کوچه وصال» → «کوچه وصال», so «پروژه» is written once
        if safe.hasPrefix("پروژه") {
            let rest = safe.dropFirst("پروژه".count).trimmingCharacters(in: CharacterSet(charactersIn: " \u{200C}-–_"))
            if !rest.isEmpty { safe = rest }
        }
        let day: String = BackupExporter.formatJalali(AppModel.today)
        return "ردیف هزینه های پروژه " + safe + " تا " + day
    }

    @ViewBuilder
    private func ledgerRow(_ r: LedgerRowVM, _ colors: [String: Color]) -> some View {
        if r.isPre { preRow(r) } else { mainRow(r, colors) }
    }

    /// «ردیف صفر»: edit or delete only (never picked, copied or summed)
    private func preRow(_ r: LedgerRowVM) -> some View {
        LedgerRowLine(row: r, color: nil, detailed: true)
            .opacity(picked.isEmpty ? 1 : 0.45)
            .contentShape(Rectangle())
            .onTapGesture { if picked.isEmpty { guarded(r) { sheet = .edit(r) } } }
            .contextMenu {
                Button { guarded(r) { sheet = .edit(r) } } label: { Label("ویرایش", systemImage: "pencil") }
                Button(role: .destructive) {
                    guarded(r) { if let id = accountId, model.deletePreRow(accountId: id, rowId: r.rowId) { Haptics.warning() } }
                } label: { Label("حذف", systemImage: "trash") }
            }
            .accessibilityIdentifier("pre." + r.numberText)
    }

    private func mainRow(_ r: LedgerRowVM, _ colors: [String: Color]) -> some View {
        let selecting = !picked.isEmpty
        let on = picked.contains(r.rowId)
        return HStack(spacing: 8) {
            if selecting {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(on ? AnyShapeStyle(t.accent) : AnyShapeStyle(t.soft.opacity(0.45)))
                    .symbolEffect(.bounce, value: on)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel(on ? "انتخاب‌شده" : "انتخاب‌نشده")
                    .accessibilityIdentifier("pick." + Money.persianDigits(r.number))
            }
            LedgerRowLine(row: r, color: colors[r.category] ?? model.categoryColor(r.category), detailed: true)
        }
        .padding(.horizontal, selecting ? 6 : 0).padding(.vertical, selecting ? 3 : 0)
        .background(on ? t.accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .animation(.snappy, value: on)
        .animation(.snappy, value: selecting)
        .onTapGesture {
            if selecting { togglePick(r) } else { guarded(r) { sheet = .edit(r) } }
        }
        .contextMenu {
            if on {
                // picked rows: the calculator on all of them, or delete all of them (warning, then 5 s to cancel)
                Button { showCalc = true } label: { Label("ورود به ماشین حساب", systemImage: "plus.forwardslash.minus") }
                Button { clearPicked() } label: { Label("لغو انتخاب", systemImage: "xmark.circle") }
                Button(role: .destructive) { askBulkDelete() } label: {
                    Label("حذف " + Money.persianDigits(picked.count) + " ردیف انتخابی", systemImage: "trash")
                }
            } else {
                Button { guarded(r) { sheet = .edit(r) } } label: { Label("ویرایش", systemImage: "pencil") }
                if r.kind != .commission {
                    // a new row like this one, dated today (the old row is not touched, so no lock or link check)
                    Button { sheet = .duplicate(r) } label: { Label("ثبت مشابه", systemImage: "plus.square.on.square") }
                }
                Button { togglePick(r) } label: { Label("انتخاب", systemImage: "checkmark.circle") }
                Button(role: .destructive) {
                    guarded(r) { if model.delete(rowId: r.rowId) { Haptics.warning() } }
                } label: { Label("حذف", systemImage: "trash") }
            }
        }
    }

    // MARK: picked rows

    private func togglePick(_ r: LedgerRowVM) {
        Haptics.tap()
        withAnimation(.snappy) {
            if let i = picked.firstIndex(of: r.rowId) { picked.remove(at: i) } else { picked.append(r.rowId) }
        }
    }

    private func clearPicked() {
        withAnimation(.snappy) { picked = [] }
    }

    private func selectionBar(_ a: AccountImportSummary) -> some View {
        let s = LedgerOps.pickedSum(model.state, accountId: a.id, rowIds: Set(picked))
        return HStack(spacing: 10) {
            Button { clearPicked() } label: {
                Label("لغو", systemImage: "xmark").font(AppFont.bold(13)).foregroundStyle(t.ink)
                    .padding(.horizontal, 10).frame(height: 34).background(t.ink.opacity(0.07), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("لغو انتخاب")
            .accessibilityIdentifier("pick.cancel")
            VStack(alignment: .leading, spacing: 1) {
                Text(Money.persianDigits(picked.count) + " ردیف انتخاب شد").font(AppFont.bold(13)).foregroundStyle(t.ink)
                Text("جمع هزینه‌ها " + Money.persianDigits(Money.format(s.expenses)) + " تومان")
                    .font(AppFont.caption).foregroundStyle(t.soft)
                    .contentTransition(.numericText())
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("pick.summary")
            Spacer(minLength: 6)
            Button { showCalc = true } label: {
                Image(systemName: "plus.forwardslash.minus").font(.system(size: 15, weight: .bold)).foregroundStyle(t.accent)
                    .frame(width: 38, height: 34).background(t.accent.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("ماشین حساب")
            .accessibilityIdentifier("pick.calc")
            Button { askBulkDelete() } label: {
                Image(systemName: "trash").font(.system(size: 15, weight: .bold)).foregroundStyle(t.danger)
                    .frame(width: 38, height: 34).background(t.danger.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("حذف ردیف‌های انتخابی")
            .accessibilityIdentifier("pick.delete")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassCard(padding: 0)
        .padding(.horizontal, 16)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var bulkDeleteMessage: String {
        guard let id = accountId else { return "" }
        let s = LedgerOps.pickedSum(model.state, accountId: id, rowIds: Set(pendingDeleteIds))
        return "جمع این ردیف‌ها " + Money.persianDigits(Money.format(s.expenses + s.rewards + s.commissionPaid + s.tankhah))
            + " تومان است. بعد از «حذف»، ۵ ثانیه فرصت لغو دارید؛ بعد از حذف هم «برگرداندن» کار می‌کند."
    }

    /// linked rows (a check or a debt) are never deleted from here; old rows ask for the password first
    private func askBulkDelete() {
        guard let id = accountId, !picked.isEmpty else { return }
        let rows = model.rows(accountId: id).filter { picked.contains($0.rowId) }
        let linked = rows.filter(\.isLinked).count
        if linked > 0 {
            model.errorMessage = Money.persianDigits(linked) + " ردیف از انتخاب‌ها به چک یا بدهی وصل است و از اینجا حذف نمی‌شود. اول آن‌ها را از انتخاب بردارید."
            return
        }
        let ids = rows.map(\.rowId)
        let go = { pendingDeleteIds = ids; confirmBulkDelete = true }
        if rows.contains(where: { model.isLocked($0.dateValue) }) {
            pendingLocked = go
            showPassword = true
        } else {
            go()
        }
    }

    private func startDeleteCountdown() {
        let ids = pendingDeleteIds
        guard !ids.isEmpty else { return }
        deleteTask?.cancel()
        withAnimation(.snappy) { deleteCountdown = 5 }
        Haptics.warning()
        deleteTask = Task { @MainActor in
            for left in stride(from: 4, through: 0, by: -1) {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                withAnimation(.snappy) { deleteCountdown = left }
                if left > 0 { Haptics.tap() }
            }
            if Task.isCancelled { return }
            // one update without animation: the ledger's charts (Swift Charts) stop the app when categories vanish
            // inside an animated update (seen in the simulator after deleting several rows)
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                deleteCountdown = nil
                pendingDeleteIds = []
                if model.deleteRows(ids) {
                    Haptics.warning()
                    picked.removeAll { ids.contains($0) }
                }
            }
        }
    }

    private func cancelDeleteCountdown() {
        deleteTask?.cancel()
        deleteTask = nil
        if deleteCountdown != nil {
            withAnimation(.snappy) { deleteCountdown = nil }
            pendingDeleteIds = []
        }
    }

    private func deleteCountdownView(_ n: Int) -> some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 14) {
                ZStack {
                    Circle().stroke(t.danger.opacity(0.18), lineWidth: 7)
                    Circle().trim(from: 0, to: CGFloat(n) / 5)
                        .stroke(t.danger, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 1), value: n)
                    Text(Money.persianDigits(n)).font(AppFont.heavy(34)).foregroundStyle(t.danger)
                        .contentTransition(.numericText(countsDown: true))
                        .accessibilityIdentifier("delete.countdown")
                }
                .frame(width: 88, height: 88)
                Text("حذف " + Money.persianDigits(pendingDeleteIds.count) + " ردیف…").font(AppFont.bold(16)).foregroundStyle(t.ink)
                Button {
                    Haptics.tap()
                    cancelDeleteCountdown()
                } label: {
                    Text("لغو حذف").font(AppFont.bold(15)).foregroundStyle(.white)
                        .padding(.horizontal, 28).padding(.vertical, 11)
                        .background(t.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("delete.cancel")
            }
            .glassCard(padding: 24)
            .padding(40)
        }
        .transition(.opacity)
    }

    private func guarded(_ r: LedgerRowVM, _ action: @escaping () -> Void) {
        if r.isLinked {
            model.errorMessage = LedgerError.linkedRow("چک یا بدهی").message
            return
        }
        if model.isLocked(r.dateValue) {
            pendingLocked = action
            showPassword = true
        } else {
            action()
        }
    }
}

struct LedgerHero: View {
    let account: AccountImportSummary
    let budget: Int
    /// commission paid out of this ledger (its commission rows); > 0 shows the net total next to the gross one
    var commission: Int = 0
    /// ledgers with tankhah: what is left of it, live (the same figures as the ledger PDF); nil = no tankhah, nothing shown
    var tankhah: TankhahRemaining? = nil
    var onBudget: (() -> Void)? = nil
    let onAdd: () -> Void
    @Environment(\.theme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("جمع هزینه‌ها").font(AppFont.regular(13)).foregroundStyle(t.soft)
                Spacer()
                if let onBudget {
                    Button(action: onBudget) {
                        Label(budget > 0 ? "بودجه" : "تنظیم بودجه", systemImage: "target").font(AppFont.caption)
                    }
                    .buttonStyle(.glass)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                FxNumber(account.expenseTotal) { Money.persianDigits(Money.format($0)) }
                    .font(AppFont.heavy(30))
                    .foregroundStyle(t.accent)
                    .contentTransition(.numericText())
                Text("تومان").font(AppFont.regular(13)).foregroundStyle(t.soft)
            }
            // secondary figures under the headline total: net of commission, and the commission itself
            if commission > 0 {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("خالص هزینه‌ها (بدون کمیسیون)").font(AppFont.caption).foregroundStyle(t.soft)
                        FxNumber(account.expenseTotal - commission, Fmt.toman).font(AppFont.bold(16)).foregroundStyle(t.ink)
                            .contentTransition(.numericText())
                    }
                    Spacer(minLength: 12)
                    Rectangle().fill(t.ink.opacity(0.12)).frame(width: 1, height: 30)
                    Spacer(minLength: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("کمیسیون پرداخت‌شده").font(AppFont.caption).foregroundStyle(t.soft)
                        Text(Fmt.toman(commission)).font(AppFont.medium(14)).foregroundStyle(t.soft)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(t.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if let tk = tankhah { tankhahBox(tk) }
            if budget > 0 {
                let pct = min(1, Double(account.expenseTotal) / Double(budget))
                GradientBar(value: pct, from: t.accent, to: pct >= 0.8 ? t.warning : t.accent2)
                Text("\(Money.persianDigits(Money.jsRound(pct * 100)))٪ از بودجه · مانده " + Fmt.toman(max(0, budget - account.expenseTotal)))
                    .font(AppFont.caption).foregroundStyle(t.soft)
            }
            HStack(spacing: 14) {
                Label(Fmt.count(account.rows) + " ردیف", systemImage: "list.bullet").font(AppFont.caption)
                if account.tankhahTotal != 0 {
                    Label("تنخواه " + Fmt.toman(account.tankhahTotal), systemImage: "arrow.down.circle").font(AppFont.caption)
                }
            }
            .foregroundStyle(t.soft)
            Button(action: onAdd) {
                Label("ثبت هزینه یا تنخواه", systemImage: "plus")
                    .font(AppFont.bold(15))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
        }
        .glassCard()
    }

    /// «مانده تنخواه» like the PDF's «تنخواه (کل دفتر)» card: a minus sign and the warning colour when overspent
    private func tankhahBox(_ tk: TankhahRemaining) -> some View {
        let left = tk.remaining
        let text = (left < 0 ? "−" : "") + Money.persianDigits(Money.format(abs(left)))
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Label("مانده تنخواه", systemImage: "banknote").font(AppFont.caption).foregroundStyle(t.soft)
            Spacer(minLength: 8)
            Text(text).font(AppFont.bold(17)).foregroundStyle(left < 0 ? t.danger : t.success)
                .contentTransition(.numericText()).animation(.snappy, value: left)
            Text("تومان").font(AppFont.caption).foregroundStyle(t.soft)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background((left < 0 ? t.danger : t.success).opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("مانده تنخواه " + text + " تومان")
        .accessibilityIdentifier("ledger.tankhahRemaining")
    }
}

struct CommissionCard: View {
    let account: AccountImportSummary
    var open: [OpenRow] = []
    var pdf: (() async -> ExportFile?)? = nil
    let onSettle: () -> Void
    @Environment(\.theme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("کمیسیون " + Fmt.percent(account.percent)).font(AppFont.bold(15)).foregroundStyle(t.ink)
                Spacer()
                Text("پرداخت‌شده " + Fmt.toman(account.settled)).font(AppFont.caption).foregroundStyle(t.soft)
                if let pdf { CardPDFButton(make: pdf) }
            }
            Text(account.remaining < 0 ? "بستانکاری" : "مانده‌ی کمیسیون").font(AppFont.regular(13)).foregroundStyle(t.soft)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Money.persianDigits(Money.format(abs(account.remaining))))
                    .font(AppFont.heavy(28))
                    .foregroundStyle(account.remaining < 0 ? t.success : t.accent2)
                    .contentTransition(.numericText())
                Text("تومان").font(AppFont.regular(13)).foregroundStyle(t.soft)
            }
            if account.balance != 0 {
                Text((account.balance > 0 ? "شامل بدهی قبلی " : "با کسر بستانکاری قبلی ") + Fmt.toman(abs(account.balance)))
                    .font(AppFont.caption).foregroundStyle(t.soft)
            }
            if let f = open.first, let l = open.last {
                Label(openText(f.num, l.num, total: l.cumulativeBase), systemImage: "list.number")
                    .font(AppFont.caption).foregroundStyle(t.soft)
            }
            Button(action: onSettle) {
                Label("پرداخت کمیسیون", systemImage: "banknote")
                    .font(AppFont.bold(15))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glass)
        }
        .glassCard()
    }
}

extension CommissionCard {
    func openText(_ a: Int, _ b: Int, total: Int) -> String {
        let rows: String = a == b ? "ردیف " + Money.persianDigits(a) : "ردیف‌های " + Money.persianDigits(a) + " تا " + Money.persianDigits(b)
        let count: String = Money.persianDigits(open.count)
        return rows + " · " + count + " ردیف باز · جمع " + Fmt.toman(total)
    }
}

struct GradientBar: View {
    let value: Double
    let from: Color
    let to: Color
    @Environment(\.theme) private var t

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(t.soft.opacity(0.18))
                Capsule()
                    .fill(LinearGradient(colors: [from, to], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, g.size.width * value))
            }
        }
        .frame(height: 7)
    }
}
