defmodule Abakus.Sync.KasseBudgetLinkDevicesTest do
  use Abakus.DataCase

  import Abakus.DomainFixtures
  import Abakus.KasseFixtures

  alias Abakus.{Ids, Ledger, SyncDevice}
  alias Abakus.Kasse.{Balances, BudgetLink, Expenses}
  alias Abakus.Kasse.BudgetLink.ReimbursementAccount
  alias Abakus.Ledger.Transaction

  setup do
    fix_now(~U[2026-11-10 09:00:00Z])
    h = household()
    shared = account_fixture(%{name: "Gemeinsam", kind: :cash})
    giro = account_fixture(%{name: "Girokonto", kind: :checking})
    {:ok, _booked} = BudgetLink.switch_on(scope_of(h.anna), shared.id)
    %{h: h, shared: shared, giro: giro}
  end

  defp at(minute), do: DateTime.add(~U[2026-11-10 09:00:00Z], minute, :minute)

  defp mac(h), do: SyncDevice.new(scope_of(h.anna), "mac")

  defp live(account),
    do:
      Repo.all(
        from t in Transaction,
          where: t.account_id == ^account.id and is_nil(t.deleted_at),
          order_by: [t.inserted_at, t.id]
      )

  defp led(expense_id),
    do:
      Repo.one(
        from t in Transaction, where: t.kasse_expense_id == ^expense_id and is_nil(t.deleted_at)
      )

  # A reimbursement of `cents` from `payer` to `recipient` as an app writes it, with its activity entry.
  defp new_reimbursement(id, cents, payer, recipient) do
    [
      {"kasse_expenses", id,
       %{
         title: "Rückzahlung",
         date: "2026-11-09",
         category_id: nil,
         paid_by_id: payer,
         notes: "",
         reimbursement: true,
         split_mode: "equal",
         amount_cents: cents,
         original_amount: cents,
         original_currency: "EUR",
         fx_rate: "1.0",
         fx_source: nil,
         recurring_expense_id: nil,
         deleted_at: nil
       }},
      {"kasse_expense_shares", Ids.kasse_expense_share(id, recipient),
       %{
         expense_id: id,
         participant_id: recipient,
         weight: 0,
         amount_cents: cents,
         deleted_at: nil
       }},
      {"kasse_activities", Ids.generate(),
       %{
         actor_id: payer,
         action: "expense_created",
         expense_id: id,
         details: JSON.encode!(%{title: "Rückzahlung", amount_cents: cents}),
         inserted_at: "2026-11-10T09:01:00.000000Z"
       }}
    ]
  end

  defp account_row(expense_id, account_id, deleted_at \\ nil),
    do:
      {"kasse_reimbursement_accounts", Ids.kasse_reimbursement_account(expense_id),
       %{expense_id: expense_id, account_id: account_id, deleted_at: deleted_at}}

  defp balances_agree(c) do
    assert Ledger.balances(budget_scope())[c.shared.id].balance ==
             Balances.balance(scope_of(c.h.anna))
  end

  describe "scenario: a reimbursement with its account, entered offline" do
    test "after the sync the register shows a transfer from the shared-expenses account to Girokonto",
         %{h: h} = c do
      expense = Ids.generate()

      mac =
        h
        |> mac()
        |> SyncDevice.write(
          new_reimbursement(expense, 5000, h.ben, h.anna) ++ [account_row(expense, c.giro.id)],
          at(1)
        )

      assert live(c.shared) == [] and live(c.giro) == []

      mac = SyncDevice.sync(mac)

      assert [%{amount: -5000, payee_id: to_giro, led_by: :kasse} = shared] = live(c.shared)
      assert to_giro == c.giro.transfer_payee.id
      assert [%{amount: 5000, payee_id: from_shared} = counterpart] = live(c.giro)
      assert from_shared == c.shared.transfer_payee.id
      assert shared.id == led(expense).id
      assert shared.transfer_transaction_id == counterpart.id
      assert Ledger.led_by(budget_scope(), counterpart) == {:kasse_expense, expense}
      balances_agree(c)

      row = Repo.get!(ReimbursementAccount, Ids.kasse_reimbursement_account(expense))
      assert row.user_id == budget_scope().user.id
      SyncDevice.assert_converged(mac, Transaction, shared.id)
      SyncDevice.assert_converged(mac, Transaction, counterpart.id)
      SyncDevice.assert_converged(mac, ReimbursementAccount, row.id)
    end
  end

  describe "a reimbursement with its account row" do
    setup %{h: h} do
      %{payback: create!(reimbursement(2500, "2026-11-02", h.ben, h.anna), h.ben)}
    end

    test "becomes a transfer when the row comes later, and an open one again without", c do
      assert [%{payee_id: payee_id, transfer_transaction_id: nil}] = live(c.shared)

      mac =
        c.h
        |> mac()
        |> SyncDevice.write([account_row(c.payback.id, c.giro.id)], at(1))
        |> SyncDevice.sync()

      assert [%{payee_id: to_giro, transfer_transaction_id: counterpart}] = live(c.shared)
      assert to_giro == c.giro.transfer_payee.id
      assert [%{id: ^counterpart, amount: 2500}] = live(c.giro)

      mac =
        mac
        |> SyncDevice.write([account_row(c.payback.id, nil)], at(2))
        |> SyncDevice.sync()

      assert [%{payee_id: ^payee_id, transfer_transaction_id: nil}] = live(c.shared)
      assert live(c.giro) == []
      balances_agree(c)

      mac
      |> SyncDevice.write([account_row(c.payback.id, c.giro.id)], at(3))
      |> SyncDevice.write([account_row(c.payback.id, c.giro.id, "2026-11-10T09:04:00Z")], at(4))
      |> SyncDevice.sync()

      assert [%{payee_id: ^payee_id, transfer_transaction_id: nil}] = live(c.shared)
    end

    test "left open, a reimbursement booked before it had a row is open again", c do
      {:ok, _payback} =
        Expenses.update_expense(scope_of(c.h.anna), c.payback, Expenses.input(c.payback),
          budget_account_id: c.giro.id
        )

      Repo.delete_all(ReimbursementAccount)
      assert [%{transfer_transaction_id: counterpart}] = live(c.shared)
      assert counterpart

      c.h
      |> mac()
      |> SyncDevice.edit(
        "kasse_reimbursement_accounts",
        Ids.kasse_reimbursement_account(c.payback.id),
        %{expense_id: c.payback.id},
        at(1)
      )
      |> SyncDevice.sync()

      assert [%{transfer_transaction_id: nil}] = live(c.shared)
      assert live(c.giro) == []
    end

    test "keeps its account when the row names one it cannot have, and the row says so", c do
      {:ok, _payback} =
        Expenses.update_expense(scope_of(c.h.anna), c.payback, Expenses.input(c.payback),
          budget_account_id: c.giro.id
        )

      closed = account_fixture(%{name: "Alt", kind: :checking})
      {:ok, _closed} = Ledger.update_account(budget_scope(), closed, %{closed: true})

      mac =
        c.h
        |> mac()
        |> SyncDevice.write([account_row(c.payback.id, closed.id)], at(1))
        |> SyncDevice.sync()

      assert [%{payee_id: to_giro}] = live(c.shared)
      assert to_giro == c.giro.transfer_payee.id

      row = Repo.get!(ReimbursementAccount, Ids.kasse_reimbursement_account(c.payback.id))
      assert row.account_id == c.giro.id
      SyncDevice.assert_converged(mac, ReimbursementAccount, row.id)
    end
  end

  describe "a device's transfer with the shared-expenses account" do
    test "is taken back when it is new", c do
      side = Ids.generate()
      counterpart = Ids.transfer_counterpart(side)

      mac =
        c.h
        |> mac()
        |> SyncDevice.write(
          [
            {"transactions", side,
             %{
               account_id: c.giro.id,
               date: "2026-11-09",
               amount: -4000,
               payee_id: c.shared.transfer_payee.id,
               transfer_transaction_id: counterpart,
               cleared: "uncleared",
               approved: true,
               source: "manual"
             }},
            {"transactions", counterpart,
             %{
               account_id: c.shared.id,
               date: "2026-11-09",
               amount: 4000,
               payee_id: c.giro.transfer_payee.id,
               transfer_transaction_id: side,
               cleared: "uncleared",
               approved: true,
               source: "manual"
             }}
          ],
          at(1)
        )
        |> SyncDevice.sync()

      assert live(c.giro) == [] and live(c.shared) == []
      SyncDevice.assert_converged(mac, Transaction, side)
      SyncDevice.assert_converged(mac, Transaction, counterpart)
      assert Expenses.list_expenses(scope_of(c.h.anna)) == []
    end

    test "keeps the transaction as it was when a device makes one such a transfer", c do
      {:ok, purchase} =
        Ledger.create_transaction(budget_scope(), %{
          account_id: c.giro.id,
          date: ~D[2026-11-09],
          amount: -4000,
          payee_name: "Rewe"
        })

      counterpart = Ids.transfer_counterpart(purchase.id)

      mac =
        c.h
        |> mac()
        |> SyncDevice.write(
          [
            {"transactions", purchase.id,
             %{
               payee_id: c.shared.transfer_payee.id,
               transfer_transaction_id: counterpart,
               memo: "Bar"
             }},
            {"transactions", counterpart,
             %{
               account_id: c.shared.id,
               date: "2026-11-09",
               amount: 4000,
               payee_id: c.giro.transfer_payee.id,
               transfer_transaction_id: purchase.id,
               cleared: "uncleared",
               approved: false,
               source: "manual"
             }}
          ],
          at(1)
        )
        |> SyncDevice.sync()

      assert [%{id: id, payee_id: payee_id, transfer_transaction_id: nil, memo: "Bar"}] =
               live(c.giro)

      assert {id, payee_id} == {purchase.id, purchase.payee_id}
      assert live(c.shared) == []
      SyncDevice.assert_converged(mac, Transaction, purchase.id)
      SyncDevice.assert_converged(mac, Transaction, counterpart)
    end

    test "changes as before when it was one already, as from before the link's start date", c do
      Repo.update_all(where(BudgetLink.Link, participant_id: ^c.h.anna),
        set: [start_date: ~D[2026-11-01]]
      )

      {:ok, old} =
        BudgetLink.write_from_register(budget_scope(), nil, %{
          account_id: c.giro.id,
          date: ~D[2026-10-30],
          amount: -4000,
          payee_id: c.shared.transfer_payee.id
        })

      c.h
      |> mac()
      |> SyncDevice.edit("transactions", old.id, %{amount: -4500, memo: "Bar"}, at(1))
      |> SyncDevice.sync()

      assert [%{amount: -4500, memo: "Bar", transfer_transaction_id: counterpart}] = live(c.giro)
      assert [%{id: ^counterpart}] = live(c.shared)
    end
  end
end
