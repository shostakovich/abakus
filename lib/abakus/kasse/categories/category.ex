defmodule Abakus.Kasse.Categories.Category do
  @moduledoc """
  A category of expenses, ordered by position. Categories are archived, not deleted by hand: old
  expenses keep them. Only merging two of one name deletes one, as a tombstone (ADR 0033).
  """

  use Abakus.Schema, uuid: true

  import Ecto.Changeset

  alias Abakus.Kasse.Names

  schema "kasse_categories" do
    field :name, :string
    field :position, :integer, default: 0
    field :archived_at, :utc_datetime_usec
    field :deleted_at, :utc_datetime_usec

    timestamps()
  end

  @doc "A new name; `Abakus.Kasse.Categories` keeps it unique regardless of case."
  def changeset(category, attrs) do
    category
    |> cast(attrs, [:name])
    |> Names.validate(:name, "die Kategorie")
  end

  @doc "Refuses the name as taken."
  def name_taken(changeset),
    do:
      add_error(changeset, :name, "Die Kategorie „#{get_field(changeset, :name)}“ gibt es schon.")

  @doc "Whether the category is archived."
  def archived?(%__MODULE__{archived_at: archived_at}), do: not is_nil(archived_at)
end
