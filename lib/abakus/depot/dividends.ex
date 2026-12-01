defmodule Abakus.Depot.Dividends do
  @moduledoc """
  The dividends a user received and those expected in the coming months, the expected ones
  converted to euros at the latest rate, and the year of both with the taxes of
  `Abakus.Depot.DividendTax`. Interest does not count. Pure; amounts in euro cents, shares and
  amounts per share × 10⁸.
  """

  alias Abakus.Depot.Distributions
  alias Abakus.Depot.Portfolios.Transaction
  alias Abakus.Depot.Valuation
  alias Abakus.Depot.Valuation.Market

  @cadences [1, 3, 6, 12]
  @days_per_month 365.25 / 12

  @doc """
  The dividends of `transactions`, newest first, each with its transaction's `id`, pay `date`,
  `security`, `shares` (0 where none were booked), `gross`, `taxes`, `fees` and `net`.
  """
  def received(transactions, %Market{} = market) do
    transactions
    |> Enum.filter(&(&1.type == :dividend))
    |> Enum.sort_by(& &1.date_time, {:desc, NaiveDateTime})
    |> Enum.map(&dividend(&1, market))
  end

  defp dividend(%Transaction{} = t, market) do
    %{
      id: t.id,
      date: NaiveDateTime.to_date(t.date_time),
      security: Market.security(market, t.security_id),
      shares: t.shares || 0,
      gross: Valuation.gross_value(t),
      taxes: units(t, :tax),
      fees: units(t, :fee),
      net: t.amount
    }
  end

  defp units(t, type), do: t.units |> Enum.filter(&(&1.type == type)) |> Enum.sum_by(& &1.amount)

  @doc """
  The dividends of `received` per year, newest first, from the first dividend's year to today's,
  each with its twelve `months`; every total as `gross` and `net`.
  """
  def by_year([], _today), do: []

  def by_year(received, %Date{} = today) do
    first = received |> Enum.map(& &1.date.year) |> Enum.min()
    last = received |> Enum.map(& &1.date.year) |> Enum.max() |> max(today.year)
    per_month = Enum.group_by(received, &{&1.date.year, &1.date.month})

    for year <- last..first//-1 do
      months = for month <- 1..12, do: total(Map.get(per_month, {year, month}, []))
      Map.merge(%{year: year, months: months}, total(months))
    end
  end

  def total(dividends),
    do: %{gross: Enum.sum_by(dividends, & &1.gross), net: Enum.sum_by(dividends, & &1.net)}

  @doc """
  The dividends expected after `today` up to the end of the eleventh month after today's (or
  `until`), by pay date, from the DivvyDiary dividends `stored`; `market` needs the rates up to
  `today`.

  - `kind: :announced`: a stored dividend paid after today, for the shares held at the end of its
    ex date, or today's when that is still to come or unknown
  - `kind: :forecast`: a stored dividend up to today one year later, one of the last 12 months
    also two years later, for today's shares, only after the month of the security's last stored
    one. A security whose dividends, on at least three pay dates, all lie within the last year
    repeats those of its latest pay date in its usual rhythm instead. Without stored dividends the
    user's own distributions stand in.

  Each has `security`, `ex_date` (may be nil), `pay_date`, `shares`, `per_share` in `currency` and
  `gross`.

  Options: `until` the last pay date, at most the end of the year after today's; `portfolio_id`
  counts only the shares of that portfolio.
  """
  def upcoming(transactions, stored, %Market{} = market, %Date{} = today, opts \\ []) do
    portfolio_id = opts[:portfolio_id]
    held = shares_by_security(transactions, today, portfolio_id)
    announced = Enum.filter(stored, &Date.after?(&1.pay_date, today))
    until = opts[:until] || today |> Date.shift(month: 11) |> Date.end_of_month()
    range = Date.range(Date.add(today, 1), until)

    (announced(announced, transactions, held, today, portfolio_id) ++
       forecast(stored, transactions, held, today))
    |> Enum.filter(&(&1.pay_date in range))
    |> Enum.map(&with_amounts(&1, market, today))
    |> Enum.sort_by(&{Date.to_gregorian_days(&1.pay_date), &1.security.name})
  end

  defp last_12_months(today), do: Date.range(today |> Date.shift(year: -1) |> Date.add(1), today)

  defp announced(announced, transactions, held, today, portfolio_id) do
    held_on =
      announced
      |> Enum.map(& &1.ex_date)
      |> Enum.reject(&(is_nil(&1) or Date.after?(&1, today)))
      |> Enum.uniq()
      |> Map.new(&{&1, shares_by_security(transactions, &1, portfolio_id)})

    for dividend <- announced,
        shares = shares_on_ex_date(dividend, held_on, held),
        shares > 0 do
      %{
        kind: :announced,
        security_id: dividend.security_id,
        ex_date: dividend.ex_date,
        pay_date: dividend.pay_date,
        per_share: dividend.per_share,
        currency: dividend.currency,
        shares: shares
      }
    end
  end

  defp shares_on_ex_date(dividend, held_on, held),
    do: held_on |> Map.get(dividend.ex_date, held) |> Map.get(dividend.security_id, 0)

  defp forecast(stored, transactions, held, today) do
    stored = Enum.group_by(stored, & &1.security_id)

    for {security_id, shares} <- held,
        known = known_dividends(security_id, stored, transactions),
        last = known |> Enum.map(& &1.pay_date) |> Enum.max(Date, fn -> nil end),
        {paid, months} <- repeated(Enum.reject(known, &is_nil(&1.per_share)), today),
        pay_date = Date.shift(paid.pay_date, month: months),
        Date.after?(pay_date, Date.end_of_month(last)) do
      %{
        kind: :forecast,
        security_id: security_id,
        ex_date: paid.ex_date && Date.shift(paid.ex_date, month: months),
        pay_date: pay_date,
        per_share: paid.per_share,
        currency: paid.currency,
        shares: shares
      }
    end
  end

  defp repeated(known, today) do
    pay_dates = known |> Enum.map(& &1.pay_date) |> Enum.uniq() |> Enum.sort(Date)

    if young?(pay_dates, today) do
      cadence = cadence(pay_dates)
      latest = List.last(pay_dates)

      for paid <- known,
          paid.pay_date == latest,
          months <- cadence..36//cadence,
          do: {paid, months}
    else
      # Two years on only from the last 12 months: one from before would land on their one year on.
      for paid <- known,
          not Date.after?(paid.pay_date, today),
          months <- [12, 24],
          months == 12 or paid.pay_date in last_12_months(today),
          do: {paid, months}
    end
  end

  defp young?([first, _, _ | _], today), do: Date.after?(first, Date.shift(today, year: -1))
  defp young?(_pay_dates, _today), do: false

  defp cadence(pay_dates) do
    median =
      pay_dates
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [earlier, later] -> Date.diff(later, earlier) / @days_per_month end)
      |> Enum.sort()
      |> median()

    Enum.min_by(@cadences, &abs(&1 - median))
  end

  defp median(sorted) do
    count = length(sorted)
    middle = Enum.slice(sorted, div(count - 1, 2), 2 - rem(count, 2))
    Enum.sum(middle) / length(middle)
  end

  defp known_dividends(security_id, stored, transactions) do
    case Map.fetch(stored, security_id) do
      {:ok, dividends} ->
        dividends

      :error ->
        for distribution <-
              Distributions.of(Enum.filter(transactions, &(&1.security_id == security_id))),
            do: Map.put(distribution, :pay_date, distribution.date)
    end
  end

  defp shares_by_security(transactions, date, portfolio_id) do
    transactions
    |> Valuation.holdings(date)
    |> Enum.filter(&(portfolio_id == nil or &1.portfolio_id == portfolio_id))
    |> Enum.group_by(& &1.security_id, & &1.shares)
    |> Map.new(fn {security_id, shares} -> {security_id, Enum.sum(shares)} end)
    |> Map.reject(fn {_security_id, shares} -> shares <= 0 end)
  end

  defp with_amounts(dividend, market, today) do
    in_currency = per_share_times_shares(dividend.per_share, dividend.shares)

    dividend
    |> Map.delete(:security_id)
    |> Map.merge(%{
      security: Market.security(market, dividend.security_id),
      gross: Market.to_euros(market, in_currency, dividend.currency, today)
    })
  end

  defp per_share_times_shares(per_share, shares),
    do: per_share |> Decimal.mult(shares) |> Decimal.div(100_000_000_000_000) |> round_cents()

  defp round_cents(decimal), do: decimal |> Decimal.round(0, :half_even) |> Decimal.to_integer()

  @doc """
  The dividends `received` (as `received/2` gives them) and `expected` (as `upcoming/5`) as one
  list for `Abakus.Depot.DividendTax.apply/2`, each with its `status` (`:received`, `:announced`
  or `:forecast`), `pay_date`, `ex_date`, `security`, `shares`, `per_share`, `currency`, `gross`,
  `taxes` and `fees` (nil while expected) and the `id` of a received one's transaction.
  """
  def timeline(received, expected) do
    Enum.map(received, fn dividend ->
      dividend
      |> Map.delete(:date)
      |> Map.merge(%{
        status: :received,
        pay_date: dividend.date,
        ex_date: nil,
        per_share: nil,
        currency: nil
      })
    end) ++
      Enum.map(expected, fn dividend ->
        dividend
        |> Map.delete(:kind)
        |> Map.merge(%{status: dividend.kind, id: nil, taxes: nil, fees: nil, net: nil, tax: nil})
      end)
  end

  @doc """
  The dividends of `year` among `taxed` (`timeline/2` through `DividendTax.apply/2`), with the
  allowance `taxed_without_allowance` saves: their `rows` by pay date, each with its `net` (as
  booked or by rule); per `months` the `received`, `announced` and `forecast` totals and the
  `withholding` and `abgeltung` taxes; the totals of `all`, `received` and `expected`; the `taxes`
  (`withholding`, `abgeltung`, `all`) and the `allowance`: how much of it the `received` and
  `expected` dividends use, the dividend that `exhausts` it (nil if none does), the taxes it
  `saves`, whether a forecast uses it (`forecast_uses`) and whether a forecast counts at all
  (`forecasts`).
  """
  def year(taxed, taxed_without_allowance, year) do
    rows = for row <- taxed, row.pay_date.year == year, do: with_net(row)
    {received, expected} = Enum.split_with(rows, &(&1.status == :received))
    without = Enum.filter(taxed_without_allowance, &(&1.pay_date.year == year))
    by_month = Enum.group_by(rows, & &1.pay_date.month)

    %{
      year: year,
      rows: rows,
      months:
        for month <- 1..12 do
          dividends = Map.get(by_month, month, [])
          by_status = Enum.group_by(dividends, & &1.status)

          %{
            received: total(Map.get(by_status, :received, [])),
            announced: total(Map.get(by_status, :announced, [])),
            forecast: total(Map.get(by_status, :forecast, [])),
            withholding: Enum.sum_by(dividends, & &1.tax.withholding),
            abgeltung: Enum.sum_by(dividends, & &1.tax.abgeltung)
          }
        end,
      all: total(rows),
      received: total(received),
      expected: total(expected),
      taxes: taxes(rows),
      allowance: %{
        received: Enum.sum_by(received, & &1.tax.allowance),
        expected: Enum.sum_by(expected, & &1.tax.allowance),
        exhausts: Enum.find(rows, & &1.tax.exhausts),
        forecast_uses: Enum.any?(expected, &(&1.status == :forecast and &1.tax.allowance > 0)),
        forecasts: Enum.any?(rows, &(&1.status == :forecast)),
        saves: Enum.sum_by(without, & &1.tax.by_rule) - Enum.sum_by(rows, & &1.tax.by_rule)
      }
    }
  end

  defp with_net(%{net: nil} = row), do: %{row | net: row.tax.net}
  defp with_net(row), do: row

  defp taxes(rows) do
    withholding = Enum.sum_by(rows, & &1.tax.withholding)
    abgeltung = Enum.sum_by(rows, & &1.tax.abgeltung)
    %{withholding: withholding, abgeltung: abgeltung, all: withholding + abgeltung}
  end
end
