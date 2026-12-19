defmodule Abakus.Repo.Migrations.RecordReimbursementAccounts do
  use Ecto.Migration

  # The budget account of a reimbursement, a synced row of the budget owner named after its expense (#184).
  def change do
    create table(:kasse_reimbursement_accounts, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :user_id, references(:users, on_delete: :restrict), null: false

      add :expense_id, references(:kasse_expenses, type: :uuid, on_delete: :restrict), null: false

      add :account_id, references(:accounts, type: :uuid, on_delete: :restrict)
      add :deleted_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create index(:kasse_reimbursement_accounts, [:user_id])
    create index(:kasse_reimbursement_accounts, [:expense_id])
  end
end
