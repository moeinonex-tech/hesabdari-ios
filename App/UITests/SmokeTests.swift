import XCTest

/// Runs on the iOS Simulator in CI with a small synthetic state (never real data): visits every page and walks
/// the category manager, including removing subcategories. A crash anywhere fails the test with the crash report.
final class SmokeTests: XCTestCase {
    static let fixture = """
    {
      "accounts": [{"id": "a1", "name": "پروژه آزمایشی", "commissionPercent": 10, "commissionEnabled": true, "commissionSettlements": []}],
      "ledgerCategories": ["مصالح", "خوراک", "کمیسیون"],
      "ledgerSubcategories": {"مصالح": ["سیمان", "آهن", "گچ"], "خوراک": ["نهار"]},
      "personalCategories": ["خانه"],
      "personalSubcategories": {"خانه": ["قبض"]},
      "incomeCategories": ["حقوق"],
      "expenses": [
        {"id": "e1", "accountId": "a1", "desc": "سیمان تیپ دو", "category": "مصالح", "subcategory": "سیمان", "toman": 900000, "date": {"jy": 1405, "jm": 8, "jd": 10}, "ts": 1},
        {"id": "e2", "accountId": "a1", "desc": "میلگرد", "category": "مصالح", "subcategory": "آهن", "toman": 2500000, "date": {"jy": 1405, "jm": 8, "jd": 12}, "ts": 2},
        {"id": "e3", "accountId": "a1", "desc": "نهار کارگران", "category": "خوراک", "subcategory": "نهار", "toman": 300000, "date": {"jy": 1405, "jm": 8, "jd": 14}, "ts": 3},
        {"id": "e6", "accountId": "a1", "desc": "پاداش ویژه", "category": "پاداش", "reward": true, "payMethod": "cash", "toman": 4000000, "date": {"jy": 1405, "jm": 8, "jd": 13}, "ts": 8},
        {"id": "e4", "accountId": "a1", "type": "tankhah", "partyId": "tp1", "desc": "تنخواه هفتگی", "payMethod": "cash", "toman": 5000000, "date": {"jy": 1405, "jm": 8, "jd": 2}, "ts": 6},
        {"id": "e5", "accountId": "a1", "type": "tankhah", "partyId": "tp2", "desc": "", "payMethod": "transfer", "toman": 2000000, "date": {"jy": 1405, "jm": 8, "jd": 3}, "ts": 7}
      ],
      "tankhahParties": [{"id": "tp1", "type": "person", "name": "کارفرما آزمایشی"}, {"id": "tp2", "type": "person", "name": "طرف دوم"}],
      "personalExpenses": [
        {"id": "p1", "desc": "قبض برق", "category": "خانه", "subcategory": "قبض", "toman": 150000, "date": {"jy": 1405, "jm": 8, "jd": 11}, "ts": 4}
      ],
      "incomes": [
        {"id": "i1", "desc": "حقوق آبان", "category": "حقوق", "toman": 30000000, "date": {"jy": 1405, "jm": 8, "jd": 1}, "ts": 5}
      ],
      "cards": [
        {"id": "c1", "bankName": "بانک ملت", "bankKey": "mellat", "cardNumber": "6104337800001234", "holderName": "آزمایشی", "bgPreset": "mellat"}
      ]
    }
    """

    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["UITEST_STATE"] = Self.fixture
        app.launch()
    }

    /// any element whose label contains the text (rows merge their texts into one label)
    private func labelled(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// screenshot to the Mac host (CI uploads the folder), so a failing step can be seen
    private func shot(_ name: String) {
        guard let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] else { return }
        let dir = URL(fileURLWithPath: home).appendingPathComponent("ui-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: dir.appendingPathComponent(name + ".png"))
    }

    /// reveal the trailing swipe action (in right-to-left the trailing edge is on the left, so try both ways)
    private func swipeDelete(_ e: XCUIElement, _ step: String) {
        let del = app.buttons["حذف"].firstMatch
        e.swipeRight()
        if !del.waitForExistence(timeout: 2) { e.swipeLeft() }
        if !del.waitForExistence(timeout: 2) { print("UITREE-BEGIN\n" + app.debugDescription + "\nUITREE-END") }
        tap(del, step)
    }

    /// the undo banner («برگرداندن», 10 s above the dock) can sit over the next control: wait until it is gone
    private func waitForUndoBannerToGo() {
        let undo = app.buttons["برگرداندن"].firstMatch
        let t = Date()
        while undo.exists && Date().timeIntervalSince(t) < 13 { usleep(250_000) }
    }

    /// bring an element into the free part of the screen (below the header, above the dock) by dragging the page from
    /// its edge (outside the cards, so an inner list does not scroll instead); a tap behind the dock would hit the dock
    private func bringAboveDock(_ e: XCUIElement) {
        var dockTop = app.buttons["گزارش‌ها"].firstMatch.exists ? app.buttons["گزارش‌ها"].firstMatch.frame.minY - 12 : 760
        // the selection bar sits above the dock while rows are picked
        let bar = app.descendants(matching: .any).matching(identifier: "pick.summary").firstMatch
        if bar.exists { dockTop = min(dockTop, bar.frame.minY - 30) }
        for _ in 0..<10 {
            guard e.exists else { return }
            let f = e.frame
            let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.55))
            if f.maxY > dockTop {
                edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 0, dy: -min(250, f.maxY - dockTop + 80))))
            } else if f.minY < 140 {
                edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 0, dy: min(250, 220 - f.minY))))
            } else { return }
            usleep(400_000)
        }
    }

    /// empty a text field: the cursor lands where the tap was (the amount field is right-to-left with grouped digits),
    /// so delete from both ends; deletes at the start of the text do nothing
    private func clearField(_ f: XCUIElement) {
        let deletes = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 24)
        for dx in [0.97, 0.03] {
            f.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).tap()
            f.typeText(deletes)
        }
        let raw = f.value as? String ?? ""
        let left = raw == f.placeholderValue ? "" : raw.filter { $0.isNumber }      // an empty field reads its placeholder «۰»
        if !left.isEmpty { dumpTree("clear field: \(left)") }
        XCTAssertTrue(left.isEmpty, "field not empty: \(left)")
    }

    /// on a failure: what was on screen (tree printed to the log)
    private func dumpTree(_ step: String) {
        shot("fail-" + step)
        print("UITREE-BEGIN \(step)\n" + String(app.debugDescription.prefix(9000)) + "\nUITREE-END")
    }

    private func alive(_ step: String) {
        XCTAssertEqual(app.state, .runningForeground, "app is not running after: \(step)")
    }

    private func tap(_ e: XCUIElement, _ step: String, timeout: TimeInterval = 6) {
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "missing: \(step)")
        shot("before-" + step)
        e.tap()
        sleep(1)
        shot("after-" + step)
        alive(step)
    }

    func testEveryPage() {
        for name in ["دفتر حساب", "شخصی", "یادآوری‌ها", "کیف کارت", "خانه"] {
            tap(app.buttons[name].firstMatch, "dock " + name)
            sleep(1)
            app.swipeUp()
            app.swipeDown()
            alive("scroll " + name)
        }
        let reports = app.buttons["گزارش‌ها"].firstMatch
        if reports.waitForExistence(timeout: 3) {
            reports.tap(); sleep(2); alive("reports")
        }
    }

    func testRemoveSubcategories() {
        // opens straight on Settings › categories (Debug-only launch switch), so nothing else can get in the way
        app.terminate()
        app.launchEnvironment["UITEST_OPEN"] = "categories"
        app.launch()
        tap(labelled("مصالح"), "open مصالح")

        // used subcategory → must pick a replacement
        let ahan = labelled("آهن")
        if !ahan.waitForExistence(timeout: 5) { print("UITREE-BEGIN\n" + app.debugDescription + "\nUITREE-END") }
        XCTAssertTrue(ahan.exists, "subcategory page did not open")
        tap(app.buttons["del.آهن"].firstMatch, "delete آهن")
        tap(app.buttons["سیمان"].firstMatch, "pick replacement")
        tap(app.buttons["remove.confirm"].firstMatch, "confirm replace آهن")
        sleep(2)
        alive("after removing آهن")
        XCTAssertFalse(labelled("آهن").exists)

        // unused subcategory → plain delete
        let gach = labelled("گچ")
        XCTAssertTrue(gach.waitForExistence(timeout: 5))
        tap(app.buttons["del.گچ"].firstMatch, "delete گچ")
        tap(app.buttons["remove.confirm"].firstMatch, "confirm delete گچ")
        sleep(2)
        alive("after removing گچ")

        // whole category with a replacement, from inside its page
        tap(app.buttons["del.category"].firstMatch, "delete category button")
        tap(app.buttons["خوراک"].firstMatch, "pick category replacement")
        tap(app.buttons["remove.confirm"].firstMatch, "confirm category")
        sleep(2)
        alive("after removing مصالح")
        XCTAssertFalse(labelled("سیمان").exists && labelled("مصالح").exists)

        // swipe on the category list (the path that used to crash)
        let food = labelled("خوراک")
        XCTAssertTrue(food.waitForExistence(timeout: 5))
        swipeDelete(food, "swipe delete خوراک")
        sleep(1)
        alive("swipe sheet open")
    }

    // MARK: - more coverage

    /// diagnostic: does a plain tap on the home ⚙︎ open Settings? (prints GEAR-RESULT lines into the CI log)
    /// home search: scopes keep ledgers / personal apart, the ledger filter works, nothing crashes
    func testScopedSearch() {
        let btn = app.buttons["search"].firstMatch
        XCTAssertTrue(btn.waitForExistence(timeout: 10)); sleep(2)
        tap(btn, "open search")
        let field = app.textFields["search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        tap(app.buttons["search.scope.all"].firstMatch, "scope all")
        field.tap(); field.typeText("مصالح")
        sleep(1)
        XCTAssertTrue(labelled("سیمان تیپ دو").waitForExistence(timeout: 4), "ledger row found")
        XCTAssertTrue(labelled("پروژه آزمایشی").exists, "grouped under its ledger")
        tap(app.buttons["search.scope.personal"].firstMatch, "scope personal")
        XCTAssertFalse(labelled("سیمان تیپ دو").exists, "ledger row hidden in personal scope")
        tap(app.buttons["search.scope.ledgers"].firstMatch, "scope ledgers")
        tap(app.buttons["search.ledger.a1"].firstMatch, "one ledger")
        XCTAssertTrue(labelled("میلگرد").waitForExistence(timeout: 4))
        tap(app.buttons["search.scope.reminders"].firstMatch, "scope reminders")
        tap(app.buttons["search.scope.all"].firstMatch, "scope all again")
        alive("search")
    }

    /// tankhah by party card: unfolds, a party opens its rows, the PDF is built
    func testTankhahPartyCard() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        sleep(2)
        let card = app.descendants(matching: .any).matching(identifier: "tankhah.card").firstMatch
        for _ in 0..<4 where !(card.exists && card.isHittable) { app.swipeUp() }
        tap(card, "unfold tankhah card")
        let party = app.buttons["tankhah.party.کارفرما آزمایشی"].firstMatch
        tap(party, "open party")
        XCTAssertTrue(labelled("تنخواه هفتگی").waitForExistence(timeout: 4), "party rows shown")
        tap(app.buttons.matching(identifier: "tankhah.pdf").firstMatch, "tankhah pdf")
        sleep(6)
        alive("after tankhah pdf")
        XCTAssertFalse(labelled("PDF ساخته نشد").exists, "PDF failed")
    }

    /// a reward row is listed (no commission), and a commission payment can stop at a chosen row
    func testRewardAndPartialCommission() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        sleep(2)
        let pay = app.buttons["پرداخت کمیسیون"].firstMatch
        for _ in 0..<4 where !(pay.exists && pay.isHittable) { app.swipeUp() }
        tap(pay, "open settle")
        // open rows: 3 (سیمان), 4 (میلگرد), 6 (نهار) — 5 is the reward, never open
        XCTAssertTrue(app.buttons["settle.row.3"].waitForExistence(timeout: 5), "open rows listed")
        XCTAssertFalse(app.buttons["settle.row.5"].exists, "the reward row must not be open for commission")
        tap(app.buttons["settle.row.4"].firstMatch, "stop at row 4")
        let amount = app.textFields["amount"].firstMatch
        for _ in 0..<5 where !(amount.exists && amount.isHittable) { app.swipeUp() }   // the field is under the row list
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertTrue(SearchEngine_latin(amount.value as? String ?? "").contains("340000"), "amount follows the chosen row: \(amount.value ?? "")")
        // no payment without a pay method
        XCTAssertFalse(app.buttons["settle.save"].firstMatch.isEnabled, "save must wait for a pay method")
        let method = app.buttons["settle.method"].firstMatch
        for _ in 0..<3 where !(method.exists && method.isHittable) { app.swipeUp() }
        tap(method, "pay method menu")
        tap(app.buttons["نقدی"].firstMatch, "cash")
        tap(app.buttons["settle.save"].firstMatch, "save payment")
        sleep(2)
        alive("after partial payment")
        // the live commission now counts only row 6
        waitForUndoBannerToGo()
        bringAboveDock(app.buttons["پرداخت کمیسیون"].firstMatch)
        tap(app.buttons["پرداخت کمیسیون"].firstMatch, "reopen settle")
        let row6 = app.buttons["settle.row.6"]
        if !row6.waitForExistence(timeout: 5) { dumpTree("reopen settle") }
        XCTAssertTrue(row6.exists, "settle sheet reopened with row 6")
        XCTAssertFalse(app.buttons["settle.row.3"].exists, "covered rows are gone")
    }

    private func SearchEngine_latin(_ s: String) -> String {
        let map: [Character: Character] = ["۰": "0", "۱": "1", "۲": "2", "۳": "3", "۴": "4", "۵": "5", "۶": "6", "۷": "7", "۸": "8", "۹": "9"]
        return String(s.compactMap { c -> Character? in
            if let d = map[c] { return d }
            return c.isNumber ? c : nil
        })
    }

    /// ledger card «جمع ردیف‌ها»: expenses only — rows 4–6 = 2,500,000 + 300,000 (the 4,000,000 reward on row 5 and the
    /// تنخواه rows 1–2 are never in the sum)
    func testRangeSumCard() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        sleep(2)
        let total = app.staticTexts["range.total"].firstMatch
        for _ in 0..<5 where !(total.exists && total.isHittable) { app.swipeUp() }
        XCTAssertTrue(total.waitForExistence(timeout: 5), "range card on the ledger page")
        XCTAssertTrue((total.label).contains("۳.۷۰۰.۰۰۰"), "all rows, expenses only: \(total.label)")
        let plus = app.buttons["range.from.plus"].firstMatch
        for _ in 0..<3 { tap(plus, "from +1") }
        sleep(1)
        XCTAssertTrue(app.staticTexts["range.total"].firstMatch.label.contains("۲.۸۰۰.۰۰۰"), "rows 4–6: \(app.staticTexts["range.total"].firstMatch.label)")
        // the number pad has no key to close it: the «بستن» chip above it does
        let toField = app.textFields["range.to"].firstMatch
        bringAboveDock(toField)
        toField.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4), "number pad open")
        let close = app.buttons["keyboard.close"].firstMatch
        if !close.waitForExistence(timeout: 4) { dumpTree("no «بستن» on the number pad") }
        XCTAssertTrue(close.exists, "«بستن» on the number pad")
        shot("keyboard-close-chip")
        close.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 4), .completed, "keyboard closed")
        alive("range card")
    }

    /// audit #1: a damaged database opens read-only with a clear message instead of an empty ledger that saves over it
    func testUnreadableDataOpensReadOnly() {
        app.terminate()
        app.launchEnvironment["UITEST_CORRUPT"] = "1"
        app.launch()
        let msg = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "خوانده نشدند")).firstMatch
        XCTAssertTrue(msg.waitForExistence(timeout: 8), "read-only message shown")
        tap(app.buttons["باشه"].firstMatch, "dismiss read-only message")
        alive("read-only mode")
    }

    /// backup policy: a backup with its SHA-256 is made, and the health screen restores it into a throw-away database
    func testBackupHealthCheck() {
        app.terminate()
        app.launchEnvironment["UITEST_OPEN"] = "health"
        app.launch()
        let run = app.buttons["backup.health.run"].firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 8), "health screen opened")
        let deadline = Date().addingTimeInterval(6)
        while !run.isEnabled && Date() < deadline { sleep(1) }
        tap(run, "check all backups")
        let summary = app.descendants(matching: .any).matching(identifier: "backup.health.summary").firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 15), "results shown")
        XCTAssertFalse(app.images["xmark.octagon.fill"].exists, "no backup failed")
        alive("backup health")
    }

    /// stage 3: how long the main screens take with 20,000 synthetic rows (Debug build on the simulator — the numbers
    /// are for comparing before / after, not the speed of a phone). Printed as «PERF-UI|<step>|<seconds>».
    /// what is on screen at a step of the performance run (app-side launch phases, alerts, a screenshot)
    private func report(_ step: String) {
        shot("perf-" + step)
        let perf = app.descendants(matching: .any).matching(identifier: "debug.perf").firstMatch
        if perf.exists { print("PERF-UI|app phases (ms)|" + perf.label) }
        for a in app.alerts.allElementsBoundByIndex { print("PERF-UI|alert at \(step)|" + a.label) }
        print("PERF-UI|sheets at \(step)|\(app.sheets.count) hittable-dock=\(app.buttons["دفتر حساب"].firstMatch.isHittable)")
        print("PERFTREE-BEGIN \(step)\n" + String(app.debugDescription.prefix(6000)) + "\nPERFTREE-END")
    }

    func testPerformanceWithTwentyThousandRows() {
        app.terminate()
        app.launchEnvironment["UITEST_SYNTH"] = "20000"
        // each step is timed from just before its tap: a tap returns only when the app is idle again, so the
        // drawing of the new page is inside the number
        func time(_ step: String, since t: Date, timeout: TimeInterval = 120, _ until: () -> Bool) {
            while !until() && Date().timeIntervalSince(t) < timeout { usleep(50_000) }
            let s = Date().timeIntervalSince(t)
            print(String(format: "PERF-UI|%@|%.2f%@", step, s, until() ? "" : " (timeout)"))
        }
        /// a coordinate tap (no element re-check after the event, which a long page drawing can trip)
        func press(_ e: XCUIElement) { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        let start = Date()
        app.launch()
        let ledgerTab = app.buttons["دفتر حساب"].firstMatch
        time("launch → home (incl. launch)", since: start) { ledgerTab.exists && ledgerTab.isHittable }
        report("launch")

        var t0 = Date()
        press(ledgerTab)
        let pdf = app.buttons.matching(identifier: "pdf").firstMatch
        time("open ledger page", since: t0) { pdf.exists }
        report("ledger")
        // «یادآوری‌ها» is measured last: with 1,000 checks drawn at once its accessibility tree is so large that
        // XCUITest's own check before the next tap times out (the page itself is drawn — see its number)
        for name in ["شخصی", "کیف کارت"] {
            let tab = app.buttons[name].firstMatch
            guard tab.waitForExistence(timeout: 30) else { print("PERF-UI|open \(name)|skipped (no tab)"); continue }
            t0 = Date()
            press(tab)
            time("open " + name, since: t0, timeout: 60) { tab.exists }
        }
        t0 = Date()
        press(app.buttons["دفتر حساب"].firstMatch)
        time("back to ledger", since: t0) { pdf.exists }
        // a slow page is reported (timeout above), not turned into a failure of the whole suite
        if pdf.exists {
            for _ in 0..<4 where !(pdf.exists && pdf.isHittable) { app.swipeUp() }
            t0 = Date()
            pdf.tap()
            let share = app.descendants(matching: .any).matching(NSPredicate(format:
                "identifier == 'ActivityListView' OR label == 'Copy' OR label == 'Save to Files' OR label == 'AirDrop'")).firstMatch
            time("ledger PDF → share sheet", since: t0) { share.exists }
            if share.exists { app.swipeDown(); sleep(1) }
            if app.buttons["Close"].exists { app.buttons["Close"].tap() }
        } else {
            print("PERF-UI|ledger PDF → share sheet|skipped (page not drawn)")
        }

        // Excel of this ledger, from «گزارش‌ها» (opens on the ledger it was opened from)
        let reports = app.buttons["گزارش‌ها"].firstMatch
        if reports.waitForExistence(timeout: 10) {
            t0 = Date()
            press(reports)
            let excel = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Excel'")).firstMatch
            time("open reports (ledger)", since: t0, timeout: 180) { excel.exists }   // 20k rows, Debug: slow and very uneven
            if excel.exists {
                for _ in 0..<6 where !excel.isHittable { app.swipeUp() }
                t0 = Date()
                excel.tap()
                let share = app.descendants(matching: .any).matching(NSPredicate(format:
                    "identifier == 'ActivityListView' OR label == 'Copy' OR label == 'Save to Files' OR label == 'AirDrop'")).firstMatch
                time("ledger Excel → share sheet", since: t0, timeout: 60) { share.exists }
                XCTAssertTrue(share.exists, "Excel share sheet")
                XCTAssertFalse(labelled("ساخته نشد").exists, "Excel failed")
                if share.exists { app.swipeDown(); sleep(1) }
                if app.buttons["Close"].exists { app.buttons["Close"].tap() }
            } else {
                XCTFail("no Excel button on the reports page")
            }
        } else {
            XCTFail("no reports button")
        }

        t0 = Date()
        press(app.buttons["خانه"].firstMatch)
        let search = app.buttons["search"].firstMatch
        time("back to home", since: t0) { search.exists && search.isHittable }
        guard search.exists else { print("PERF-UI|search|skipped (home not drawn)"); return }
        t0 = Date()
        search.tap()
        let field = app.textFields["search.field"].firstMatch
        time("open search", since: t0) { field.exists }
        field.tap()
        t0 = Date()                                              // typing included: the search runs on each letter
        field.typeText("سیمان")
        let result = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "نتیجه در")).firstMatch
        time("type «سیمان» → results", since: t0) { result.exists }
        if app.keyboards.count > 0 { app.swipeDown() }           // keyboard away so the dock can be tapped
        let back = app.navigationBars.buttons.firstMatch
        if back.exists && back.isHittable { back.tap() }         // leave search (a pushed page)
        let rem = app.buttons["یادآوری‌ها"].firstMatch
        if !(rem.exists && rem.isHittable) { print("PERF-UI|open یادآوری‌ها|skipped (dock not reachable)") }
        if rem.exists && rem.isHittable {
            t0 = Date()
            press(rem)
            time("open یادآوری‌ها (1,000 checks)", since: t0, timeout: 60) { rem.exists }
        }
        alive("performance run")
    }

    /// stage 3: a change leaves the end-of-day backup pending (start-of-day is written before the change, at once);
    /// the app is closed before the backup is due, and the next launch writes it
    func testPendingBackupCompletesOnNextLaunch() {
        app.terminate()
        app.launchEnvironment["UITEST_MUTATE"] = "1"
        app.launchEnvironment["UITEST_BACKUP_DELAY"] = "120"
        app.launch()
        let note = app.descendants(matching: .any).matching(identifier: "debug.backupNote").firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10), "debug note")
        XCTAssertTrue(note.label.contains("startOfDay=true"), "start-of-day copy written before the change: \(note.label)")
        XCTAssertTrue(note.label.contains("pending=true"), "the end-of-day backup is pending: \(note.label)")
        app.terminate()                                     // closed before the 120 s are up

        app.launchEnvironment["UITEST_MUTATE"] = nil
        app.launchEnvironment["UITEST_BACKUP_DELAY"] = nil
        app.launch()
        let after = app.descendants(matching: .any).matching(identifier: "debug.backupNote").firstMatch
        XCTAssertTrue(after.waitForExistence(timeout: 10), "debug note after relaunch")
        XCTAssertTrue(after.label.contains("pendingCompleted"), "the next launch wrote the pending backup: \(after.label)")
    }

    /// «نیازمند توجه»: an old backup is reported and its row opens «پشتیبان و داده‌ها».
    /// The time of the last backup is pinned by a launch argument (it outranks what the app writes), so the
    /// backup the app makes on launch does not hide the warning; the app's backup code is not touched.
    func testOldBackupWarningOpensBackupPage() {
        app.terminate()
        app.launchArguments += ["-backup.lastAt", "1000"]
        app.launch()
        let row = app.descendants(matching: .any).matching(identifier: "attention.backup-stale").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "old-backup warning on the home screen")
        XCTAssertTrue(row.label.contains("پشتیبان تازه‌ای گرفته نشده"), row.label)
        shot("backup-warning")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let backupNow = labelled("پشتیبان‌گیری همین الان")
        XCTAssertTrue(backupNow.waitForExistence(timeout: 8), "«پشتیبان و داده‌ها» opened")
        XCTAssertTrue(app.navigationBars["پشتیبان و داده‌ها"].exists, "page title")   // lower rows are not drawn yet
        shot("backup-page-from-warning")
        alive("backup warning")
    }

    /// a fresh, healthy backup: no backup warning at all
    func testNoBackupWarningWhenBackupIsFresh() {
        // the app writes today's backup seconds after opening; the warning waits and looks again before showing
        sleep(10)
        let any = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'attention.backup-'")).firstMatch
        if any.exists { print("BACKUP-WARNING " + any.identifier + " " + any.label); dumpTree("unexpected backup warning") }
        XCTAssertFalse(any.exists, "no backup warning with a fresh backup")
        XCTAssertTrue(labelled("فعلاً موردی نیست").exists, "attention card is empty")
        alive("fresh backup")
    }

    /// settings, tidied: one «ظاهر و صفحه‌ی خانه» page; «پشتیبان و داده‌ها» in groups, every option still there
    func testSettingsGroups() {
        let gear = app.buttons["settings"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        sleep(1)
        gear.tap()
        let look = labelled("ظاهر و صفحه‌ی خانه")
        XCTAssertTrue(look.waitForExistence(timeout: 6), "one row for appearance and home")
        XCTAssertFalse(app.staticTexts["ظاهر"].exists, "no separate «ظاهر» row")
        shot("settings-hub")
        look.tap()
        XCTAssertTrue(app.navigationBars["ظاهر و صفحه‌ی خانه"].waitForExistence(timeout: 5), "appearance page")
        XCTAssertTrue(labelled("رنگ اصلی").exists, "palette")
        let widgets = labelled("ویجت‌های خانه")
        for _ in 0..<4 where !widgets.exists { app.swipeUp() }
        XCTAssertTrue(widgets.exists, "home widgets on the same page")
        XCTAssertTrue(labelled("جمله‌های انگیزشی").exists, "quotes on the same page")
        widgets.tap()
        XCTAssertTrue(app.navigationBars["ویجت‌های خانه"].waitForExistence(timeout: 5), "widgets page opens")
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)
        app.navigationBars.buttons.firstMatch.tap()

        let data = labelled("پشتیبان و داده‌ها")
        XCTAssertTrue(data.waitForExistence(timeout: 5))
        data.tap()
        XCTAssertTrue(app.navigationBars["پشتیبان و داده‌ها"].waitForExistence(timeout: 5), "data page")
        for t in ["وضعیت پشتیبان", "آخرین پشتیبان", "بررسی سلامت بکاپ‌ها", "پشتیبان‌گیری همین الان"] {
            XCTAssertTrue(labelled(t).exists, "missing: \(t)")
        }
        shot("settings-data-top")
        let wipe = labelled("پاک‌سازی (هیستوری یادگیری / همه‌ی اطلاعات)")
        for _ in 0..<5 where !(wipe.exists && wipe.isHittable) { app.swipeUp() }
        for t in ["خروجی پشتیبان کامل", "ورود دوباره‌ی پشتیبان", "پشتیبان و بازیابی هر بخش جداگانه", "حذف اطلاعات"] {
            XCTAssertTrue(labelled(t).exists, "missing: \(t)")
        }
        shot("settings-data-bottom")
        wipe.tap()
        XCTAssertTrue(app.navigationBars["پاک‌سازی"].waitForExistence(timeout: 5), "delete page opens (nothing pressed)")
        XCTAssertTrue(labelled("پاک کردن تمامی اطلاعات اپ").exists)
        alive("settings groups")
    }

    /// wallet: «اشتراک به صورت عکس» → «Save Image». Saving to Photos needs NSPhotoLibraryAddUsageDescription;
    /// without it iOS stops the app. With it, iOS asks for permission and the app keeps running.
    func testCardImageSaveToPhotosDoesNotCrash() {
        tap(app.buttons["کیف کارت"].firstMatch, "dock cards")
        let card = labelled("بانک ملت")
        XCTAssertTrue(card.waitForExistence(timeout: 8), "card")
        menu(card, "اشتراک به صورت عکس", "share as image")
        let save = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save Image' OR label == 'ذخیره‌ی تصویر'")).firstMatch
        if !save.waitForExistence(timeout: 10) { dumpTree("no Save Image in the share sheet") }
        XCTAssertTrue(save.exists, "Save Image")
        save.tap()
        // the system's Photos permission question (from SpringBoard), if it comes
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        if alert.waitForExistence(timeout: 6) {
            print("PHOTOS-ALERT " + alert.label)
            let allow = alert.buttons.matching(NSPredicate(format: "label CONTAINS 'Allow' OR label == 'OK'")).firstMatch
            if allow.exists { allow.tap() } else { alert.buttons.element(boundBy: 0).tap() }
        }
        sleep(3)
        shot("card-image-saved")
        alive("save card image to Photos")
    }

    func testSettingsGearOpens() {
        let gear = app.buttons["settings"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        sleep(2)
        print("GEAR-RESULT exists=\(gear.exists) hittable=\(gear.isHittable) frame=\(gear.frame) enabled=\(gear.isEnabled)")
        gear.tap()
        var opened = labelled("صفحه‌ی خانه").waitForExistence(timeout: 4)
        print("GEAR-RESULT after tap: opened=\(opened)")
        if !opened {
            gear.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.15)
            opened = labelled("صفحه‌ی خانه").waitForExistence(timeout: 4)
            print("GEAR-RESULT after press: opened=\(opened)")
        }
        if !opened {
            let hits = app.descendants(matching: .any).allElementsBoundByIndex
                .filter { $0.exists && $0.frame.contains(gear.frame.center) && $0.frame.width < 500 }
                .prefix(12).map { "\($0.elementType.rawValue):\($0.identifier):\($0.label):\($0.frame)" }
            print("GEAR-RESULT elements under the gear: " + hits.joined(separator: " | "))
        }
        alive("gear")
    }

    /// a ledger expense typed into the form is saved and shows up in the list
    func testAddLedgerExpense() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        sleep(1)
        let add = labelled("ثبت هزینه یا تنخواه")
        for _ in 0..<3 where !(add.exists && add.isHittable) { app.swipeUp() }
        tap(add, "open form")
        let desc = app.textFields["شرح"].firstMatch
        XCTAssertTrue(desc.waitForExistence(timeout: 5), "form did not open")
        desc.tap(); desc.typeText("UITest cement")
        let cat = app.textFields["نوع هزینه"].firstMatch
        cat.tap(); cat.typeText("Materials")
        let sub = app.textFields["زیردسته"].firstMatch
        sub.tap(); sub.typeText("Cement")
        let amount = app.textFields["amount"].firstMatch
        amount.tap(); amount.typeText("120000")
        tap(app.buttons["ذخیره"].firstMatch, "save expense")
        sleep(2)
        alive("after save")
        XCTAssertTrue(labelled("UITest cement").waitForExistence(timeout: 5), "the new row is not in the list")
    }

    /// «ردیف صفر»: the hidden door (hold the form's title), the row is numbered ۰.۱ after row 1 of the list, and no total
    /// moves (the tankhah remainder of the main card stays −700,000); delete from its menu
    func testZeroRowOutsideTotals() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        let box = app.descendants(matching: .any).matching(identifier: "ledger.tankhahRemaining").firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 6), "main card")
        func expect(_ e: XCUIElement, _ figure: String, _ step: String, timeout: TimeInterval = 15) {
            let ok = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", figure), object: e)
            XCTAssertEqual(XCTWaiter().wait(for: [ok], timeout: timeout), .completed, "\(step): \(e.label)")
        }
        expect(box, "−۷۰۰.۰۰۰", "start")

        let add = labelled("ثبت هزینه یا تنخواه")
        for _ in 0..<3 where !(add.exists && add.isHittable) { app.swipeUp() }
        tap(add, "open form")
        let title = app.descendants(matching: .any).matching(identifier: "form.title").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "form title")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "ledger.kind").firstMatch.exists, "a normal form first")
        let header = labelled("ردیف صفر (۰.۱ تا ۰.۹)")
        for _ in 0..<3 where !header.exists {
            title.press(forDuration: 1.2)
            _ = header.waitForExistence(timeout: 3)
        }
        if !header.exists { dumpTree("zero-row door") }
        XCTAssertTrue(header.exists, "holding the title did not open «ردیف صفر»")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "ledger.kind").firstMatch.exists, "no kind picker")
        shot("zero-row-form")
        let desc = app.textFields["شرح"].firstMatch
        desc.tap(); desc.typeText("UITest zero row")
        let amount = app.textFields["amount"].firstMatch
        amount.tap(); amount.typeText("500000")
        tap(app.buttons["ذخیره"].firstMatch, "save zero row")
        sleep(2)
        alive("after save")
        expect(box, "−۷۰۰.۰۰۰", "the zero row is not in the expenses")

        // in the transactions card, after row 1, numbered ۰.۱
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "همه")).firstMatch
        if all.waitForExistence(timeout: 5) { bringAboveDock(all); all.tap(); sleep(1) }
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND NOT (label CONTAINS %@)", "UITest zero row", "«")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6), "the zero row is not in the list")
        XCTAssertTrue(labelled("#۰.۱").exists, "number ۰.۱")
        XCTAssertTrue(labelled("ردیف‌های صفر — جزو جمع نیستند").exists, "its label in the list")
        bringAboveDock(row)
        shot("zero-row-list")

        // its menu has only edit and delete
        let del = app.buttons["حذف"].firstMatch
        for _ in 0..<3 where !del.exists {
            row.press(forDuration: 1.6)
            if del.waitForExistence(timeout: 3) { break }
            if app.buttons["انصراف"].exists { app.buttons["انصراف"].firstMatch.tap(); sleep(1) }
            bringAboveDock(row)
        }
        XCTAssertFalse(app.buttons["انتخاب"].exists, "a zero row is never picked")
        tap(del, "delete zero row")
        sleep(2)
        XCTAssertFalse(labelled("UITest zero row").exists, "the zero row is still there")
        expect(box, "−۷۰۰.۰۰۰", "after delete")
    }

    /// «مانده تنخواه» on the ledger's main card: −700,000 for the fixture (tankhah 7,000,000; expenses 7,700,000, as in
    /// the PDF), and it follows add, edit and delete at once
    func testTankhahRemainingOnLedgerCard() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        let box = app.descendants(matching: .any).matching(identifier: "ledger.tankhahRemaining").firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 6), "tankhah remainder on the main card")
        func expect(_ figure: String, _ step: String) {
            let p = NSPredicate(format: "label CONTAINS %@", figure)
            let ok = XCTNSPredicateExpectation(predicate: p, object: box)
            XCTAssertEqual(XCTWaiter().wait(for: [ok], timeout: 5), .completed, "\(step): \(box.label)")
        }
        expect("−۷۰۰.۰۰۰", "start")

        // add 120,000 → −820,000
        let add = labelled("ثبت هزینه یا تنخواه")
        for _ in 0..<3 where !(add.exists && add.isHittable) { app.swipeUp() }
        tap(add, "open form")
        let desc = app.textFields["شرح"].firstMatch
        XCTAssertTrue(desc.waitForExistence(timeout: 5), "form did not open")
        desc.tap(); desc.typeText("UITest brick")
        let cat = app.textFields["نوع هزینه"].firstMatch
        cat.tap(); cat.typeText("Materials")
        let sub = app.textFields["زیردسته"].firstMatch
        sub.tap(); sub.typeText("Brick")
        let amount = app.textFields["amount"].firstMatch
        amount.tap(); amount.typeText("120000")
        tap(app.buttons["ذخیره"].firstMatch, "save expense")
        sleep(1)
        for _ in 0..<3 where !box.isHittable { app.swipeDown() }
        expect("−۸۲۰.۰۰۰", "after add")

        // edit it to 220,000 → −920,000
        // the row itself (the «جمع ردیف‌ها» card also names it, as «… تا «UITest brick»»)
        let row = app.descendants(matching: .any).matching(NSPredicate(format:
            "label CONTAINS %@ AND NOT (label CONTAINS %@)", "UITest brick", "«")).firstMatch
        waitForUndoBannerToGo()
        bringAboveDock(row)
        tap(row, "open row")
        let amount2 = app.textFields["amount"].firstMatch
        if !amount2.waitForExistence(timeout: 5) { dumpTree("open row") }
        XCTAssertTrue(amount2.exists, "edit form did not open")
        clearField(amount2)
        amount2.typeText("220000")
        tap(app.buttons["ذخیره"].firstMatch, "save edit")
        sleep(1)
        expect("−۹۲۰.۰۰۰", "after edit")

        // delete it → −700,000
        waitForUndoBannerToGo()
        bringAboveDock(row)
        row.press(forDuration: 1.2)
        tap(app.buttons["حذف"].firstMatch, "delete row")
        sleep(1)
        expect("−۷۰۰.۰۰۰", "after delete")
        alive("tankhah remainder")
    }

    /// «ثبت مشابه»: the form opens filled from the row, dated today; cancel saves nothing; ✓ adds one new row
    /// through the normal add (the tankhah remainder moves by exactly the copied amount)
    func testDuplicateRow() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        let box = app.descendants(matching: .any).matching(identifier: "ledger.tankhahRemaining").firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 6), "main card")
        func expect(_ figure: String, _ step: String) {
            let ok = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", figure), object: box)
            XCTAssertEqual(XCTWaiter().wait(for: [ok], timeout: 5), .completed, "\(step): \(box.label)")
        }
        expect("−۷۰۰.۰۰۰", "start")
        let rows = app.descendants(matching: .any).matching(NSPredicate(format:
            "label CONTAINS %@ AND NOT (label CONTAINS %@)", "میلگرد", "«"))
        let row = rows.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "row «میلگرد»")
        let before = rows.count
        func latin(_ s: String) -> String {
            String(s.compactMap { c -> Character? in
                if let v = "۰۱۲۳۴۵۶۷۸۹".firstIndex(of: c) { return Character(String("۰۱۲۳۴۵۶۷۸۹".distance(from: "۰۱۲۳۴۵۶۷۸۹".startIndex, to: v))) }
                return c.isASCII && c.isNumber ? c : nil
            })
        }
        func openCopy(_ step: String) {
            waitForUndoBannerToGo()
            bringAboveDock(row)
            print("DUP-PRESS \(step) frame=\(row.frame) type=\(row.elementType.rawValue) label=\(row.label)")
            row.press(forDuration: 1.2)
            let item = app.buttons["ثبت مشابه"].firstMatch
            if !item.waitForExistence(timeout: 4) {
                shot("duplicate-menu-missing")
                dumpTree("no «ثبت مشابه» after a long press (\(step))")
            }
            tap(item, step)
            XCTAssertTrue(app.navigationBars["ثبت مشابه"].waitForExistence(timeout: 5), "copy form title")
        }

        // 1) the form is filled from the row; cancel → nothing saved
        openCopy("open copy")
        XCTAssertEqual(app.textFields["شرح"].firstMatch.value as? String, "میلگرد", "description")
        XCTAssertEqual(app.textFields["نوع هزینه"].firstMatch.value as? String, "مصالح", "category")
        XCTAssertEqual(app.textFields["زیردسته"].firstMatch.value as? String, "آهن", "subcategory")
        XCTAssertEqual(latin(app.textFields["amount"].firstMatch.value as? String ?? ""), "2500000", "amount")
        shot("duplicate-form")
        tap(app.buttons["انصراف"].firstMatch, "cancel copy")
        sleep(1)
        expect("−۷۰۰.۰۰۰", "after cancel")
        XCTAssertEqual(rows.count, before, "cancel saved nothing")

        // 2) ✓ → one new row of 2,500,000 (remainder −700,000 → −3,200,000); the old row stays
        openCopy("open copy again")
        tap(app.buttons["ذخیره"].firstMatch, "save copy")
        sleep(1)
        for _ in 0..<3 where !box.isHittable { app.swipeDown() }
        expect("−۳.۲۰۰.۰۰۰", "after save")
        XCTAssertGreaterThan(rows.count, before, "a new row")
        for i in 0..<min(rows.count, 4) { print("DUP-ROW " + rows.element(boundBy: i).label) }
        shot("duplicate-saved")
        alive("duplicate row")
    }

    /// the home «دفترها» tile: the tankhah remainder, the same figure as the ledger's main card; red when negative,
    /// green when positive, absent for a ledger without tankhah
    func testTankhahRemainderOnHomeTile() {
        let pill = app.descendants(matching: .any).matching(identifier: "home.tankhah.a1").firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 8), "tankhah on the home tile")
        XCTAssertTrue(pill.label.contains("−۷۰۰.۰۰۰"), "negative: \(pill.label)")
        shot("home-tankhah-negative")
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        let box = app.descendants(matching: .any).matching(identifier: "ledger.tankhahRemaining").firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 6), "ledger card")
        XCTAssertTrue(box.label.contains("−۷۰۰.۰۰۰"), "same figure on the ledger card: \(box.label)")

        // positive: without the 4,000,000 reward row → 7,000,000 − 3,700,000 = 3,300,000
        app.terminate()
        let positive = Self.fixture.split(separator: "\n").filter { !$0.contains("\"id\": \"e6\"") }.joined(separator: "\n")
        app.launchEnvironment["UITEST_STATE"] = positive
        app.launch()
        XCTAssertTrue(pill.waitForExistence(timeout: 8), "tankhah on the home tile (positive)")
        XCTAssertTrue(pill.label.contains("۳.۳۰۰.۰۰۰") && !pill.label.contains("−"), "positive: \(pill.label)")
        shot("home-tankhah-positive")

        // no tankhah: nothing on the tile
        app.terminate()
        let noTankhah = Self.fixture.split(separator: "\n").filter { !$0.contains("\"type\": \"tankhah\"") }.joined(separator: "\n")
            .replacingOccurrences(of: ",\\s*\\]", with: "]", options: .regularExpression)
        app.launchEnvironment["UITEST_STATE"] = noTankhah
        app.launch()
        XCTAssertTrue(labelled("پروژه آزمایشی").waitForExistence(timeout: 8), "home tile")
        sleep(1)
        XCTAssertFalse(pill.exists, "no tankhah on a ledger without tankhah")
        alive("home tankhah")
    }

    /// transactions card «انتخاب»: pick rows (check marks, a bar with the count and sum); long-press a picked row →
    /// only «ورود به ماشین حساب» and «حذف»; the calculator adds the picked rows and a typed commission percent;
    /// delete asks first, counts down 5 s (cancel keeps everything), then removes exactly the picked rows
    func testPickRowsCalculatorAndBulkDelete() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        let box = app.descendants(matching: .any).matching(identifier: "ledger.tankhahRemaining").firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 6), "main card")
        func expect(_ e: XCUIElement, _ figure: String, _ step: String, timeout: TimeInterval = 15) {
            let ok = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", figure), object: e)
            XCTAssertEqual(XCTWaiter().wait(for: [ok], timeout: timeout), .completed, "\(step): \(e.label)")
        }
        expect(box, "−۷۰۰.۰۰۰", "start", timeout: 15)
        func rowEl(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND NOT (label CONTAINS %@)", text, "«")).firstMatch
        }
        let steel = rowEl("میلگرد"), lunch = rowEl("نهار کارگران"), reward = rowEl("پاداش ویژه")
        XCTAssertTrue(steel.waitForExistence(timeout: 5))
        waitForUndoBannerToGo()

        // 1) «انتخاب» from the menu, then a tap adds another row
        bringAboveDock(steel)
        menu(steel, "انتخاب", "menu «انتخاب»")
        let summary = app.descendants(matching: .any).matching(identifier: "pick.summary").firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5), "selection bar")
        expect(summary, "۱ ردیف", "one picked")
        bringAboveDock(lunch)
        lunch.tap()
        expect(summary, "۲ ردیف", "two picked")
        bringAboveDock(reward)
        reward.tap()
        expect(summary, "۳ ردیف", "three picked")
        expect(summary, "۲.۸۰۰.۰۰۰", "sum of the picked rows: expenses only, the reward is not in it")
        let ticks = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'pick.' AND label == 'انتخاب‌شده'"))
        XCTAssertEqual(ticks.count, 3, "three check marks")
        shot("picked-rows")

        // 2) a picked row's menu: only the calculator and delete
        bringAboveDock(steel)
        let toCalc = app.buttons["ورود به ماشین حساب"].firstMatch
        for _ in 0..<3 where !toCalc.exists {
            // a long press taken as a tap un-picks the row: pick it again first
            if !summary.label.contains("۳ ردیف") { steel.tap(); sleep(1) }
            bringAboveDock(steel)
            steel.press(forDuration: 1.6)
            _ = toCalc.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(toCalc.exists, "«ورود به ماشین حساب»")
        let delItem = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "ردیف انتخابی")).firstMatch
        XCTAssertTrue(delItem.exists, "«حذف … ردیف انتخابی»")
        print("PICK-MENU summary=" + summary.label + " delete=" + delItem.label)
        if !delItem.label.contains("۳") { dumpTree("picked-row menu") }
        XCTAssertTrue(delItem.label.contains("حذف ۳ ردیف"), delItem.label)
        XCTAssertTrue(app.buttons["لغو انتخاب"].exists, "«لغو انتخاب»")
        XCTAssertFalse(app.buttons["ویرایش"].exists, "no «ویرایش» on a picked row")
        toCalc.tap()
        XCTAssertTrue(app.navigationBars["ماشین حساب"].waitForExistence(timeout: 5), "calculator")
        let picksTotal = app.staticTexts["calc.total"].firstMatch
        XCTAssertTrue(picksTotal.waitForExistence(timeout: 4), "the calculator holds the picked rows")
        XCTAssertTrue(picksTotal.label.contains("۲.۸۰۰.۰۰۰"), "expenses only: \(picksTotal.label)")
        XCTAssertTrue(labelled("این‌ها جزو جمع نیستند").exists, "the reward is listed apart")
        let pct = app.textFields["calc.percent"].firstMatch
        XCTAssertTrue(pct.waitForExistence(timeout: 4))
        pct.tap(); pct.typeText("10")
        expect(app.staticTexts["calc.commission"].firstMatch, "۲۸۰.۰۰۰", "commission 10% of 2,800,000")
        expect(app.staticTexts["calc.totalWithCommission"].firstMatch, "۳.۰۸۰.۰۰۰", "with commission")
        let kb = app.buttons["keyboard.close"].firstMatch
        if kb.waitForExistence(timeout: 3) { kb.tap() }
        shot("calculator-picked")
        tap(app.buttons["calc.close"].firstMatch, "close calculator")
        sleep(1)
        expect(box, "−۷۰۰.۰۰۰", "the calculator saved nothing")

        // 3) delete: warning → countdown → cancel keeps everything
        func askDelete() {
            let del = app.buttons["pick.delete"].firstMatch
            XCTAssertTrue(del.waitForExistence(timeout: 4))
            del.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 4), "warning first")
            XCTAssertTrue(alert.label.contains("حذف ۳ ردیف"), alert.label)
            alert.buttons["حذف"].tap()
        }
        askDelete()
        let count = app.staticTexts["delete.countdown"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 3), "countdown")
        shot("delete-countdown")
        app.buttons["delete.cancel"].firstMatch.tap()
        sleep(6)
        expect(box, "−۷۰۰.۰۰۰", "cancelled: nothing deleted")
        XCTAssertTrue(steel.exists && lunch.exists && reward.exists, "rows kept")
        expect(summary, "۳ ردیف", "still picked")

        // 4) delete for real: after 5 s exactly the three rows go (7,000,000 − 900,000 = 6,100,000)
        askDelete()
        XCTAssertTrue(count.waitForExistence(timeout: 3))
        expect(box, "۶.۱۰۰.۰۰۰", "deleted after the countdown", timeout: 30)
        XCTAssertFalse(box.label.contains("−"), box.label)
        XCTAssertFalse(rowEl("میلگرد").exists, "row «میلگرد» gone")
        XCTAssertFalse(rowEl("نهار کارگران").exists, "row «نهار کارگران» gone")
        XCTAssertFalse(rowEl("پاداش ویژه").exists, "row «پاداش ویژه» gone")
        XCTAssertTrue(rowEl("سیمان تیپ دو").exists, "other rows stay")
        XCTAssertFalse(summary.exists, "selection cleared")
        shot("deleted-picked")
        alive("pick rows")
    }

    /// diagnosis: the ledger in the state left by the bulk-delete test (one category left), drawn from the start
    func testLedgerWithOneCategoryLeft() {
        app.terminate()
        let one = Self.fixture.split(separator: "\n").filter { l in !["\"e2\"", "\"e3\"", "\"e6\""].contains { l.contains("\"id\": " + $0) } }
            .joined(separator: "\n")
        app.launchEnvironment["UITEST_STATE"] = one
        app.launch()
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        sleep(2)
        for _ in 0..<5 { app.swipeUp() }
        sleep(2)
        alive("ledger with one category")
    }

    /// diagnosis: the same three rows deleted one by one from the row menu (no bulk delete)
    func testDeleteThreeRowsOneByOne() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        for name in ["میلگرد", "نهار کارگران", "پاداش ویژه"] {
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND NOT (label CONTAINS %@)", name, "«")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 6), name)
            waitForUndoBannerToGo()
            bringAboveDock(row)
            menu(row, "حذف", "delete " + name)
            sleep(2)
            alive("after deleting " + name)
        }
        for _ in 0..<5 { app.swipeUp() }
        sleep(2)
        alive("three rows deleted one by one")
    }

    /// long-press until the menu item shows (the simulator sometimes takes a long press as a tap or a scroll)
    private func menu(_ el: XCUIElement, _ item: String, _ step: String) {
        let button = app.buttons[item].firstMatch
        for attempt in 0..<3 {
            if attempt > 0 {
                if app.buttons["Close"].exists { app.buttons["Close"].tap() }
                sleep(1)
                bringAboveDock(el)
            }
            el.press(forDuration: 1.6)
            if button.waitForExistence(timeout: 3) { break }
            // a long press taken as a tap opened the row's form: close it and try again
            if app.navigationBars["ویرایش"].exists { app.buttons["انصراف"].firstMatch.tap(); sleep(1) }
        }
        tap(button, step)
    }

    /// leaving a selection: the bar's «لغو» and the picked row's «لغو انتخاب»
    func testCancelSelection() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        let steel = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND NOT (label CONTAINS %@)", "میلگرد", "«")).firstMatch
        XCTAssertTrue(steel.waitForExistence(timeout: 6))
        waitForUndoBannerToGo()
        let summary = app.descendants(matching: .any).matching(identifier: "pick.summary").firstMatch
        func pick() {
            bringAboveDock(steel)
            menu(steel, "انتخاب", "menu «انتخاب»")
            XCTAssertTrue(summary.waitForExistence(timeout: 5), "selection bar")
        }
        pick()
        tap(app.buttons["pick.cancel"].firstMatch, "bar «لغو»")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: summary)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 15), .completed, "selection ended by «لغو»")
        pick()
        bringAboveDock(steel)
        menu(steel, "لغو انتخاب", "menu «لغو انتخاب»")
        let gone2 = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: summary)
        XCTAssertEqual(XCTWaiter().wait(for: [gone2], timeout: 15), .completed, "selection ended from the menu")
        alive("cancel selection")
    }

    /// every ledger card can be taken off and put back from the edit page (here: the calculator card)
    func testDeckRemoveAndAddCard() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        let edit = app.buttons["deck.edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 6), "edit button")
        edit.tap()
        let remove = app.buttons["deck.remove.rangeSum"].firstMatch
        for _ in 0..<4 where !(remove.exists && remove.isHittable) { app.swipeUp() }
        XCTAssertTrue(remove.exists, "«−» on the calculator card")
        for id in ["hero", "rangeSum", "transactions", "commission"] {
            print("DECK " + id + " removable=\(app.buttons["deck.remove." + id].exists)")
        }
        remove.tap()
        sleep(1)
        XCTAssertFalse(app.buttons["deck.remove.rangeSum"].exists, "taken off")
        for _ in 0..<4 { app.swipeDown() }
        tap(app.buttons["افزودن کارت"].firstMatch, "«افزودن کارت»")
        tap(app.buttons["جمع ردیف‌ها (ماشین حساب)"].firstMatch, "put the calculator back")
        sleep(1)
        for _ in 0..<4 where !app.buttons["deck.remove.rangeSum"].exists { app.swipeUp() }
        XCTAssertTrue(app.buttons["deck.remove.rangeSum"].exists, "back on the page")
        tap(edit, "done")
        sleep(1)
        let total = app.staticTexts["range.total"].firstMatch
        for _ in 0..<5 where !total.exists { app.swipeUp() }
        XCTAssertTrue(total.exists, "the calculator card is on the ledger page again")
        alive("deck remove/add")
    }

    /// a ledger without tankhah: the main card looks as before (no tankhah remainder)
    func testNoTankhahRemainderWithoutTankhah() {
        app.terminate()
        let noTankhah = Self.fixture.split(separator: "\n").filter { !$0.contains("\"type\": \"tankhah\"") }.joined(separator: "\n")
            .replacingOccurrences(of: ",\\s*\\]", with: "]", options: .regularExpression)     // no comma left before «]»
        app.launchEnvironment["UITEST_STATE"] = noTankhah
        app.launch()
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        XCTAssertTrue(labelled("جمع هزینه‌ها").waitForExistence(timeout: 6), "main card")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "ledger.tankhahRemaining").firstMatch.exists,
                       "no tankhah remainder on a ledger without tankhah")
    }

    /// building a PDF from a card (category breakdown / transactions) works and opens the share sheet
    func testPDFExportFromLedger() {
        tap(app.buttons["دفتر حساب"].firstMatch, "dock ledger")
        sleep(2)
        let pdf = app.buttons.matching(identifier: "pdf").firstMatch
        for _ in 0..<4 where !(pdf.exists && pdf.isHittable) { app.swipeUp() }
        tap(pdf, "pdf button")
        sleep(6)
        alive("after pdf")
        XCTAssertFalse(labelled("PDF ساخته نشد").exists, "PDF failed")
    }

    /// section backup screen: JSON and text copies are made without errors
    func testSectionBackupExports() {
        app.terminate()
        app.launchEnvironment["UITEST_OPEN"] = "backup"
        app.launch()
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "خروجی JSON")).firstMatch, "json export")
        sleep(2)
        alive("after json")
        XCTAssertFalse(labelled("فایل ساخته نشد").exists)
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
