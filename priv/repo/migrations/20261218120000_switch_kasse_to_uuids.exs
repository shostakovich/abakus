defmodule Abakus.Repo.Migrations.SwitchKasseToUuids do
  use Ecto.Migration

  # SQLite changes a column's type only by rebuilding its table, with foreign keys off so a drop deletes nothing.
  @disable_ddl_transaction true
  @disable_migration_lock true

  # The UUIDv5 namespace of Abakus.Ids, copied: a migration must not change with the app.
  @namespace "1d70d95f-102c-4115-966f-5db73210e37c"

  @ordered ~w(kasse_participants kasse_categories kasse_recurring_expenses kasse_expenses kasse_activities)

  @references [
    {"kasse_participants", id: "kasse_participants"},
    {"kasse_categories", id: "kasse_categories"},
    {"kasse_settings", id: "kasse_settings"},
    {"kasse_recurring_expenses",
     id: "kasse_recurring_expenses", created_by_id: "kasse_participants"},
    {"kasse_expenses",
     id: "kasse_expenses",
     category_id: "kasse_categories",
     paid_by_id: "kasse_participants",
     recurring_expense_id: "kasse_recurring_expenses"},
    {"kasse_expense_shares",
     id: "kasse_expense_shares",
     expense_id: "kasse_expenses",
     participant_id: "kasse_participants"},
    {"kasse_activities",
     id: "kasse_activities", actor_id: "kasse_participants", expense_id: "kasse_expenses"},
    {"kasse_budget_links", participant_id: "kasse_participants"},
    {"kasse_budget_category_mappings", category_id: "kasse_categories"},
    {"transactions", kasse_expense_id: "kasse_expenses"}
  ]

  def up do
    with_foreign_keys_off(fn ->
      map_ids()
      before = figures(&new_id/2)
      for {table, columns} <- @references, do: rebuild(table, columns)
      rewrite_templates()
      check_figures!(before, figures(fn _table, column -> column end))
      query!("DROP TABLE uuid_ids")
      query!("DROP TABLE share_ids")
    end)
  end

  def down, do: raise(Ecto.MigrationError, "switching the Kasse's ids to UUIDs is irreversible")

  # New ids in the order of the old ones, so lists, shares and ties in the settlement keep their order.
  defp map_ids do
    query!(
      "CREATE TEMP TABLE uuid_ids (tbl TEXT NOT NULL, old INTEGER NOT NULL, new TEXT NOT NULL, PRIMARY KEY (tbl, old)) WITHOUT ROWID"
    )

    for table <- @ordered do
      ids = rows(~s|SELECT id FROM "#{table}" ORDER BY id|)
      put_ids(table, Enum.map(ids, fn [id] -> {id, v7()} end))
    end

    put_ids(
      "kasse_settings",
      Enum.map(rows("SELECT id FROM kasse_settings"), fn [id] -> {id, v5(["kasse_settings"])} end)
    )

    map_share_ids()
  end

  defp map_share_ids do
    query!("""
    CREATE TEMP TABLE share_ids (expense_id INTEGER NOT NULL, participant_id INTEGER NOT NULL, new TEXT NOT NULL,
      PRIMARY KEY (expense_id, participant_id)) WITHOUT ROWID
    """)

    shares =
      rows("""
      SELECT s.expense_id, s.participant_id, #{new_id("kasse_expenses", "s.expense_id")},
        #{new_id("kasse_participants", "s.participant_id")}
      FROM kasse_expense_shares s
      """)

    for chunk <- Enum.chunk_every(shares, 300) do
      values =
        Enum.map_join(1..length(chunk), ", ", &"(?#{3 * &1 - 2}, ?#{3 * &1 - 1}, ?#{3 * &1})")

      params =
        Enum.flat_map(chunk, fn [expense_id, participant_id, new_expense, new_participant] ->
          [expense_id, participant_id, v5(["kasse_expense_share", new_expense, new_participant])]
        end)

      query!("INSERT INTO share_ids VALUES #{values}", params)
    end
  end

  defp put_ids(table, ids) do
    for chunk <- Enum.chunk_every(ids, 300) do
      values = Enum.map_join(1..length(chunk), ", ", &"(?1, ?#{2 * &1}, ?#{2 * &1 + 1})")

      query!("INSERT INTO uuid_ids VALUES #{values}", [
        table | Enum.flat_map(chunk, &Tuple.to_list/1)
      ])
    end
  end

  defp new_id(table, column),
    do: "(SELECT new FROM uuid_ids WHERE tbl = '#{table}' AND old = #{column})"

  defp rebuild(table, columns) do
    [[sql]] = rows("SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?", [table])

    indexes =
      rows(
        "SELECT sql FROM sqlite_master WHERE type = 'index' AND tbl_name = ? AND sql IS NOT NULL",
        [table]
      )

    new = table <> "_new"

    columns
    |> Enum.reduce(
      replace!(sql, ~s|CREATE TABLE "#{table}"|, ~s|CREATE TABLE "#{new}"|),
      &uuid_column(table, &1, &2)
    )
    |> query!()

    names = Enum.map(rows("SELECT name FROM pragma_table_info(?)", [new]), &hd/1)
    mapped = Map.new(columns, fn {column, target} -> {Atom.to_string(column), target} end)

    values =
      Enum.map_join(names, ", ", fn name ->
        case mapped do
          %{"id" => "kasse_expense_shares"} when name == "id" ->
            "(SELECT new FROM share_ids i WHERE i.expense_id = t.expense_id AND i.participant_id = t.participant_id)"

          %{^name => target} ->
            new_id(target, ~s|t."#{name}"|)

          _unmapped ->
            ~s|t."#{name}"|
        end
      end)

    query!(
      ~s|INSERT INTO "#{new}" (#{Enum.map_join(names, ", ", &~s|"#{&1}"|)}) SELECT #{values} FROM "#{table}" t|
    )

    check_mapped!(table, new, Map.keys(mapped) -- ["id"])
    query!(~s|DROP TABLE "#{table}"|)
    query!(~s|ALTER TABLE "#{new}" RENAME TO "#{table}"|)
    for [index] <- indexes, do: query!(index)
    after_rebuild(table)
  end

  # The single row's id was 1 by a check, whose name SQLite stores quoted or not.
  defp uuid_column("kasse_settings", {:id, _table}, sql),
    do:
      replace!(
        sql,
        ~r/"id" INTEGER CONSTRAINT "?kasse_settings_id_check"? CHECK \(id = 1\) PRIMARY KEY/,
        ~s|"id" TEXT NOT NULL PRIMARY KEY|
      )

  # A share gets an id of its own; its expense and person stay unique.
  defp uuid_column("kasse_expense_shares", {:id, _table}, sql) do
    sql
    |> replace!(
      ~s|"kasse_expense_shares_new" (|,
      ~s|"kasse_expense_shares_new" ("id" TEXT NOT NULL PRIMARY KEY, |
    )
    |> replace!(~s|, PRIMARY KEY ("expense_id","participant_id")) WITHOUT ROWID|, ")")
  end

  defp uuid_column(_table, {:id, _target}, sql),
    do:
      replace!(
        sql,
        ~s|"id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT|,
        ~s|"id" TEXT NOT NULL PRIMARY KEY|
      )

  defp uuid_column(_table, {column, _target}, sql),
    do: replace!(sql, ~s|"#{column}" INTEGER|, ~s|"#{column}" TEXT|)

  defp after_rebuild("kasse_expense_shares"),
    do:
      query!(
        ~s|CREATE UNIQUE INDEX "kasse_expense_shares_expense_id_participant_id_index" ON "kasse_expense_shares" ("expense_id", "participant_id")|
      )

  defp after_rebuild(_table), do: :ok

  # An id without a row to map it to would become NULL.
  defp check_mapped!(table, new, columns) do
    for column <- columns do
      count = ~s|SELECT count("#{column}") FROM|

      if rows(~s|#{count} "#{table}"|) != rows(~s|#{count} "#{new}"|),
        do: raise("#{table}.#{column} points at rows that do not exist")
    end
  end

  # A recurring expense's template names its category, payer and people by id.
  defp rewrite_templates do
    ids =
      Map.new(rows("SELECT tbl, old, new FROM uuid_ids"), fn [table, old, new] ->
        {{table, old}, new}
      end)

    for [id, template] <- rows("SELECT id, template FROM kasse_recurring_expenses") do
      template = Jason.decode!(template)

      template =
        template
        |> map_id("category_id", "kasse_categories", ids)
        |> map_id("paid_by_id", "kasse_participants", ids)
        |> Map.update("parts", [], fn parts ->
          Enum.map(parts, &map_id(&1, "participant_id", "kasse_participants", ids))
        end)

      query!("UPDATE kasse_recurring_expenses SET template = ? WHERE id = ?", [
        Jason.encode!(template),
        id
      ])
    end
  end

  defp map_id(map, key, table, ids) do
    case map[key] do
      old when is_integer(old) -> %{map | key => mapped_id!(ids, table, key, old)}
      _none -> map
    end
  end

  defp mapped_id!(ids, table, key, old) do
    case ids do
      %{{^table, ^old} => new} -> new
      _missing -> raise("A recurring expense's #{key} #{old} points at no row of #{table}")
    end
  end

  # What the Kasse is made of, by the new ids: every row and reference, the balances, the budget link and the
  # templates' references.
  defp figures(id) do
    live = "e.deleted_at IS NULL"

    %{
      counts:
        for table <-
              ~w(kasse_participants kasse_categories kasse_settings kasse_recurring_expenses kasse_expenses
                 kasse_expense_shares kasse_activities kasse_budget_links kasse_budget_category_mappings) do
          [table | hd(rows(~s|SELECT count(*) FROM "#{table}"|))]
        end,
      balances:
        rows("""
        SELECT #{id.("kasse_participants", "p.id")},
          (SELECT coalesce(sum(e.amount_cents), 0) FROM kasse_expenses e WHERE e.paid_by_id = p.id AND #{live}) -
          (SELECT coalesce(sum(s.amount_cents), 0) FROM kasse_expense_shares s
           JOIN kasse_expenses e ON e.id = s.expense_id WHERE s.participant_id = p.id AND #{live})
        FROM kasse_participants p
        """),
      expenses:
        rows("""
        SELECT #{id.("kasse_expenses", "e.id")}, #{id.("kasse_categories", "e.category_id")},
          #{id.("kasse_participants", "e.paid_by_id")}, #{id.("kasse_recurring_expenses", "e.recurring_expense_id")},
          e.title, e.date, e.amount_cents, e.original_amount, e.original_currency, e.fx_rate, e.split_mode,
          e.reimbursement, e.deleted_at
        FROM kasse_expenses e
        """),
      shares:
        rows("""
        SELECT #{id.("kasse_expenses", "s.expense_id")}, #{id.("kasse_participants", "s.participant_id")},
          s.weight, s.amount_cents
        FROM kasse_expense_shares s
        """),
      recurring:
        rows("""
        SELECT #{id.("kasse_recurring_expenses", "r.id")}, #{id.("kasse_participants", "r.created_by_id")},
          r.frequency, r.start_date, r.next_date, r.active,
          #{id.("kasse_categories", "json_extract(r.template, '$.category_id')")},
          #{id.("kasse_participants", "json_extract(r.template, '$.paid_by_id')")},
          json_extract(r.template, '$.amount_cents'),
          (SELECT group_concat(#{id.("kasse_participants", "json_extract(p.value, '$.participant_id')")} || ':' ||
             json_extract(p.value, '$.weight'), ',')
           FROM json_each(r.template, '$.parts') p)
        FROM kasse_recurring_expenses r
        """),
      activities:
        rows("""
        SELECT #{id.("kasse_activities", "a.id")}, #{id.("kasse_participants", "a.actor_id")},
          #{id.("kasse_expenses", "a.expense_id")}, a.action, a.details, a.inserted_at
        FROM kasse_activities a
        """),
      budget_links:
        rows(
          "SELECT #{id.("kasse_participants", "participant_id")}, account_id, start_date FROM kasse_budget_links"
        ),
      category_mappings:
        rows(
          "SELECT #{id.("kasse_categories", "category_id")}, budget_category_id FROM kasse_budget_category_mappings"
        ),
      linked_transactions:
        rows("""
        SELECT t.id, #{id.("kasse_expenses", "t.kasse_expense_id")}, t.account_id, t.amount, t.deleted_at
        FROM transactions t WHERE t.kasse_expense_id IS NOT NULL
        """),
      shared_expenses_accounts:
        rows("""
        SELECT a.id, count(t.id), coalesce(sum(t.amount), 0) FROM accounts a
        LEFT JOIN transactions t ON t.account_id = a.id AND t.deleted_at IS NULL AND t.matched_transaction_id IS NULL
        WHERE a.shared_expenses GROUP BY a.id
        """)
    }
    |> Map.new(fn {name, rows} -> {name, Enum.sort(rows)} end)
  end

  defp check_figures!(before, now) do
    for {name, rows} <- before,
        rows != now[name],
        do: raise("The Kasse's #{name} differ after switching to UUIDs; nothing was changed")
  end

  # Copies of Abakus.Ids.
  defp v7, do: Ecto.UUID.generate(version: 7, precision: :monotonic)

  defp v5(parts) do
    {:ok, namespace} = Ecto.UUID.dump(@namespace)

    <<a::48, _version::4, b::12, _variant::2, c::62, _rest::32>> =
      :crypto.hash(:sha, namespace <> Enum.join(parts, "/"))

    Ecto.UUID.cast!(<<a::48, 5::4, b::12, 2::2, c::62>>)
  end

  defp with_foreign_keys_off(fun) do
    repo().checkout(fn ->
      query!("PRAGMA foreign_keys = OFF")

      try do
        repo().transaction(fn ->
          fun.()

          with [_ | _] = broken <- rows("PRAGMA foreign_key_check"),
               do: raise("Broken foreign keys: #{inspect(broken)}")
        end)
      after
        query!("PRAGMA foreign_keys = ON")
      end
    end)
  end

  defp replace!(string, pattern, replacement) do
    if contains?(string, pattern),
      do: String.replace(string, pattern, replacement),
      else: raise("#{inspect(pattern)} not found in #{string}")
  end

  defp contains?(string, %Regex{} = pattern), do: Regex.match?(pattern, string)
  defp contains?(string, pattern), do: String.contains?(string, pattern)

  defp rows(sql, params \\ []), do: query!(sql, params).rows

  defp query!(sql, params \\ []), do: repo().query!(sql, params, log: false)
end
