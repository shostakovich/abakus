defmodule Abakus.Sync.KasseDevicesTest do
  use Abakus.DataCase

  import Abakus.DomainFixtures
  import Abakus.Kasse.ActivityTexts
  import Abakus.KasseFixtures

  alias Abakus.{Ids, Ledger, Sync, SyncDevice}
  alias Abakus.Kasse.Activities.Activity

  alias Abakus.Kasse.{
    Activities,
    BudgetLink,
    Categories,
    Expenses,
    Participants,
    Rates,
    Recurring,
    Settings
  }

  alias Abakus.Kasse.Categories.Category
  alias Abakus.Kasse.Expenses.{Expense, ExpenseShare}
  alias Abakus.Kasse.Participants.Participant
  alias Abakus.Kasse.Recurring.RecurringExpense
  alias Abakus.Ledger.Transaction
  alias Abakus.Sync.{Clock, Message, Tables}
  alias Abakus.Users.Scope

  setup do
    fix_now(~U[2026-11-10 09:00:00Z])
    %{h: household()}
  end

  defp device(participant_id, name), do: SyncDevice.new(scope_of(participant_id), name)

  defp at(minute), do: DateTime.add(~U[2026-11-10 09:00:00Z], minute, :minute)

  # A new equal expense among `people` as an app writes it: the expense, its shares and its activity entry.
  defp new_expense(id, title, cents, payer, people, category_id, actor \\ nil) do
    share = div(cents, length(people))

    [
      {"kasse_expenses", id,
       %{
         title: title,
         date: "2026-11-09",
         category_id: category_id,
         paid_by_id: payer,
         notes: "",
         reimbursement: false,
         split_mode: "equal",
         amount_cents: cents,
         original_amount: cents,
         original_currency: "EUR",
         fx_rate: "1.0",
         fx_source: nil,
         recurring_expense_id: nil,
         deleted_at: nil
       }}
      | for person <- people do
          {"kasse_expense_shares", Ids.kasse_expense_share(id, person),
           %{
             expense_id: id,
             participant_id: person,
             weight: 1,
             amount_cents: share,
             deleted_at: nil
           }}
        end
    ] ++
      [
        {"kasse_activities", Ids.generate(),
         %{
           actor_id: actor || payer,
           action: "expense_created",
           expense_id: id,
           details: JSON.encode!(%{title: title, amount_cents: cents}),
           inserted_at: "2026-11-10T09:01:00.000000Z"
         }}
      ]
  end

  describe "scenario: a name taken meanwhile" do
    test "Anna's participant is Benjamin again on every device", %{h: h} do
      {:ok, _benjamin} =
        Participants.rename_participant(
          scope_of(h.anna),
          Participants.get_participant!(Scope.system(), h.ben),
          %{name: "Benjamin"}
        )

      iphone = device(h.anna, "iphone")
      ipad = device(h.ben, "ipad")

      iphone =
        SyncDevice.edit(iphone, "kasse_participants", h.ben, %{name: "Ben"}, at(1))

      {:ok, _cleo} =
        Participants.rename_participant(
          scope_of(h.cleo),
          Participants.get_participant!(Scope.system(), h.cleo),
          %{name: "Ben"}
        )

      iphone = SyncDevice.sync(iphone)
      ipad = SyncDevice.pull(ipad)

      assert Repo.get!(Participant, h.ben).name == "Benjamin"
      assert Repo.get!(Participant, h.cleo).name == "Ben"

      for device <- [iphone, ipad],
          participant <- [h.ben, h.cleo],
          do: SyncDevice.assert_converged(device, Participant, participant)
    end
  end

  test "an activity entry sent with another participant as actor ends with the device's own", %{
    h: h
  } do
    expense = Ids.generate()

    iphone =
      h.ben
      |> device("iphone")
      |> SyncDevice.write(
        new_expense(expense, "Markt", 3000, h.ben, [h.anna, h.ben], h.food, h.anna),
        at(1)
      )
      |> SyncDevice.sync()

    [activity] = Repo.all(from a in Activity, where: a.expense_id == ^expense)
    assert activity.actor_id == h.ben
    SyncDevice.assert_converged(iphone, Activity, activity.id)
    SyncDevice.assert_converged(device(h.anna, "mac"), Activity, activity.id)
  end

  test "an activity entry sent without an actor ends with the device's own", %{h: h} do
    entry = Ids.generate()

    iphone =
      h.ben
      |> device("iphone")
      |> SyncDevice.edit(
        "kasse_activities",
        entry,
        %{
          actor_id: nil,
          action: "settings_updated",
          expense_id: nil,
          details: JSON.encode!(%{text: "Gruppenname geändert"}),
          inserted_at: "2026-11-10T09:01:00.000000Z"
        },
        at(1)
      )
      |> SyncDevice.sync()

    assert Repo.get!(Activity, entry).actor_id == h.ben
    SyncDevice.assert_converged(iphone, Activity, entry)
  end

  test "two participants renamed to one name in one push both keep their names", %{h: h} do
    mac =
      h.anna
      |> device("mac")
      |> SyncDevice.write(
        [
          {"kasse_participants", h.ben, %{name: "Dora"}},
          {"kasse_participants", h.cleo, %{name: "dora"}}
        ],
        at(1)
      )
      |> SyncDevice.sync()

    assert Repo.get!(Participant, h.ben).name == "Ben"
    assert Repo.get!(Participant, h.cleo).name == "Cleo"
    for id <- [h.ben, h.cleo], do: SyncDevice.assert_converged(mac, Participant, id)

    assert Enum.take(activity_texts(:newest_first), 2) |> Enum.sort() == [
             "Person „Ben“ nicht umbenannt in „Dora“: den Namen gibt es schon",
             "Person „Cleo“ nicht umbenannt in „dora“: den Namen gibt es schon"
           ]
  end

  test "an expense from a device writes the budget owner's linked transaction", %{h: h} do
    shared = account_fixture(%{name: "Gemeinsam", kind: :cash})
    {:ok, _booked} = BudgetLink.switch_on(scope_of(h.anna), shared.id)
    mac = device(h.anna, "mac")
    Sync.subscribe(budget_scope())
    expense = Ids.generate()

    h.ben
    |> device("iphone")
    |> SyncDevice.write(
      new_expense(expense, "Markt", 3000, h.ben, [h.anna, h.ben], h.food),
      at(1)
    )
    |> SyncDevice.sync()

    assert_received {:synced, "iphone"}
    linked = Repo.get_by!(Transaction, kasse_expense_id: expense)
    assert %Transaction{amount: -1500, account_id: account_id, led_by: :kasse} = linked
    assert account_id == shared.id
    assert linked.user_id == budget_scope().user.id
    assert Ledger.get_transaction!(budget_scope(), linked.id).kasse_expense_id == expense

    mac = SyncDevice.pull(mac)
    SyncDevice.assert_converged(mac, Transaction, linked.id)
    SyncDevice.assert_converged(mac, Expense, expense)
  end

  test "two Kasse categories of one name from two devices end as one, with the expenses of both",
       %{h: h} do
    mac = device(h.anna, "mac")
    iphone = device(h.ben, "iphone")
    [older, newer] = [Ids.generate(), Ids.generate()]
    [first, second] = [Ids.generate(), Ids.generate()]

    category = fn id ->
      {"kasse_categories", id, %{name: "Urlaub", position: 5, archived_at: nil}}
    end

    iphone =
      SyncDevice.write(
        iphone,
        [category.(newer) | new_expense(second, "Fähre", 4000, h.ben, [h.anna, h.ben], newer)],
        at(1)
      )

    mac =
      SyncDevice.write(
        mac,
        [category.(older) | new_expense(first, "Hotel", 6000, h.anna, [h.anna, h.ben], older)],
        at(2)
      )

    iphone = SyncDevice.sync(iphone)
    mac = mac |> SyncDevice.sync()
    iphone = SyncDevice.pull(iphone)

    assert [%Category{id: ^older}] =
             Enum.filter(Categories.list_categories(Scope.system(), :all), &(&1.name == "Urlaub"))

    assert %Category{deleted_at: %DateTime{}} = Repo.get!(Category, newer)
    assert Repo.get!(Expense, first).category_id == older
    assert Repo.get!(Expense, second).category_id == older

    for device <- [mac, iphone] do
      for id <- [older, newer], do: SyncDevice.assert_converged(device, Category, id)
      for id <- [first, second], do: SyncDevice.assert_converged(device, Expense, id)
    end
  end

  describe "a device's expense" do
    test "gets its folded title and its shares, and the web's open pages hear of it", %{h: h} do
      Expenses.subscribe(scope_of(h.cleo))
      expense = Ids.generate()

      h.ben
      |> device("iphone")
      |> SyncDevice.write(
        new_expense(expense, "Wochen  Markt", 3000, h.ben, [h.anna, h.ben], h.food),
        at(1)
      )
      |> SyncDevice.sync()

      assert_received {:expenses_changed, [^expense]}

      assert [found] = Expenses.list_expenses(Scope.system(), q: "wochen  markt")
      assert found.id == expense
      assert Enum.map(found.shares, & &1.amount_cents) == [1500, 1500]
    end

    test "is read by the other participants' devices, not by the pushing one", %{h: h} do
      mac = device(h.anna, "mac")
      Sync.subscribe_messages(scope_of(h.anna))
      expense = Ids.generate()

      iphone =
        h.ben
        |> device("iphone")
        |> SyncDevice.write(
          new_expense(expense, "Markt", 3000, h.ben, [h.anna, h.ben], h.food),
          at(1)
        )
        |> SyncDevice.sync()

      assert_received {:written, "iphone"}

      assert Repo.all(from m in Message, where: m.row_id == ^expense, select: m.user_id)
             |> Enum.all?(&is_nil/1)

      assert SyncDevice.messages_after(iphone.scope, 0, "iphone")
             |> Enum.all?(&(&1.row_id != expense))

      mac = SyncDevice.pull(mac)
      SyncDevice.assert_converged(mac, Expense, expense)

      for id <- Repo.all(from s in ExpenseShare, where: s.expense_id == ^expense, select: s.id),
          do: SyncDevice.assert_converged(mac, ExpenseShare, id)
    end
  end

  describe "what only the server writes" do
    test "a device of a user who is no active participant changes nothing of the Kasse", %{h: h} do
      expense = create!(equal(h, "Markt", 3000, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
      scope = Scope.for_user(budget_scope().user)

      assert {:ok, 0} =
               Sync.apply_messages(scope, "mac", [
                 message("kasse_expenses", expense.id, "title", "Wochenmarkt", "mac", at(1))
               ])

      assert Repo.get!(Expense, expense.id).title == "Markt"
    end

    test "a new participant is dropped, not stored", %{h: h} do
      dora = Ids.generate()

      h.anna
      |> device("mac")
      |> SyncDevice.edit("kasse_participants", dora, %{name: "Dora", archived_at: nil}, at(1))
      |> SyncDevice.push()

      refute Repo.get(Participant, dora)
      refute Repo.exists?(from m in Message, where: m.row_id == ^dora)
    end

    test "a category is not deleted, an activity entry not changed", %{h: h} do
      create!(equal(h, "Markt", 3000, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
      [entry] = Repo.all(from a in Activity, where: a.action == :expense_created)

      mac =
        h.anna
        |> device("mac")
        |> SyncDevice.edit(
          "kasse_categories",
          h.food,
          %{deleted_at: "2026-11-10T09:01:00Z"},
          at(1)
        )
        |> SyncDevice.edit("kasse_activities", entry.id, %{actor_id: h.ben}, at(1))
        |> SyncDevice.sync()

      assert %Category{deleted_at: nil} = Repo.get!(Category, h.food)
      assert Repo.get!(Activity, entry.id).actor_id == h.anna
      assert %{"deleted_at" => nil} = SyncDevice.row(mac, "kasse_categories", h.food)
      SyncDevice.assert_converged(mac, Activity, entry.id)
    end
  end

  describe "a row that is not well formed" do
    test "is dropped when new, a manual rate the database cannot hold included", %{h: h} do
      usd = fn date -> Ids.kasse_manual_rate("USD", date) end
      expense = create!(equal(h, "Markt", 3000, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
      stray = Ids.generate()

      rates = [
        {usd.(~D[2026-11-01]), "USD", "2026-11-01", "1E+400"},
        {usd.(~D[2026-11-02]), "USD", "2026-11-02", "1E-400"},
        {usd.(~D[2026-11-03]), "USD", "2026-11-03", "1000000001"},
        {usd.(~D[2026-11-04]), "USD", "2026-11-04", "0"},
        {Ids.kasse_manual_rate("usd", ~D[2026-11-05]), "usd", "2026-11-05", "1.1"},
        {Ids.kasse_manual_rate("EUR", ~D[2026-11-06]), "EUR", "2026-11-06", "1.0"},
        {usd.(~D[2026-11-08]), "USD", "2026-11-07", "1.1"}
      ]

      mac =
        h.anna
        |> device("mac")
        |> SyncDevice.write(
          [
            {"kasse_settings", Ids.generate(), %{group_name: "WG"}},
            {"kasse_expense_shares", stray,
             %{
               expense_id: expense.id,
               participant_id: h.cleo,
               weight: 1,
               amount_cents: 0,
               deleted_at: nil
             }}
            | for {id, currency, date, rate} <- rates do
                {"kasse_manual_rates", id,
                 %{currency: currency, date: date, rate: rate, deleted_at: nil}}
              end
          ],
          at(1)
        )
        |> SyncDevice.sync()

      ids = [stray | Enum.map(rates, &elem(&1, 0))]
      assert mac.outbox == []
      refute Repo.exists?(from m in Message, where: m.row_id in ^ids)
      assert Rates.list_manual_rates(Scope.system()) == []
      assert Settings.group_name(Scope.system()) != "WG"
      assert %{tables: %{"kasse_manual_rates" => []}} = Sync.snapshot(scope_of(h.anna))
    end

    test "is refused when stored, and the device converges back", %{h: h} do
      {:ok, rate} =
        Rates.put_manual_rate(scope_of(h.anna), %{
          currency: "USD",
          date: ~D[2026-11-01],
          rate: "1.1"
        })

      expense = create!(equal(h, "Markt", 3000, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
      share = Ids.kasse_expense_share(expense.id, h.ben)

      mac =
        h.anna
        |> device("mac")
        |> SyncDevice.write(
          [
            {"kasse_manual_rates", rate.id, %{rate: "1E+400"}},
            {"kasse_expense_shares", share, %{participant_id: h.cleo}}
          ],
          at(1)
        )
        |> SyncDevice.sync()

      assert [%{rate: rate_now}] = Rates.list_manual_rates(Scope.system())
      assert Decimal.equal?(rate_now, Decimal.new("1.1"))
      assert Repo.get!(ExpenseShare, share).participant_id == h.ben
      assert %{tables: %{"kasse_manual_rates" => [_rate]}} = Sync.snapshot(scope_of(h.anna))
      SyncDevice.assert_converged(mac, Abakus.Kasse.Rates.ManualRate, rate.id)
      SyncDevice.assert_converged(mac, ExpenseShare, share)
    end
  end

  test "an activity entry's details of another shape refuse the push, and the log still loads", %{
    h: h
  } do
    for details <- [
          ~s({"title":{"a":1}}),
          ~s({"title":"t","amount_cents":"x"}),
          ~s({"text":1}),
          ~s({"changes":"x"}),
          ~s({"changes":["x"]}),
          ~s({"changes":[{"field":{}}]}),
          ~s({"changes":[{"field":"Titel","old":"a","new":2}]})
        ] do
      entry = Ids.generate()

      assert {:error, {:invalid_value, "kasse_activities", "details", ^details}} =
               Sync.apply_messages(scope_of(h.anna), "mac", [
                 message("kasse_activities", entry, "details", details, "mac", at(1))
               ])

      refute Repo.get(Activity, entry)
    end

    fine = Ids.generate()

    h.anna
    |> device("mac")
    |> SyncDevice.edit(
      "kasse_activities",
      fine,
      %{
        actor_id: h.anna,
        action: "expense_updated",
        details: ~s({"title":"Markt","changes":[{"field":"Bezahlt von","old":null,"new":"Ben"}]}),
        inserted_at: "2026-11-10T09:01:00.000000Z"
      },
      at(1)
    )
    |> SyncDevice.push()

    assert fine in Enum.map(Activities.list_activities(Scope.system()), & &1.id)
    assert %{tables: %{"kasse_activities" => entries}} = Sync.snapshot(scope_of(h.anna))
    assert fine in Enum.map(entries, & &1.id)
  end

  describe "a recurring expense from a device" do
    setup %{h: h} do
      %{rule: Ids.generate(), rent: Ids.generate(), iphone: device(h.ben, "iphone")}
    end

    defp rule(c, start, next) do
      template =
        JSON.encode!(%{
          title: "Miete",
          category_id: nil,
          paid_by_id: c.h.ben,
          notes: "",
          reimbursement: false,
          split_mode: "equal",
          amount_cents: 60_000,
          original_amount: 60_000,
          original_currency: "EUR",
          fx_rate: "1.0",
          fx_source: nil,
          parts: [%{participant_id: c.h.anna, weight: 1}, %{participant_id: c.h.ben, weight: 1}]
        })

      {"kasse_recurring_expenses", c.rule,
       %{
         template: template,
         frequency: "monthly",
         start_date: start,
         next_date: next,
         active: true,
         created_by_id: c.h.ben,
         deleted_at: nil
       }}
    end

    defp rent(c, id, date) do
      [{"kasse_expenses", ^id, fields} | rest] =
        new_expense(id, "Miete", 60_000, c.h.ben, [c.h.anna, c.h.ben], nil)

      [{"kasse_expenses", id, %{fields | date: date, recurring_expense_id: c.rule}} | rest]
    end

    test "set up from an expense enters the occurrences due since", c do
      c.iphone
      |> SyncDevice.write(
        [rule(c, "2026-09-09", "2026-10-09") | rent(c, c.rent, "2026-09-09")],
        at(1)
      )
      |> SyncDevice.push()

      assert Repo.get!(Expense, c.rent).recurring_expense_id == c.rule

      assert Repo.all(
               from e in Expense,
                 where: e.recurring_expense_id == ^c.rule,
                 order_by: e.date,
                 select: e.date
             ) == [~D[2026-09-09], ~D[2026-10-09], ~D[2026-11-09]]

      assert %{template: %{title: "Miete", parts: [_, _]}, next_date: ~D[2026-12-09]} =
               Repo.get!(RecurringExpense, c.rule)
    end

    test "whose template has null where the expense has a value refuses the push", c do
      {"kasse_recurring_expenses", id, fields} = rule(c, "2026-09-09", "2026-10-09")
      template = JSON.decode!(fields.template)

      for {key, value} <- [{"title", nil}, {"parts", nil}, {"amount_cents", nil}] do
        broken = JSON.encode!(Map.put(template, key, value))

        assert {:error, {:invalid_value, "kasse_recurring_expenses", "template", ^broken}} =
                 Sync.apply_messages(c.iphone.scope, "iphone", [
                   message("kasse_recurring_expenses", id, "template", broken, "iphone", at(1))
                 ])
      end

      refute Repo.get(RecurringExpense, id)
    end

    test "keeps an expense given the rule and date of an occurrence there is off the rule", c do
      c.iphone
      |> SyncDevice.write(
        [rule(c, "2026-11-09", "2026-12-09") | rent(c, c.rent, "2026-11-09")],
        at(1)
      )
      |> SyncDevice.push()

      other = create!(equal(c.h, "Miete", 60_000, "2026-11-02", c.h.ben, [c.h.anna, c.h.ben]))

      iphone =
        c.iphone
        |> SyncDevice.edit(
          "kasse_expenses",
          other.id,
          %{recurring_expense_id: c.rule, date: "2026-11-09"},
          at(2)
        )
        |> SyncDevice.sync()

      assert %Expense{recurring_expense_id: nil, date: ~D[2026-11-02]} =
               Repo.get!(Expense, other.id)

      SyncDevice.assert_converged(iphone, Expense, other.id)
    end

    test "keeps two new expenses of the rule on one date, off the rule", c do
      twin = Ids.generate()

      iphone =
        c.iphone
        |> SyncDevice.write(
          [rule(c, "2026-11-09", "2026-12-09") | rent(c, c.rent, "2026-11-09")] ++
            rent(c, twin, "2026-11-09"),
          at(1)
        )
        |> SyncDevice.sync()

      for id <- [c.rent, twin] do
        assert %Expense{recurring_expense_id: nil, date: ~D[2026-11-09]} = Repo.get!(Expense, id)
        SyncDevice.assert_converged(iphone, Expense, id)
      end
    end

    test "does not get occurrences entered on the device", c do
      occurrence = Ids.generate()

      iphone =
        c.iphone
        |> SyncDevice.write(
          [rule(c, "2026-11-09", "2026-12-09") | rent(c, c.rent, "2026-11-09")],
          at(1)
        )
        |> SyncDevice.write(rent(c, occurrence, "2026-12-09"), at(2))
        |> SyncDevice.sync()

      assert Repo.get!(Expense, c.rent).recurring_expense_id == c.rule
      assert Repo.get!(Expense, occurrence).recurring_expense_id == nil
      SyncDevice.assert_converged(iphone, Expense, occurrence)
    end

    test "paused, resumed offline and deleted enters only what fell due since the resume", c do
      {"kasse_recurring_expenses", id, fields} = rule(c, "2026-09-09", "2026-10-09")

      iphone =
        c.iphone
        |> SyncDevice.write(
          [
            {"kasse_recurring_expenses", id, %{fields | active: false}}
            | rent(c, c.rent, "2026-09-09")
          ],
          at(1)
        )
        |> SyncDevice.push()

      assert occurrences(c.rule) == [~D[2026-09-09]]

      iphone =
        iphone
        |> SyncDevice.edit(
          "kasse_recurring_expenses",
          c.rule,
          %{active: true, next_date: "2026-11-09"},
          at(2)
        )
        |> SyncDevice.sync()

      assert occurrences(c.rule) == [~D[2026-09-09], ~D[2026-11-09]]
      assert %{active: true, next_date: ~D[2026-12-09]} = Repo.get!(RecurringExpense, c.rule)
      SyncDevice.assert_converged(iphone, RecurringExpense, c.rule)

      iphone =
        iphone
        |> SyncDevice.edit(
          "kasse_recurring_expenses",
          c.rule,
          %{deleted_at: "2026-11-10T09:03:00.000000Z"},
          at(3)
        )
        |> SyncDevice.sync()

      assert Recurring.list_rules(Scope.system()) == []

      refute Expense.recurring?(Expenses.get_expense(Scope.system(), c.rent))

      SyncDevice.assert_converged(iphone, RecurringExpense, c.rule)
    end

    defp occurrences(rule) do
      Repo.all(
        from e in Expense,
          where: e.recurring_expense_id == ^rule,
          order_by: e.date,
          select: e.date
      )
    end
  end

  test "a device's new template of a recurring expense replaces the old one whole", %{h: h} do
    rent = create!(equal(h, "Miete", 60_000, "2026-11-01", h.anna, [h.anna, h.ben]), h.anna)

    {:ok, rule, _created} =
      Recurring.create_rule(scope_of(h.anna), rent, :monthly, today: ~D[2026-11-10])

    mac = device(h.anna, "mac")

    template =
      mac |> SyncDevice.row("kasse_recurring_expenses", rule.id) |> Map.fetch!("template")

    mac
    |> SyncDevice.edit(
      "kasse_recurring_expenses",
      rule.id,
      %{
        template:
          template
          |> JSON.decode!()
          |> Map.merge(%{"title" => "Kaltmiete", "fx_rate" => "1.0"})
          |> JSON.encode!()
      },
      at(1)
    )
    |> SyncDevice.push()

    stored = Repo.get!(RecurringExpense, rule.id).template
    assert %{title: "Kaltmiete", amount_cents: 60_000, parts: [_, _]} = stored

    assert stored |> Tables.encode() |> JSON.decode!() ==
             Map.put(JSON.decode!(template), "title", "Kaltmiete")
  end

  describe "categories of one name" do
    setup %{h: h} do
      %{mac: device(h.anna, "mac"), urlaub: Ids.generate()}
    end

    defp urlaub(mac, id, minute),
      do:
        SyncDevice.edit(
          mac,
          "kasse_categories",
          id,
          %{name: "urlaub", position: 5, archived_at: nil},
          at(minute)
        )

    test "merge into the device's older one, which takes the mapping and the templates", c do
      %{h: h, urlaub: older} = c
      shared = account_fixture(%{name: "Gemeinsam", kind: :cash})
      travel = category_fixture(name: "Reisen")
      {:ok, _booked} = BudgetLink.switch_on(scope_of(h.anna), shared.id)
      {:ok, newer} = Categories.create_category(scope_of(h.ben), %{name: "Urlaub"})

      {:ok, _mapping} =
        BudgetLink.put_category_mapping(scope_of(h.anna), %{newer.id => travel.id})

      hotel =
        create!(
          %{
            equal(h, "Hotel", 6000, "2026-11-02", h.anna, [h.anna, h.ben])
            | category_id: newer.id
          },
          h.anna
        )

      {:ok, rule, _created} =
        Recurring.create_rule(scope_of(h.anna), hotel, :yearly, today: ~D[2026-11-10])

      mac = c.mac |> urlaub(older, 1) |> SyncDevice.sync()

      assert %Category{deleted_at: %DateTime{}} = Repo.get!(Category, newer.id)
      assert Repo.get!(Expense, hotel.id).category_id == older
      assert Repo.get!(RecurringExpense, rule.id).template.category_id == older
      assert BudgetLink.category_mapping(scope_of(h.anna)) == %{older => travel.id}
      assert Repo.get_by!(Transaction, kasse_expense_id: hotel.id).category_id == travel.id
      SyncDevice.assert_converged(mac, RecurringExpense, rule.id)

      assert List.last(activity_texts(:oldest_first)) ==
               "Gleichnamige Kategorien „urlaub“ zusammengeführt"
    end

    test "an expense that comes later to the merged one follows to the live one", c do
      %{h: h, mac: mac} = c
      {:ok, older} = Categories.create_category(scope_of(h.ben), %{name: "Urlaub"})
      newer = Ids.generate()
      mac = mac |> urlaub(newer, 1) |> SyncDevice.push()
      expense = Ids.generate()

      mac
      |> SyncDevice.write(
        new_expense(expense, "Fähre", 4000, h.anna, [h.anna, h.ben], newer),
        at(2)
      )
      |> SyncDevice.sync()
      |> SyncDevice.assert_converged(Expense, expense)

      assert Repo.get!(Expense, expense).category_id == older.id
    end
  end

  test "a device's change leads the linked transaction, though it is reconciled", %{h: h} do
    shared = account_fixture(%{name: "Gemeinsam", kind: :cash})
    {:ok, _booked} = BudgetLink.switch_on(scope_of(h.anna), shared.id)
    expense = create!(equal(h, "Markt", 3000, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
    linked = Repo.get_by!(Transaction, kasse_expense_id: expense.id)
    Repo.update_all(where(Transaction, id: ^linked.id), set: [cleared: :reconciled])

    h.ben
    |> device("iphone")
    |> SyncDevice.write(
      [
        {"kasse_expenses", expense.id, %{amount_cents: 4000, original_amount: 4000}}
        | for person <- [h.anna, h.ben] do
            {"kasse_expense_shares", Ids.kasse_expense_share(expense.id, person),
             %{amount_cents: 2000}}
          end
      ],
      at(1)
    )
    |> SyncDevice.sync()

    assert %Transaction{amount: 2000, cleared: :reconciled} = Repo.reload!(linked)
  end

  test "a device's changes lead a reimbursement's transfer, though its other side is reconciled",
       %{h: h} do
    shared = account_fixture(%{name: "Gemeinsam", kind: :cash})
    checking = account_fixture(%{name: "Giro", kind: :checking})
    {:ok, _booked} = BudgetLink.switch_on(scope_of(h.anna), shared.id)

    payback =
      create!(reimbursement(3000, "2026-11-02", h.anna, h.ben), h.anna,
        budget_account_id: checking.id
      )

    linked = Repo.get_by!(Transaction, kasse_expense_id: payback.id)

    Repo.update_all(where(Transaction, id: ^linked.transfer_transaction_id),
      set: [cleared: :reconciled]
    )

    share = Ids.kasse_expense_share(payback.id, h.ben)

    iphone =
      h.ben
      |> device("iphone")
      |> SyncDevice.write(
        [
          {"kasse_expenses", payback.id, %{amount_cents: 4000, original_amount: 4000}},
          {"kasse_expense_shares", share, %{amount_cents: 4000}}
        ],
        at(1)
      )
      |> SyncDevice.sync()

    assert %Transaction{amount: 4000} = Repo.reload!(linked)
    assert %Transaction{amount: -4000} = Repo.get!(Transaction, linked.transfer_transaction_id)

    iphone
    |> SyncDevice.edit("kasse_expenses", payback.id, %{deleted_at: "2026-11-10T09:02:00Z"}, at(2))
    |> SyncDevice.sync()

    assert %Transaction{deleted_at: %DateTime{}} = Repo.reload!(linked)
  end

  defp message(table, row_id, column, value, device, at) do
    %{
      "table" => table,
      "row_id" => row_id,
      "column" => column,
      "value" => value,
      "clock" =>
        Clock.to_string(%Clock{
          millis: DateTime.to_unix(at, :millisecond),
          counter: 0,
          device: device
        })
    }
  end

  describe "an expense's money block that never saw a share an older block added" do
    setup %{h: h} do
      expense = create!(equal(h, "Markt", 3000, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)

      block = fn device, cents, people, minute ->
        SyncDevice.write(
          device,
          [
            {"kasse_expenses", expense.id, %{amount_cents: cents, original_amount: cents}}
            | for person <- people do
                {"kasse_expense_shares", Ids.kasse_expense_share(expense.id, person),
                 %{
                   expense_id: expense.id,
                   participant_id: person,
                   weight: 1,
                   amount_cents: div(cents, length(people)),
                   deleted_at: nil
                 }}
              end
          ],
          at(minute)
        )
      end

      %{
        expense: expense,
        older: block.(device(h.cleo, "iphone"), 3000, [h.anna, h.ben, h.cleo], 1),
        newer: block.(device(h.ben, "ipad"), 4000, [h.anna, h.ben], 2)
      }
    end

    for order <- [:older_first, :newer_first] do
      test "wins whole, the older pushed #{order}", c do
        pushed =
          if unquote(order) == :older_first, do: [c.older, c.newer], else: [c.newer, c.older]

        devices = pushed |> Enum.map(&SyncDevice.push/1) |> Enum.map(&SyncDevice.pull/1)

        shares =
          Repo.all(from s in ExpenseShare, where: s.expense_id == ^c.expense.id, order_by: s.id)

        assert Repo.get!(Expense, c.expense.id).amount_cents == 4000

        assert shares |> Enum.filter(&is_nil(&1.deleted_at)) |> Enum.map(& &1.amount_cents) ==
                 [2000, 2000]

        for device <- devices,
            share <- shares,
            do: SyncDevice.assert_converged(device, ExpenseShare, share.id)
      end
    end
  end

  describe "a money block that loses a share's deleted_at to the server's newer write" do
    setup %{h: h} do
      expense = create!(equal(h, "Markt", 3000, "2026-11-02", h.anna, [h.anna, h.ben]), h.anna)
      ipad = device(h.ben, "ipad")

      block = fn device, cents, people, gone, minute ->
        share = fn person, fields ->
          {"kasse_expense_shares", Ids.kasse_expense_share(expense.id, person),
           Map.merge(%{expense_id: expense.id, participant_id: person, weight: 1}, fields)}
        end

        SyncDevice.write(
          device,
          [{"kasse_expenses", expense.id, %{amount_cents: cents, original_amount: cents}}] ++
            for(
              person <- people,
              do: share.(person, %{amount_cents: div(cents, length(people)), deleted_at: nil})
            ) ++
            for(
              person <- gone,
              do: share.(person, %{amount_cents: 0, deleted_at: DateTime.to_iso8601(at(minute))})
            ),
          at(minute)
        )
      end

      everyone = [h.anna, h.ben, h.cleo]
      mac = h.anna |> device("mac") |> block.(3000, everyone, [], 1) |> SyncDevice.push()
      iphone = device(h.cleo, "iphone")
      ipad = block.(ipad, 4000, [h.anna, h.ben], [], 2)
      mac = block.(mac, 6000, everyone, [], 3)

      fix_now(at(4))
      ipad = SyncDevice.sync(ipad)
      fix_now(at(5))
      mac = SyncDevice.sync(mac)

      %{expense: expense, block: block, mac: mac, ipad: ipad, iphone: iphone}
    end

    defp live_shares(expense) do
      shares =
        Repo.all(from s in ExpenseShare, where: s.expense_id == ^expense.id, order_by: s.id)

      {shares, shares |> Enum.filter(&is_nil(&1.deleted_at)) |> Enum.map(& &1.amount_cents)}
    end

    test "brings back a share the server deleted for an older block", c do
      ipad = SyncDevice.pull(c.ipad)

      assert Repo.get!(Expense, c.expense.id).amount_cents == 6000
      assert {shares, [2000, 2000, 2000]} = live_shares(c.expense)

      for device <- [c.mac, ipad],
          share <- shares,
          do: SyncDevice.assert_converged(device, ExpenseShare, share.id)
    end

    test "deletes a share it deleted that the server brought back", %{h: h} = c do
      fix_now(at(6))

      iphone =
        c.iphone
        |> c.block.(3000, [h.anna, h.ben], [h.cleo], 4)
        |> SyncDevice.sync()

      mac = SyncDevice.pull(c.mac)

      assert Repo.get!(Expense, c.expense.id).amount_cents == 3000
      assert {shares, [1500, 1500]} = live_shares(c.expense)

      for device <- [mac, iphone],
          share <- shares,
          do: SyncDevice.assert_converged(device, ExpenseShare, share.id)
    end
  end

  test "a device's group name, person and new category count on the server", %{h: h} do
    sport = Ids.generate()
    archived = "2026-11-10T09:01:00.000000Z"

    mac =
      h.anna
      |> device("mac")
      |> SyncDevice.write(
        [
          {"kasse_settings", Ids.kasse_settings(), %{group_name: "WG Zipfel"}},
          {"kasse_participants", h.ben, %{name: "Benjamin"}},
          {"kasse_participants", h.cleo, %{archived_at: archived}},
          {"kasse_categories", sport,
           %{name: "Sport", position: 15, archived_at: nil, deleted_at: nil}},
          {"kasse_categories", h.restaurant, %{position: 25}},
          {"kasse_activities", Ids.generate(),
           %{
             actor_id: h.anna,
             action: "settings_updated",
             expense_id: nil,
             details: JSON.encode!(%{text: "Kategorie „Sport“ hinzugefügt"}),
             inserted_at: archived
           }}
        ],
        at(1)
      )
      |> SyncDevice.sync()

    assert Settings.group_name(Scope.system()) == "WG Zipfel"
    assert Repo.get!(Participant, h.ben).name == "Benjamin"
    assert Repo.get!(Participant, h.cleo).archived_at == ~U[2026-11-10 09:01:00.000000Z]

    assert ["Lebensmittel", "Sport", "Restaurant" | _] =
             Enum.map(Categories.list_categories(Scope.system()), & &1.name)

    assert last_activity() == "Kategorie „Sport“ hinzugefügt"
    SyncDevice.assert_converged(mac, Category, sport)
    SyncDevice.assert_converged(mac, Participant, h.cleo)
  end

  test "a device's manual rate and foreign expense count on the server as on the device", %{h: h} do
    rate_id = Ids.kasse_manual_rate("THB", ~D[2026-11-01])

    [{"kasse_expenses", id, fields} | rest] =
      new_expense(Ids.generate(), "Garküche", 3200, h.anna, [h.anna, h.ben], nil)

    foreign =
      Map.merge(fields, %{
        original_amount: 120_000,
        original_currency: "THB",
        fx_rate: "37.5",
        fx_source: "manual"
      })

    device(h.anna, "iphone")
    |> SyncDevice.write(
      [
        {"kasse_manual_rates", rate_id,
         %{currency: "THB", date: "2026-11-01", rate: "37.5", deleted_at: nil}},
        {"kasse_expenses", id, foreign} | rest
      ],
      at(1)
    )
    |> SyncDevice.push()

    assert {:ok, %{source: :manual, rate: 37.5}} =
             Rates.rate(Scope.system(), "THB", ~D[2026-11-09])

    assert %Expense{
             amount_cents: 3200,
             original_amount: 120_000,
             fx_rate: 37.5,
             fx_source: :manual
           } =
             Repo.get!(Expense, id)
  end
end
