defmodule Abakus.Sync.Tables do
  @moduledoc """
  The synced tables (`sync/PROTOCOL.md`), parents before their parts: the user's, the Ledger's and the budget's with the
  budget owner's accounts of reimbursements, and the group's, the Kasse's (ADR 0033). A table syncs every column of its
  schema but the id, the owner (a participant's user, for the group's), the timestamps, what the server derives (a
  lookup key from the name, an expense's folded title and notes) and what only the server keeps: an account's file link
  and a transaction's reference to the Depot. An activity entry syncs its moment. A part has no owner of its own; its
  parent's is its. A rate travels as decimal text, a recurring expense's template as one value.
  """

  alias Abakus.Categories.{Assignment, Category, CategoryGroup, TargetSnooze, TargetVersion}
  alias Abakus.Ids
  alias Abakus.Kasse.Activities.{Activity, Details}
  alias Abakus.Kasse.BudgetLink.ReimbursementAccount
  alias Abakus.Kasse.Categories.Category, as: KasseCategory
  alias Abakus.Kasse.Expenses.{Expense, ExpenseShare}
  alias Abakus.Kasse.Participants.Participant
  alias Abakus.Kasse.Rates.ManualRate
  alias Abakus.Kasse.Recurring.RecurringExpense
  alias Abakus.Kasse.Settings.Setting

  alias Abakus.Ledger.{
    Account,
    Payee,
    PayeeRenameCondition,
    ScheduledSubtransaction,
    ScheduledTransaction,
    Subtransaction,
    Transaction
  }

  @schemas [
    Account,
    Payee,
    PayeeRenameCondition,
    CategoryGroup,
    Category,
    Assignment,
    TargetVersion,
    TargetSnooze,
    ScheduledTransaction,
    ScheduledSubtransaction,
    Transaction,
    Subtransaction,
    ReimbursementAccount
  ]

  @group_schemas [
    Setting,
    Participant,
    KasseCategory,
    ManualRate,
    RecurringExpense,
    Expense,
    ExpenseShare,
    Activity
  ]

  @parents %{
    Subtransaction => {Transaction, :transaction_id},
    ScheduledSubtransaction => {ScheduledTransaction, :scheduled_transaction_id}
  }

  @not_synced [:id, :user_id, :inserted_at, :updated_at, :lookup_key]
  @server_only %{
    Account => [:ofx_bank_id, :ofx_acct_id],
    Transaction => [:depot_transaction_id],
    Expense => [:title_folded, :notes_folded]
  }
  @also_synced %{Activity => [:inserted_at]}

  @doc "The schemas of the synced tables, parents before their parts, the group's last."
  def schemas, do: @schemas ++ @group_schemas

  @doc "Whether the table's rows belong to the group, not to a user."
  def group?(schema), do: schema in @group_schemas

  @doc "The schema of a synced table by its name, nil for another table."
  def schema(table), do: Enum.find(schemas(), &(table(&1) == table))

  def table(schema), do: schema.__schema__(:source)

  @doc "The synced columns."
  def columns(schema) do
    (schema.__schema__(:fields) -- (@not_synced ++ Map.get(@server_only, schema, []))) ++
      Map.get(@also_synced, schema, [])
  end

  @doc "A row's synced fields as JSON values, by column."
  def values(%schema{} = row), do: Map.new(columns(schema), &{&1, encode(Map.fetch!(row, &1))})

  @doc "The synced column by its name, nil for another one."
  def column(schema, name), do: Enum.find(columns(schema), &(Atom.to_string(&1) == name))

  @doc "The parent schema of a part and the column pointing at it, nil for a table with an owner."
  def parent(schema), do: Map.get(@parents, schema)

  @doc "The parts of a parent schema with the column pointing at the parent."
  def children(schema), do: for({child, {^schema, key}} <- @parents, do: {child, key})

  @doc "The synced schema a column points at, nil for a column that points at none."
  def reference(schema, column) do
    Enum.find_value(schema.__schema__(:associations), fn name ->
      case schema.__schema__(:association, name) do
        %Ecto.Association.BelongsTo{owner_key: ^column, related: related} -> synced(related)
        _other -> nil
      end
    end)
  end

  defp synced(schema), do: if(schema in schemas(), do: schema)

  @doc """
  A field's value as JSON: dates and moments ISO 8601, enums as text, rates as decimal text, an activity entry's
  details and an embedded value as the text of a JSON object, as a JSON value is a scalar.
  """
  def encode(%Date{} = date), do: Date.to_iso8601(date)
  def encode(%DateTime{} = moment), do: DateTime.to_iso8601(moment)
  def encode(%Decimal{} = number), do: Decimal.to_string(number, :normal)
  def encode(number) when is_float(number), do: number |> Decimal.from_float() |> encode()

  def encode(%Details{} = details) do
    {:ok, json} = Details.dump(details)
    json
  end

  def encode(%_schema{} = embedded), do: JSON.encode!(object(embedded))

  def encode(value) when is_atom(value) and not is_boolean(value) and not is_nil(value),
    do: Atom.to_string(value)

  def encode(value), do: value

  defp object(%schema{} = value) do
    if function_exported?(schema, :__schema__, 1),
      do: Map.new(schema.__schema__(:fields), &{&1, object(Map.fetch!(value, &1))}),
      else: encode(value)
  end

  defp object(list) when is_list(list), do: Enum.map(list, &object/1)
  defp object(value), do: encode(value)

  @doc """
  A field's value from JSON, as the column's type takes it, an activity entry's details and an embedded value from
  the text of a JSON object, its fields with a default never null; `:error` when it does not fit.
  """
  def decode(schema, column, value) do
    case schema.__schema__(:type, column) do
      _type when is_nil(value) -> {:ok, nil}
      Ecto.UUID -> Ids.cast(value)
      :integer when not is_integer(value) -> :error
      :boolean when not is_boolean(value) -> :error
      Details -> with {:ok, object} <- object_text(value), do: Details.load(object)
      {:parameterized, {Ecto.Embedded, embedded}} -> embedded_text(embedded, value)
      type -> cast(type, value)
    end
  end

  defp object_text(text) when is_binary(text) do
    case JSON.decode(text) do
      {:ok, %{} = object} -> {:ok, object}
      _other -> :error
    end
  end

  defp object_text(_value), do: :error

  defp embedded_text(embedded, text),
    do: with({:ok, object} <- object_text(text), do: embedded(embedded, object))

  defp embedded(%Ecto.Embedded{cardinality: :one, related: related}, %{} = object),
    do: embedded_struct(related, object)

  defp embedded(%Ecto.Embedded{cardinality: :many, related: related}, list) when is_list(list) do
    Enum.reduce_while(Enum.reverse(list), {:ok, []}, fn object, {:ok, structs} ->
      case embedded_struct(related, object) do
        {:ok, struct} -> {:cont, {:ok, [struct | structs]}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp embedded(_embedded, _value), do: :error

  defp embedded_struct(schema, %{} = object) do
    Enum.reduce_while(schema.__schema__(:fields), {:ok, struct(schema)}, fn field, {:ok, acc} ->
      case embedded_field(schema, field, Map.fetch(object, Atom.to_string(field))) do
        {:ok, value} -> {:cont, {:ok, Map.put(acc, field, value)}}
        :keep -> {:cont, {:ok, acc}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp embedded_struct(_schema, _value), do: :error

  defp embedded_field(_schema, _field, :error), do: :keep

  defp embedded_field(schema, field, {:ok, nil}),
    do: if(is_nil(Map.fetch!(struct(schema), field)), do: {:ok, nil}, else: :error)

  defp embedded_field(schema, field, {:ok, value}) do
    case schema.__schema__(:type, field) do
      {:parameterized, {Ecto.Embedded, embedded}} -> embedded(embedded, value)
      _type -> decode(schema, field, value)
    end
  end

  defp cast(type, value) do
    case Ecto.Type.cast(type, value) do
      {:ok, value} -> {:ok, value}
      _invalid -> :error
    end
  end
end
