defmodule AbakusWeb.Depot.TaxSettingsLive do
  @moduledoc """
  „Steuern“ in the settings, for users with a portfolio: the Sparer-Pauschbetrag and the church tax the dividends'
  net follows (ADR 0032).
  """
  use AbakusWeb, :depot_live_view

  alias Abakus.Depot.Settings
  alias Abakus.Depot.Settings.Setting
  alias Abakus.Money
  alias AbakusWeb.{Areas, NotFoundError}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.settings
      current={:taxes}
      flash={@flash}
      current_scope={@current_scope}
      areas={@areas}
      area={@area}
      groups={@settings_groups}
    >
      <.header>Steuern</.header>
      <section id="taxes">
        <p class="mb-4 max-w-prose text-sm text-base-content/70">
          Für das Netto der erwarteten Dividenden. Erhaltene behalten die Steuern ihrer Abrechnung.
        </p>
        <.form for={@form} id="taxes-form" phx-change="validate" phx-submit="save">
          <.input
            field={@allowance_field}
            label="Sparer‑Pauschbetrag pro Jahr"
            suffix="€"
            numeric
            class="max-w-40"
            help="1.000 €, gemeinsam veranlagt 2.000 €. Was Zinsen anderswo per Freistellungsauftrag nutzen, zieh ab."
          />
          <.input
            field={@form[:church_tax]}
            type="radio_group"
            label="Kirchensteuer"
            options={for rate <- Setting.church_taxes(), do: church_tax_option(rate)}
          />
          <.action_bar class="mt-4">
            <.button
              id="taxes-save"
              type="submit"
              variant={:primary}
              saved
              phx-disable-with="Speichert …"
            >
              Speichern
            </.button>
          </.action_bar>
        </.form>
      </section>
    </Layouts.settings>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    Areas.allowed?(scope, :depot) || raise NotFoundError
    setting = Settings.get_settings(scope)

    {:ok,
     socket
     |> assign(page_title: "Steuern", setting: setting)
     |> assign_form(Settings.change_taxes(setting), Money.amount(setting.allowance))}
  end

  @impl true
  def handle_event("validate", %{"taxes" => params}, socket) do
    changeset =
      socket.assigns.setting
      |> Settings.change_taxes(cents(params))
      |> Map.put(:action, :validate)

    {:noreply, assign_form(socket, changeset, params["allowance"])}
  end

  def handle_event("save", %{"taxes" => params}, socket) do
    case Settings.update_taxes(socket.assigns.current_scope, cents(params)) do
      {:ok, setting} ->
        {:noreply,
         socket
         |> assign(setting: setting)
         |> push_saved("taxes-save")
         |> assign_form(Settings.change_taxes(setting), Money.amount(setting.allowance))}

      {:error, changeset} ->
        {:noreply, assign_form(socket, Map.put(changeset, :action, :update), params["allowance"])}
    end
  end

  defp church_tax_option(0), do: %{label: "keine", value: 0}

  defp church_tax_option(8),
    do: %{label: "8\u00A0%", value: 8, description: "in Bayern und Baden‑Württemberg"}

  defp church_tax_option(9),
    do: %{label: "9\u00A0%", value: 9, description: "in den anderen Bundesländern"}

  # The allowance as typed stays in the field; the changeset gets it in cents.
  defp cents(params) do
    allowance =
      case Money.parse(params["allowance"] || "", 2) do
        {:ok, cents} -> cents
        {:error, _reason} -> -1
      end

    %{"allowance" => allowance, "church_tax" => params["church_tax"]}
  end

  defp assign_form(socket, changeset, allowance_text) do
    form = to_form(changeset, as: :taxes)
    field = %{form[:allowance] | value: allowance_text}
    assign(socket, form: form, allowance_field: field)
  end
end
