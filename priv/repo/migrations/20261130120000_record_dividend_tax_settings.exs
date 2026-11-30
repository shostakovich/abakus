defmodule Abakus.Repo.Migrations.RecordDividendTaxSettings do
  use Ecto.Migration

  def change do
    alter table(:depot_settings) do
      add :allowance, :integer, null: false, default: 100_000
      add :church_tax, :integer, null: false, default: 0
    end

    alter table(:depot_securities) do
      add :type, :string
    end
  end
end
