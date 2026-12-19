defmodule Abakus.ExchangeRatesTest do
  use Abakus.DataCase

  alias Abakus.{ExchangeRates, FakeExchangeRateSource}

  @now ~U[2026-10-09 15:00:00.000000Z]

  defp rate(currency, date, value), do: {currency, date, Decimal.new(value)}

  describe "load/1" do
    test "an empty table loads from the first ECB day on, a later run from the last stored day" do
      FakeExchangeRateSource.stub(fn _from -> {:ok, [rate("USD", ~D[2026-10-08], "1.1186")]} end)

      assert ExchangeRates.load(@now) == :ok

      assert_received {:rates, ~D[1999-01-04]}
      assert ExchangeRates.latest("USD").rate == Decimal.new("1.1186")
      assert %{ran_at: @now, error: nil} = ExchangeRates.last_run()

      ExchangeRates.load(@now)

      assert_received {:rates, ~D[2026-10-08]}
    end

    test "a failing source is recorded and returned" do
      FakeExchangeRateSource.stub(fn _from -> {:error, {:http_status, 503}} end)

      assert ExchangeRates.load(@now) == {:error, "Die EZB antwortet mit HTTP 503."}
      assert ExchangeRates.last_run().error == "Die EZB antwortet mit HTTP 503."
    end

    test "a too large answer is recorded" do
      FakeExchangeRateSource.stub(fn _from -> {:error, :too_large} end)

      assert ExchangeRates.load(@now) == {:error, "Die EZB liefert eine zu große Antwort."}
    end

    test "a failure in a later chunk stores none of the rates" do
      rates =
        for day <- 0..5999, do: rate("USD", Date.add(~D[2000-01-01], day), "1.1")

      FakeExchangeRateSource.stub(fn _from ->
        {:ok, rates ++ [rate(nil, ~D[2026-10-08], "1")]}
      end)

      ExUnit.CaptureLog.capture_log(fn -> ExchangeRates.load(@now) end)

      assert ExchangeRates.last_date() == nil
      assert ExchangeRates.last_run().error =~ "ließen sich nicht speichern"
    end

    test "an exception is recorded" do
      FakeExchangeRateSource.stub(fn _from -> raise "ECB parser exploded" end)

      ExUnit.CaptureLog.capture_log(fn -> ExchangeRates.load(@now) end)

      assert ExchangeRates.last_run().error ==
               "Die Wechselkurse ließen sich nicht speichern: ECB parser exploded"
    end

    test "an exit is recorded without its reason, which may hold the request" do
      FakeExchangeRateSource.stub(fn _from -> exit({:noproc, [{"authorization", "SECRET"}]}) end)

      log = ExUnit.CaptureLog.capture_log(fn -> ExchangeRates.load(@now) end)

      assert ExchangeRates.last_run().error == "Die Wechselkurse ließen sich nicht abrufen."
      refute log =~ "SECRET"
    end

    test "the last run is the latest" do
      ExchangeRates.load(DateTime.add(@now, -1, :day))
      ExchangeRates.load(@now)

      assert ExchangeRates.last_run().ran_at == @now
    end
  end

  test "the latest rate of a currency comes with its date" do
    ExchangeRates.store([
      rate("USD", ~D[2026-10-08], "1.1652"),
      rate("USD", ~D[2026-10-09], "1.1701"),
      rate("JPY", ~D[2026-10-10], "161.2")
    ])

    assert %{date: ~D[2026-10-09], rate: rate} = ExchangeRates.latest("USD")
    assert rate == Decimal.new("1.1701")
    assert ExchangeRates.latest("CHF") == nil
  end

  test "storing a rate again replaces it" do
    ExchangeRates.store([rate("USD", ~D[2026-10-08], "1.1652")])

    ExchangeRates.store([
      rate("USD", ~D[2026-10-08], "1.1653"),
      rate("JPY", ~D[2026-10-09], "161.2")
    ])

    assert %{date: ~D[2026-10-08], rate: rate} = ExchangeRates.latest("USD")
    assert rate == Decimal.new("1.1653")
    assert ExchangeRates.last_date() == ~D[2026-10-09]
  end

  test "rates since a date start at the last one on or before it, or at the first one" do
    ExchangeRates.store([
      rate("USD", ~D[2026-10-01], "1.1"),
      rate("USD", ~D[2026-10-02], "1.2"),
      rate("USD", ~D[2026-10-05], "1.5"),
      rate("JPY", ~D[2026-10-05], "160"),
      rate("CHF", ~D[2026-10-05], "0.9")
    ])

    assert Enum.sort(ExchangeRates.list_rates_since(["USD", "JPY"], ~D[2026-10-03])) == [
             rate("JPY", ~D[2026-10-05], "160"),
             rate("USD", ~D[2026-10-02], "1.2"),
             rate("USD", ~D[2026-10-05], "1.5")
           ]
  end

  test "the currencies and their rates after a date are read by seeks of the index" do
    ExchangeRates.store([
      rate("USD", ~D[2026-10-01], "1.1"),
      rate("USD", ~D[2026-10-05], "1.5"),
      rate("JPY", ~D[2026-10-05], "160"),
      rate("CHF", ~D[2026-10-05], "0.9")
    ])

    {rates, plans} =
      query_plans(fn ->
        ExchangeRates.list_rates_after(ExchangeRates.list_currencies(), ~D[2026-10-01])
      end)

    assert Enum.sort(rates) == [
             rate("CHF", ~D[2026-10-05], "0.9"),
             rate("JPY", ~D[2026-10-05], "160"),
             rate("USD", ~D[2026-10-05], "1.5")
           ]

    assert plans != []
    for plan <- plans, do: assert(plan =~ "SEARCH" and plan =~ "INDEX", plan)
  end

  defp query_plans(fun) do
    handler = make_ref()
    test = self()

    :telemetry.attach(
      handler,
      [:abakus, :repo, :query],
      fn _event, _measures, meta, _config ->
        if meta.source == "exchange_rates", do: send(test, {handler, meta.query, meta.params})
      end,
      nil
    )

    result = fun.()
    :telemetry.detach(handler)

    plans =
      for {query, params} <- receive_all(handler) do
        ("EXPLAIN QUERY PLAN " <> query)
        |> Repo.query!(params)
        |> Map.fetch!(:rows)
        |> Enum.map_join("; ", &List.last/1)
      end

    {result, plans}
  end

  defp receive_all(handler) do
    receive do
      {^handler, query, params} -> [{query, params} | receive_all(handler)]
    after
      0 -> []
    end
  end

  test "without rates there is no last date" do
    assert ExchangeRates.last_date() == nil
  end

  test "the newest rate on or before a date, not before a limit" do
    ExchangeRates.store([rate("USD", ~D[2026-09-30], "1.11")])

    assert %{date: ~D[2026-09-30]} = ExchangeRates.newest("USD", ~D[2026-10-02])
    assert ExchangeRates.newest("USD", ~D[2026-09-29]) == nil
    assert ExchangeRates.newest("USD", ~D[2026-10-12], not_before: ~D[2026-10-01]) == nil
    assert ExchangeRates.newest("JPY", ~D[2026-10-02]) == nil
  end

  describe "the stored rates" do
    test "are described for the rates page" do
      ExchangeRates.store([
        rate("USD", ~D[2026-09-29], "1.10"),
        rate("USD", ~D[2026-09-30], "1.111"),
        rate("GBP", ~D[2026-09-30], "0.85"),
        rate("CHF", ~D[2026-09-30], "0.94")
      ])

      assert ExchangeRates.ecb_stats() == %{
               count: 4,
               currencies: 3,
               from: ~D[2026-09-29],
               to: ~D[2026-09-30]
             }

      assert Enum.map(ExchangeRates.latest_ecb_rates(), &{&1.currency, &1.rate}) ==
               [
                 {"CHF", Decimal.new("0.94")},
                 {"GBP", Decimal.new("0.85")},
                 {"USD", Decimal.new("1.111")}
               ]

      assert ExchangeRates.list_currencies() == ["CHF", "GBP", "USD"]
    end

    test "are empty without any" do
      assert ExchangeRates.ecb_stats() == %{count: 0, currencies: 0, from: nil, to: nil}
      assert ExchangeRates.latest_ecb_rates() == []
    end
  end
end
