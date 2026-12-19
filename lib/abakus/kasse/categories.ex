defmodule Abakus.Kasse.Categories do
  @moduledoc """
  The categories of expenses, in an order the group chooses. New ones go before "Sonstiges";
  positions are renumbered 10, 20, … whenever the order changes. Every change is logged. Names are unique regardless
  of case, compared as the column does (ASCII); categories two devices gave one name offline are merged into the
  oldest after the sync (`merge/2`), which deletes the others as tombstones, the one way a category is deleted. The
  functions take the caller's scope, which `Abakus.Kasse.Access` checks; deleted categories are none to them.
  """

  import Ecto.Query

  alias Abakus.Kasse.{Access, Activities}
  alias Abakus.Kasse.BudgetLink.CategoryMapping
  alias Abakus.Kasse.Categories.Category
  alias Abakus.Kasse.Expenses.Expense
  alias Abakus.Kasse.Recurring.RecurringExpense
  alias Abakus.{Repo, Sync}
  alias Abakus.Users.Scope
  alias Ecto.Changeset

  @other "sonstiges"

  @doc "The categories in their order: `:active` (default), `:archived` or `:all`."
  def list_categories(%Scope{} = scope, which \\ :active) do
    Access.check!(scope)
    all(which)
  end

  defp all(which) do
    live()
    |> archived(which)
    |> order_by([c], [c.position, fragment("? COLLATE NOCASE", c.name), c.id])
    |> Repo.all()
  end

  defp archived(query, :active), do: where(query, [c], is_nil(c.archived_at))
  defp archived(query, :archived), do: where(query, [c], not is_nil(c.archived_at))
  defp archived(query, :all), do: query

  @doc "The category with `id`, or nil."
  def get_category(%Scope{} = scope, id) do
    Access.check!(scope)
    Repo.get(live(), id)
  end

  @doc "The category with `id`; raises if there is none."
  def get_category!(%Scope{} = scope, id) do
    Access.check!(scope)
    Repo.get!(live(), id)
  end

  defp live, do: from(c in Category, where: is_nil(c.deleted_at))

  @doc "A changeset for the name form."
  def change_category(%Category{} = category, attrs \\ %{}),
    do: Category.changeset(category, attrs)

  @doc ~s(Adds a category before the active "Sonstiges", wherever that was moved to, or at the end.)
  def create_category(%Scope{} = scope, attrs) do
    actor_id = Access.actor_id!(scope)

    Sync.write(fn ->
      active = all(:active)

      with {:ok, changeset} <- free_name(Category.changeset(%Category{}, attrs), :insert),
           {:ok, category} <- Sync.insert(changeset),
           :ok <- renumber(insert_before_other(active, category)),
           {:ok, _activity} <-
             Activities.log_settings(actor_id, "Kategorie „#{category.name}“ hinzugefügt") do
        {:ok, Repo.reload!(category)}
      end
    end)
  end

  defp free_name(%Changeset{valid?: true} = changeset, action) do
    if taken?(Changeset.get_field(changeset, :name), changeset.data.id),
      do: {:error, %{Category.name_taken(changeset) | action: action}},
      else: {:ok, changeset}
  end

  defp free_name(changeset, action), do: {:error, %{changeset | action: action}}

  defp taken?(name, nil), do: Repo.exists?(from c in live(), where: c.name == ^name)

  defp taken?(name, id),
    do: Repo.exists?(from c in live(), where: c.name == ^name and c.id != ^id)

  defp insert_before_other(active, category) do
    index = Enum.find_index(active, &(String.downcase(&1.name) == @other)) || length(active)
    List.insert_at(active, index, category)
  end

  defp renumber(categories) do
    categories
    |> Enum.with_index(1)
    |> Enum.each(fn {category, index} ->
      Sync.update_all(where(Category, id: ^category.id), set: [position: index * 10])
    end)
  end

  @doc "Renames a category; logged only when the name changes."
  def rename_category(%Scope{} = scope, %Category{} = category, attrs) do
    actor_id = Access.actor_id!(scope)

    Sync.write(fn ->
      with {:ok, changeset} <- free_name(Category.changeset(category, attrs), :update),
           {:ok, renamed} <- Sync.update(changeset),
           {:ok, _activity} <- log_rename(actor_id, category.name, renamed.name) do
        {:ok, renamed}
      end
    end)
  end

  defp log_rename(_actor_id, same, same), do: {:ok, nil}

  defp log_rename(actor_id, old, new),
    do: Activities.log_settings(actor_id, "Kategorie „#{old}“ umbenannt in „#{new}“")

  @doc """
  Swaps a category with its neighbour `:up` or `:down`; at the edge nothing happens. Only active
  categories move: `{:error, :not_found}` otherwise.
  """
  def move_category(%Scope{} = scope, %Category{id: id}, direction)
      when direction in [:up, :down] do
    actor_id = Access.actor_id!(scope)

    Sync.write(fn ->
      active = all(:active)

      case Enum.find_index(active, &(&1.id == id)) do
        nil -> {:error, :not_found}
        index -> move(actor_id, active, index, direction)
      end
    end)
  end

  defp move(actor_id, active, index, direction) do
    other = if direction == :up, do: index - 1, else: index + 1
    category = Enum.at(active, index)

    if other in 0..(length(active) - 1)//1 do
      active
      |> List.replace_at(index, Enum.at(active, other))
      |> List.replace_at(other, category)
      |> renumber()

      where = if direction == :up, do: "oben", else: "unten"

      with {:ok, _activity} <-
             Activities.log_settings(
               actor_id,
               "Kategorie „#{category.name}“ nach #{where} verschoben"
             ),
           do: {:ok, Repo.reload!(category)}
    else
      {:ok, category}
    end
  end

  @doc "Archives a category; old expenses keep it."
  def archive_category(%Scope{} = scope, %Category{} = category) do
    actor_id = Access.actor_id!(scope)
    Sync.write(fn -> set_archived(actor_id, category, DateTime.utc_now(), "archiviert") end)
  end

  @doc "Brings an archived category back."
  def reactivate_category(%Scope{} = scope, %Category{} = category) do
    actor_id = Access.actor_id!(scope)
    Sync.write(fn -> set_archived(actor_id, category, nil, "reaktiviert") end)
  end

  # Logged even when nothing changes.
  defp set_archived(actor_id, category, archived_at, verb) do
    with {:ok, category} <-
           category |> Changeset.change(archived_at: archived_at) |> Sync.update(),
         {:ok, _activity} <-
           Activities.log_settings(actor_id, "Kategorie „#{category.name}“ #{verb}") do
      {:ok, category}
    end
  end

  @doc """
  The live categories that share their name with one of `ids` and with another live one, as `{oldest, others}` per
  name, the oldest by id.
  """
  def namesakes(ids) do
    Repo.all(from c in live(), where: c.id in ^ids, select: c.name)
    |> Enum.uniq_by(&String.downcase(&1, :ascii))
    |> Enum.flat_map(fn name ->
      case Repo.all(from c in live(), where: c.name == ^name, order_by: c.id) do
        [oldest | [_ | _] = others] -> [{oldest, others}]
        _alone -> []
      end
    end)
  end

  @doc """
  Merges the categories `merged` into `into` as part of a sync write: their expenses, the templates of recurring
  expenses and the budget link's mapping point at `into`, which keeps a mapping of its own, and they are deleted as
  tombstones. The system logs it.
  """
  def merge(%Category{} = into, merged) do
    ids = Enum.map(merged, & &1.id)
    now = DateTime.utc_now()

    Sync.update_all(from(e in Expense, where: e.category_id in ^ids),
      set: [category_id: into.id, updated_at: now]
    )

    move_templates(ids, into.id)
    move_mapping(ids, into.id)
    Sync.delete_all(from(c in Category, where: c.id in ^ids))

    with {:ok, _activity} <-
           Activities.log_settings(nil, "Gleichnamige Kategorien „#{into.name}“ zusammengeführt"),
         do: :ok
  end

  @doc "Points the templates of recurring expenses in the categories `ids` at `into_id`, as part of a sync write."
  def move_templates(ids, into_id) do
    for %RecurringExpense{template: %{category_id: id}} = rule <- Repo.all(RecurringExpense),
        id in ids do
      rule
      |> Changeset.change()
      |> Changeset.put_embed(:template, %{category_id: into_id})
      |> Sync.update!()
    end

    :ok
  end

  defp move_mapping(ids, into_id) do
    mapped = from(m in CategoryMapping, where: m.category_id in ^ids)

    kept =
      if not Repo.exists?(where(CategoryMapping, category_id: ^into_id)),
        do: Repo.one(from m in mapped, order_by: m.category_id, limit: 1, select: m.category_id)

    if kept do
      Repo.delete_all(from m in mapped, where: m.category_id != ^kept)
      Repo.update_all(where(CategoryMapping, category_id: ^kept), set: [category_id: into_id])
    else
      Repo.delete_all(mapped)
    end
  end

  @doc "The live category that shares its name with each deleted one of `ids`, by the deleted one's id."
  def successors(ids) do
    Repo.all(
      from d in Category,
        join: c in Category,
        on: c.name == d.name and is_nil(c.deleted_at),
        where: d.id in ^ids and not is_nil(d.deleted_at),
        group_by: d.id,
        select: {d.id, min(c.id)}
    )
    |> Map.new()
  end
end
