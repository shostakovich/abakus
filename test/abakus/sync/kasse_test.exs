defmodule Abakus.Sync.KasseTest do
  use Abakus.DataCase

  import Abakus.DomainFixtures
  import Abakus.KasseFixtures

  alias Abakus.{ExchangeRates, Ids, Ledger, Sync, SyncDevice}
  alias Abakus.Kasse.Activities.Activity

  alias Abakus.Kasse.{
    Balances,
    BudgetLink,
    Categories,
    Expenses,
    Participants,
    Rates,
    Recurring,
    Settings,
    Statistics
  }

  alias Abakus.Kasse.Expenses.{Expense, ExpenseShare}
  alias Abakus.Ledger.Transaction
  alias Abakus.MCP.Tools
  alias Abakus.Sync.{Message, Tables}
  alias Abakus.Users.Scope

  @today ~D[2026-11-10]

  setup do
    fix_now(~U[2026-11-10 09:00:00Z])
    %{h: household()}
  end

  defp kasse_tables,
    do: for(schema <- Tables.schemas(), Tables.group?(schema), do: Tables.table(schema))

  defp kasse_messages,
    do: Repo.all(from m in Message, where: m.table in ^kasse_tables(), order_by: m.id)

  defp json(value), do: value |> JSON.encode!() |> JSON.decode!()

  defp latest(messages) do
    messages
    |> Enum.group_by(&{&1.table, &1.row_id, &1.column})
    |> Map.new(fn {field, messages} ->
      {field, messages |> Enum.max_by(& &1.clock) |> Map.fetch!(:value) |> JSON.decode!()}
    end)
  end

  defp kasse_rows,
    do: for(schema <- Tables.schemas(), Tables.group?(schema), row <- Repo.all(schema), do: row)

  defp messages_since(id), do: Repo.all(from m in Message, where: m.id > ^id, order_by: m.id)

  defp last_message_id, do: Repo.one(from m in Message, select: coalesce(max(m.id), 0))

  defp written(fun) do
    before = last_message_id()
    result = fun.()
    {result, messages_since(before)}
  end

  defp columns(messages, table, row_id) do
    for m <- messages,
        m.table == table,
        m.row_id == row_id,
        into: %{},
        do: {m.column, JSON.decode!(m.value)}
  end

  defp clocks(messages), do: messages |> Enum.map(& &1.clock) |> Enum.uniq()

  defp anna_scope(h) do
    user = Repo.preload(Participants.get_participant!(Scope.system(), h.anna), :user).user
    Scope.for_user(user, Participants.get_participant!(Scope.system(), h.anna))
  end

  describe "every Kasse write on the server" do
    test "becomes the group's messages, which give every row as it is", %{h: h} do
      seeded = MapSet.new(kasse_rows(), &{&1.__struct__, &1.id})
      anna = scope_of(h.anna)
      ExchangeRates.store([{"USD", ~D[2026-11-01], Decimal.new("1.1")}])

      dora = person!("Dora", h.anna)
      {:ok, dora} = Participants.rename_participant(anna, dora, %{name: "Dorothea"})
      {:ok, dora} = Participants.archive_participant(anna, dora)
      {:ok, _dora} = Participants.reactivate_participant(anna, dora)

      {:ok, travel} = Categories.create_category(anna, %{name: "Ausflüge"})
      {:ok, travel} = Categories.rename_category(anna, travel, %{name: "Urlaub"})
      {:ok, travel} = Categories.move_category(anna, travel, :up)
      {:ok, travel} = Categories.archive_category(anna, travel)
      {:ok, _travel} = Categories.reactivate_category(anna, travel)

      {:ok, _settings} = Settings.update_settings(anna, %{group_name: "WG"})

      {:ok, _rate} =
        Rates.put_manual_rate(anna, %{currency: "THB", date: ~D[2026-11-01], rate: 38.5})

      {:ok, _rate} =
        Rates.put_manual_rate(anna, %{currency: "THB", date: ~D[2026-11-01], rate: 38.25})

      {:ok, _activity} = Rates.delete_manual_rate(anna, "THB", ~D[2026-11-01])

      market = create!(equal(h, "Markt", 3001, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)

      {:ok, market} =
        Expenses.update_expense(anna, market, %{Expenses.input(market) | title: "Wochenmarkt"})

      {:ok, market} =
        Expenses.update_expense(anna, market, %{
          Expenses.input(market)
          | parts: Enum.map([h.anna, h.ben, h.cleo], &%{participant_id: &1, weight: 0})
        })

      {:ok, _market} =
        Expenses.update_expense(anna, market, %{
          Expenses.input(market)
          | parts: Enum.map([h.anna, h.cleo], &%{participant_id: &1, weight: 0})
        })

      hotel =
        create!(
          foreign(h, "Hotel", 11_000, "USD", 1.1, "2026-11-03", h.ben, [h.anna, h.ben]),
          h.ben
        )

      {:ok, _hotel} = Expenses.delete_expense(scope_of(h.ben), hotel)

      rent = create!(equal(h, "Miete", 60_000, "2026-09-01", h.anna, [h.anna, h.ben]), h.anna)
      {:ok, rule, _created} = Recurring.create_rule(anna, rent, :monthly, today: @today)
      {:ok, rule} = Recurring.pause_rule(anna, rule, today: @today)
      {:ok, rule, _created} = Recurring.resume_rule(anna, rule, today: ~D[2027-01-05])
      {:ok, rule} = Recurring.refresh_template(anna, rule)
      {:ok, _created} = Recurring.catch_up(Scope.system(), today: ~D[2027-02-05])
      {:ok, _rule} = Recurring.delete_rule(anna, rule)

      {_text, false} =
        Tools.call(
          "create_reimbursement",
          %{"amount" => "10", "from" => "Ben", "to" => "Anna", "date" => "2026-11-04"},
          today: @today
        )

      shared = account_fixture(%{name: "Gemeinsam", kind: :cash})
      checking = account_fixture(%{name: "Giro", kind: :checking})
      {:ok, _booked} = BudgetLink.switch_on(anna, shared.id)

      {:ok, _transfer} =
        BudgetLink.write_from_register(
          budget_scope(),
          nil,
          %{
            account_id: checking.id,
            date: ~D[2026-11-05],
            amount: -2_000,
            payee_id: shared.transfer_payee.id
          },
          person_id: h.ben
        )

      messages = kasse_messages()
      assert Enum.all?(messages, &is_nil(&1.user_id))
      latest = latest(messages)

      for %schema{id: id} = row <- kasse_rows(),
          {column, value} <- Tables.values(row) do
        key = {Tables.table(schema), id, Atom.to_string(column)}

        cond do
          Map.has_key?(latest, key) ->
            assert latest[key] == json(value), "#{inspect(key)}"

          MapSet.member?(seeded, {schema, id}) ->
            :ok

          true ->
            assert is_nil(value), "#{inspect(key)} has no message"
        end
      end
    end

    test "writes a change with its activity entry with one clock", %{h: h} do
      {expense, messages} =
        written(fn ->
          create!(equal(h, "Markt", 3001, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
        end)

      assert [_clock] = clocks(messages)

      assert messages |> Enum.map(& &1.table) |> Enum.uniq() |> Enum.sort() ==
               ~w(kasse_activities kasse_expense_shares kasse_expenses)

      assert %{"title" => "Markt", "amount_cents" => 3001, "fx_rate" => "1.0"} =
               columns(messages, "kasse_expenses", expense.id)

      refute Map.has_key?(columns(messages, "kasse_expenses", expense.id), "title_folded")
    end

    test "names the activity entry's moment and gives its details as JSON text", %{h: h} do
      {_expense, messages} =
        written(fn ->
          create!(equal(h, "Markt", 3001, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
        end)

      [activity] = for m <- messages, m.table == "kasse_activities", uniq: true, do: m.row_id

      assert %{
               "action" => "expense_created",
               "actor_id" => actor,
               "inserted_at" => inserted_at,
               "details" => details
             } = columns(messages, "kasse_activities", activity)

      assert details == ~s({"title":"Markt","amount_cents":3001})
      assert actor == h.anna
      assert inserted_at == DateTime.to_iso8601(Repo.get!(Activity, activity).inserted_at)
    end
  end

  test "a recurring expense's template travels whole, as JSON text", %{h: h} do
    rent = create!(equal(h, "Miete", 60_000, "2026-11-01", h.anna, [h.anna, h.ben]), h.anna)

    {{:ok, rule, _created}, messages} =
      written(fn -> Recurring.create_rule(scope_of(h.anna), rent, :monthly, today: @today) end)

    template = JSON.decode!(columns(messages, "kasse_recurring_expenses", rule.id)["template"])

    assert %{
             "title" => "Miete",
             "paid_by_id" => paid_by,
             "amount_cents" => 60_000,
             "fx_rate" => "1.0",
             "split_mode" => "equal",
             "parts" => [%{"participant_id" => _, "weight" => 1}, %{"weight" => 1}]
           } = template

    assert paid_by == h.anna
  end

  describe "an expense's money" do
    setup %{h: h} do
      %{
        market:
          create!(equal(h, "Markt", 3001, "2026-11-02", h.anna, [h.anna, h.ben, h.cleo]), h.anna)
      }
    end

    defp save(h, expense, changes) do
      {:ok, expense} =
        Expenses.update_expense(
          scope_of(h.anna),
          expense,
          Map.merge(Expenses.input(expense), changes)
        )

      expense
    end

    test "is written whole, every share included, when one of it changes", %{h: h, market: market} do
      market =
        save(h, market, %{parts: Enum.map([h.anna, h.ben], &%{participant_id: &1, weight: 0})})

      {_market, messages} = written(fn -> save(h, market, %{amount_cents: 4000}) end)

      assert [_clock] = clocks(messages)

      assert columns(messages, "kasse_expenses", market.id) ==
               %{
                 "paid_by_id" => h.anna,
                 "reimbursement" => false,
                 "amount_cents" => 4000,
                 "original_amount" => 4000,
                 "original_currency" => "EUR",
                 "fx_rate" => "1.0",
                 "fx_source" => nil,
                 "split_mode" => "equal"
               }

      shares =
        Map.new([h.anna, h.ben, h.cleo], fn person ->
          id = Ids.kasse_expense_share(market.id, person)
          {person, {columns(messages, "kasse_expense_shares", id), Repo.get!(ExpenseShare, id)}}
        end)

      for person <- [h.anna, h.ben] do
        assert {%{"weight" => 1, "amount_cents" => 2000, "deleted_at" => nil}, _row} =
                 shares[person]
      end

      assert {%{"weight" => 1, "amount_cents" => cents, "deleted_at" => deleted_at}, cleo} =
               shares[h.cleo]

      assert cents == cleo.amount_cents
      assert deleted_at == DateTime.to_iso8601(cleo.deleted_at)
    end

    test "is not written for a change of its title", %{h: h, market: market} do
      {_market, messages} = written(fn -> save(h, market, %{title: "Wochenmarkt"}) end)

      assert columns(messages, "kasse_expenses", market.id) == %{"title" => "Wochenmarkt"}
      refute Enum.any?(messages, &(&1.table == "kasse_expense_shares"))
    end

    test "keeps a share of a person who leaves the split as deleted, and brings it back", %{
      h: h,
      market: market
    } do
      cleo = Ids.kasse_expense_share(market.id, h.cleo)

      market =
        save(h, market, %{parts: Enum.map([h.anna, h.ben], &%{participant_id: &1, weight: 0})})

      assert %ExpenseShare{deleted_at: %DateTime{}} = Repo.get!(ExpenseShare, cleo)

      assert Enum.map(market.shares, & &1.participant_id) |> Enum.sort() ==
               Enum.sort([h.anna, h.ben])

      assert Enum.sum(Enum.map(market.shares, & &1.amount_cents)) == 3001
      assert_left_out(h.cleo)

      market =
        save(h, market, %{
          parts: Enum.map([h.anna, h.ben, h.cleo], &%{participant_id: &1, weight: 0})
        })

      assert %ExpenseShare{deleted_at: nil} = Repo.get!(ExpenseShare, cleo)
      assert length(market.shares) == 3

      assert Repo.aggregate(from(s in ExpenseShare, where: s.expense_id == ^market.id), :count) ==
               3
    end
  end

  defp assert_left_out(cleo) do
    balances = Balances.balances(Scope.system())
    assert Map.get(balances, cleo, 0) == 0
    assert Enum.sum(Map.values(balances)) == 0
    refute Map.has_key?(Expenses.count_by_participant(Scope.system()), cleo)
    assert Expenses.list_expenses(Scope.system(), involved_id: cleo) == []

    assert Statistics.rows(Scope.system(), %{group_by: :person, participant_id: cleo}) == []
  end

  describe "a device" do
    test "of an active participant reads the group's messages and rows", %{h: h} do
      scope = anna_scope(h)
      expense = create!(equal(h, "Markt", 3001, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
      device = SyncDevice.new(scope, "mac")

      assert SyncDevice.row(device, "kasse_expenses", expense.id)["title"] == "Markt"
      SyncDevice.assert_converged(device, Expense, expense.id)

      snapshot = Sync.snapshot(scope)
      assert Enum.any?(snapshot.tables["kasse_expenses"], &(&1.id == expense.id))
      assert snapshot.cursor == Sync.cursor(scope)
      assert snapshot.cursor == Repo.one(from m in Message, select: max(m.id))
    end

    test "of a user who is no active participant reads none of the group's", %{h: h} do
      create!(equal(h, "Markt", 3001, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
      ben = Participants.get_participant!(Scope.system(), h.ben)
      archived = %{ben | archived_at: DateTime.utc_now()}

      for scope <- [
            Scope.for_user(budget_scope().user),
            Scope.for_user(budget_scope().user, archived)
          ] do
        {messages, _cursor, false} = Sync.pull(scope, 0, "mac", 1000)
        assert Enum.all?(messages, & &1.user_id)

        assert Sync.cursor(scope) ==
                 Repo.one(
                   from m in Message,
                     where: m.user_id == ^scope.user.id,
                     select: coalesce(max(m.id), 0)
                 )

        assert Sync.snapshot(scope).tables["kasse_expenses"] == []
      end
    end

    test "waiting for messages hears of the group's", %{h: h} do
      scope = anna_scope(h)
      Sync.subscribe_messages(scope)
      create!(equal(h, "Markt", 3001, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)

      assert_received {:written, "server"}
    end

    test "changes nothing of the Kasse yet: its messages are ignored", %{h: h} do
      scope = anna_scope(h)
      expense = create!(equal(h, "Markt", 3001, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
      device = SyncDevice.new(scope, "mac")
      before = last_message_id()

      device
      |> SyncDevice.edit(
        "kasse_expenses",
        expense.id,
        %{title: "Wochenmarkt"},
        ~U[2026-11-10 09:01:00Z]
      )
      |> SyncDevice.push()

      assert Repo.get!(Expense, expense.id).title == "Markt"
      assert messages_since(before) == []
    end
  end

  describe "a transaction's reference to its expense" do
    setup %{h: h} do
      shared = account_fixture(%{name: "Gemeinsam", kind: :cash})
      {:ok, _booked} = BudgetLink.switch_on(scope_of(h.anna), shared.id)
      expense = create!(equal(h, "Markt", 3000, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
      %{expense: expense, linked: Repo.get_by!(Transaction, kasse_expense_id: expense.id)}
    end

    test "is synced, in the budget owner's messages", %{expense: expense, linked: linked} do
      [message] =
        Repo.all(
          from m in Message, where: m.row_id == ^linked.id and m.column == "kasse_expense_id"
        )

      assert message.user_id == budget_scope().user.id
      assert JSON.decode!(message.value) == expense.id
    end

    test "is the server's: a device's change of it is written back", %{
      h: h,
      expense: expense,
      linked: linked
    } do
      mac = SyncDevice.new(anna_scope(h), "mac")

      mac
      |> SyncDevice.edit(
        "transactions",
        linked.id,
        %{kasse_expense_id: nil},
        ~U[2026-11-10 09:01:00Z]
      )
      |> SyncDevice.sync()
      |> SyncDevice.assert_converged(Transaction, linked.id)

      assert Repo.reload!(linked).kasse_expense_id == expense.id
      assert Ledger.get_transaction!(budget_scope(), linked.id).kasse_expense_id == expense.id
    end
  end
end
