defmodule Abakus.Repo.Migrations.SyncTheKasse do
  use Ecto.Migration

  # The UUIDv5 namespace of Abakus.Ids, copied: a migration must not change with the app.
  @namespace "1d70d95f-102c-4115-966f-5db73210e37c"

  def up do
    allow_group_messages()

    for table <- [:kasse_expense_shares, :kasse_recurring_expenses, :kasse_categories] do
      alter table(table) do
        add :deleted_at, :utc_datetime_usec
      end
    end

    create table(:kasse_manual_rates, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :currency, :string, null: false
      add :date, :date, null: false

      add :rate, :decimal,
        null: false,
        check: %{name: "kasse_manual_rates_rate_check", expr: "rate > 0"}

      add :deleted_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create index(:kasse_manual_rates, [:currency, :date])
    flush()

    move_manual_rates()
  end

  def down, do: raise(Ecto.MigrationError, "syncing the Kasse is irreversible")

  # The group's messages have no user; SQLite drops a NOT NULL only by rebuilding the table, ids kept as cursors.
  defp allow_group_messages do
    execute("""
    CREATE TABLE "sync_messages_new" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      "user_id" INTEGER CONSTRAINT "sync_messages_user_id_fkey" REFERENCES "users"("id") ON DELETE RESTRICT,
      "table" TEXT NOT NULL, "row_id" TEXT NOT NULL, "column" TEXT NOT NULL, "value" TEXT NOT NULL,
      "clock" TEXT NOT NULL, "device" TEXT NOT NULL, "inserted_at" TEXT NOT NULL)
    """)

    execute(~s|INSERT INTO "sync_messages_new" SELECT * FROM "sync_messages"|)
    execute(~s|DROP TABLE "sync_messages"|)
    execute(~s|ALTER TABLE "sync_messages_new" RENAME TO "sync_messages"|)
    create unique_index(:sync_messages, [:clock, :table, :row_id, :column])
    create index(:sync_messages, [:user_id])
  end

  defp move_manual_rates do
    now = DateTime.utc_now() |> DateTime.to_iso8601()

    %{rows: rows} =
      repo().query!(
        "SELECT currency, date, CAST(rate AS TEXT) FROM exchange_rates WHERE source = 'manual'"
      )

    for [currency, date, rate] <- rows do
      repo().query!(
        "INSERT INTO kasse_manual_rates (id, currency, date, rate, inserted_at, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?5)",
        [v5(["kasse_manual_rate", currency, date]), currency, date, rate, now]
      )
    end

    repo().query!("DELETE FROM exchange_rates WHERE source = 'manual'")
  end

  defp v5(parts) do
    {:ok, namespace} = Ecto.UUID.dump(@namespace)

    <<a::48, _version::4, b::12, _variant::2, c::62, _rest::32>> =
      :crypto.hash(:sha, namespace <> Enum.join(parts, "/"))

    Ecto.UUID.cast!(<<a::48, 5::4, b::12, 2::2, c::62>>)
  end
end
