defmodule Abakus.Kasse.ConversionExamplesTest do
  @moduledoc "The rates and conversions of `sync/examples/kasse_conversion.json`, which the apps compute alike."

  use Abakus.DataCase

  alias Abakus.{ExchangeRates, Money, Repo}
  alias Abakus.Kasse.Rates
  alias Abakus.Kasse.Rates.ManualRate
  alias Abakus.Sync.Tables
  alias Abakus.Users.Scope

  @path Path.expand("../../../sync/examples/kasse_conversion.json", __DIR__)
  @external_resource @path
  @examples @path |> File.read!() |> JSON.decode!()
  @today Date.from_iso8601!(@examples["today"])

  for example <- @examples["conversions"] do
    @example example

    test "converts: #{@example["name"]}" do
      {rate, ""} = Float.parse(@example["rate"])
      result = Money.to_eur_cents(@example["amount"], @example["currency"], rate)

      case @example do
        %{"error" => message} -> assert result == {:error, message}
        %{"cents" => cents} -> assert result == {:ok, cents}
      end
    end
  end

  for example <- @examples["rate_texts"] do
    @example example

    test "reads the rate #{inspect(@example["text"])}" do
      case {Money.parse_rate(@example["text"]), @example} do
        {{:ok, rate}, %{"rate" => text, "shown" => shown}} ->
          assert Tables.encode(rate) == text
          assert Money.format_rate(rate) == shown

        {result, %{"error" => message}} ->
          assert result == {:error, message}
      end
    end
  end

  for example <- @examples["lookups"] do
    @example example

    test "looks up: #{@example["name"]}" do
      for rate <- @example["manual"], do: insert_manual!(rate)

      ExchangeRates.store(
        for rate <- @example["ecb"],
            do: {rate["currency"], Date.from_iso8601!(rate["date"]), Decimal.new(rate["rate"])}
      )

      result =
        Rates.rate(
          Scope.system(),
          @example["currency"],
          Date.from_iso8601!(@example["date"]),
          today: @today
        )

      case @example["rate"] do
        nil ->
          assert result == {:error, :no_rate}

        expected ->
          assert {:ok, rate} = result

          assert %{
                   "source" => Atom.to_string(rate.source),
                   "date" => Date.to_iso8601(rate.date),
                   "rate" => Tables.encode(rate.rate)
                 } == expected
      end
    end
  end

  defp insert_manual!(rate) do
    %ManualRate{}
    |> ManualRate.changeset(%{
      currency: rate["currency"],
      date: Date.from_iso8601!(rate["date"]),
      rate: rate["rate"]
    })
    |> Ecto.Changeset.put_change(
      :deleted_at,
      if(rate["deleted"], do: DateTime.utc_now())
    )
    |> Repo.insert!()
  end
end
