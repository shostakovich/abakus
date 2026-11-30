defmodule Abakus.Depot.DividendTax do
  @moduledoc """
  The tax of a user's dividends by rule (ADR 0032), per calendar year in pay-date order: the
  gross after the Teilfreistellung of the security's type uses up the Sparer-Pauschbetrag; beyond
  it, Kapitalertragsteuer 25 % with Soli 5.5 % and church tax, minus the creditable withholding
  tax, which waits in the year's Quellensteuertopf while the allowance covers its dividend.

  A share pays the withholding tax of its ISIN's country, a fund none. Without a security type, or
  for a share of a country without a rate, the security's net-to-gross ratio of received
  dividends beyond the allowance stands in for the tax beyond it, 26.375 % without one.

  Received dividends keep their booked taxes; the rules only say how much of the allowance and
  the pot they use, and split their taxes into withholding and Abgeltungsteuer. Pure; amounts in
  euro cents.
  """

  alias Abakus.Depot.Securities.Security

  # {withheld, creditable} in percent of the gross for a resident of Germany, the usual rates of
  # the double taxation treaties as in the BZSt's yearly overview of creditable withholding tax;
  # check them against its latest edition.
  @withholding %{
    "AT" => {"27.5", "15"},
    "BE" => {"30", "15"},
    "CA" => {"25", "15"},
    "CH" => {"35", "15"},
    "DE" => {"0", "0"},
    "DK" => {"27", "15"},
    "ES" => {"19", "15"},
    "FI" => {"35", "15"},
    "FR" => {"25", "12.8"},
    "GB" => {"0", "0"},
    "IE" => {"25", "15"},
    "IT" => {"26", "15"},
    "JP" => {"15.315", "15"},
    "LU" => {"15", "15"},
    "NL" => {"15", "15"},
    "NO" => {"25", "15"},
    "SE" => {"30", "15"},
    "US" => {"15", "15"}
  }

  @soli Decimal.new("0.055")
  @fallback_rate Decimal.new("0.26375")

  @doc """
  `dividends` with their `tax`, in pay-date order. Each dividend has a `pay_date`, `gross`, a
  `status` (`:received`, `:announced` or `:forecast`) and its `security` (nil for one booked
  without); a received one its booked `taxes`. `settings` has the `allowance` in cents and the
  `church_tax` in percent, see `Abakus.Depot.Settings.taxes/1`.

  The `tax` of each has `allowance` (how much of it the dividend uses), `withholding`,
  `abgeltung` (Kapitalertragsteuer, Soli and church tax), `credited` (withholding taken off the
  Kapitalertragsteuer), `exempt` (the Teilfreistellung), `estimated` (no rule, so the ratio
  stood in), `net` and `by_rule` (withholding and Abgeltungsteuer by rule); `exhausts` marks the
  dividend that uses up the allowance. A received dividend's `withholding` and `abgeltung` split
  its booked taxes, its `net` is nil.

  `ratios` (as `ratios/1` gives them) replaces the ratios learned from `dividends`, e.g. so that
  the same dividends without allowance estimate as with it.
  """
  def apply(dividends, %{allowance: allowance, church_tax: church_tax}, opts \\ []) do
    church = Decimal.div(church_tax, 100)

    replayed =
      dividends
      |> Enum.sort_by(&Date.to_gregorian_days(&1.pay_date))
      |> Enum.chunk_by(& &1.pay_date.year)
      |> Enum.flat_map(fn [%{pay_date: %{year: year}} | _] = of_year ->
        state = %{left: allowance_in(allowance, year), pot: Decimal.new(0)}
        {rows, _state} = Enum.map_reduce(of_year, state, &replay(&1, &2, church))
        rows
      end)

    ratios = Keyword.get_lazy(opts, :ratios, fn -> ratios(replayed) end)
    Enum.map(replayed, &finish(&1, ratios))
  end

  @doc """
  The allowance of `year` for a user whose setting is `allowance`: before 2023 the
  Sparer-Pauschbetrag was 801 € instead of 1.000 €, so a setting counts 80.1 % for those years.
  """
  def allowance_in(allowance, year) when year < 2023, do: round(allowance * 0.801)
  def allowance_in(allowance, _year), do: allowance

  # The amounts of a tax that scale with the gross, see `part/3`.
  @amounts [
    :allowance,
    :exempt,
    :taxable,
    :withholding,
    :credited,
    :abgeltung,
    :kapest,
    :soli,
    :church,
    :by_rule
  ]

  @doc """
  The part of `tax`, a dividend's with `whole` gross, of a dividend of the same security and pay
  date with `gross`, e.g. one portfolio's of all portfolios' dividend: each amount by gross.
  """
  def part(tax, _gross, 0), do: tax

  def part(tax, gross, whole) do
    parted = Map.new(@amounts, &{&1, div(Map.fetch!(tax, &1) * gross + div(whole, 2), whole)})
    tax |> Map.merge(parted) |> Map.put(:net, gross - parted.withholding - parted.abgeltung)
  end

  @doc "The country of an ISIN, its first two letters; nil without one."
  def country(<<country::binary-size(2), _rest::binary>>), do: country
  def country(_isin), do: nil

  @doc "The withholding tax of a share from `country` as `{withheld, creditable}` fractions, nil without a rate."
  def withholding(country) do
    case @withholding[country] do
      {withheld, creditable} -> {percent(withheld), percent(creditable)}
      nil -> nil
    end
  end

  defp percent(text), do: text |> Decimal.new() |> Decimal.div(100)

  defp replay(dividend, state, church) do
    rule = rule(dividend.security)
    gross = Decimal.new(dividend.gross)
    exempt = gross |> Decimal.mult(rule.exemption) |> cents()
    base = dividend.gross - exempt
    used = state.left |> min(base) |> max(0)
    taxable = base - used
    left = state.left - used

    {withholding, creditable} =
      case rule.withholding do
        {withheld, creditable} -> {Decimal.mult(gross, withheld), Decimal.mult(gross, creditable)}
        nil -> {Decimal.new(0), Decimal.new(0)}
      end

    pot = Decimal.add(state.pot, creditable)
    taxable_d = Decimal.new(taxable)

    {credited, kapest} =
      if rule.estimated do
        {Decimal.new(0), Decimal.new(0)}
      else
        credited = Decimal.min(pot, Decimal.div(taxable_d, 4))

        # Kapitalertragsteuer with church tax k: (taxable − 4 × credited) / (4 + k), § 32d EStG.
        kapest =
          taxable_d
          |> Decimal.sub(Decimal.mult(credited, 4))
          |> Decimal.div(Decimal.add(4, church))

        {credited, Decimal.max(kapest, 0)}
      end

    {kapest, soli, church_tax} =
      {cents(kapest), kapest |> Decimal.mult(@soli) |> cents(),
       kapest |> Decimal.mult(church) |> cents()}

    tax = %{
      allowance: used,
      exempt: exempt,
      taxable: taxable,
      withholding: cents(withholding),
      credited: cents(credited),
      abgeltung: kapest + soli + church_tax,
      kapest: kapest,
      soli: soli,
      church: church_tax,
      estimated: rule.estimated,
      exhausts: used > 0 and left == 0
    }

    {Map.put(dividend, :tax, tax), %{left: left, pot: Decimal.sub(pot, credited)}}
  end

  defp rule(nil), do: %{exemption: Decimal.new(0), withholding: nil, estimated: true}
  defp rule(%Security{type: nil}), do: rule(nil)

  defp rule(%Security{type: :share, isin: isin}) do
    case withholding(country(isin)) do
      nil -> rule(nil)
      withholding -> %{exemption: Decimal.new(0), withholding: withholding, estimated: false}
    end
  end

  defp rule(%Security{type: type}),
    do: %{
      exemption: Decimal.div(Security.partial_exemption(type), 100),
      withholding: nil,
      estimated: false
    }

  @doc """
  The net-to-gross ratio of each security's received dividends beyond the allowance among
  `taxed`, as `apply/3` gives them, by security id.
  """
  def ratios(taxed) do
    taxed
    |> Enum.filter(&(&1.status == :received and &1.security != nil and &1.tax.allowance == 0))
    |> Enum.group_by(& &1.security.id)
    |> Map.new(fn {id, received} ->
      gross = Enum.sum_by(received, & &1.gross)
      {id, {gross - Enum.sum_by(received, & &1.taxes), gross}}
    end)
    |> Map.reject(fn {_id, {_net, gross}} -> gross <= 0 end)
  end

  defp finish(%{status: :received} = dividend, ratios) do
    %{tax: rule_tax} = finish(%{dividend | status: :forecast}, ratios)
    withholding = min(rule_tax.withholding, max(dividend.taxes, 0))

    tax = %{
      rule_tax
      | withholding: withholding,
        abgeltung: dividend.taxes - withholding,
        net: nil
    }

    %{dividend | tax: tax}
  end

  defp finish(%{tax: %{estimated: true} = tax} = dividend, ratios) do
    rate =
      case dividend.security && ratios[dividend.security.id] do
        {net, gross} -> Decimal.sub(1, Decimal.div(net, gross))
        _none -> @fallback_rate
      end

    abgeltung = tax.taxable |> Decimal.new() |> Decimal.mult(rate) |> cents()
    tax = %{tax | abgeltung: abgeltung, kapest: abgeltung, soli: 0, church: 0}
    %{dividend | tax: Map.merge(tax, %{net: dividend.gross - abgeltung, by_rule: abgeltung})}
  end

  defp finish(%{tax: tax} = dividend, _ratios) do
    taxes = tax.withholding + tax.abgeltung
    %{dividend | tax: Map.merge(tax, %{net: dividend.gross - taxes, by_rule: taxes})}
  end

  defp cents(%Decimal{} = decimal),
    do: decimal |> Decimal.round(0, :half_even) |> Decimal.to_integer()
end
