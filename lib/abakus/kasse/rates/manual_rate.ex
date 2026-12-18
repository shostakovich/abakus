defmodule Abakus.Kasse.Rates.ManualRate do
  @moduledoc """
  A rate entered by hand: 1 EUR = `rate` units of `currency` from `date` on. Its id is named after currency and date
  (`Abakus.Ids.kasse_manual_rate/2`), so a rate saved twice for one day is one row; deleting is a tombstone.
  """

  use Abakus.Schema, uuid: true

  import Ecto.Changeset

  alias Abakus.{Currency, Ids}

  @max_rate 1.0e9

  @type t :: %__MODULE__{}

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "kasse_manual_rates" do
    field :currency, :string
    field :date, :date
    field :rate, :decimal
    field :deleted_at, :utc_datetime_usec

    timestamps()
  end

  @doc "A manual rate for a currency from a date on; the id follows both."
  def changeset(rate, attrs) do
    rate
    |> cast(attrs, [:currency, :date, :rate])
    |> update_change(:currency, &Currency.normalize/1)
    |> validate_currency()
    |> validate_required(:date, message: "Bitte ein Datum angeben.")
    |> validate_required(:rate, message: "Der Kurs muss größer als 0 sein.")
    |> validate_number(:rate,
      greater_than: 0,
      less_than_or_equal_to: @max_rate,
      message: "Der Kurs muss größer als 0 sein."
    )
    |> put_id()
  end

  defp validate_currency(changeset) do
    case get_field(changeset, :currency) do
      "EUR" ->
        add_error(changeset, :currency, "Für Euro braucht es keinen Kurs.")

      currency ->
        if Currency.valid?(currency || ""),
          do: changeset,
          else:
            add_error(
              changeset,
              :currency,
              "Bitte einen dreistelligen Währungscode angeben (z. B. USD)."
            )
    end
  end

  @doc """
  Whether a rate a device wrote, with its id, currency and day, is one the changeset could have made, its rate as
  the database holds it, a binary64 float.
  """
  def well_formed?(id, %{currency: currency, date: %Date{} = date, rate: %Decimal{} = rate})
      when is_binary(currency) do
    currency != "EUR" and Currency.valid?(currency) and
      id == Ids.kasse_manual_rate(currency, date) and stored_in_range?(rate)
  end

  def well_formed?(_id, _fields), do: false

  defp stored_in_range?(rate) do
    stored = Decimal.to_float(rate)
    stored > 0 and stored <= @max_rate
  rescue
    _out_of_range in [Decimal.Error, ArgumentError] -> false
  end

  defp put_id(%Ecto.Changeset{valid?: true} = changeset),
    do:
      put_change(
        changeset,
        :id,
        Ids.kasse_manual_rate(get_field(changeset, :currency), get_field(changeset, :date))
      )

  defp put_id(changeset), do: changeset
end
