defmodule AbakusWeb.OAuthHTML do
  @moduledoc "The page on which a user confirms an app's sign-in, if they may sign apps in."
  use AbakusWeb, :html

  def authorize(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <.card title="App anmelden">
        <p id="authorize-request">
          „{@request.device_name}“ möchte sich als {@request.client.name} bei Abakus anmelden.
        </p>
        <p :if={@may_sign_in?} id="authorize-holds" class="text-sm text-base-content/70">
          Die App kann dann {holds(@holds)} lesen und ändern, bis du sie unter Einstellungen → Geräte abmeldest.
        </p>
        <p :if={!@may_sign_in?} id="authorize-refused" class="text-sm text-base-content/70">
          Nur wer das Budget führt oder zur Kasse gehört, kann eine App anmelden.
        </p>

        <.form for={%{}} id="authorize-form" action={~p"/oauth/authorize"} class="mt-2 flex gap-2">
          <input type="hidden" name="response_type" value="code" />
          <input type="hidden" name="client_id" value={@request.client.id} />
          <input type="hidden" name="redirect_uri" value={@request.client.redirect_uri} />
          <input type="hidden" name="code_challenge" value={@request.code_challenge} />
          <input type="hidden" name="code_challenge_method" value="S256" />
          <input type="hidden" name="device_name" value={@request.device_name} />
          <input :if={@request.state} type="hidden" name="state" value={@request.state} />
          <.button
            :if={@may_sign_in?}
            id="authorize-allow"
            type="submit"
            name="decision"
            value="allow"
            variant={:primary}
            class="grow"
          >
            Anmelden
          </.button>
          <.button id="authorize-deny" type="submit" name="decision" value="deny" class="grow">
            Abbrechen
          </.button>
        </.form>
      </.card>
    </Layouts.auth>
    """
  end

  defp holds(%{budget_owner: true, participant_id: nil}), do: "dein Budget"
  defp holds(%{budget_owner: true}), do: "dein Budget und die Kasse"
  defp holds(%{budget_owner: false}), do: "die Kasse"

  def invalid_client(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <.card title="App anmelden">
        <p id="authorize-invalid">Diese App ist bei Abakus nicht bekannt.</p>
      </.card>
    </Layouts.auth>
    """
  end
end
