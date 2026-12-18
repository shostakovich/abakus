defmodule Abakus.Kasse.UuidMigrationTest do
  use ExUnit.Case

  alias Abakus.{Ids, Repo, TestMigrations}
  alias Abakus.Kasse.{Balances, Expenses, Recurring, Settings}
  alias Abakus.Users.Scope

  @moduletag :tmp_dir
  @before 20_261_130_120_000
  @now "'2026-10-01T10:00:00.000000Z'"
  @uuid ~r/^[0-9a-f]{8}-[0-9a-f]{4}-[57][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/
  @account "01890a5d-ac96-774b-bcce-b302099a8057"
  @budget_category "01890a5d-ac96-774b-bcce-b302099a8058"

  setup %{tmp_dir: dir} do
    repo = TestMigrations.start_repo!(dir)
    TestMigrations.run!(repo, to: @before)
    insert_kasse()
    %{repo: repo}
  end

  defp insert_kasse do
    sql!("DELETE FROM kasse_categories")

    sql!("""
    INSERT INTO users (id, email, passkey_handle, inserted_at, updated_at, budget_owner)
    VALUES (1, 'anna@example.com', x'01', #{@now}, #{@now}, 1), (2, 'ben@example.com', x'02', #{@now}, #{@now}, 0),
           (3, 'cleo@example.com', x'03', #{@now}, #{@now}, 0)
    """)

    insert!("kasse_participants", ~w(id user_id name), [
      [1, 1, "Anna"],
      [2, 2, "Ben"],
      [3, 3, "Cleo"]
    ])

    insert!("kasse_categories", ~w(id name position), [[7, "Lebensmittel", 0], [8, "Reisen", 1]])
    insert!("kasse_settings", ~w(id group_name), [[1, "WG"]])

    template =
      Jason.encode!(%{
        title: "Miete",
        category_id: 8,
        paid_by_id: 2,
        notes: "",
        reimbursement: false,
        split_mode: "shares",
        amount_cents: 1_000,
        original_amount: 1_000,
        original_currency: "EUR",
        fx_rate: 1.0,
        fx_source: nil,
        parts: [%{participant_id: 1, weight: 2}, %{participant_id: 3, weight: 1}]
      })

    insert!(
      "kasse_recurring_expenses",
      ~w(id template frequency start_date next_date active created_by_id),
      [[4, template, "monthly", "2026-10-01", "2026-12-01", 1, 1]]
    )

    insert!(
      "kasse_expenses",
      ~w(id title title_folded date category_id paid_by_id split_mode amount_cents original_amount
         recurring_expense_id reimbursement deleted_at),
      [
        [10, "Markt", "markt", "2026-10-02", 7, 1, "equal", 1_001, 1_001, nil, 0, nil],
        [11, "Miete", "miete", "2026-11-01", 8, 2, "shares", 1_000, 1_000, 4, 0, nil],
        [12, "Rückzahlung", "rückzahlung", "2026-11-02", nil, 3, "equal", 300, 300, nil, 1, nil],
        [
          13,
          "Kino",
          "kino",
          "2026-11-03",
          nil,
          1,
          "equal",
          2_000,
          2_000,
          nil,
          0,
          "2026-11-04T10:00:00Z"
        ]
      ]
    )

    insert!(
      "kasse_expense_shares",
      ~w(expense_id participant_id weight amount_cents),
      [
        [10, 1, 1, 333],
        [10, 2, 1, 334],
        [10, 3, 1, 334],
        [11, 1, 2, 667],
        [11, 3, 1, 333],
        [12, 1, 1, 300],
        [13, 1, 1, 1_000],
        [13, 2, 1, 1_000]
      ]
    )

    insert!("kasse_activities", ~w(id actor_id action expense_id details), [
      [20, 1, "expense_created", 10, ~s({"title":"Markt"})],
      [21, nil, "expense_created", 11, ~s({"title":"Miete"})],
      [22, 2, "settings_updated", nil, ~s({"text":"Gruppe umbenannt"})]
    ])

    sql!("""
    INSERT INTO accounts (id, user_id, name, kind, shared_expenses, inserted_at, updated_at)
    VALUES ('#{@account}', 1, 'Kasse', 'checking', 1, #{@now}, #{@now})
    """)

    sql!("""
    INSERT INTO category_groups (id, user_id, name, internal, position, inserted_at, updated_at)
    VALUES ('#{@budget_category}0', 1, 'Alltag', 0, 0, #{@now}, #{@now})
    """)

    sql!("""
    INSERT INTO categories (id, user_id, category_group_id, name, lookup_key, internal, position, inserted_at, updated_at)
    VALUES ('#{@budget_category}', 1, '#{@budget_category}0', 'Essen', 'essen', 0, 0, #{@now}, #{@now})
    """)

    insert!("kasse_budget_links", ~w(participant_id account_id start_date), [[1, @account, nil]])
    sql!("INSERT INTO kasse_budget_category_mappings VALUES (7, '#{@budget_category}')")

    for {id, expense_id, amount} <- [{"a", 10, 668}, {"b", 11, -333}, {"c", 12, -300}] do
      sql!("""
      INSERT INTO transactions (id, user_id, account_id, date, amount, approved, source, led_by, kasse_expense_id,
        inserted_at, updated_at)
      VALUES ('01890a5d-ac96-774b-bcce-b302099a80#{id}0', 1, '#{@account}', '2026-11-01', #{amount}, 1, 'kasse',
        'kasse', #{expense_id}, #{@now}, #{@now})
      """)
    end
  end

  defp insert!(table, columns, rows) do
    with_times =
      case table do
        "kasse_expense_shares" -> []
        "kasse_activities" -> ["inserted_at"]
        _table -> ["inserted_at", "updated_at"]
      end

    for row <- rows do
      values =
        Enum.map(1..length(row), &"?#{&1}") ++ Enum.map(with_times, fn _time -> @now end)

      sql!(
        ~s|INSERT INTO "#{table}" (#{Enum.join(columns ++ with_times, ", ")}) VALUES (#{Enum.join(values, ", ")})|,
        row
      )
    end
  end

  defp sql!(sql, params \\ []), do: Repo.query!(sql, params).rows

  defp ids(table), do: sql!(~s|SELECT id FROM "#{table}" ORDER BY id|) |> Enum.map(&hd/1)

  defp by_name(table) do
    sql!(~s|SELECT name, id FROM "#{table}"|) |> Map.new(&List.to_tuple/1)
  end

  defp expense_ids do
    sql!("SELECT title, id FROM kasse_expenses") |> Map.new(&List.to_tuple/1)
  end

  test "gives every row a UUID in the order of its old id", %{repo: repo} do
    old = %{
      participants: sql!("SELECT name FROM kasse_participants ORDER BY id"),
      categories: sql!("SELECT name FROM kasse_categories ORDER BY id"),
      expenses: sql!("SELECT title FROM kasse_expenses ORDER BY id"),
      activities: sql!("SELECT action FROM kasse_activities ORDER BY id")
    }

    TestMigrations.run!(repo)

    for table <-
          ~w(kasse_participants kasse_categories kasse_recurring_expenses kasse_expenses kasse_expense_shares
             kasse_activities kasse_settings) do
      assert Enum.all?(ids(table), &(&1 =~ @uuid)), table
    end

    assert sql!("SELECT name FROM kasse_participants ORDER BY id") == old.participants
    assert sql!("SELECT name FROM kasse_categories ORDER BY id") == old.categories
    assert sql!("SELECT title FROM kasse_expenses ORDER BY id") == old.expenses
    assert sql!("SELECT action FROM kasse_activities ORDER BY id") == old.activities
    assert ids("kasse_settings") == [Ids.kasse_settings()]
    assert Settings.group_name(Scope.system()) == "WG"
  end

  test "names a share after its expense and person", %{repo: repo} do
    TestMigrations.run!(repo)
    people = by_name("kasse_participants")
    markt = expense_ids()["Markt"]

    assert sql!(
             "SELECT id, participant_id, weight, amount_cents FROM kasse_expense_shares WHERE expense_id = ? ORDER BY participant_id",
             [markt]
           ) == [
             [Ids.kasse_expense_share(markt, people["Anna"]), people["Anna"], 1, 333],
             [Ids.kasse_expense_share(markt, people["Ben"]), people["Ben"], 1, 334],
             [Ids.kasse_expense_share(markt, people["Cleo"]), people["Cleo"], 1, 334]
           ]

    assert_raise Exqlite.Error, ~r/UNIQUE constraint failed/, fn ->
      sql!("INSERT INTO kasse_expense_shares VALUES (?, ?, ?, 1, 1, NULL)", [
        Ecto.UUID.generate(),
        markt,
        people["Anna"]
      ])
    end
  end

  test "keeps every expense, share, template and link, and every Kasse balance", %{repo: repo} do
    TestMigrations.run!(repo)
    people = by_name("kasse_participants")
    categories = by_name("kasse_categories")
    expenses = expense_ids()
    [rule] = Recurring.list_rules(Scope.system())

    assert Balances.balances(Scope.system()) == %{
             people["Anna"] => 1_001 - 333 - 667 - 300,
             people["Ben"] => 1_000 - 334,
             people["Cleo"] => 300 - 334 - 333
           }

    assert sql!(
             "SELECT title, category_id, paid_by_id, recurring_expense_id, deleted_at IS NOT NULL FROM kasse_expenses ORDER BY id"
           ) ==
             [
               ["Markt", categories["Lebensmittel"], people["Anna"], nil, 0],
               ["Miete", categories["Reisen"], people["Ben"], rule.id, 0],
               ["Rückzahlung", nil, people["Cleo"], nil, 0],
               ["Kino", nil, people["Anna"], nil, 1]
             ]

    assert rule.created_by_id == people["Anna"]
    assert rule.template.category_id == categories["Reisen"]
    assert rule.template.paid_by_id == people["Ben"]

    assert Enum.map(rule.template.parts, &{&1.participant_id, &1.weight}) == [
             {people["Anna"], 2},
             {people["Cleo"], 1}
           ]

    assert sql!("SELECT actor_id, expense_id FROM kasse_activities ORDER BY id") == [
             [people["Anna"], expenses["Markt"]],
             [nil, expenses["Miete"]],
             [people["Ben"], nil]
           ]

    assert sql!("SELECT participant_id, account_id FROM kasse_budget_links") == [
             [people["Anna"], @account]
           ]

    assert sql!("SELECT category_id, budget_category_id FROM kasse_budget_category_mappings") == [
             [categories["Lebensmittel"], @budget_category]
           ]

    assert sql!("SELECT kasse_expense_id, amount FROM transactions ORDER BY id") == [
             [expenses["Markt"], 668],
             [expenses["Miete"], -333],
             [expenses["Rückzahlung"], -300]
           ]

    assert Expenses.get_expense(Scope.system(), expenses["Markt"]).shares
           |> Enum.map(& &1.amount_cents) ==
             [333, 334, 334]

    assert sql!("PRAGMA foreign_keys") == [[1]]
  end

  test "refuses a template that names nobody and leaves the tables as they are", %{repo: repo} do
    sql!("UPDATE kasse_recurring_expenses SET template = json_set(template, '$.paid_by_id', 99)")

    assert_raise RuntimeError, ~r/paid_by_id 99 points at no row of kasse_participants/, fn ->
      TestMigrations.run!(repo)
    end

    assert ids("kasse_expenses") == [10, 11, 12, 13]
    assert sql!("SELECT count(*) FROM transactions WHERE kasse_expense_id = 10") == [[1]]
  end
end
