defmodule Abakus.Kasse.Incoming do
  @moduledoc """
  What the server does with a device's messages for the Kasse's tables (ADR 0033, `sync/PROTOCOL.md`), as part of
  `Abakus.Sync.Incoming`, which applies them field by field like the budget's from the devices of active
  participants.

  Only the server adds participants: a message for a participant the server does not have is dropped, and so are
  those of a settings row with another id than the Kasse's and of a new share or manual rate that is not well formed.
  A device may not make a stored share or manual rate so, change an activity entry it did not create, delete a
  category, give a participant a name another one has, nor make an expense an occurrence of a recurring expense,
  unless it is the first one, the expense the rule was set up from; such a message is refused, and the server writes
  the field again.

  Afterwards the server, writing like any writer: names the device's participant as the actor of its new activity
  entries; makes the shares agree with the expense's winning money block (ADR 0034), deleting a live share an older
  block added and the winning one did not know, and giving a share the winning block wrote the `deleted_at` it wrote,
  though a newer write had changed that alone; logs a refused name; merges live categories of one name into the oldest
  (`Abakus.Kasse.Categories.merge/2`) and points what the messages pointed at a merged category at the live one of
  its name; writes the budget link's transactions of the changed expenses, and of those whose budget account of a
  reimbursement changed, with the budget owner's scope, reconciled ones too; and, once committed, tells the web's
  open pages, ends those of the users whose person the messages archived, and catches up the recurring expenses that
  are due.
  """

  import Ecto.Query

  alias Abakus.{Ids, Repo, Sync}
  alias Abakus.Kasse.{Activities, BudgetLink, Categories, Expenses, Participants}
  alias Abakus.Kasse.Activities.Activity
  alias Abakus.Kasse.BudgetLink.ReimbursementAccount
  alias Abakus.Kasse.Categories.Category
  alias Abakus.Kasse.Expenses.{Expense, ExpenseShare}
  alias Abakus.Kasse.Participants.Participant
  alias Abakus.Kasse.Rates.ManualRate
  alias Abakus.Kasse.Recurring.{Job, RecurringExpense}
  alias Abakus.Kasse.Settings.Setting
  alias Abakus.Sync.{FieldClock, Message, Tables}
  alias Abakus.Users.Scope

  @doc """
  The rows `{schema, id}` of the group a device may write, from its messages by row: all but participants the server
  does not have, a settings row with another id than the Kasse's, and a new share or manual rate that is not
  well formed (`well_formed?/3`).
  """
  def writable(rows) do
    stored = stored_ids(rows, [Participant, ExpenseShare, ManualRate])

    for {{schema, id} = row, messages} <- rows,
        writable?(schema, id, MapSet.member?(stored, row), messages),
        do: row
  end

  defp writable?(Participant, _id, stored?, _messages), do: stored?
  defp writable?(Setting, id, _stored?, _messages), do: id == Ids.kasse_settings()

  defp writable?(schema, id, false, messages) when schema in [ExpenseShare, ManualRate],
    do: well_formed?(schema, id, newest(messages))

  defp writable?(_schema, _id, _stored?, _messages), do: true

  defp stored_ids(rows, schemas) do
    for schema <- schemas,
        ids = for({{^schema, id}, _messages} <- rows, do: id),
        id <- in_chunks(ids, &Repo.all(from r in schema, where: r.id in ^&1, select: r.id)),
        into: MapSet.new(),
        do: {schema, id}
  end

  defp newest(messages) do
    messages
    |> Enum.sort_by(& &1.clock)
    |> Map.new(&{&1.field, &1.decoded})
  end

  # A share's and a manual rate's ids are named after their keys, and the database holds a rate as a float.
  defp well_formed?(ExpenseShare, id, %{expense_id: expense, participant_id: participant})
       when is_binary(expense) and is_binary(participant),
       do: id == Ids.kasse_expense_share(expense, participant)

  defp well_formed?(ExpenseShare, _id, _fields), do: false
  defp well_formed?(ManualRate, id, fields), do: ManualRate.well_formed?(id, fields)

  @keys %{ExpenseShare => [:expense_id, :participant_id], ManualRate => [:currency, :date, :rate]}

  defp malformed(rows) do
    for {schema, keys} <- @keys,
        ids = for({{^schema, id}, _messages} <- rows, do: id),
        row <- in_chunks(ids, &Repo.all(from r in schema, where: r.id in ^&1)),
        messages = Map.fetch!(rows, {schema, row.id}),
        fields = Map.merge(Map.take(row, keys), newest(messages)),
        not well_formed?(schema, row.id, fields),
        %{field: field} = message <- messages,
        field in keys,
        do: message
  end

  @doc "Sorts the messages, the newest one of each field, into `{applied, refused}`."
  def check(messages) do
    rows =
      messages
      |> Enum.filter(&Tables.group?(&1.schema))
      |> Enum.group_by(&{&1.schema, &1.row_id})

    refused =
      [&changed_entries/1, &category_deletions/1, &taken_names/1, &occurrences/1, &malformed/1]
      |> Enum.flat_map(& &1.(rows))
      |> MapSet.new(&field/1)

    Enum.split_with(messages, &(not MapSet.member?(refused, field(&1))))
  end

  defp field(message), do: {message.schema, message.row_id, message.field}

  defp changed_entries(rows) do
    ids = for {{Activity, id}, _messages} <- rows, do: id

    stored =
      MapSet.new(in_chunks(ids, &Repo.all(from a in Activity, where: a.id in ^&1, select: a.id)))

    for {{Activity, id}, messages} <- rows,
        MapSet.member?(stored, id),
        message <- messages,
        do: message
  end

  defp category_deletions(rows),
    do: for({{Category, _id}, messages} <- rows, %{field: :deleted_at} = m <- messages, do: m)

  defp taken_names(rows) do
    named = for {{Participant, _id}, messages} <- rows, %{field: :name} = m <- messages, do: m

    twice =
      named
      |> Enum.group_by(&String.downcase(&1.decoded || "", :ascii))
      |> Enum.flat_map(fn {_name, messages} ->
        if length(messages) > 1, do: messages, else: []
      end)

    twice ++ Enum.filter(named -- twice, &name_taken?(&1.row_id, &1.decoded))
  end

  defp name_taken?(id, name),
    do: Repo.exists?(from p in Participant, where: p.id != ^id and p.name == ^name)

  # The server enters a rule's occurrences; a device only sets up a rule from an expense, its first occurrence.
  defp occurrences(rows) do
    expenses =
      for {{Expense, id}, messages} <- rows,
          Enum.any?(messages, &(&1.field in [:recurring_expense_id, :date])),
          do: {id, messages}

    stored =
      expenses
      |> Enum.map(&elem(&1, 0))
      |> in_chunks(
        &Repo.all(
          from e in Expense,
            where: e.id in ^&1,
            select: {e.id, {e.recurring_expense_id, e.date}}
        )
      )
      |> Map.new()

    starts = rule_starts(rows)

    linked =
      Enum.map(expenses, fn {id, messages} ->
        linked(id, messages, Map.get(stored, id), starts)
      end)

    Enum.flat_map(linked, & &1.refused) ++ colliding(linked)
  end

  defp linked(id, messages, stored, starts) do
    {stored_rule, stored_date} = stored || {nil, nil}
    rule_message = Enum.find(messages, &(&1.field == :recurring_expense_id))
    date_message = Enum.find(messages, &(&1.field == :date))
    date = if date_message, do: date_message.decoded, else: stored_date

    refused? =
      rule_message != nil and rule_message.decoded != stored_rule and
        Map.get(starts, rule_message.decoded) != date

    rule = if rule_message && not refused?, do: rule_message.decoded, else: stored_rule

    %{
      id: id,
      rule: rule,
      date: date,
      written: Enum.reject([rule_message, stored && date_message], &is_nil/1),
      refused: if(refused?, do: [rule_message], else: [])
    }
  end

  defp rule_starts(rows) do
    stored = Map.new(Repo.all(from r in RecurringExpense, select: {r.id, r.start_date}))

    for {{RecurringExpense, id}, messages} <- rows,
        %{field: :start_date, decoded: start} <- messages,
        into: stored,
        do: {id, start}
  end

  # Two expenses of one rule on one date would break its unique index; both keep their old rule and date, a new one
  # its date.
  defp colliding(linked) do
    linked = Enum.filter(linked, & &1.rule)

    twice =
      linked
      |> Enum.group_by(&{&1.rule, &1.date})
      |> Map.filter(fn {_key, l} -> length(l) > 1 end)

    for expense <- linked,
        Map.has_key?(twice, {expense.rule, expense.date}) or occurrence_taken?(expense),
        message <- expense.written,
        do: message
  end

  defp occurrence_taken?(%{id: id, rule: rule, date: date}) do
    Repo.exists?(
      from e in Expense,
        where: e.id != ^id and e.recurring_expense_id == ^rule and e.date == ^date
    )
  end

  @doc "The expenses the messages change, before they apply, with payer and shares, by id."
  def before(messages), do: messages |> expense_ids() |> expenses()

  defp expense_ids(messages) do
    own = for %{schema: Expense, row_id: id} <- messages, uniq: true, do: id
    Enum.uniq(own ++ share_expense_ids(messages) ++ account_expense_ids(messages))
  end

  defp account_expense_ids(messages) do
    rows = for %{schema: ReimbursementAccount, row_id: id} <- messages, uniq: true, do: id

    new =
      for %{schema: ReimbursementAccount, field: :expense_id, decoded: id} <- messages,
          id,
          do: id

    stored =
      in_chunks(
        rows,
        &Repo.all(from r in ReimbursementAccount, where: r.id in ^&1, select: r.expense_id)
      )

    Enum.uniq(stored ++ new)
  end

  defp share_expense_ids(messages) do
    shares = for %{schema: ExpenseShare, row_id: id} <- messages, uniq: true, do: id
    new = for %{schema: ExpenseShare, field: :expense_id, decoded: id} <- messages, id, do: id

    stored =
      in_chunks(
        shares,
        &Repo.all(from s in ExpenseShare, where: s.id in ^&1, select: s.expense_id)
      )

    Enum.uniq(stored ++ new)
  end

  defp expenses(ids) do
    ids
    |> in_chunks(&Repo.all(from e in Expense, where: e.id in ^&1, preload: [:paid_by, :shares]))
    |> Map.new(&{&1.id, &1})
  end

  @doc """
  Settles what the applied and the refused messages need, `before` the expenses as `before/1` gave them, in a sync
  write; `:ok` or `{:error, reason}`.
  """
  def settle(%Scope{} = scope, applied, refused, before) do
    case Enum.filter(applied, &kasse?(&1.schema)) do
      [] when refused == [] ->
        :ok

      applied ->
        last = Repo.one(from m in Message, select: coalesce(max(m.id), 0))

        Repo.after_commit({__MODULE__, :budget}, fn ->
          tell_budgets(scope, applied ++ refused, last)
        end)

        Sync.write(fn -> settled(scope, applied, refused, before) end) |> ok()
    end
  end

  # The budget link writes the budget owner's transactions, whose open budget pages hear of it like of a device's.
  defp tell_budgets(%Scope{user: %{id: own}}, [%{device: device} | _messages], last) do
    owners =
      Repo.all(
        from m in Message,
          where:
            m.id > ^last and m.device == "server" and not is_nil(m.user_id) and m.user_id != ^own,
          distinct: true,
          select: m.user_id
      )

    for owner <- owners, do: Sync.tell_synced(owner, device)
  end

  defp kasse?(schema), do: Tables.group?(schema) or schema == ReimbursementAccount

  defp ok({:ok, nil}), do: :ok
  defp ok(error), do: error

  defp settled(scope, applied, refused, before) do
    with :ok <- own_entries(scope, applied),
         :ok <- agree_with_blocks(applied),
         :ok <- log_taken_names(refused),
         {:ok, before} <- merge_categories(applied, before),
         :ok <- follow_merged(applied),
         {:ok, ids} <- link_budget(applied, before) do
      after_commit(applied, ids)
      {:ok, nil}
    end
  end

  defp own_entries(%Scope{participant: %Participant{id: own}}, applied) do
    ids = for %{schema: Activity, row_id: id} <- applied, uniq: true, do: id

    for chunk <- Enum.chunk_every(ids, 1000) do
      Sync.update_all(
        from(a in Activity,
          where: a.id in ^chunk and (is_nil(a.actor_id) or a.actor_id != ^own)
        ),
        set: [actor_id: own]
      )
    end

    :ok
  end

  defp own_entries(_scope, _applied), do: :ok

  # The shares follow the winning block, by the clock of the expense's money: a share it wrote is live or deleted as
  # it wrote it, though a later write changed that alone, and one an older block added is deleted.
  defp agree_with_blocks(applied) do
    money = Expense.money_fields()

    blocks =
      for %{schema: Expense, field: field, row_id: id} <- applied, field in money, do: id

    shares =
      blocks
      |> Enum.concat(share_expense_ids(applied))
      |> Enum.uniq()
      |> in_chunks(&block_shares/1)
      |> Enum.group_by(&as_block/1, &elem(&1, 0))

    for chunk <- Enum.chunk_every(Map.get(shares, :deleted, []), 1000),
        do: Sync.delete_all(from s in ExpenseShare, where: s.id in ^chunk)

    for chunk <- Enum.chunk_every(Map.get(shares, :live, []), 1000),
        do:
          Sync.update_all(from(s in ExpenseShare, where: s.id in ^chunk), set: [deleted_at: nil])

    :ok
  end

  defp as_block({_id, true, clock, block, _written}) when is_nil(clock) or clock < block,
    do: :deleted

  defp as_block({_id, true, block, block, written}) when written not in [nil, "null"],
    do: :deleted

  defp as_block({_id, false, block, block, "null"}), do: :live
  defp as_block(_share), do: :as_it_is

  defp block_shares(expense_ids) do
    Repo.all(
      from s in ExpenseShare,
        join: e in FieldClock,
        on:
          e.table == "kasse_expenses" and e.row_id == s.expense_id and
            e.column == "amount_cents",
        left_join: f in FieldClock,
        on: f.table == "kasse_expense_shares" and f.row_id == s.id and f.column == "amount_cents",
        left_join: m in Message,
        on:
          m.table == "kasse_expense_shares" and m.row_id == s.id and m.column == "deleted_at" and
            m.clock == e.clock,
        where: s.expense_id in ^expense_ids,
        select: {s.id, is_nil(s.deleted_at), f.clock, e.clock, m.value}
    )
  end

  defp log_taken_names(refused) do
    Enum.reduce_while(refused, :ok, fn
      %{schema: Participant, field: :name, row_id: id, decoded: name}, :ok ->
        current = Repo.get!(Participant, id).name

        case Activities.log_settings(
               nil,
               "Person „#{current}“ nicht umbenannt in „#{name}“: den Namen gibt es schon"
             ) do
          {:ok, _activity} -> {:cont, :ok}
          error -> {:halt, error}
        end

      _other, :ok ->
        {:cont, :ok}
    end)
  end

  defp merge_categories(applied, before) do
    ids = for %{schema: Category, row_id: id} <- applied, uniq: true, do: id
    namesakes = Categories.namesakes(ids)
    merged = for {_into, others} <- namesakes, category <- others, do: category.id

    moved =
      Repo.all(from e in Expense, where: e.category_id in ^merged, select: e.id)
      |> expenses()

    Enum.reduce_while(namesakes, {:ok, Map.merge(moved, before)}, fn {into, others}, ok ->
      case Categories.merge(into, others) do
        :ok -> {:cont, ok}
        error -> {:halt, error}
      end
    end)
  end

  defp follow_merged(applied) do
    expenses =
      for %{schema: Expense, field: :category_id, decoded: id} = m <- applied,
          id,
          do: {m.row_id, id}

    rules =
      for %{schema: RecurringExpense, field: :template, decoded: %{category_id: id}} <- applied,
          id,
          do: id

    successors = Categories.successors(Enum.uniq(Enum.map(expenses, &elem(&1, 1)) ++ rules))

    for {expense_id, category_id} <- expenses, into_id = successors[category_id] do
      Sync.update_all(where(Expense, id: ^expense_id),
        set: [category_id: into_id, updated_at: DateTime.utc_now()]
      )
    end

    for {deleted, into_id} <- successors, do: Categories.move_templates([deleted], into_id)
    :ok
  end

  defp link_budget(applied, before) do
    now = expenses(Enum.uniq(Map.keys(before) ++ expense_ids(applied)))
    ids = Enum.sort(Map.keys(now))

    Enum.reduce_while(ids, {:ok, ids}, fn id, ok ->
      case BudgetLink.expense_written(before[id], now[id], reconciled: :confirmed) do
        :ok -> {:cont, ok}
        {:error, message} -> {:halt, {:error, {:rejected, message}}}
      end
    end)
  end

  defp after_commit(applied, ids) do
    Repo.after_commit({__MODULE__, :expenses}, fn -> Expenses.broadcast(ids) end)

    users = archived_users(applied)
    Repo.after_commit({__MODULE__, :archived}, fn -> Participants.broadcast_archived(users) end)

    if Enum.any?(applied, &(&1.schema == RecurringExpense)),
      do: Repo.after_commit({__MODULE__, :recurring}, &Job.run/0)
  end

  defp archived_users(applied) do
    ids =
      for %{schema: Participant, field: :archived_at, decoded: %DateTime{}, row_id: id} <- applied,
          do: id

    Repo.all(
      from p in Participant,
        where: p.id in ^ids and not is_nil(p.archived_at) and not is_nil(p.user_id),
        select: p.user_id
    )
  end

  defp in_chunks(values, query), do: values |> Enum.chunk_every(1000) |> Enum.flat_map(query)
end
