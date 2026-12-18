defmodule Abakus.Kasse.BudgetLink.Incoming do
  @moduledoc """
  Takes back a device's transfer with the shared-expenses account (`sync/PROTOCOL.md`), as part of
  `Abakus.Sync.Incoming`: money between the budget owner and the group is a reimbursement, entered in the Kasse, which
  leads its transfer, and the apps offer no such transfer. A transaction or part that a device's messages make a
  transfer with that account is created and deleted again when it is new; an existing one keeps its account, payee,
  transfer counterpart and deletion, which the server writes again, so the device converges back. A row that was such
  a transfer already, as one from before the link's start date, keeps changing as before.
  """

  import Ecto.Query

  alias Abakus.Ledger.{Account, Payee, Subtransaction, Transaction}
  alias Abakus.Repo

  @joining %{
    Transaction => [
      :account_id,
      :payee_id,
      :transfer_transaction_id,
      :transfer_subtransaction_id,
      :deleted_at
    ],
    Subtransaction => [:transaction_id, :payee_id, :transfer_transaction_id, :deleted_at]
  }

  @doc """
  Sorts the messages into `{applied, refused, undone}` as `Abakus.Sync.Authority.check/1` does: the messages to apply,
  the refused fields as `{schema, id, fields}` and the new rows to delete again as `{schema, id}`.
  """
  def take_back(messages) do
    rows =
      messages
      |> Enum.filter(&Map.has_key?(@joining, &1.schema))
      |> Enum.group_by(&{&1.schema, &1.row_id}, &{&1.field, &1.decoded})
      |> Map.new(fn {key, fields} -> {key, Map.new(fields)} end)

    case if(rows != %{}, do: shared_accounts(), else: []) do
      [] -> {messages, [], []}
      shared -> sort(messages, rows, MapSet.new(shared))
    end
  end

  defp shared_accounts, do: Repo.all(from a in Account, where: a.shared_expenses, select: a.id)

  defp sort(messages, rows, shared) do
    stored = stored(rows)
    targets = targets(messages, rows, stored)

    {refused, undone} =
      Enum.reduce(rows, {[], []}, fn {{schema, id} = key, fields}, {refused, undone} ->
        before = stored.rows[key]
        now = result(schema, id, fields, rows, stored)

        cond do
          not newly_shared?(now, before && result(schema, id, %{}, %{}, stored), targets, shared) ->
            {refused, undone}

          before == nil ->
            {refused, [key | undone]}

          true ->
            joining = Enum.filter(Map.fetch!(@joining, schema), &Map.has_key?(fields, &1))
            {[{schema, id, joining} | refused], undone}
        end
      end)

    taken =
      MapSet.new(for {schema, id, fields} <- refused, field <- fields, do: {schema, id, field})

    applied = Enum.reject(messages, &MapSet.member?(taken, {&1.schema, &1.row_id, &1.field}))
    {applied, refused, undone}
  end

  # What a row is after the messages: its account (a part's is its transaction's), payee and deletion.
  defp result(Transaction, id, fields, _rows, stored) do
    row = stored.rows[{Transaction, id}] || %{}

    %{
      account_id: value(fields, row, :account_id),
      payee_id: value(fields, row, :payee_id),
      deleted_at: value(fields, row, :deleted_at)
    }
  end

  defp result(Subtransaction, id, fields, rows, stored) do
    row = stored.rows[{Subtransaction, id}] || %{}
    parent_id = value(fields, row, :transaction_id)

    parent =
      parent_id &&
        result(Transaction, parent_id, Map.get(rows, {Transaction, parent_id}, %{}), rows, stored)

    %{
      account_id: parent && parent.account_id,
      payee_id: value(fields, row, :payee_id),
      deleted_at: value(fields, row, :deleted_at)
    }
  end

  defp value(fields, row, field), do: Map.get(fields, field, Map.get(row, field))

  defp newly_shared?(now, before, targets, shared) do
    pair = shared_pair(now, targets.now, shared)
    pair != nil and pair != shared_pair(before, targets.stored, shared)
  end

  defp shared_pair(nil, _targets, _shared), do: nil
  defp shared_pair(%{deleted_at: deleted}, _targets, _shared) when not is_nil(deleted), do: nil

  defp shared_pair(row, targets, shared) do
    target = Map.get(targets, row.payee_id)

    if target && (MapSet.member?(shared, target) or MapSet.member?(shared, row.account_id)),
      do: {row.account_id, target}
  end

  defp stored(rows) do
    ids = fn schema -> for {{^schema, id}, _fields} <- rows, do: id end

    parts =
      in_chunks(
        ids.(Subtransaction),
        &Repo.all(
          from s in Subtransaction,
            where: s.id in ^&1,
            select:
              {s.id,
               %{transaction_id: s.transaction_id, payee_id: s.payee_id, deleted_at: s.deleted_at}}
        )
      )

    parents =
      for({_id, part} <- parts, do: part.transaction_id) ++
        for {{Subtransaction, _id}, fields} <- rows, id = fields[:transaction_id], do: id

    transactions =
      in_chunks(
        Enum.uniq(ids.(Transaction) ++ parents),
        &Repo.all(
          from t in Transaction,
            where: t.id in ^&1,
            select:
              {t.id, %{account_id: t.account_id, payee_id: t.payee_id, deleted_at: t.deleted_at}}
        )
      )

    %{
      rows:
        Map.new(
          Enum.map(parts, fn {id, row} -> {{Subtransaction, id}, row} end) ++
            Enum.map(transactions, fn {id, row} -> {{Transaction, id}, row} end)
        )
    }
  end

  # The account each payee transfers to, before and after the messages.
  defp targets(messages, rows, stored) do
    payees =
      (Enum.flat_map(rows, fn {_key, fields} -> [fields[:payee_id]] end) ++
         Enum.map(stored.rows, fn {_key, row} -> row.payee_id end))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    before =
      payees
      |> in_chunks(
        &Repo.all(
          from p in Payee,
            where: p.id in ^&1 and not is_nil(p.transfer_account_id),
            select: {p.id, p.transfer_account_id}
        )
      )
      |> Map.new()

    changed =
      for %{schema: Payee, field: :transfer_account_id, row_id: id, decoded: target} <- messages,
          into: %{},
          do: {id, target}

    %{stored: before, now: Map.merge(before, changed)}
  end

  defp in_chunks(values, query), do: values |> Enum.chunk_every(1000) |> Enum.flat_map(query)
end
