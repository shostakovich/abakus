defmodule Abakus.Kasse.Settings.Setting do
  @moduledoc "The settings of the group, a single row with a named id (`Abakus.Ids.kasse_settings/0`)."

  use Abakus.Schema, uuid: true

  import Ecto.Changeset

  alias Abakus.Kasse.Names

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "kasse_settings" do
    field :group_name, :string

    timestamps()
  end

  @doc "A new group name."
  def changeset(setting, attrs) do
    setting
    |> cast(attrs, [:group_name])
    |> Names.validate(:group_name, "die Gruppe")
  end
end
