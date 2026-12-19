defmodule Abakus.Kasse.BudgetLink.ReimbursementAccount do
  @moduledoc """
  The budget account the budget owner chose for a reimbursement, a synced row of theirs: its id is named after the
  expense (`Abakus.Ids.kasse_reimbursement_account/1`), so every writer makes the same one. A row without an account,
  as "Noch offen" writes it, or a deleted one means the reimbursement has none.
  """

  use Abakus.Schema, uuid: true

  alias Abakus.Kasse.Expenses.Expense
  alias Abakus.Ledger.Account

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "kasse_reimbursement_accounts" do
    belongs_to :user, Abakus.Users.User, type: :id
    belongs_to :expense, Expense
    belongs_to :account, Account
    field :deleted_at, :utc_datetime_usec

    timestamps()
  end

  @doc "The account it names, nil for none."
  def account_id(%__MODULE__{deleted_at: nil, account_id: id}), do: id
  def account_id(%__MODULE__{}), do: nil
end
