defmodule AbakusWeb.Depot.DividendsLiveTest do
  use AbakusWeb.ConnCase

  import Phoenix.LiveViewTest
  import Abakus.Depot.{PortfoliosFixtures, SecuritiesFixtures}

  alias Abakus.Depot.Portfolios.TransactionUnit
  alias Abakus.Depot.Settings
  alias Abakus.LocalTime
  alias Abakus.Repo

  setup :register_and_log_in_user

  defp today, do: LocalTime.today()
  defp this_year, do: today().year

  defp dividend_fixture(scope, security, date, net, opts \\ []) do
    account = opts[:account] || account_fixture(scope)

    dividend =
      transaction_fixture(scope, date,
        type: :dividend,
        account_id: account.id,
        security_id: security.id,
        shares: shares(opts[:shares] || 10),
        amount: money(net)
      )

    for {type, amount} <- [tax: opts[:tax], fee: opts[:fee]], amount do
      Repo.insert!(%TransactionUnit{
        transaction_id: dividend.id,
        type: type,
        amount: money(amount)
      })
    end

    dividend
  end

  defp seed(scope) do
    portfolio_fixture(scope)
    security = security_fixture(name: "All-World")
    dividend_fixture(scope, security, Date.new!(this_year(), 1, 1), 81.5, tax: 18, fee: 0.5)
    dividend_fixture(scope, security, Date.new!(this_year() - 1, 7, 1), 40, tax: 10)
    security
  end

  test "shows this year's net dividends received so far", %{conn: conn, scope: scope} do
    seed(scope)

    {:ok, lv, _html} = live(conn, ~p"/depot/dividends")

    assert has_element?(lv, "#dividend-tabs a[aria-current]", "Jahr")
    assert lv |> element("#received-so-far .stat-title") |> render() =~ "Erhalten, netto"
    assert lv |> element("#received-so-far .stat-value") |> render() =~ "82\u00A0€"
    assert has_element?(lv, "#received-so-far", "ggü. #{this_year() - 1}")
    assert has_element?(lv, "#amount a[aria-current]", "Netto")
  end

  test "switches to gross, which survives a reload", %{conn: conn, scope: scope} do
    seed(scope)

    {:ok, lv, _html} = live(conn, ~p"/depot/dividends")
    lv |> element("#amount a", "Brutto") |> render_click()
    assert_patch(lv, ~p"/depot/dividends?amount=gross")

    {:ok, lv, _html} = live(conn, ~p"/depot/dividends?amount=gross")

    assert has_element?(lv, "#amount a[aria-current]", "Brutto")
    assert lv |> element("#received-so-far .stat-title") |> render() =~ "Erhalten, brutto"
    assert lv |> element("#received-so-far .stat-value") |> render() =~ "100\u00A0€"
  end

  test "the tab survives a reload and keeps the amount", %{conn: conn, scope: scope} do
    seed(scope)

    {:ok, lv, _html} = live(conn, ~p"/depot/dividends?amount=gross")
    lv |> element("#dividend-tabs a", "Erhalten") |> render_click()
    assert_patch(lv, ~p"/depot/dividends?amount=gross&tab=received")

    {:ok, lv, _html} = live(conn, ~p"/depot/dividends?tab=received&amount=gross")

    assert has_element?(lv, "#dividend-tabs a[aria-current]", "Erhalten")
    assert has_element?(lv, "#received")
    refute has_element?(lv, "#per-month")
    assert has_element?(lv, "#amount a[aria-current]", "Brutto")
  end

  test "switching tab or amount keeps the dividends; new market data reloads them", ctx do
    # Without a stale Yahoo quote, so that no refresh reloads the page on its own.
    portfolio_fixture(ctx.scope)
    security = security_fixture(name: "All-World", quote_feed: :manual)
    dividend_fixture(ctx.scope, security, Date.new!(this_year(), 1, 1), 81.5)

    {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends")
    dividend_fixture(ctx.scope, security, Date.new!(this_year(), 1, 2), 10)

    lv |> element("#dividend-tabs a", "Erhalten") |> render_click()
    lv |> element("#amount a", "Brutto") |> render_click()
    lv |> element("#amount a", "Netto") |> render_click()
    lv |> element("#dividend-tabs a", "Jahr") |> render_click()

    assert lv |> element("#received-so-far .stat-value") |> render() =~ "82\u00A0€"

    send(lv.pid, :market_data_updated)

    assert lv |> element("#received-so-far .stat-value") |> render() =~ "92\u00A0€"
  end

  test "lists every year since the first dividend with its months and total", ctx do
    security = seed(ctx.scope)
    dividend_fixture(ctx.scope, security, Date.new!(this_year() - 3, 3, 31), 12.34)

    {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends?tab=months")

    assert has_element?(lv, "#per-month")

    years =
      for year <- this_year()..(this_year() - 3)//-1,
          do: lv |> element("#year-#{year}") |> render()

    assert [this, last, empty, first] = years
    assert this =~ "82\u00A0€"
    assert this =~ "bis #{today().day}."
    assert this =~ "noch offen" or today().month == 12
    # A month still to come says so to a screen reader instead of being an empty cell.
    assert has_element?(lv, "#year-#{this_year()} td .sr-only", "noch offen") or
             today().month == 12

    refute has_element?(lv, "#year-#{this_year() - 1} td .sr-only", "noch offen")
    assert last =~ "40\u00A0€"
    assert empty =~ "–"
    assert first =~ "12\u00A0€"
  end

  test "shows each received dividend with shares, gross, taxes, fees and net", ctx do
    security = seed(ctx.scope)
    other = Abakus.UsersFixtures.user_scope_fixture()
    dividend_fixture(other, security, Date.new!(this_year(), 1, 1), 70)

    {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends?tab=received")

    row =
      lv |> element("#received tbody tr:has(time[datetime='#{this_year()}-01-01'])") |> render()

    assert row =~ "All\u2011World"
    assert row =~ ~s(datetime="#{this_year()}-01-01")
    assert row =~ "10\u00A0Stück"
    assert row =~ "100,00\u00A0€"
    assert row =~ "18,00\u00A0€"
    assert row =~ "0,50\u00A0€"
    assert row =~ "81,50\u00A0€"
  end

  test "shows the payments of the last two years, older years by their totals", ctx do
    security = seed(ctx.scope)
    old = this_year() - 3
    dividend_fixture(ctx.scope, security, Date.new!(old, 3, 31), 12.34)

    {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends?tab=received")

    assert has_element?(lv, "#received-years-#{old} th", "#{old}")

    assert has_element?(
             lv,
             "#received-years-#{old} tr[hidden]:has(time[datetime='#{old}-03-31'])"
           )

    refute has_element?(lv, "#received-years-#{this_year()} tr[hidden]")
    assert has_element?(lv, "#received-all", "Zahlungen älterer Jahre anzeigen")
  end

  test "counts and lists a dividend booked without a security", ctx do
    seed(ctx.scope)

    transaction_fixture(ctx.scope, Date.new!(this_year(), 1, 2),
      type: :dividend,
      account_id: account_fixture(ctx.scope).id,
      amount: money(5)
    )

    {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends")
    assert lv |> element("#received-so-far .stat-value") |> render() =~ "87\u00A0€"
    assert has_element?(lv, "#year-list li", "Ohne Wertpapier")

    {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends?tab=received")

    assert lv
           |> element("#received tbody tr:has(time[datetime='#{this_year()}-01-02'])")
           |> render() =~
             "Ohne Wertpapier"
  end

  test "counts no interest", %{conn: conn, scope: scope} do
    seed(scope)

    transaction_fixture(scope, Date.new!(this_year(), 1, 31),
      type: :interest,
      account_id: account_fixture(scope).id,
      amount: money(7)
    )

    {:ok, lv, _html} = live(conn, ~p"/depot/dividends")

    assert lv |> element("#received-so-far .stat-value") |> render() =~ "82\u00A0€"
  end

  test "says when no dividend is booked yet", %{conn: conn, scope: scope} do
    portfolio_fixture(scope)

    {:ok, lv, _html} = live(conn, ~p"/depot/dividends")

    assert has_element?(lv, "#dividends-empty h2", "Noch keine Dividenden")
    assert has_element?(lv, "#dividends-empty img[src^='/images/plush/coins']")
    refute has_element?(lv, "#year-figures")
  end

  describe "year" do
    defp holding(scope, security, count \\ 100) do
      portfolio = portfolio_fixture(scope)

      transaction_fixture(scope, Date.add(today(), -365),
        type: :buy,
        portfolio_id: portfolio.id,
        security_id: security.id,
        shares: shares(count),
        amount: money(count * 40)
      )

      price_fixture(security, today(), price(50), :yahoo)
      portfolio
    end

    test "is the default tab and shows an announced dividend with its shares and net", ctx do
      security = security_fixture(name: "All-World")
      holding(ctx.scope, security)
      pay_date = Date.add(today(), 10)

      divvy_diary_dividend_fixture(security, Date.add(today(), -1), pay_date, 0.5)

      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends?year=#{pay_date.year}")

      refute has_element?(lv, "#per-month")

      entry = lv |> element("#year-list li[data-pay-date='#{pay_date}']") |> render()

      assert entry =~ "All\u2011World"
      assert entry =~ "angekündigt"
      assert entry =~ "100\u00A0Stück × 0,50\u00A0€"
      # Inside the Sparer-Pauschbetrag, net is gross.
      assert entry =~ "50,00\u00A0€"

      assert lv |> element("h3#month-#{Calendar.strftime(pay_date, "%Y-%m")}") |> render() =~
               "50,00\u00A0€"
    end

    test "a share's breakdown credits its withholding before church tax", ctx do
      security = security_fixture(name: "Microsoft", isin: "US5949181045", type: :share)
      holding(ctx.scope, security)
      pay_date = Date.add(today(), 10)
      divvy_diary_dividend_fixture(security, Date.add(today(), -1), pay_date, 0.5)
      {:ok, _setting} = Settings.update_taxes(ctx.scope, %{allowance: 0, church_tax: 9})

      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends?year=#{pay_date.year}")

      entry = lv |> element("#year-list li[data-pay-date='#{pay_date}']") |> render()

      # 50 € gross: 7,50 € withheld and credited, (50 − 30) / 4,09 = 4,89 € Kapitalertragsteuer.
      assert entry =~ "Quellensteuer USA 15\u00A0%"
      assert entry =~ "Kapitalertragsteuer nach 7,50\u00A0€ angerechneter Quellensteuer"
      assert entry =~ "4,89\u00A0€"
      assert entry =~ "Kirchensteuer 9\u00A0%"
    end

    test "a received dividend's row keeps its transaction's id", ctx do
      security = security_fixture(name: "All-World")
      dividend = dividend_fixture(ctx.scope, security, Date.new!(this_year(), 1, 1), 10)
      portfolio_fixture(ctx.scope)

      # A single month received is never folded away.
      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends")

      assert has_element?(lv, "#dividend-#{dividend.id}")
    end

    test "a year beyond those there are shows the nearest, and data and heading agree", ctx do
      seed(ctx.scope)

      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends?year=#{this_year() + 5}")

      assert has_element?(lv, "#year-stepper h2", "#{this_year() + 1}")
      assert has_element?(lv, "#year-total", "Erwartet, netto")

      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends?year=1990")

      assert has_element?(lv, "#year-stepper h2", "#{this_year() - 1}")
      assert has_element?(lv, "#year-total", "Erhalten, netto")
    end

    test "another tab keeps the year", ctx do
      seed(ctx.scope)

      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends?year=#{this_year() - 1}")
      lv |> element("#dividend-tabs a", "Monate") |> render_click()
      assert_patch(lv, ~p"/depot/dividends?tab=months&year=#{this_year() - 1}")

      lv |> element("#dividend-tabs a", "Jahr") |> render_click()
      assert has_element?(lv, "#year-stepper h2", "#{this_year() - 1}")
    end

    test "a row opens how its net comes about", ctx do
      security =
        security_fixture(name: "All-World")
        |> Ecto.Changeset.change(type: :equity_fund)
        |> Repo.update!()

      holding(ctx.scope, security)
      pay_date = Date.add(today(), 10)
      divvy_diary_dividend_fixture(security, Date.add(today(), -1), pay_date, 0.5)

      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends?year=#{pay_date.year}")

      entry = lv |> element("#year-list li[data-pay-date='#{pay_date}']") |> render()

      # 50 € gross: 30 % Teilfreistellung, the rest inside the Sparer-Pauschbetrag.
      assert entry =~ "Teilfreistellung Aktienfonds 30\u00A0%"
      assert entry =~ "15,00\u00A0€"
      assert entry =~ "35,00\u00A0€"
      assert entry =~ "Sparer‑Pauschbetrag"
      refute entry =~ "Art fehlt"
    end

    test "forecasts from the last 12 months; without a type, estimates beyond the allowance",
         ctx do
      security = security_fixture(name: "All-World")
      holding(ctx.scope, security)
      paid = Date.add(today(), -360)
      forecast = Date.shift(paid, year: 1)

      dividend_fixture(ctx.scope, security, paid, 163, tax: 37, shares: 100)
      divvy_diary_dividend_fixture(security, Date.add(paid, -10), paid, 2)
      path = ~p"/depot/dividends?year=#{forecast.year}"

      {:ok, lv, _html} = live(ctx.conn, path)

      entry = lv |> element("#year-list li[data-status='forecast']") |> render()
      assert entry =~ "Prognose"
      assert entry =~ "~200,00\u00A0€"

      {:ok, _setting} = Settings.update_taxes(ctx.scope, %{allowance: 0, church_tax: 0})
      {:ok, lv, _html} = live(ctx.conn, path)

      # The ratio of the dividend received beyond the allowance: 163 of 200.
      entry = lv |> element("#year-list li[data-status='forecast']") |> render()
      assert entry =~ "~163,00\u00A0€"
      assert entry =~ "Art fehlt"
      assert entry =~ ~s(href="/depot/securities/#{security.id}/edit")
    end

    test "shows what is still to come and the next dividend", ctx do
      security = security_fixture(name: "All-World")
      holding(ctx.scope, security)
      pay_date = Date.add(today(), 10)
      divvy_diary_dividend_fixture(security, Date.add(today(), -1), pay_date, 1.25)

      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends?amount=gross")

      assert lv |> element("#next-dividend .stat-value") |> render() =~ "125,00\u00A0€"
      assert lv |> element("#next-dividend") |> render() =~ "All\u2011World"

      if pay_date.year == this_year() do
        assert lv |> element("#still-to-come .stat-value") |> render() =~ "125\u00A0€"
      end
    end

    test "shows the Sparer-Pauschbetrag left and what it saves", ctx do
      seed(ctx.scope)

      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends")

      # 100 € received use 100 € of the 1.000 €.
      assert lv |> element("#allowance-left .stat-value") |> render() =~ "900\u00A0€"
      assert has_element?(lv, "#allowance", "Sparer‑Pauschbetrag #{this_year()}")
      assert has_element?(lv, ~s(#allowance a[href="/settings/depot/taxes"]), "Ändern")
    end

    test "steps to next year with its expected total and taxes", ctx do
      seed(ctx.scope)

      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends")
      assert has_element?(lv, "#year-stepper a[aria-label='Nächstes Jahr']")

      lv |> element("#year-stepper a[aria-label='Nächstes Jahr']") |> render_click()
      assert_patch(lv, ~p"/depot/dividends?year=#{this_year() + 1}")

      assert has_element?(lv, "#year-stepper h2", "#{this_year() + 1}")
      assert has_element?(lv, "#year-total", "Erwartet, netto")
      assert has_element?(lv, "#year-taxes", "Steuern")
      refute has_element?(lv, "#year-stepper a[aria-label='Nächstes Jahr']")
    end

    test "in the running year, shows earlier months received on request", ctx do
      security = seed(ctx.scope)
      dividend_fixture(ctx.scope, security, Date.new!(this_year(), 2, 1), 10)

      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends")

      if today().month >= 3 do
        refute has_element?(lv, "#month-#{this_year()}-01")
        assert has_element?(lv, "#month-#{this_year()}-02")
        assert has_element?(lv, "#show-earlier", "Januar")

        lv |> element("#show-earlier") |> render_click()
        assert has_element?(lv, "#month-#{this_year()}-01")
      end
    end

    test "says when nothing is expected", ctx do
      seed(ctx.scope)

      {:ok, lv, _html} = live(ctx.conn, ~p"/depot/dividends")

      assert lv |> element("#next-dividend") |> render() =~ "keine erwartet"
    end
  end

  test "marks its tab, and the Depots in the sidebar and the dock", %{conn: conn, scope: scope} do
    portfolio_fixture(scope)
    {:ok, lv, _html} = live(conn, ~p"/depot/dividends")

    assert has_element?(lv, ~s(#depots-tabs a[href="/depot/dividends"][aria-current=page]))
    assert has_element?(lv, sidebar_link("/depot/holdings") <> "[aria-current=page]")
    assert has_element?(lv, ~s(nav.dock a[href="/depot/holdings"][aria-current=page]))
  end
end
