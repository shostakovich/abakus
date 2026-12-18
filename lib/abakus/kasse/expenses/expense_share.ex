defmodule Abakus.Kasse.Expenses.ExpenseShare do
  @moduledoc """
  A person's share of an expense in euro cents, with the weight it was split by (see
  `Abakus.Kasse.Split`). The live shares of an expense add up to its amount. A share's id is named after its expense
  and person (`Abakus.Ids.kasse_expense_share/2`); a person who leaves the split leaves a deleted share, which comes
  back when they rejoin.
  """

  use Abakus.Schema, uuid: true

  alias Abakus.Kasse.Expenses.Expense
  alias Abakus.Kasse.Participants.Participant

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "kasse_expense_shares" do
    belongs_to :expense, Expense
    belongs_to :participant, Participant
    field :weight, :integer
    field :amount_cents, :integer
    field :deleted_at, :utc_datetime_usec
  end
end
