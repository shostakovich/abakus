defmodule Abakus.ExchangeRates.ExchangeRate do
  @moduledoc "An ECB reference rate as quoted: 1 EUR = `rate` units of `currency` on `date`."
  use Abakus.Schema

  @type t :: %__MODULE__{}

  schema "exchange_rates" do
    field :currency, :string
    field :date, :date
    field :source, Ecto.Enum, values: [:ecb]
    field :rate, :decimal
  end
end
