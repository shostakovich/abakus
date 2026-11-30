defmodule AbakusWeb.Depot.TaxSettingsLiveTest do
  use AbakusWeb.ConnCase

  import Phoenix.LiveViewTest
  import Abakus.Depot.PortfoliosFixtures

  alias Abakus.Depot.Settings

  setup :register_and_log_in_user

  setup %{scope: scope} do
    portfolio_fixture(scope)
    :ok
  end

  test "is a section of the settings once the user has the Depot", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/settings/depot/taxes")

    assert has_element?(lv, "#settings-taxes-sidebar[aria-current=page]", "Steuern")
    assert has_element?(lv, ~s(#taxes-form input[name="taxes[allowance]"][value="1.000,00"]))
  end

  test "is not there without the Depot" do
    %{conn: conn} = register_and_log_in_user(%{conn: build_conn()})

    assert_error_sent 404, fn -> get(conn, ~p"/settings/depot/taxes") end
  end

  test "sets the Sparer-Pauschbetrag in euros and the church tax", %{conn: conn, scope: scope} do
    {:ok, lv, _html} = live(conn, ~p"/settings/depot/taxes")

    lv
    |> form("#taxes-form", taxes: %{allowance: "2.000", church_tax: "9"})
    |> render_submit()

    assert_push_event(lv, "setzkasten:saved", %{id: "taxes-save"})
    assert Settings.taxes(scope) == %{allowance: 200_000, church_tax: 9}
  end

  test "refuses an amount that is none", %{conn: conn, scope: scope} do
    {:ok, lv, _html} = live(conn, ~p"/settings/depot/taxes")

    html =
      lv |> form("#taxes-form", taxes: %{allowance: "viel", church_tax: "0"}) |> render_submit()

    assert html =~ "Bitte einen Betrag von 0 bis 10.000 €"
    assert Settings.taxes(scope) == %{allowance: 100_000, church_tax: 0}
  end
end
