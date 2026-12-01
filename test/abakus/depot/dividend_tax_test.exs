defmodule Abakus.Depot.DividendTaxTest do
  use ExUnit.Case, async: true

  alias Abakus.Depot.DividendTax
  alias Abakus.Depot.Securities.Security

  @settings %{allowance: 100_000, church_tax: 0}
  @none %{allowance: 0, church_tax: 0}

  @us_share %Security{id: "us", isin: "US5949181045", type: :share}
  @de_share %Security{id: "de", isin: "DE0008404005", type: :share}
  @au_share %Security{id: "au", isin: "AU000000BHP4", type: :share}
  @equity_fund %Security{id: "fund", isin: "IE00B3RBWM25", type: :equity_fund}
  @unknown %Security{id: "unknown", isin: "IE00B4WXJJ64", type: nil}

  defp expected(date, security, gross, status \\ :forecast),
    do: %{pay_date: date, security: security, gross: gross, status: status}

  defp received(date, security, gross, taxes),
    do: %{pay_date: date, security: security, gross: gross, status: :received, taxes: taxes}

  defp tax(dividends, settings),
    do: dividends |> DividendTax.apply(settings) |> Enum.map(& &1.tax)

  describe "apply/2" do
    test "a fund's Teilfreistellung is tax-free and the rest uses the allowance" do
      assert [tax] = tax([expected(~D[2026-03-25], @equity_fund, 100_000)], @settings)

      assert %{exempt: 30_000, allowance: 70_000, withholding: 0, abgeltung: 0, net: 100_000} =
               tax
    end

    test "beyond the allowance, a US share's withholding is credited against the Kapitalertragsteuer" do
      assert [tax] = tax([expected(~D[2026-12-11], @us_share, 10_000)], @none)

      # 15 € withheld and credited, (100 − 4 × 15) / 4 = 10 € Kapitalertragsteuer, 0,55 € Soli.
      assert %{withholding: 1_500, credited: 1_500, kapest: 1_000, soli: 55, abgeltung: 1_055} =
               tax

      assert tax.net == 7_445
    end

    test "withholding inside the allowance waits in the pot for a later dividend's tax" do
      settings = %{allowance: 10_000, church_tax: 0}

      assert [inside, beyond] =
               tax(
                 [
                   expected(~D[2026-03-12], @us_share, 10_000),
                   expected(~D[2026-05-12], @de_share, 10_000)
                 ],
                 settings
               )

      assert %{allowance: 10_000, withholding: 1_500, credited: 0, abgeltung: 0, net: 8_500} =
               inside

      assert inside.exhausts
      assert %{credited: 1_500, kapest: 1_000, soli: 55, net: 8_945} = beyond
    end

    test "church tax lowers the Kapitalertragsteuer and adds its own" do
      assert [tax] =
               tax([expected(~D[2026-05-12], @de_share, 10_000)], %{allowance: 0, church_tax: 9})

      # 100 / 4,09 = 24,45 € Kapitalertragsteuer, 1,34 € Soli, 2,20 € church tax.
      assert %{kapest: 2_445, soli: 134, church: 220, abgeltung: 2_799, net: 7_201} = tax
    end

    test "each calendar year starts with the whole allowance" do
      assert [december, january] =
               tax(
                 [
                   expected(~D[2027-01-15], @de_share, 50_000),
                   expected(~D[2026-12-15], @de_share, 150_000)
                 ],
                 @settings
               )

      assert %{allowance: 100_000, exhausts: true} = december
      assert %{allowance: 50_000, abgeltung: 0, exhausts: false} = january
    end

    test "before 2023 the allowance was 801 €" do
      assert [%{allowance: 80_100}] =
               tax([received(~D[2022-05-12], @de_share, 100_000, 0)], @settings)

      assert DividendTax.allowance_in(200_000, 2022) == 160_200
    end

    test "without a type, the ratio of received dividends beyond the allowance stands in" do
      assert [_received, tax] =
               tax(
                 [
                   received(~D[2026-06-13], @unknown, 10_000, 2_000),
                   expected(~D[2026-12-12], @unknown, 5_000)
                 ],
                 @none
               )

      assert %{estimated: true, withholding: 0, abgeltung: 1_000, net: 4_000} = tax
    end

    test "given ratios stand in for those the dividends would teach" do
      dividends = [
        received(~D[2026-03-13], @unknown, 10_000, 0),
        expected(~D[2026-12-12], @unknown, 10_000)
      ]

      # Without allowance, the tax-free dividend received would teach a ratio of 1.
      assert [_received, %{abgeltung: 0}] = tax(dividends, @none)

      ratios = %{"unknown" => {7_500, 10_000}}

      assert [_received, %{abgeltung: 2_500}] =
               dividends |> DividendTax.apply(@none, ratios: ratios) |> Enum.map(& &1.tax)
    end

    test "without a type or received dividends, 26.375 % of what the allowance leaves" do
      assert [tax] =
               tax([expected(~D[2026-12-12], @unknown, 10_000)], %{
                 allowance: 2_000,
                 church_tax: 0
               })

      assert %{estimated: true, allowance: 2_000, abgeltung: 2_110, net: 7_890} = tax
    end

    test "a share of a country without a rate is estimated, a dividend without security too" do
      assert [%{estimated: true}, %{estimated: true}] =
               tax(
                 [
                   expected(~D[2026-12-01], @au_share, 10_000),
                   expected(~D[2026-12-02], nil, 10_000)
                 ],
                 @none
               )
    end

    test "a received dividend keeps its booked taxes, split into withholding and the rest" do
      assert [tax] = tax([received(~D[2026-12-11], @us_share, 10_000, 2_500)], @none)
      assert %{withholding: 1_500, abgeltung: 1_000, net: nil} = tax
    end

    test "a received dividend uses the allowance by the rules" do
      assert [received, expected] =
               tax(
                 [
                   received(~D[2026-06-19], @equity_fund, 100_000, 0),
                   expected(~D[2026-12-23], @equity_fund, 10_000)
                 ],
                 %{allowance: 70_000, church_tax: 0}
               )

      assert %{allowance: 70_000, exhausts: true} = received
      assert %{allowance: 0, exempt: 3_000, kapest: 1_750, soli: 96, net: 8_154} = expected
    end
  end
end
