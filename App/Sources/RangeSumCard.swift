import SwiftUI
import UIKit
import HesabCore

/// Ledger card «جمع ردیف‌ها» — the ledger's calculator. Two ways to choose rows: a run of row numbers (the # on every
/// row), or rows picked one by one in the transactions card («انتخاب»). Ordinary expenses are the main figure;
/// rewards are added in (they are expenses too, marked); commission payments and تنخواه are shown apart and are not in
/// the sum. A commission at a percent you type is an optional preview on the expenses only — nothing is saved.
struct RangeSumCard: View {
    @ObservedObject var model: AppModel
    let accountId: String
    /// rows picked in the transactions card (ids); empty = only the row-number range
    var picked: [String] = []
    /// opened from «ورود به ماشین حساب»: start on the picked rows
    var startPicked = false
    /// the ledger's own commission percent, offered as a one-tap choice
    var accountPercent: Double = 0
    @Environment(\.theme) private var t
    @State private var from = 1
    @State private var to = 1
    @State private var loaded = false
    @State private var copied = false
    @State private var usePicked = false
    @State private var percentText = ""

    enum Source: Hashable { case range, picked }

    private var percent: Double {
        let latin = SearchEngine.latinDigits(percentText).replacingOccurrences(of: "٫", with: ".")
            .replacingOccurrences(of: "/", with: ".").replacingOccurrences(of: ",", with: ".")
        return max(0, min(100, Double(latin.filter { $0.isNumber || $0 == "." }) ?? 0))
    }

    var body: some View {
        let count = LedgerOps.rowCount(model.state, accountId: accountId)
        let onPicked = usePicked && !picked.isEmpty
        let s = onPicked
            ? LedgerOps.pickedSum(model.state, accountId: accountId, rowIds: Set(picked))
            : LedgerOps.rangeSum(model.state, accountId: accountId, from: from, to: to)
        let total = s.expenses + s.rewards
        let commission = LedgerOps.calculatorCommission(base: s.expenses, percent: percent)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    SectionTitle(text: "جمع ردیف‌ها")
                    Text(onPicked ? "ردیف‌های انتخاب‌شده در کارت تراکنش‌ها" : "شماره‌ها همان # کنار هر ردیف · کمیسیون اختیاری")
                        .font(AppFont.caption).foregroundStyle(t.soft)
                }
                Spacer()
                Button { copy(s, total, commission, onPicked) } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(t.accent).frame(width: 32, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("کپی نتیجه")
                .disabled(count == 0)
            }

            if count == 0 {
                Text("هنوز ردیفی در این دفتر نیست").font(AppFont.regular(13)).foregroundStyle(t.soft)
            } else {
                if !picked.isEmpty {
                    Segmented(selection: Binding(get: { usePicked ? Source.picked : Source.range },
                                                 set: { usePicked = $0 == .picked }).animation(.snappy),
                              [(Source.range, "بازه‌ی ردیف"), (Source.picked, "انتخابی (" + Money.persianDigits(picked.count) + ")")])
                        .accessibilityIdentifier("calc.source")
                }
                if !onPicked {
                    HStack(spacing: 10) {
                        bound("از ردیف", value: $from, count: count, id: "range.from")
                        Image(systemName: "arrow.left").font(.system(size: 13, weight: .bold)).foregroundStyle(t.soft)
                        bound("تا ردیف", value: $to, count: count, id: "range.to")
                    }

                    HScroll {
                        HStack(spacing: 8) {
                            preset("همه", 1, count)
                            if let f = LedgerOps.openCommissionRows(model.state, accountId: accountId).first, f.num > 1 {
                                preset("از بعد از آخرین تسویه", f.num, count)
                            }
                            if count >= 10 { preset("۱۰ ردیف آخر", count - 9, count) }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(onPicked ? pickedTitle(s) : rangeTitle(s))
                        .font(AppFont.regular(13)).foregroundStyle(t.soft)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Money.persianDigits(Money.format(total)))
                            .font(AppFont.heavy(28)).foregroundStyle(t.accent2)
                            .contentTransition(.numericText(value: Double(total)))
                            .accessibilityIdentifier("range.total")
                        Text("تومان").font(AppFont.regular(13)).foregroundStyle(t.soft)
                    }
                    Text(descLine(s))
                        .font(AppFont.caption).foregroundStyle(t.soft).lineLimit(1)
                }

                VStack(spacing: 6) {
                    line("هزینه‌ها", s.expenses, s.expenseCount, t.ink, note: nil)
                    if s.rewardCount > 0 { line("پاداش", s.rewards, s.rewardCount, t.reward, note: "داخل جمع") }
                    if s.commissionCount > 0 { line("پرداخت کمیسیون", s.commissionPaid, s.commissionCount, .purple, note: "جدا، داخل جمع نیست") }
                    if s.tankhahCount > 0 { line("تنخواه دریافتی", s.tankhah, s.tankhahCount, t.success, note: "جدا، داخل جمع نیست") }
                }
                .padding(10)
                .background(t.ink.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                commissionBox(base: s.expenses, total: total, commission: commission)
            }
        }
        .glassCard()
        .onAppear {
            guard !loaded else { return }
            loaded = true
            from = 1; to = max(1, count)
            usePicked = startPicked && !picked.isEmpty
        }
        .onChange(of: picked) { old, new in
            if new.isEmpty { usePicked = false }
            else if old.isEmpty { usePicked = true }          // a fresh selection: show it
        }
        .onChange(of: count) { old, new in
            // a new row: a range that ended at the last row keeps ending there
            if to == old { to = max(1, new) }
            from = min(max(1, from), max(1, new)); to = min(max(1, to), max(1, new))
        }
    }

    private func bound(_ title: String, value: Binding<Int>, count: Int, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(AppFont.caption).foregroundStyle(t.soft)
            HStack(spacing: 6) {
                step("minus", id: id + ".minus") { value.wrappedValue = max(1, value.wrappedValue - 1) }
                TextField("", text: Binding(
                    get: { Money.persianDigits(value.wrappedValue) },
                    set: { s in
                        if let n = Int(SearchEngine.latinDigits(s).filter(\.isNumber)) { value.wrappedValue = min(max(1, n), count) }
                    }))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(AppFont.bold(17))
                    .frame(minWidth: 44)
                    .accessibilityIdentifier(id)
                step("plus", id: id + ".plus") { value.wrappedValue = min(count, value.wrappedValue + 1) }
            }
            .padding(.horizontal, 6).padding(.vertical, 6)
            .background(t.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .frame(maxWidth: .infinity)
    }

    private func step(_ icon: String, id: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); withAnimation(.snappy) { action() } } label: {
            Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(t.accent)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityIdentifier(id)
    }

    private func preset(_ title: String, _ a: Int, _ b: Int) -> some View {
        let on = from == a && to == b
        return Button {
            Haptics.tap()
            withAnimation(.snappy) { from = a; to = b }
        } label: {
            Text(title).font(AppFont.medium(12))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .foregroundStyle(on ? Color.white : t.ink)
                .background(on ? AnyShapeStyle(t.accent) : AnyShapeStyle(t.accent.opacity(0.08)), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func line(_ title: String, _ v: Int, _ n: Int, _ c: Color, note: String?) -> some View {
        HStack(spacing: 6) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(title).font(AppFont.medium(13)).foregroundStyle(t.ink)
            Text(Money.persianDigits(n) + " ردیف").font(AppFont.caption).foregroundStyle(t.soft)
            if let note { Text("· " + note).font(AppFont.caption).foregroundStyle(t.soft) }
            Spacer(minLength: 6)
            Text(Money.persianDigits(Money.format(v))).font(AppFont.bold(13)).foregroundStyle(t.ink)
        }
    }

    /// optional commission at a typed percent, on the expenses only (rewards, commission payments, تنخواه: not)
    private func commissionBox(base: Int, total: Int, commission: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "percent").font(.system(size: 12, weight: .bold)).foregroundStyle(.purple)
                Text("درصد کمیسیون").font(AppFont.medium(13)).foregroundStyle(t.ink)
                Spacer(minLength: 6)
                if accountPercent > 0 && percent != accountPercent {
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy) { percentText = Self.percentLabel(accountPercent) }
                    } label: {
                        Text("٪" + Self.percentLabel(accountPercent) + " دفتر").font(AppFont.medium(12))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .foregroundStyle(.purple).background(Color.purple.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 2) {
                    TextField("۰", text: $percentText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.center)
                        .font(AppFont.bold(16))
                        .frame(width: 52)
                        .accessibilityIdentifier("calc.percent" + (startPicked ? ".sheet" : ""))
                    Text("٪").font(AppFont.bold(14)).foregroundStyle(t.soft)
                }
                .padding(.horizontal, 6).padding(.vertical, 5)
                .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if percent > 0 {
                HStack(spacing: 6) {
                    Text("کمیسیون ٪" + Self.percentLabel(percent) + " از " + Money.persianDigits(Money.format(base)))
                        .font(AppFont.caption).foregroundStyle(t.soft).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 6)
                    Text(Money.persianDigits(Money.format(commission))).font(AppFont.bold(14)).foregroundStyle(.purple)
                        .contentTransition(.numericText(value: Double(commission)))
                        .accessibilityIdentifier("calc.commission" + (startPicked ? ".sheet" : ""))
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("جمع با کمیسیون").font(AppFont.medium(13)).foregroundStyle(t.ink)
                    Spacer(minLength: 6)
                    Text(Money.persianDigits(Money.format(total + commission))).font(AppFont.heavy(20)).foregroundStyle(t.accent2)
                        .contentTransition(.numericText(value: Double(total + commission)))
                        .accessibilityIdentifier("calc.totalWithCommission" + (startPicked ? ".sheet" : ""))
                    Text("تومان").font(AppFont.caption).foregroundStyle(t.soft)
                }
                Text("کمیسیون فقط روی هزینه‌ها؛ پاداش، پرداخت کمیسیون و تنخواه حساب نمی‌شوند. چیزی ذخیره نمی‌شود.")
                    .font(AppFont.caption).foregroundStyle(t.soft)
            }
        }
        .padding(10)
        .background(Color.purple.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    static func percentLabel(_ p: Double) -> String {
        let s = p == p.rounded() ? String(Int(p)) : String(format: "%g", p)
        return Money.persianDigits(s.replacingOccurrences(of: ".", with: "٫"))
    }

    private func pickedTitle(_ s: RowRangeSum) -> String {
        "جمع " + Money.persianDigits(s.rowCount) + " ردیف انتخابی"
    }

    private func rangeTitle(_ s: RowRangeSum) -> String {
        let a: String = Money.persianDigits(s.from), b: String = Money.persianDigits(s.to)
        return "جمع هزینه‌های ردیف " + a + " تا " + b
    }

    private func descLine(_ s: RowRangeSum) -> String {
        let n: String = Money.persianDigits(s.rowCount)
        let ends: String = "«" + s.firstDesc + "» تا «" + s.lastDesc + "»"
        return ends + " · " + n + " ردیف"
    }

    private func copy(_ s: RowRangeSum, _ total: Int, _ commission: Int, _ onPicked: Bool) {
        let a: String = Money.persianDigits(s.from), b: String = Money.persianDigits(s.to)
        let sum: String = Money.persianDigits(Money.format(total))
        var lines: [String] = [onPicked ? pickedTitle(s) + ": " + sum + " تومان" : "جمع ردیف " + a + " تا " + b + ": " + sum + " تومان"]
        if s.rewardCount > 0 { lines.append("شامل پاداش: " + Money.persianDigits(Money.format(s.rewards))) }
        if s.commissionCount > 0 { lines.append("پرداخت کمیسیون (جدا): " + Money.persianDigits(Money.format(s.commissionPaid))) }
        if s.tankhahCount > 0 { lines.append("تنخواه دریافتی (جدا): " + Money.persianDigits(Money.format(s.tankhah))) }
        if percent > 0 {
            lines.append("کمیسیون ٪" + Self.percentLabel(percent) + ": " + Money.persianDigits(Money.format(commission)))
            lines.append("جمع با کمیسیون: " + Money.persianDigits(Money.format(total + commission)) + " تومان")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        Haptics.success()
        withAnimation { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { withAnimation { copied = false } }
    }
}
