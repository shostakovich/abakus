defmodule Abakus.Kasse.Ledger do
  @moduledoc """
  Balances and their settlement. A balance is what a person paid minus their shares: positive
  means the others owe them. A reimbursement is an entry whose payer pays back and whose single
  share is the recipient.
  """

  @type entry :: %{
          paid_by_id: Ecto.UUID.t(),
          amount_cents: integer(),
          shares: [%{participant_id: Ecto.UUID.t(), amount_cents: integer()}]
        }
  @type transfer :: %{from: Ecto.UUID.t(), to: Ecto.UUID.t(), amount_cents: pos_integer()}

  @doc "The balance of everybody who paid or shares in `entries`, by participant id."
  @spec balances([entry()]) :: %{Ecto.UUID.t() => integer()}
  def balances(entries) do
    Enum.reduce(entries, %{}, fn entry, balances ->
      entry
      |> people()
      |> Enum.reduce(balances, fn id, balances ->
        Map.update(balances, id, change(entry, id), &(&1 + change(entry, id)))
      end)
    end)
  end

  defp people(entry),
    do: Enum.uniq([entry.paid_by_id | Enum.map(entry.shares, & &1.participant_id)])

  @doc "What `entry` changes in the balance of one person: what they paid minus their share."
  @spec change(entry(), Ecto.UUID.t()) :: integer()
  def change(entry, participant_id) do
    paid = if entry.paid_by_id == participant_id, do: entry.amount_cents, else: 0

    share =
      Enum.find_value(entry.shares, 0, &(&1.participant_id == participant_id && &1.amount_cents))

    paid - share
  end

  @doc """
  Transfers that bring every balance to 0, greedily: the largest debtor pays the largest
  creditor; ties go to the smaller id.
  """
  @spec settle(%{Ecto.UUID.t() => integer()}) :: [transfer()]
  def settle(balances) do
    balances |> Map.reject(fn {_id, balance} -> balance == 0 end) |> settle([])
  end

  defp settle(open, transfers) do
    creditors = Enum.filter(open, fn {_id, balance} -> balance > 0 end)
    debtors = Enum.filter(open, fn {_id, balance} -> balance < 0 end)

    if creditors == [] or debtors == [] do
      Enum.reverse(transfers)
    else
      {to, credit} = Enum.min_by(creditors, fn {id, balance} -> {-balance, id} end)
      {from, debt} = Enum.min_by(debtors, fn {id, balance} -> {balance, id} end)
      amount = min(credit, -debt)

      open
      |> settle_part(to, credit - amount)
      |> settle_part(from, debt + amount)
      |> settle([%{from: from, to: to, amount_cents: amount} | transfers])
    end
  end

  defp settle_part(open, id, 0), do: Map.delete(open, id)
  defp settle_part(open, id, balance), do: Map.put(open, id, balance)
end
