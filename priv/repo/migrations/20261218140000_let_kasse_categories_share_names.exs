defmodule Abakus.Repo.Migrations.LetKasseCategoriesShareNames do
  use Ecto.Migration

  # Two devices may give one name offline; the server merges them after syncing (#177).
  def change do
    drop unique_index(:kasse_categories, [:name])
  end
end
