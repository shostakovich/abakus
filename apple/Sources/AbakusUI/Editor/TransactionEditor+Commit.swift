import AbakusCore
import Foundation
import SwiftUI

struct FocusMove: Hashable {
    var after: EditorFieldID
    var backward: Bool
}

extension TransactionEditor {
    static let invalidDateTitle = "Ungültiges Datum"

    @discardableResult
    func commit(_ field: EditorFieldID, reason: CommitReason) -> FocusMove? {
        if let subId = field.subId { return commitSub(subId, column: field.column, reason: reason) }
        switch field.column {
        case .account: return commitAccount(reason: reason)
        case .date: commitDate()
        case .payee: return commitPayee(reason: reason)
        case .category: return commitCategory(reason: reason)
        case .memo:
            clone.memo = text(field).isEmpty ? nil : text(field)
        case .amount: commitAmount(field)
        }
        return nil
    }

    func apply(_ move: FocusMove) {
        let target = tabOrder.contains(.field(move.after)) ? move.after : EditorFieldID.main(.payee)
        moveFocus(after: target, backward: move.backward)
    }

    private func moveAfter(_ field: EditorFieldID, _ reason: CommitReason) -> FocusMove? {
        guard case .clickedItem(let backward) = reason else { return nil }
        return FocusMove(after: field, backward: backward)
    }

    /// An unreadable or far-off date reverts and blocks the next save.
    private func commitDate() {
        let field = EditorFieldID.main(.date)
        let typed = text(field).trimmingCharacters(in: .whitespaces)
        let formatter = formatter
        guard !typed.isEmpty else {
            setText(field, formatter.dateShort(clone.date))
            return
        }
        if let date = formatter.parseDate(typed, today: today) {
            if let refusal = dateRefusal(date, shownAs: typed) {
                rejectDate(refusal)
                return
            }
            clone.date = date
            setText(field, formatter.dateShort(date))
            return
        }
        rejectDate(
            "Nicht verstanden: „<b>\(String(typed.prefix(12)))</b>“<br/>Datum im Format "
                + "<b>\(formatter.shortDatePattern)</b> eingeben.")
    }

    func dateRefusal(_ date: DateWithoutTime, shownAs text: String) -> String? {
        if isScheduled && date < today {
            return "Datum außerhalb des Bereichs: „<b>\(text)</b>“<br/>Geplante Buchungen beginnen frühestens heute."
        }
        guard abs(today.days(until: date)) > 10 * 365 else { return nil }
        return "Datum außerhalb des Bereichs: „<b>\(text)</b>“<br/>Das Datum muss innerhalb von 10 Jahren um heute "
            + "liegen."
    }

    func rejectDate(_ message: String) {
        setText(.main(.date), formatter.dateShort(clone.date))
        dateCallout = EditorDateCallout(title: Self.invalidDateTitle, message: message)
        blockNextSave = true
        refocusRequest = .main(.date)
    }

    private func commitAccount(reason: CommitReason) -> FocusMove? {
        let field = EditorFieldID.main(.account)
        let typed = text(field).trimmingCharacters(in: .whitespaces).lowercased()
        let candidates = catalog.accountItems(for: clone).compactMap { item -> Account? in
            guard case .account(let id) = item.kind else { return nil }
            return budget.account(withId: id)
        }
        if let chosen = candidates.first(where: { $0.name.lowercased() == typed }) {
            clone.accountId = chosen.id
        }
        setText(field, budget.account(withId: clone.accountId)?.name ?? "")
        return moveAfter(field, reason)
    }

    private func commitPayee(reason: CommitReason) -> FocusMove? {
        let field = EditorFieldID.main(.payee)
        let typed = text(field).trimmingCharacters(in: .whitespaces)
        var skipCategory = false
        var prompt = Self.categoryPrompt
        let lockedToSplit = mode == .existing && budget.isTransferFromSplit(original)
        if Payee.isTransferPayeeName(typed) {
            let name = Payee.transferTargetAccountName(typed) ?? ""
            if isSplitMode { return refusePayee(.splitCannotBeTransfer) }
            if lockedToSplit && !Payee.sameName(typed, originalPayeeName) {
                return refusePayee(.transferFromSplitPayeeLocked)
            }
            guard let target = budget.account(named: name) else {
                return refusePayee(.invalidTransferPayee(name))
            }
            if target.id == clone.accountId { return refusePayee(.transferToSameAccount) }
            if let refusal = sharedExpensesRefusal(to: target, keeping: Payee.sameName(typed, originalPayeeName)) {
                return refusePayee(refusal)
            }
            if target.onBudget && isOnBudget {
                prompt = Self.categoryNotNeeded
                if clone.categoryId == nil { skipCategory = true }
            }
            clone.transfer(to: target.id)
        } else {
            if lockedToSplit && !Payee.sameName(typed, originalPayeeName) {
                return refusePayee(.transferFromSplitPayeeLocked)
            }
            if budget.isTransfer(clone) { clone.payeeId = nil }
        }
        payeeName = budget.properPayeeName(typed)
        setText(field, payeeName)
        autoFillFields()
        guard reason != .lostFocus else { return nil }
        categoryPrompts[nil] = prompt
        let backward = if case .clickedItem(let backward) = reason { backward } else { false }
        let after = skipCategory && tabOrder.contains(.field(.main(.category))) ? EditorFieldID.main(.category) : field
        return FocusMove(after: after, backward: backward)
    }

    /// Money with the shared-expenses account is a reimbursement, entered in the Kasse; a transfer the row has stays.
    func sharedExpensesRefusal(to target: Account, keeping: Bool) -> BudgetError? {
        guard !keeping,
            let shared = [target, budget.account(withId: clone.accountId)].compactMap(\.self).first(
                where: \.sharedExpenses)
        else { return nil }
        return .transferWithSharedExpenses(shared.name)
    }

    private func refusePayee(_ error: BudgetError) -> FocusMove? {
        setText(.main(.payee), payeeName)
        showRefusal(error, refocus: nil)
        return nil
    }

    func showRefusal(_ error: BudgetError, refocus: EditorFieldID?) {
        showMessage(.message(error.dialogInstruction, error.dialogContent ?? ""), refocus: refocus)
    }

    /// The payee's memorized values go into the empty fields of an unsplit clone.
    private func autoFillFields() {
        guard !isSplitMode, clone.subtransactions.isEmpty,
            let fill = budget.autoFill(payeeName: payeeName, accountId: clone.accountId, settings: autoFillSettings)
        else { return }
        if clone.categoryId == nil, let categoryId = fill.categoryId {
            clone.categoryId = categoryId
            setText(.main(.category), categoryText(categoryId))
        }
        if (clone.memo ?? "").isEmpty, let memo = fill.memo {
            clone.memo = memo
            setText(.main(.memo), memo)
        }
        if clone.amount == 0, let amount = fill.amount {
            clone.amount = amount
            refreshAmountText(subId: nil)
        }
    }

    private func commitCategory(reason: CommitReason) -> FocusMove? {
        let field = EditorFieldID.main(.category)
        let typed = text(field).trimmingCharacters(in: .whitespaces)
        if typed.isEmpty {
            clone.categoryId = nil
            return nil
        }
        if typed.lowercased() == DefaultCategories.splitCategoryName.lowercased() {
            if let leader {
                setText(field, categoryText(clone.categoryId))
                showRefusal(.ledTransaction(leader), refocus: field)
                return nil
            }
            if clone.categoryId != EntityID.splitCategory && budget.isTransfer(clone) {
                setText(field, categoryText(clone.categoryId))
                showMessage(
                    .message(
                        "Diese Buchung lässt sich nicht aufteilen.",
                        "Diese Buchung ist eine Umbuchung und lässt sich darum nicht aufteilen. Um eine Umbuchung "
                            + "aufzuteilen, mache die Buchung selbst nicht zur Umbuchung, sondern teile sie auf und "
                            + "mache die Teile zu Umbuchungen."), refocus: field)
                return nil
            }
            clone.categoryId = EntityID.splitCategory
            setText(field, DefaultCategories.splitCategoryName)
            setSplitMode(true)
            return moveAfter(field, reason)
        }
        guard let categoryId = lookUpCategory(typed, fullNameOnly: false) else {
            askForNewCategory(typed, field: field)
            return nil
        }
        clone.categoryId = categoryId
        setText(field, categoryText(categoryId))
        if isSplitMode { setSplitMode(false) }
        return moveAfter(field, reason)
    }

    func lookUpCategory(_ typed: String, fullNameOnly: Bool) -> String? {
        if let income = budget.incomeCategory(label: typed) { return income }
        if typed.contains(":") { return budget.category(fullName: typed)?.id }
        return fullNameOnly ? nil : budget.category(named: typed)?.id
    }

    func askForNewCategory(_ typed: String, field: EditorFieldID) {
        var (master, name) = CategoryNames.components(typed)
        if typed.trimmingCharacters(in: .whitespaces).lowercased() == CategoryNames.addNewCategory.lowercased() {
            (master, name) = ("", "")
        } else if CategoryNames.isIncomeGroupName(master) {
            showMessage(
                .message(Self.otherCategoryName, BudgetError.categoryCantBeIncome.errorDescription ?? ""),
                refocus: field)
            return
        } else if CategoryNames.isReservedGroupName(master) {
            master = ""
        }
        pendingCategoryField = field
        addCategoryForm = AddCategoryForm(masterName: master, name: name)
    }

    static let otherCategoryName = "Bitte einen anderen Kategorienamen wählen."

    public func addCategoryConfirmed(masterName: String, name: String) {
        guard var form = addCategoryForm else { return }
        do {
            try store.perform(.addNamedCategory(groupName: masterName, name: name))
        } catch {
            form.masterName = masterName
            form.name = name
            addCategoryForm = form
            let message = TaskDialog<MessageChoice>.message(
                Self.otherCategoryName, error.localizedDescription)
            dialogs.show(message, owner: self) { [weak self] in self?.addCategoryForm?.refocusRequest += 1 }
            return
        }
        addCategoryForm = nil
        let field = pendingCategoryField ?? .main(.category)
        pendingCategoryField = nil
        guard
            let added = budget.category(
                fullName: "\(masterName.trimmingCharacters(in: .whitespaces)): "
                    + name.trimmingCharacters(in: .whitespaces))?.id
        else { return }
        setCategory(added, on: field)
        if isSplitMode && !field.isSub { setSplitMode(false) }
        if focus != .field(field) { setFocus(.field(field), commitCurrent: false) }
        moveFocus(after: field, backward: false)
    }

    public func addCategoryCancelled() {
        guard addCategoryForm != nil else { return }
        addCategoryForm = nil
        let field = pendingCategoryField ?? .main(.category)
        pendingCategoryField = nil
        let categoryId =
            field.subId.map { id in clone.subtransactions.first { $0.id == id }?.categoryId } ?? clone.categoryId
        setText(field, categoryText(categoryId))
        if focus != .field(field) { setFocus(.field(field), commitCurrent: false) } else { selectAll(field) }
    }

    private func setCategory(_ categoryId: String, on field: EditorFieldID) {
        if let subId = field.subId, let index = clone.subtransactions.firstIndex(where: { $0.id == subId }) {
            clone.subtransactions[index].categoryId = categoryId
        } else {
            clone.categoryId = categoryId
        }
        setText(field, categoryText(categoryId))
    }

    private func commitAmount(_ field: EditorFieldID) {
        guard let amount = typedAmount(field) else { return rejectAmount(field) }
        if amount != clone.amount && mode == .existing && budget.isTransferFromSplit(original) {
            refreshAmountText(subId: nil)
            showRefusal(.transferFromSplitAmountLocked, refocus: nil)
            return
        }
        clone.amount = amount
        refreshAmountText(subId: nil)
    }

    /// The text and the focus stay; the reason stands beside the field, which VoiceOver does not visit on its own.
    func rejectAmount(_ field: EditorFieldID) {
        let error = EditorAmountError(
            field: field, message: InvalidAmount.content(text(field).trimmingCharacters(in: .whitespaces)))
        let isStanding = amountError == error
        dropDown = nil
        amountError = error
        refocusRequest = field
        guard !refusesQuietly else { return }
        amountRefusals += 1
        // On the Mac a click elsewhere ends the field's editing before it lands, which refuses the text twice.
        if !isStanding { announce(error.message) }
    }

    static func postAnnouncement(_ message: String) {
        AccessibilityNotification.Announcement(message).post()
    }

    func clearAmountError(_ field: EditorFieldID) {
        if amountError?.field == field { amountError = nil }
    }

    static let signs: [Character: Bool] = ["+": true, "−": false, "-": false]

    /// A leading sign gives the result its direction, else a negative result flips it; nil for text that is no sum.
    func typedAmount(_ field: EditorFieldID) -> Decimal? {
        let typed = text(field).trimmingCharacters(in: .whitespaces)
        let leading = typed.first.flatMap { Self.signs[$0] }
        if let leading, typed.dropFirst().allSatisfy(\.isWhitespace) {
            chooseSign(field, inflow: leading)
            return 0
        }
        if typed.isEmpty { return 0 }
        guard let result = Calculator.evaluate(typed, formatter: formatter) else { return nil }
        if leading != nil {
            if result != 0 { chooseSign(field, inflow: result > 0) }
        } else if result < 0 {
            chooseSign(field, inflow: !isInflow(field))
        }
        return isInflow(field) ? abs(result) : -abs(result)
    }

    /// The click on the sign button ends editing, so the field takes focus again.
    public func toggleSign(_ field: EditorFieldID) {
        guard field.column == .amount, !isLocked(field) else { return }
        chooseSign(field, inflow: !isInflow(field))
        if focus != .field(field) { fieldClicked(field) }
    }

    func refreshAmountText(subId: String?) {
        let amount = amount(of: subId)
        let field = EditorFieldID(subId: subId, column: .amount)
        texts[field] = formatter.registerAmount(abs(amount))
        if amount != 0 { setSign(field, inflow: amount > 0) }
    }

    func showMessage(_ message: TaskDialog<MessageChoice>, refocus: EditorFieldID?) {
        dropDown = nil
        dialogs.show(message, owner: self) { [weak self] in
            if let refocus { self?.setFocus(.field(refocus), commitCurrent: false) }
        }
    }
}
