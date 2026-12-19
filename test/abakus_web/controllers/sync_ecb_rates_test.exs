defmodule AbakusWeb.SyncEcbRatesTest do
  use AbakusWeb.ConnCase

  import Abakus.DevicesFixtures
  import Abakus.KasseFixtures

  alias Abakus.ExchangeRates
  alias Abakus.Kasse.Participants
  alias Abakus.Users.Scope

  setup do
    fix_now(~U[2026-11-02 10:00:00Z])
    household = household()
    tokens = sign_in_device(scope_of(household.anna))

    ExchangeRates.store([
      {"USD", ~D[2025-10-01], Decimal.new("1.05")},
      {"USD", ~D[2025-10-31], Decimal.new("1.08")},
      {"USD", ~D[2026-10-30], Decimal.new("1.1650")},
      {"THB", ~D[2026-10-30], Decimal.new("38.123")}
    ])

    %{tokens: tokens, h: household}
  end

  defp sync(c, body) do
    build_conn()
    |> put_req_header("authorization", "Bearer " <> c.tokens.access_token)
    |> put_req_header("abakus-protocol", "1")
    |> post(~p"/api/sync", Map.merge(%{cursor: 0, messages: []}, body))
  end

  test "a device that holds no ECB rates gets those of the last twelve months, then the newer ones",
       c do
    assert %{"ecb_rates" => rates} = json_response(sync(c, %{ecb_rates_after: nil}), 200)

    assert rates == %{
             "USD" => %{"2025-10-31" => "1.08", "2026-10-30" => "1.165"},
             "THB" => %{"2026-10-30" => "38.123"}
           }

    ExchangeRates.store([{"USD", ~D[2026-11-02], Decimal.new("1.17")}])

    assert %{"ecb_rates" => %{"USD" => %{"2026-11-02" => "1.17"}} = newer} =
             json_response(sync(c, %{ecb_rates_after: "2026-10-30"}), 200)

    assert map_size(newer) == 1
    assert %{"ecb_rates" => %{}} = json_response(sync(c, %{ecb_rates_after: "2026-11-02"}), 200)
  end

  test "a device whose ECB rates end before the last twelve months gets those of the twelve months",
       c do
    assert %{"ecb_rates" => rates} =
             json_response(sync(c, %{ecb_rates_after: "2020-01-01"}), 200)

    assert rates == %{
             "USD" => %{"2025-10-31" => "1.08", "2026-10-30" => "1.165"},
             "THB" => %{"2026-10-30" => "38.123"}
           }
  end

  test "a request that gets ECB rates answers without waiting", c do
    Application.put_env(:abakus, :sync_wait, 30_000)
    on_exit(fn -> Application.put_env(:abakus, :sync_wait, 100) end)

    {waited, conn} = :timer.tc(fn -> sync(c, %{ecb_rates_after: "2026-10-01"}) end, :millisecond)

    assert %{"ecb_rates" => %{"USD" => _, "THB" => _}} = json_response(conn, 200)
    assert waited < 15_000
  end

  test "a device of a user who is no active participant gets no ECB rates", c do
    tokens = sign_in_device(scope_of(c.h.ben), "iPhone")

    for person <- [c.h.anna, c.h.ben] do
      {:ok, _archived} =
        Participants.archive_participant(
          scope_of(c.h.cleo),
          Participants.get_participant!(Scope.system(), person)
        )
    end

    for tokens <- [c.tokens, tokens] do
      assert %{"ecb_rates" => rates} =
               json_response(sync(%{tokens: tokens}, %{ecb_rates_after: nil}), 200)

      assert rates == %{}
    end
  end

  test "a device that does not ask for ECB rates gets none", c do
    refute Map.has_key?(json_response(sync(c, %{}), 200), "ecb_rates")
  end

  test "a day that is no date is refused", c do
    assert %{"error" => "invalid_request"} =
             json_response(sync(c, %{ecb_rates_after: "gestern"}), 400)
  end
end
