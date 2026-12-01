defmodule AbakusWeb.Depot.DividendsLive do
  use AbakusWeb, :depot_live_view

  import AbakusWeb.Depot.DividendComponents

  alias Abakus.Depot.{DividendTax, Portfolios}
  alias Abakus.Depot.Securities.Security
  alias Abakus.{Format, LocalTime, Money}
  alias AbakusWeb.Depot.Format, as: DepotFormat

  # The first is the default and stays out of the URL.
  @tabs [
    {"year", :year, "Jahr"},
    {"months", :months, "Monate"},
    {"received", :received, "Erhalten"}
  ]
  @amounts [{"net", :net, "Netto"}, {"gross", :gross, "Brutto"}]

  # The chart series of the years shown, the oldest first: this year 1, the year before 2.
  @year_colours ~w(chart-8 chart-2 chart-1)
  @recent_years 2

  @impl true
  def render(assigns) do
    assigns = assign(assigns, tabs: @tabs, amounts: @amounts)

    ~H"""
    <Layouts.depot
      flash={@flash}
      current_scope={@current_scope}
      sidebar={@depot_sidebar}
      expiring_consents={@expiring_consents}
      areas={@areas}
      area={@area}
      account_groups={@account_groups}
      account_dialog={@account_dialog}
      current={{:depots, @portfolio_id}}
    >
      <.depots_header
        tab={:dividends}
        portfolio={@dividends.portfolio}
        portfolios={@dividends.portfolios}
        switch_path={&dividends_path(@tab, @amount, year_param(@year, @today), &1)}
      >
        <:subtitle :if={any?(assigns)}>{subtitle(@tab, @year, @today)}</:subtitle>
      </.depots_header>

      <.empty_state
        :if={!any?(assigns)}
        id="dividends-empty"
        layout={:page}
        plush="coins"
        icon="coins"
        title="Noch keine Dividenden"
      >
        Hier erscheinen erhaltene Dividenden und die bis Ende nächsten Jahres erwarteten.
      </.empty_state>

      <%= if any?(assigns) do %>
        <.tabs id="dividend-tabs" label="Ansicht" class="mt-6 mb-4">
          <:tab
            :for={{_param, tab, label} <- @tabs}
            patch={dividends_path(tab, @amount, year_param(@year, @today), @portfolio_id)}
            active={@tab == tab}
          >
            {label}
          </:tab>
        </.tabs>

        <div id="dividend-toolbar" class="mb-4 flex items-center justify-between gap-4">
          <.year_stepper
            :if={@tab == :year}
            year={@year}
            shown={@dividends.years_shown}
            path={&dividends_path(:year, @amount, year_param(&1, @today), @portfolio_id)}
          />
          <.segmented
            id="amount"
            label="Betrag"
            size={:sm}
            value={@amount}
            class="ms-auto"
            options={
              for {_param, amount, label} <- @amounts,
                  do:
                    {label, amount,
                     dividends_path(@tab, amount, year_param(@year, @today), @portfolio_id)}
            }
          />
        </div>

        <.year_view
          :if={@tab == :year}
          dividends={@dividends}
          amount={@amount}
          today={@today}
          show_earlier={@show_earlier}
        />
        <%= if @tab != :year and @dividends.received == [] do %>
          <.empty_state plush="coins" icon="coins">Noch keine Dividenden gebucht.</.empty_state>
        <% else %>
          <.per_month
            :if={@tab == :months}
            years={@dividends.years}
            amount={@amount}
            today={@today}
          />
          <.received :if={@tab == :received} received={@dividends.received} />
        <% end %>
      <% end %>
    </Layouts.depot>
    """
  end

  attr :year, :integer, required: true
  attr :shown, :any, required: true, doc: "the first and the last year there is"
  attr :path, :any, required: true, doc: "the path of a year"

  defp year_stepper(assigns) do
    {first, last} = assigns.shown
    assigns = assign(assigns, earlier: assigns.year > first, later: assigns.year < last)

    ~H"""
    <.stepper
      id="year-stepper"
      size={:sm}
      heading={2}
      label="Jahr"
      label_class="min-w-14 text-center"
      class="-ms-2"
    >
      <:prev label="Voriges Jahr" patch={@path.(@year - 1)} disabled={!@earlier} />
      {@year}
      <:next label="Nächstes Jahr" patch={@path.(@year + 1)} disabled={!@later} />
    </.stepper>
    """
  end

  attr :dividends, :map, required: true, doc: "see `Portfolios.dividends/4`"
  attr :amount, :atom, required: true
  attr :today, Date, required: true
  attr :show_earlier, :boolean, required: true

  defp year_view(assigns) do
    ~H"""
    <.year_figures
      year={@dividends.year}
      previous={@dividends.previous}
      next={@dividends.next}
      allowance={allowance(@dividends)}
      amount={@amount}
      today={@today}
    />

    <div class="mt-8 grid items-start gap-x-10 gap-y-8 xl:grid-cols-[3fr_2fr]">
      <div class="min-w-0">
        <.year_list
          year={@dividends.year}
          amount={@amount}
          today={@today}
          show_earlier={@show_earlier}
          church_tax={@dividends.taxes.church_tax}
        />
        <p class="mt-4 max-w-prose text-sm text-base-content/70"><.forecast_note taxed /></p>
      </div>
      <div class="flex min-w-0 flex-col gap-4 max-xl:order-first xl:sticky xl:top-6">
        <.chart_card
          id="dividend-year"
          title="Pro Monat"
          hook="DividendYearChart"
          summary={year_chart_label(@dividends.year, @amount)}
        >
          <:legend>
            <%!-- As <.legend>, which has no marker for a fill mixed lighter, dashed or hatched. --%>
            <ul class="flex flex-wrap gap-x-4 gap-y-1 text-xs">
              <li
                :for={{key, label} <- legend(@dividends.year, @amount)}
                class="flex items-center gap-1.5"
              >
                <span class={["app-dividend-key", "app-dividend-key-#{key}"]} aria-hidden="true"></span>
                {label}
              </li>
            </ul>
          </:legend>
        </.chart_card>
        <.allowance_card
          year={@dividends.year}
          allowance={allowance(@dividends)}
          church_tax={@dividends.taxes.church_tax}
        />
      </div>
    </div>
    """
  end

  attr :year, :map, required: true, doc: "see `Dividends.year/3`"
  attr :previous, :map, required: true
  attr :next, :map, default: nil
  attr :allowance, :integer, required: true
  attr :amount, :atom, required: true
  attr :today, Date, required: true

  defp year_figures(assigns) do
    %{year: year, today: today} = assigns
    expected = Enum.reject(year.rows, &(&1.status == :received))

    assigns =
      assign(assigns,
        current?: year.year == today.year,
        label: amount_label(assigns.amount),
        expected: expected,
        free: max(assigns.allowance - year.allowance.received - year.allowance.expected, 0)
      )

    ~H"""
    <div id="year-figures" class="setzkasten-stat-strip">
      <%= if @current? do %>
        <.stat id="received-so-far" label={"Erhalten, #{@label}"} size={:lg}>
          <.amount value={@year.received[@amount]} decimals={0} />
          <:note>
            <span class="whitespace-nowrap">
              <.change now={@year.received[@amount]} before={@previous.to_date[@amount]} />
              ggü. {@year.year - 1} bis {Format.date(@today, year: false)}
            </span>
          </:note>
        </.stat>
        <.stat id="still-to-come" label={"Kommt noch, #{@label}"} size={:lg}>
          {approx(@expected)}<.amount value={@year.expected[@amount]} decimals={0} />
          <:note>
            {payments(length(@expected))} bis 31. Dez<.meta_sep />Jahr {approx(@expected)}<.amount
              value={@year.all[@amount]}
              decimals={0}
            />
          </:note>
        </.stat>
      <% else %>
        <.stat
          id="year-total"
          label={"#{if @year.year < @today.year, do: "Erhalten", else: "Erwartet"}, #{@label}"}
          size={:lg}
        >
          {approx(@year.rows)}<.amount value={@year.all[@amount]} decimals={0} />
          <:note>
            Ø {approx(@year.rows)}<.amount value={div(@year.all[@amount], 12)} decimals={0} />
            pro Monat
          </:note>
        </.stat>
        <.stat id="year-change" label={"ggü. #{@year.year - 1}"} size={:lg}>
          <.change now={@year.all[@amount]} before={@previous.all[@amount]} />
          <:note>
            <span :if={@previous.all[@amount] > 0}>
              {@year.year - 1}: <.amount value={@previous.all[@amount]} decimals={0} />
            </span>
            <span :if={@previous.all[@amount] == 0}>kein Vorjahr</span>
          </:note>
        </.stat>
      <% end %>
      <.stat id="allowance-left" label="Sparer‑Pauschbetrag">
        {if @year.allowance.forecast_uses, do: "~"}<.amount value={@free} decimals={0} /> frei
        <:meter>
          <.bar
            label="Sparer‑Pauschbetrag genutzt"
            value={@allowance - @free}
            max={max(@allowance, 1)}
            tone={:neutral}
            hide_label
          />
        </:meter>
        <:note>
          <span :if={@year.allowance.exhausts}>{exhausted(@year.allowance.exhausts, false)}</span>
          <span :if={!@year.allowance.exhausts}>von <.amount value={@allowance} decimals={0} /></span>
          <.meta_sep /><a href="#allowance" class="link link-hover text-primary">
            {if @year.allowance.forecasts, do: "~"}<.amount
              value={@year.allowance.saves}
              decimals={0}
            /> gespart
          </a>
        </:note>
      </.stat>
      <%= if @current? do %>
        <.stat id="next-dividend" label="Nächste Dividende">
          {if @next, do: expected(@next, @amount, 2), else: "–"}
          <:note>
            <span :if={@next} class="line-clamp-2">
              {Format.date(@next.pay_date, year: false)}<.meta_sep />{security_title(@next.security)}
            </span>
            <span :if={!@next}>keine erwartet</span>
          </:note>
        </.stat>
      <% else %>
        <.stat id="year-taxes" label="Steuern">
          {approx(@year.rows)}<.amount value={@year.taxes.all} decimals={0} />
          <:note>
            Quellensteuer
            <.amount value={@year.taxes.withholding} decimals={0} /><.meta_sep />Abgeltungsteuer {approx(
              @year.rows
            )}<.amount value={@year.taxes.abgeltung} decimals={0} />
          </:note>
        </.stat>
      <% end %>
    </div>
    """
  end

  attr :now, :integer, required: true
  attr :before, :integer, required: true

  defp change(%{before: 0} = assigns), do: ~H"–"

  defp change(assigns) do
    ~H"""
    <span class={if @now >= @before, do: "text-success-ink", else: "text-error-ink"}>
      {Format.signed_percent(Format.percent_of(@now - @before, @before), 1)}
    </span>
    """
  end

  attr :year, :map, required: true, doc: "see `Dividends.year/3`"
  attr :amount, :atom, required: true
  attr :today, Date, required: true
  attr :show_earlier, :boolean, required: true
  attr :church_tax, :integer, required: true

  # In the running year, the months received in full before the last of them wait behind a row.
  defp year_list(assigns) do
    # Each row with its index in the year, for its id.
    groups =
      assigns.year.rows
      |> Enum.with_index()
      |> Enum.chunk_by(fn {row, _i} -> row.pay_date.month end)

    earlier =
      if assigns.year.year == assigns.today.year and not assigns.show_earlier,
        do: groups |> Enum.take_while(&all_received?/1) |> Enum.drop(-1),
        else: []

    assigns =
      assign(assigns,
        groups: Enum.drop(groups, length(earlier)),
        earlier: earlier |> List.flatten() |> Enum.map(&elem(&1, 0)),
        earlier_months: Enum.map(earlier, fn [{row, _i} | _] -> row.pay_date end)
      )

    ~H"""
    <section id="year-list" aria-label="Dividenden des Jahres">
      <.empty_state :if={@year.rows == []} plush="coins" icon="coins">
        In diesem Jahr ist keine Dividende erhalten oder zu erwarten.
      </.empty_state>
      <.button
        :if={@earlier != []}
        id="show-earlier"
        variant={:ghost}
        class="mb-2 w-full justify-between"
        phx-click="show_earlier"
      >
        <span>
          {months_span(@earlier_months)}
          <span class="font-normal text-base-content/70">{payments(length(@earlier))}</span>
        </span>
        <span class="flex items-center gap-2 tabular-nums">
          <.amount value={Enum.sum_by(@earlier, & &1[@amount])} /><.icon name="chevron-down" />
        </span>
      </.button>
      <.list :if={@groups != []}>
        <%= for [{%{pay_date: first}, _index} | _] = dividends <- @groups do %>
          <.list_heading>
            <h3
              id={"month-#{Calendar.strftime(first, "%Y-%m")}"}
              class="flex flex-wrap items-baseline justify-between gap-x-3"
            >
              <span>
                {Format.month_year(first)}
                <span class="font-normal text-base-content/70">{payments(length(dividends))}</span>
              </span>
              <span class="tabular-nums">
                {expected_total(Enum.map(dividends, &elem(&1, 0)), @amount, 2)}
              </span>
            </h3>
          </.list_heading>
          <.list_row
            :for={{dividend, index} <- dividends}
            id={row_id(dividend, index)}
            title={security_title(dividend.security)}
            trailing_on_phone={:title}
            data-pay-date={Date.to_iso8601(dividend.pay_date)}
            data-status={dividend.status}
          >
            <:meta>
              <.kind_tag :if={dividend.status != :received} kind={dividend.status} /><span
                :if={estimated?(dividend)}
                class="me-1.5 whitespace-nowrap text-warning-ink"
                title="Ohne Wertpapierart geschätzt aus erhaltenen Dividenden"
              >Art fehlt</span><span class="whitespace-nowrap">Zahltag {day(dividend.pay_date)}</span><span
                :if={dividend.ex_date}
                class="whitespace-nowrap"
              ><.meta_sep />Ex‑Tag {day(dividend.ex_date)}</span><span
                :if={dividend.per_share}
                class="whitespace-nowrap"
              ><.meta_sep />{DepotFormat.shares(dividend.shares)}&nbsp;Stück × {per_share(dividend)}</span><span
                :if={dividend.tax.exhausts}
                class="whitespace-nowrap"
              ><.meta_sep />Sparer‑Pauschbetrag {if dividend.status == :received,
                do: "aufgebraucht",
                else: "voraussichtlich aufgebraucht"}</span>
            </:meta>
            <:trailing>
              <span class="tabular-nums whitespace-nowrap">{expected(dividend, @amount, 2)}</span>
            </:trailing>
            <:details><.breakdown dividend={dividend} church_tax={@church_tax} /></:details>
          </.list_row>
        <% end %>
      </.list>
    </section>
    """
  end

  attr :dividend, :map, required: true, doc: "a row of `Dividends.year/3`"
  attr :church_tax, :integer, required: true

  # How a dividend's net comes about: a received one as booked, an expected one by the rules.
  defp breakdown(%{dividend: %{status: :received}} = assigns) do
    ~H"""
    <.description_list>
      <:item label="Brutto"><.amount value={@dividend.gross} /></:item>
      <:item label="Steuern laut Abrechnung"><.amount value={-@dividend.taxes} /></:item>
      <:item :if={@dividend.fees != 0} label="Gebühren"><.amount value={-@dividend.fees} /></:item>
      <:item label="Netto" total><.amount value={@dividend.net} /></:item>
    </.description_list>
    <p class="mt-2 text-xs text-base-content/70">
      Erhalten. Davon zählen <.amount value={@dividend.tax.allowance} /> zum Sparer‑Pauschbetrag.
      <.security_link
        :if={@dividend.security}
        security={@dividend.security}
        class="ms-1 text-primary"
      />
    </p>
    """
  end

  defp breakdown(assigns) do
    %{dividend: %{tax: tax} = dividend} = assigns
    country = dividend.security && DividendTax.country(dividend.security.isin)

    assigns =
      assign(assigns,
        tax: tax,
        withholding_label: withholding_label(country),
        exemption_label: exemption_label(dividend.security),
        hint: breakdown_hint(dividend)
      )

    ~H"""
    <.description_list>
      <:item label="Brutto"><.amount value={@dividend.gross} /></:item>
      <:item :if={@tax.withholding > 0} label={@withholding_label}>
        <.amount value={-@tax.withholding} />
      </:item>
      <:item :if={@tax.exempt > 0} label={@exemption_label}>
        <.amount value={@tax.exempt} /> steuerfrei
      </:item>
      <:item :if={@tax.allowance > 0} label="Sparer‑Pauschbetrag">
        <.amount value={@tax.allowance} /> steuerfrei
      </:item>
      <:item :if={@tax.estimated and @tax.abgeltung > 0} label="Steuern geschätzt">
        <.amount value={-@tax.abgeltung} />
      </:item>
      <:item :if={!@tax.estimated and @tax.kapest + @tax.credited > 0} label={kapest_label(@tax)}>
        <.amount value={-@tax.kapest} />
      </:item>
      <:item :if={@tax.soli > 0} label="Solidaritätszuschlag"><.amount value={-@tax.soli} /></:item>
      <:item :if={@tax.church > 0} label={"Kirchensteuer #{@church_tax} %"}>
        <.amount value={-@tax.church} />
      </:item>
      <:item label="Netto" total>{expected(@dividend, :net, 2)}</:item>
    </.description_list>
    <p class="mt-2 text-xs text-base-content/70">
      {@hint}
      <.link
        :if={@tax.estimated and @dividend.security}
        navigate={~p"/depot/securities/#{@dividend.security}/edit"}
        class="link text-primary"
      >Art setzen</.link>
      <.security_link
        :if={@dividend.security}
        security={@dividend.security}
        class="ms-1 text-primary"
      />
    </p>
    """
  end

  defp breakdown_hint(%{tax: %{estimated: true}}),
    do: "Ohne Wertpapierart geschätzt aus erhaltenen Dividenden."

  defp breakdown_hint(%{tax: %{withholding: withholding, taxable: 0}}) when withholding > 0,
    do:
      "Im Sparer‑Pauschbetrag wird die Quellensteuer noch nicht angerechnet; bis 15 % davon " <>
        "wartet im Quellensteuertopf auf spätere Abgeltungsteuer."

  defp breakdown_hint(_dividend), do: nil

  defp all_received?(group), do: Enum.all?(group, fn {row, _index} -> row.status == :received end)

  defp kapest_label(%{credited: 0}), do: "Kapitalertragsteuer"

  defp kapest_label(%{credited: credited}),
    do: "Kapitalertragsteuer nach #{Money.euros(credited)} angerechneter Quellensteuer"

  # Ids that stay with their dividend when the list changes, as an opened row's state does.
  defp row_id(%{status: :received, id: id}, _index) when id != nil, do: "dividend-#{id}"

  defp row_id(dividend, index) do
    security = if dividend.security, do: dividend.security.id, else: "none"
    "dividend-#{dividend.status}-#{security}-#{Date.to_iso8601(dividend.pay_date)}-#{index}"
  end

  defp estimated?(dividend), do: dividend.status != :received and dividend.tax.estimated

  @countries %{
    "AT" => "Österreich",
    "BE" => "Belgien",
    "CA" => "Kanada",
    "CH" => "Schweiz",
    "DK" => "Dänemark",
    "ES" => "Spanien",
    "FI" => "Finnland",
    "FR" => "Frankreich",
    "IE" => "Irland",
    "IT" => "Italien",
    "JP" => "Japan",
    "LU" => "Luxemburg",
    "NL" => "Niederlande",
    "NO" => "Norwegen",
    "SE" => "Schweden",
    "US" => "USA"
  }

  defp withholding_label(country) do
    case DividendTax.withholding(country) do
      {withheld, _creditable} ->
        "Quellensteuer #{Map.get(@countries, country, country)} " <>
          Format.percent(
            Decimal.mult(withheld, 100),
            if(Decimal.integer?(Decimal.mult(withheld, 100)), do: 0, else: 1)
          )

      nil ->
        "Quellensteuer"
    end
  end

  defp exemption_label(%{type: type}) when type not in [nil, :share, :other_fund],
    do:
      "Teilfreistellung #{DepotFormat.security_type(type)} #{Security.partial_exemption(type)}\u00A0%"

  defp exemption_label(_security), do: "Teilfreistellung"

  attr :year, :map, required: true, doc: "see `Dividends.year/3`"
  attr :allowance, :integer, required: true
  attr :church_tax, :integer, required: true

  defp allowance_card(assigns) do
    allowance = assigns.year.allowance
    expected = Enum.reject(assigns.year.rows, &(&1.status == :received))

    assigns =
      assign(assigns,
        used: allowance.received + allowance.expected,
        free: max(assigns.allowance - allowance.received - allowance.expected, 0),
        guess: approx(expected),
        expected: expected
      )

    ~H"""
    <.card id="allowance" title={"Sparer‑Pauschbetrag #{@year.year}"} level={3}>
      <:actions>
        <.link navigate={~p"/settings/depot/taxes"} class="link link-hover text-sm text-primary">Ändern</.link>
      </:actions>
      <p class="text-2xl font-bold tabular-nums">
        {if @year.allowance.forecast_uses, do: "~"}<.amount value={@free} decimals={0} /> frei
      </p>
      <p class="text-sm text-base-content/70">
        von
        <.amount value={@allowance} decimals={0} /><span :if={@year.allowance.exhausts}><.meta_sep />{exhausted(
          @year.allowance.exhausts,
          true
        )} mit {security_title(@year.allowance.exhausts.security)}</span>
      </p>
      <.bar
        label="Sparer‑Pauschbetrag genutzt"
        value={@used}
        max={max(@allowance, 1)}
        tone={:neutral}
        hide_label
        class="my-3"
      />
      <.description_list>
        <:item :if={@year.allowance.received > 0} label="genutzt durch erhaltene Dividenden">
          <.amount value={@year.allowance.received} />
        </:item>
        <:item :if={@year.allowance.expected > 0} label="genutzt durch erwartete">
          {if @year.allowance.forecast_uses, do: "~"}<.amount value={@year.allowance.expected} />
        </:item>
        <:item label="Steuern gespart">
          {if @year.allowance.forecasts, do: "~"}<.amount value={@year.allowance.saves} />
        </:item>
      </.description_list>
      <h4 class="mt-4 mb-1 text-xs font-semibold uppercase tracking-wide text-base-content/70">
        Steuern {@year.year}
      </h4>
      <.description_list>
        <:item label="Quellensteuer">{@guess}<.amount value={@year.taxes.withholding} /></:item>
        <:item label={abgeltung_label(@church_tax)}>
          {@guess}<.amount value={@year.taxes.abgeltung} />
        </:item>
        <:item label="Steuern gesamt" total>{@guess}<.amount value={@year.taxes.all} /></:item>
      </.description_list>
      <p class="mt-3 text-sm text-base-content/70">
        Quellensteuer fällt auch innerhalb des Sparer‑Pauschbetrags an; bis 15&nbsp;% davon wartet im
        Quellensteuertopf und mindert später im Jahr die Abgeltungsteuer. Zinsen, Veräußerungsgewinne
        und Vorabpauschale zählen hier nicht mit.
      </p>
    </.card>
    """
  end

  defp abgeltung_label(0), do: "Abgeltungsteuer und Soli"
  defp abgeltung_label(_church_tax), do: "Abgeltungsteuer, Soli und Kirchensteuer"

  defp allowance(%{year: year, taxes: taxes}),
    do: DividendTax.allowance_in(taxes.allowance, year.year)

  # "~" as soon as a forecast counts, of those `rows` that pass `filter`.
  defp approx(rows, filter \\ fn _row -> true end),
    do: if(Enum.any?(rows, &(&1.status == :forecast and filter.(&1))), do: "~", else: "")

  defp exhausted(%{status: :received, pay_date: date}, long),
    do: "aufgebraucht am #{exhausted_date(date, long)}"

  defp exhausted(%{pay_date: date}, long),
    do: "voraussichtlich ab #{exhausted_date(date, long)} aufgebraucht"

  defp exhausted_date(date, true), do: Format.day_month(date)
  defp exhausted_date(date, false), do: Format.date(date, year: false)

  defp day(date), do: Format.date(date, year: false)

  defp payments(1), do: "1 Zahlung"
  defp payments(count), do: "#{count} Zahlungen"

  defp months_span([first]), do: Format.month_name(first)

  defp months_span([first | _] = months),
    do: "#{Format.month_name(first)} bis #{Format.month_name(List.last(months))}"

  defp legend(year, amount) do
    statuses =
      for {status, label} <- [
            received: "erhalten",
            announced: "angekündigt",
            forecast: "Prognose"
          ],
          Enum.any?(year.rows, &(&1.status == status)),
          do: {status, label}

    taxes =
      if amount == :net,
        do: [withholding: "Quellensteuer", abgeltung: "Abgeltungsteuer"],
        else: []

    statuses ++ taxes
  end

  defp year_chart_label(year, amount) do
    "Dividenden #{year.year} pro Monat, #{amount_label(amount)}: " <>
      Enum.map_join(Enum.with_index(year.months, 1), ", ", fn {month, number} ->
        cents = month.received[amount] + month.announced[amount] + month.forecast[amount]
        "#{Format.month_name(number)} #{Money.euros(cents, decimals: 0)}"
      end)
  end

  attr :years, :list, required: true, doc: "see `Dividends.by_year/2`"
  attr :amount, :atom, required: true
  attr :today, Date, required: true

  defp per_month(assigns) do
    colours = assigns.years |> chart_years() |> year_colours()

    assigns =
      assign(assigns,
        months: Enum.with_index(Enum.map(1..12, &Format.month_abbr/1)),
        colours: colours,
        colour: Map.new(colours)
      )

    ~H"""
    <div id="per-month" class="flex flex-col gap-8">
      <.chart_card
        id="dividend"
        title={join_meta(["Dividenden pro Monat", amount_label(@amount)])}
        hook="DividendChart"
        height={:lg}
        summary={"Dividenden pro Monat für #{chart_label(@colours)}"}
      >
        <:legend>
          <.legend items={
            for {year, colour} <- @colours, do: %{label: to_string(year), color: series(colour)}
          } />
        </:legend>
      </.chart_card>

      <section aria-labelledby="years-title">
        <.section_heading id="years-title">Jahre</.section_heading>
        <.table id="years" rows={@years} row_id={&"year-#{&1.year}"} size={:sm}>
          <:col :let={year} label="Jahr">
            <span class="inline-flex items-center gap-2 font-medium tabular-nums">
              <span class={["size-2.5 rounded-full", swatch(@colour[year.year])]} aria-hidden="true"></span>
              {year.year}
            </span>
            <.cell_sub :if={year.year == @today.year}>
              {so_far(@today)}<span :if={open?(year, @amount, @today)}><.meta_sep />noch offen</span>
            </.cell_sub>
          </:col>
          <:col
            :let={year}
            :for={{month, index} <- @months}
            label={month}
            align={:end}
            show_from={:"2xl"}
          >
            <% amount = month_cell(year, index, @amount, @today) %>
            <span :if={is_nil(amount)} class="sr-only">noch offen</span>
            <span :if={amount == 0} class="text-base-content/70">–</span>
            <.amount :if={amount not in [nil, 0]} value={amount} decimals={0} />
          </:col>
          <:col :let={year} label="Gesamt" align={:end}>
            <.amount value={year[@amount]} decimals={0} class="font-semibold" />
          </:col>
        </.table>
      </section>
    </div>
    """
  end

  attr :received, :list, required: true, doc: "see `Dividends.received/2`"

  defp received(assigns) do
    groups =
      assigns.received
      |> Enum.chunk_by(& &1.date.year)
      |> Enum.with_index()
      |> Enum.map(fn {[%{date: %{year: year}} | _] = rows, index} ->
        older = index >= @recent_years

        %{
          id: Integer.to_string(year),
          label: year_label(%{year: year, rows: rows}),
          rows: Enum.map(rows, &Map.put(&1, :older, older))
        }
      end)

    assigns = assign(assigns, groups: groups, recent: @recent_years)

    ~H"""
    <section id="received" aria-label="Erhaltene Dividenden">
      <.table id="received-years" groups={@groups} row_attrs={&%{hidden: &1.older}}>
        <:col :let={entry} label="Zahltag" show_from={:sm}>
          <.pay_date date={entry.date} />
        </:col>
        <:col :let={entry} label="Wertpapier">
          <.security_link security={entry.security} />
          <.cell_sub hide_from={:lg} class="tabular-nums">
            <span class="sm:hidden"><.pay_date date={entry.date} /><.meta_sep /></span><span class="whitespace-nowrap">{shares(
              entry.shares
            )}</span><.meta_sep /><span class="whitespace-nowrap">Steuern {Money.euros(entry.taxes)}</span><span
              :if={entry.fees != 0}
              class="whitespace-nowrap"
            ><.meta_sep />Gebühren {Money.euros(entry.fees)}</span>
          </.cell_sub>
          <.cell_sub show_from={:lg} hide_from={:xl} class="tabular-nums">
            {shares(entry.shares)}
          </.cell_sub>
        </:col>
        <:col :let={entry} label="Stück" align={:end} show_from={:xl}>
          {share_count(entry.shares)}
        </:col>
        <:col :let={entry} label="Brutto" align={:end} show_from={:sm}>
          <.amount value={entry.gross} />
        </:col>
        <:col :let={entry} label="Steuern" align={:end} show_from={:lg}>
          <span class={muted(entry.taxes)}>{deduction(entry.taxes)}</span>
        </:col>
        <:col :let={entry} label="Gebühren" align={:end} show_from={:lg}>
          <span class={muted(entry.fees)}>{deduction(entry.fees)}</span>
        </:col>
        <:col :let={entry} label="Netto" align={:end}>
          <.amount value={entry.net} class="font-semibold" />
          <.cell_sub hide_from={:sm}>brutto <.amount value={entry.gross} /></.cell_sub>
        </:col>
      </.table>
      <.button
        :if={length(@groups) > @recent}
        id="received-all"
        variant={:ghost}
        class="mt-2 w-full"
        phx-click={JS.remove_attribute("hidden", to: "#received-years tr[hidden]") |> JS.hide()}
      >
        Zahlungen älterer Jahre anzeigen<.icon name="chevron-down" />
      </.button>
    </section>
    """
  end

  attr :year, :integer, required: true
  attr :rows, :list, required: true

  defp year_label(assigns) do
    ~H"""
    <span class="flex flex-wrap items-baseline justify-between gap-x-4">
      <span class="tabular-nums">{@year}</span>
      <span class="font-normal tabular-nums">
        brutto <.amount value={sum(@rows, :gross)} /><.meta_sep />netto
        <.amount value={sum(@rows, :net)} class="font-semibold" />
      </span>
    </span>
    """
  end

  defp paid_months(%{year: year, months: months}, amount, %Date{year: year} = today),
    do: if(Enum.at(months, today.month - 1)[amount] > 0, do: today.month, else: today.month - 1)

  defp paid_months(_year, _amount, _today), do: 12

  defp open?(year, amount, today), do: paid_months(year, amount, today) < 12

  defp month_cell(year, index, amount, today) do
    if index < paid_months(year, amount, today), do: Enum.at(year.months, index)[amount]
  end

  defp so_far(today), do: "bis #{today.day}. #{Format.month_abbr(today)}"

  attr :date, Date, required: true

  defp pay_date(assigns) do
    ~H"""
    <time datetime={Date.to_iso8601(@date)}>{Format.date(@date, year: false)}</time>
    """
  end

  defp sum(rows, key), do: Enum.sum_by(rows, &Map.fetch!(&1, key))

  @swatches %{
    "chart-1" => "border border-chart-1 bg-chart-1-fill",
    "chart-2" => "border border-chart-2 bg-chart-2-fill",
    "chart-8" => "border border-chart-8 bg-chart-8-fill"
  }

  defp series("chart-" <> n), do: String.to_integer(n)

  defp swatch(nil), do: "invisible"
  defp swatch(colour), do: Map.fetch!(@swatches, colour)

  defp deduction(0), do: "–"
  defp deduction(cents), do: Money.euros(cents)

  defp any?(%{dividends: dividends}),
    do: dividends.received != [] or Enum.any?(dividends.year.rows) or dividends.next != nil

  defp subtitle(:year, year, %Date{year: this_year}) when year < this_year,
    do: subtitle(:received, year, nil)

  defp subtitle(:year, _year, _today), do: "Termine von DivvyDiary, Prognose aus 12 Monaten"
  defp subtitle(_tab, _year, _today), do: "Gebucht, zum EZB‑Kurs des Zahltags"

  defp per_share(dividend),
    do: DepotFormat.price(dividend.per_share, dividend.currency)

  defp amount_label(:net), do: "netto"
  defp amount_label(:gross), do: "brutto"

  defp shares(0), do: "–"
  defp shares(shares), do: "#{DepotFormat.shares(shares)} Stück"

  defp share_count(0), do: "–"
  defp share_count(shares), do: DepotFormat.shares(shares)

  defp chart_years(years), do: years |> Enum.take(length(@year_colours)) |> Enum.reverse()

  defp year_colours(years),
    do: Enum.zip(Enum.map(years, & &1.year), Enum.take(@year_colours, -length(years)))

  defp chart_label(colours), do: Enum.map_join(colours, ", ", &elem(&1, 0))

  defp dividends_path(tab, amount, year, portfolio_id) do
    query =
      Enum.reject(
        [
          tab: param(@tabs, tab),
          amount: param(@amounts, amount),
          year: year,
          portfolio: portfolio_id
        ],
        fn {_key, value} -> value in [nil, false] end
      )

    ~p"/depot/dividends?#{query}"
  end

  # The year shown, in the URL only when it is not today's.
  defp year_param(year, %Date{year: year}), do: nil
  defp year_param(year, _today), do: year

  defp param([{_param, value, _label} | _rest], value), do: nil

  defp param(choices, value),
    do: Enum.find_value(choices, fn {param, v, _label} -> v == value && param end)

  defp parse(choices, param) do
    [{_param, default, _label} | _rest] = choices
    Enum.find_value(choices, default, fn {p, value, _label} -> p == param && value end)
  end

  defp parse_year(param, today) do
    case Integer.parse(param || "") do
      {year, ""} when year in 1900..2999 -> year
      _other -> today.year
    end
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Dividenden", show_earlier: false)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    today = LocalTime.today()

    socket
    |> assign(
      tab: parse(@tabs, params["tab"]),
      amount: parse(@amounts, params["amount"]),
      today: today
    )
    |> show_or_load_dividends(parse_id(params["portfolio"]), parse_year(params["year"], today))
    |> then(&{:noreply, &1})
  end

  @impl true
  def handle_event("show_earlier", _params, socket),
    do: {:noreply, assign(socket, show_earlier: true)}

  @impl true
  def handle_info(:market_data_updated, socket), do: {:noreply, load_dividends(socket)}

  defp show_or_load_dividends(
         %{assigns: %{requested_id: id, year: year, dividends: _}} = socket,
         id,
         year
       ),
       do: push_chart(socket)

  defp show_or_load_dividends(socket, portfolio_id, year) do
    socket
    |> assign(
      requested_id: portfolio_id,
      portfolio_id: portfolio_id,
      year: year,
      show_earlier: false
    )
    |> load_dividends()
  end

  defp load_dividends(socket) do
    %{current_scope: scope, portfolio_id: portfolio_id, year: year, today: today} = socket.assigns
    dividends = Portfolios.dividends(scope, portfolio_id, today, year)

    socket
    |> assign(
      dividends: dividends,
      year: dividends.year.year,
      portfolio_id: dividends.portfolio && dividends.portfolio.id
    )
    |> push_chart()
  end

  defp push_chart(%{assigns: %{tab: :months} = assigns} = socket) do
    years = chart_years(assigns.dividends.years)

    if connected?(socket) do
      push_event(socket, "dividend-chart", %{
        years:
          for {year, {_year, colour}} <- Enum.zip(years, year_colours(years)) do
            %{
              year: year.year,
              colour: colour,
              amounts: Enum.map(year.months, & &1[assigns.amount])
            }
          end
      })
    else
      socket
    end
  end

  defp push_chart(%{assigns: %{tab: :year} = assigns} = socket) do
    %{dividends: %{year: year}, amount: amount, today: today} = assigns

    if connected?(socket) do
      push_event(socket, "dividend-year-chart", %{
        taxes: amount == :net,
        months:
          for {month, number} <- Enum.with_index(year.months, 1) do
            %{
              title: Format.month_year(Date.new!(year.year, number, 1)),
              received: month.received[amount],
              announced: month.announced[amount],
              forecast: month.forecast[amount],
              withholding: month.withholding,
              abgeltung: month.abgeltung
            }
          end,
        lines: chart_lines(year, today)
      })
    else
      socket
    end
  end

  defp push_chart(socket), do: socket

  defp chart_lines(year, today) do
    exhausts =
      for %{pay_date: date} <- List.wrap(year.allowance.exhausts),
          do: line(date, "Pauschbetrag aufgebraucht", "var(--color-success-ink)", true)

    now =
      if year.year == today.year,
        do: [line(today, "heute", "var(--color-primary)", false)],
        else: []

    Enum.sort_by(exhausts ++ now, & &1.at)
  end

  defp line(date, label, color, dashed) do
    %{
      month: date.month - 1,
      fraction: date.day / Date.days_in_month(date),
      at: Date.to_iso8601(date),
      label: label,
      color: color,
      dashed: dashed
    }
  end
end
