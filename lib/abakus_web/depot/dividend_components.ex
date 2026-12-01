defmodule AbakusWeb.Depot.DividendComponents do
  @moduledoc "How the screens show a dividend, see `Dividends.upcoming/5` and `Dividends.year/3`."
  use Phoenix.Component

  use AbakusWeb, :verified_routes

  import Setzkasten.Components.Feedback, only: [badge: 1]

  alias Abakus.Money

  attr :kind, :atom, required: true, values: [:announced, :forecast]
  attr :class, :any, default: nil

  @doc """
  Whether a dividend's date is fixed or estimated, as a status: the dot of an announced one in
  the colour of its bars, a forecast's neutral.
  """
  def kind_tag(assigns) do
    ~H"""
    <.badge tone={if @kind == :announced, do: :primary, else: :neutral} class={@class}>
      {kind_label(@kind)}
    </.badge>
    """
  end

  defp kind_label(:announced), do: "angekündigt"
  defp kind_label(:forecast), do: "Prognose"

  @doc """
  The `amount` (`:gross` or `:net`) of `dividend` in euros, with „~“ for a forecast; a dividend
  says so by its `kind` (`Dividends.upcoming/5`) or its `status` (`Dividends.year/3`).
  """
  def expected(dividend, amount, places) do
    euros = Money.euros(dividend[amount], decimals: places)
    if forecast?(dividend), do: "~" <> euros, else: euros
  end

  @doc "The total `amount` of `dividends` in euros, with „~“ as soon as a forecast counts."
  def expected_total(dividends, amount, places) do
    total = dividends |> Enum.sum_by(& &1[amount]) |> Money.euros(decimals: places)
    if Enum.any?(dividends, &forecast?/1), do: "~" <> total, else: total
  end

  defp forecast?(dividend), do: Map.get(dividend, :kind, Map.get(dividend, :status)) == :forecast

  attr :gross, :boolean, default: false, doc: "whether the amounts are before taxes"
  attr :taxed, :boolean, default: false, doc: "whether net amounts follow the tax rules"

  def forecast_note(assigns) do
    currencies = if assigns.gross, do: "Vor Steuern, Fremdwährungen", else: "Fremdwährungen"
    assigns = assign(assigns, currencies: currencies)

    ~H"""
    Angekündigt sind Termine von DivvyDiary. Die Prognose wiederholt die Zahlungen der letzten
    12 Monate im Jahresabstand, bei jüngeren Wertpapieren die letzte Zahlung in ihrem bisherigen
    Rhythmus, mal heutigem Bestand. {@currencies} zum letzten EZB‑Kurs.<span :if={@taxed}>
      Netto nach Kapitalertragsteuer, Soli und Kirchensteuer, mit Sparer‑Pauschbetrag,
      Teilfreistellung und Quellensteuer.
    </span>
    """
  end

  attr :security, :map, required: true, doc: "nil for a dividend booked without a security"
  attr :class, :any, default: nil

  def security_link(%{security: nil} = assigns) do
    ~H"""
    <span class={["font-medium text-base-content/70", @class]}>Ohne Wertpapier</span>
    """
  end

  def security_link(assigns) do
    ~H"""
    <.link
      navigate={~p"/depot/securities/#{@security}"}
      class={["font-medium hover:underline", @class]}
    >
      {security_name(@security)}
    </.link>
    """
  end

  @doc "The page of a dividend's security, nil for one booked without a security."
  def security_path(nil), do: nil
  def security_path(security), do: ~p"/depot/securities/#{security}"

  @doc "A dividend's security by name, „Ohne Wertpapier“ for one booked without."
  def security_title(nil), do: "Ohne Wertpapier"
  def security_title(security), do: security_name(security)

  @doc "Names such as „All-World“ never break at their hyphen."
  def security_name(security), do: String.replace(security.name, "-", "‑")
end
