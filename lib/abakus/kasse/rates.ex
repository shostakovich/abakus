defmodule Abakus.Kasse.Rates do
  @moduledoc """
  The Kasse's exchange rates: a manual rate wins over the ECB rates, and every change to the
  manual rates is logged. The functions take the caller's scope.
  """

  import Ecto.Query

  alias Abakus.{ExchangeRates, Format, LocalTime, Money, Repo, Sync}
  alias Abakus.Kasse.{Access, Activities}
  alias Abakus.Kasse.Rates.ManualRate
  alias Abakus.Sync.Tables
  alias Abakus.Users.Scope

  @lookback_days 10

  @type rate :: %{
          currency: String.t(),
          date: Date.t(),
          source: :ecb | :manual | :fixed,
          rate: float()
        }

  @doc """
  The rate of `currency` on `date`, a date after today counting as today: the newest manual rate
  valid then, however old, or else the ECB rate of that day or of up to ten days before
  (weekends, holidays). Euros are 1. The rate is a float, as the Kasse converts with it. Option
  `:today`.
  """
  @spec rate(Scope.t(), String.t(), Date.t(), keyword()) :: {:ok, rate()} | {:error, :no_rate}
  def rate(%Scope{} = scope, currency, date, opts \\ []) do
    Access.check!(scope)
    code = Money.normalize_currency(currency)
    today = Keyword.get_lazy(opts, :today, &LocalTime.today/0)

    cond do
      code == "EUR" -> {:ok, %{currency: "EUR", source: :fixed, date: date, rate: 1.0}}
      Money.valid_currency?(code) -> lookup(code, Enum.min([date, today], Date))
      true -> {:error, :no_rate}
    end
  end

  defp lookup(code, date) do
    case newest_manual(code, date) do
      nil -> ecb(code, date)
      rate -> found(rate, :manual)
    end
  end

  defp ecb(code, date) do
    case ExchangeRates.newest(code, date, not_before: Date.add(date, -@lookback_days)) do
      nil -> {:error, :no_rate}
      rate -> found(rate, :ecb)
    end
  end

  defp found(rate, source),
    do:
      {:ok,
       %{
         currency: rate.currency,
         date: rate.date,
         source: source,
         rate: Decimal.to_float(rate.rate)
       }}

  defp newest_manual(code, date) do
    Repo.one(
      from r in live(),
        where: r.currency == ^code and r.date <= ^date,
        order_by: [desc: r.date],
        limit: 1
    )
  end

  defp live, do: from(r in ManualRate, where: is_nil(r.deleted_at))

  @doc """
  The ECB rates a device converts with, as `%{currency => %{date => rate}}` with rates as decimal text: those after
  `last_day`, the last day it holds, or for a device that holds none (`nil`) or none of the last twelve months those
  of the last twelve months, with the last one before them so that every day finds its rate. Option `:today`.
  """
  @spec device_ecb_rates(Scope.t(), Date.t() | nil, keyword()) :: %{
          String.t() => %{String.t() => String.t()}
        }
  def device_ecb_rates(%Scope{} = scope, last_day, opts \\ []) do
    Access.check!(scope)
    year_ago = Date.shift(Keyword.get_lazy(opts, :today, &LocalTime.today/0), year: -1)

    rates =
      if last_day && Date.compare(last_day, year_ago) != :lt,
        do: ExchangeRates.list_rates_after(ExchangeRates.list_currencies(), last_day),
        else: ExchangeRates.list_rates_since(ExchangeRates.list_currencies(), year_ago)

    Enum.reduce(rates, %{}, fn {currency, date, rate}, by_currency ->
      Map.update(
        by_currency,
        currency,
        %{Date.to_iso8601(date) => Tables.encode(rate)},
        &Map.put(&1, Date.to_iso8601(date), Tables.encode(rate))
      )
    end)
  end

  @doc "The manual rates by currency, the newest first."
  @spec list_manual_rates(Scope.t()) :: [ManualRate.t()]
  def list_manual_rates(%Scope{} = scope) do
    Access.check!(scope)
    Repo.all(from r in live(), order_by: [r.currency, desc: r.date])
  end

  @doc "The currencies that have an ECB or a manual rate, for choosing one."
  @spec list_currencies(Scope.t()) :: [String.t()]
  def list_currencies(%Scope{} = scope) do
    Access.check!(scope)
    manual = Repo.all(from r in live(), distinct: true, select: r.currency)
    Enum.sort(Enum.uniq(ExchangeRates.list_currencies() ++ manual))
  end

  @doc "A changeset for the manual rate form."
  def change_manual_rate(attrs \\ %{}), do: ManualRate.changeset(%ManualRate{}, attrs)

  @doc "Saves a manual rate for a currency from a date on, replacing one of the same day; logged."
  def put_manual_rate(%Scope{} = scope, attrs) do
    actor_id = Access.actor_id!(scope)

    Sync.write(fn ->
      with {:ok, rate} <- put(change_manual_rate(attrs)),
           {:ok, _activity} <-
             Activities.log_settings(
               actor_id,
               "Manueller Kurs für #{rate.currency} ab #{Format.date(rate.date)} gespeichert: " <>
                 "1 € = #{Money.format_rate(Decimal.to_float(rate.rate))} #{rate.currency}"
             ) do
        {:ok, rate}
      end
    end)
  end

  defp put(%Ecto.Changeset{valid?: true} = changeset) do
    case Repo.get(ManualRate, Ecto.Changeset.get_field(changeset, :id)) do
      nil ->
        Sync.insert(changeset)

      stored ->
        stored
        |> Ecto.Changeset.change(
          rate: Ecto.Changeset.get_field(changeset, :rate),
          deleted_at: nil
        )
        |> Sync.update()
    end
  end

  defp put(changeset), do: Ecto.Changeset.apply_action(changeset, :insert)

  @doc "Deletes the manual rate of a currency from a date on, logged; the ECB rates stay."
  def delete_manual_rate(%Scope{} = scope, currency, date) do
    actor_id = Access.actor_id!(scope)
    currency = Money.normalize_currency(currency)

    Sync.write(fn ->
      with :ok <- delete(currency, date) do
        Activities.log_settings(
          actor_id,
          "Manueller Kurs für #{currency} ab #{Format.date(date)} gelöscht"
        )
      end
    end)
  end

  defp delete(currency, date) do
    case Sync.delete_all(from r in ManualRate, where: r.currency == ^currency and r.date == ^date) do
      {0, _} -> {:error, :not_found}
      {_deleted, _} -> :ok
    end
  end
end
