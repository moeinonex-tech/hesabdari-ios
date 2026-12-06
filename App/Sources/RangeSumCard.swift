import SwiftUI
import UIKit
import HesabCore

/// Ledger card «جمع ردیف‌ها» — the simple calculator: from row … to row (the # on every row), and the sum.
/// The sum is the ordinary expenses only: rewards, commission payments and تنخواه are never in it.
struct RangeSumCard: View {
    @ObservedObject var model: AppModel
    let accountId: String
    @Environment(\.theme) private var t
    @State private var from = 1
    @State private var to = 1
    @State private var loaded = false
    @State private var copied = false

    var body: some View {
        let count = LedgerOps.rowCount(model.state, accountId: accountId)
        let s = LedgerOps.rangeSum(model.state, accountId: accountId, from: from, to: to)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    SectionTitle(text: "جمع ردیف‌ها")
                    Text("فقط هزینه‌ها · پاداش و کمیسیون جزو جمع نیستند")
                        .font(AppFont.caption).foregroundStyle(t.soft)
                }
                Spacer()
                Button { copy(s) } label: {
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
                HStack(spacing: 10) {
                    bound("از ردیف", value: $from, count: count, id: "range.from")
                    Image(systemName: "arrow.left").font(.system(size: 13, weight: .bold)).foregroundStyle(t.soft)
                    bound("تا ردیف", value: $to, count: count, id: "range.to")
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Money.persianDigits(Money.format(s.expenses)))
                        .font(AppFont.heavy(28)).foregroundStyle(t.accent2)
                        .contentTransition(.numericText(value: Double(s.expenses)))
                        .accessibilityIdentifier("range.total")
                    Text("تومان").font(AppFont.regular(13)).foregroundStyle(t.soft)
                    Spacer(minLength: 4)
                    Text(Money.persianDigits(s.expenseCount) + " ردیف هزینه")
                        .font(AppFont.caption).foregroundStyle(t.soft)
                }
            }
        }
        .glassCard()
        .onAppear {
            guard !loaded else { return }
            loaded = true
            from = 1; to = max(1, count)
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

    private func copy(_ s: RowRangeSum) {
        let a: String = Money.persianDigits(s.from), b: String = Money.persianDigits(s.to)
        UIPasteboard.general.string = "جمع هزینه‌های ردیف " + a + " تا " + b + ": " + Money.persianDigits(Money.format(s.expenses)) + " تومان"
        Haptics.success()
        withAnimation { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { withAnimation { copied = false } }
    }
}

/// «ورود به ماشین حساب» on picked rows: the details. The sum is the expenses only; rewards, commission payments and
/// تنخواه are listed apart and never added. An optional commission at a typed percent, on the expenses — a preview,
/// nothing is saved.
struct PickedCalculatorView: View {
    @ObservedObject var model: AppModel
    let accountId: String
    let picked: [String]
    var accountPercent: Double = 0
    @Environment(\.theme) private var t
    @State private var percentText = ""

    private var percent: Double {
        let latin = SearchEngine.latinDigits(percentText).replacingOccurrences(of: "٫", with: ".")
            .replacingOccurrences(of: "/", with: ".").replacingOccurrences(of: ",", with: ".")
        return max(0, min(100, Double(latin.filter { $0.isNumber || $0 == "." }) ?? 0))
    }

    var body: some View {
        let s = LedgerOps.pickedSum(model.state, accountId: accountId, rowIds: Set(picked))
        let commission = LedgerOps.calculatorCommission(base: s.expenses, percent: percent)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("جمع هزینه‌های " + Money.persianDigits(s.rowCount) + " ردیف انتخابی")
                    .font(AppFont.regular(13)).foregroundStyle(t.soft)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Money.persianDigits(Money.format(s.expenses)))
                        .font(AppFont.heavy(30)).foregroundStyle(t.accent2)
                        .contentTransition(.numericText(value: Double(s.expenses)))
                        .accessibilityIdentifier("calc.total")
                    Text("تومان").font(AppFont.regular(13)).foregroundStyle(t.soft)
                }
            }

            if s.rewardCount + s.commissionCount + s.tankhahCount > 0 {
                VStack(spacing: 6) {
                    if s.rewardCount > 0 { line("پاداش", s.rewards, s.rewardCount, t.reward) }
                    if s.commissionCount > 0 { line("پرداخت کمیسیون", s.commissionPaid, s.commissionCount, .purple) }
                    if s.tankhahCount > 0 { line("تنخواه", s.tankhah, s.tankhahCount, t.success) }
                    Text("این‌ها جزو جمع نیستند").font(AppFont.caption).foregroundStyle(t.soft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(t.ink.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("درصد کمیسیون").font(AppFont.medium(14)).foregroundStyle(t.ink)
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
                            .accessibilityIdentifier("calc.percent")
                        Text("٪").font(AppFont.bold(14)).foregroundStyle(t.soft)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 5)
                    .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                if percent > 0 {
                    HStack {
                        Text("کمیسیون").font(AppFont.regular(13)).foregroundStyle(t.soft)
                        Spacer()
                        Text(Money.persianDigits(Money.format(commission))).font(AppFont.bold(15)).foregroundStyle(.purple)
                            .contentTransition(.numericText(value: Double(commission)))
                            .accessibilityIdentifier("calc.commission")
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text("جمع با کمیسیون").font(AppFont.medium(14)).foregroundStyle(t.ink)
                        Spacer()
                        Text(Money.persianDigits(Money.format(s.expenses + commission))).font(AppFont.heavy(20)).foregroundStyle(t.accent2)
                            .contentTransition(.numericText(value: Double(s.expenses + commission)))
                            .accessibilityIdentifier("calc.totalWithCommission")
                        Text("تومان").font(AppFont.caption).foregroundStyle(t.soft)
                    }
                }
            }
            .padding(12)
            .background(Color.purple.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .glassCard()
    }

    private func line(_ title: String, _ v: Int, _ n: Int, _ c: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(title).font(AppFont.medium(13)).foregroundStyle(t.ink)
            Text(Money.persianDigits(n) + " ردیف").font(AppFont.caption).foregroundStyle(t.soft)
            Spacer(minLength: 6)
            Text(Money.persianDigits(Money.format(v))).font(AppFont.bold(13)).foregroundStyle(t.soft)
        }
    }

    static func percentLabel(_ p: Double) -> String {
        let s = p == p.rounded() ? String(Int(p)) : String(format: "%g", p)
        return Money.persianDigits(s.replacingOccurrences(of: ".", with: "٫"))
    }
}

/// Number pads have no key to close them: every number / phone pad gets a «بستن» bar on top of the keyboard (the
/// standard iOS accessory bar, so nothing on the page is covered). Text keyboards keep their own return key.
@MainActor
enum KeyboardAccessory {
    private static var installed = false
    private static let pads: Set<UIKeyboardType> = [.numberPad, .decimalPad, .phonePad, .asciiCapableNumberPad, .numbersAndPunctuation]

    static func install() {
        guard !installed else { return }
        installed = true
        NotificationCenter.default.addObserver(forName: UITextField.textDidBeginEditingNotification, object: nil, queue: .main) { n in
            guard let f = n.object as? UITextField else { return }
            MainActor.assumeIsolated { attach(to: f) }
        }
    }

    static func attach(to f: UITextField) {
        // SwiftUI's own fields come with an empty accessory host of their own (the app has no SwiftUI keyboard
        // toolbars), so ours replaces anything that is not already ours
        guard pads.contains(f.keyboardType), !(f.inputAccessoryView is CloseBar) else { return }
        let bar = CloseBar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        bar.semanticContentAttribute = .forceRightToLeft
        let close = UIBarButtonItem(title: "بستن", primaryAction: UIAction { [weak f] _ in
            // whichever view holds the keyboard (SwiftUI may keep focus on its own responder)
            f?.endEditing(true)
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            f?.window?.endEditing(true)
        })
        close.style = .done
        close.accessibilityIdentifier = "keyboard.close"
        bar.items = [UIBarButtonItem(systemItem: .flexibleSpace), close]
        bar.sizeToFit()
        f.inputAccessoryView = bar
        f.reloadInputViews()
    }

    final class CloseBar: UIToolbar {}
}
