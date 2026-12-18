defmodule AbakusWeb.SyncParticipantsTest do
  use AbakusWeb.ConnCase

  import Abakus.DevicesFixtures
  import Abakus.DomainFixtures
  import Abakus.KasseFixtures
  import Ecto.Query
  import Phoenix.LiveViewTest

  alias Abakus.{Categories, Devices, Ids, Repo, Sync}
  alias Abakus.Categories.{Category, CategoryGroup}
  alias Abakus.Kasse.BudgetLink.ReimbursementAccount
  alias Abakus.Kasse.Expenses.Expense
  alias Abakus.Kasse.Participants
  alias Abakus.Ledger.Account
  alias Abakus.Sync.{Message, Tables}
  alias Abakus.Users.Scope

  setup do
    fix_now(~U[2026-11-10 09:00:00Z])
    owner = budget_scope()
    Categories.ready_to_assign!(owner)
    giro = account_fixture(name: "Girokonto")
    h = household()
    ben = scope_of(h.ben)
    refute Scope.budget_owner?(ben)

    %{owner: owner, giro: giro, h: h, ben: ben, tokens: sign_in_device(ben, "iPhone")}
  end

  defp api(token) do
    build_conn()
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("abakus-protocol", "1")
  end

  defp sync(c, cursor, messages \\ []) do
    c.tokens.access_token
    |> api()
    |> post(~p"/api/sync", %{cursor: cursor, messages: messages})
    |> json_response(200)
  end

  defp snapshot(c),
    do: c.tokens.access_token |> api() |> get(~p"/api/snapshot") |> json_response(200)

  defp message(c, table, row_id, column, value) do
    %{
      "table" => table,
      "row_id" => row_id,
      "column" => column,
      "value" => value,
      "clock" => "2026-11-10T09:01:00.000Z-0000-#{c.tokens.device_id}"
    }
  end

  defp archive(actor, person) do
    {:ok, _archived} =
      Participants.archive_participant(
        scope_of(actor),
        Participants.get_participant!(Scope.system(), person)
      )
  end

  defp budget_tables,
    do: for(schema <- Tables.schemas(), not Tables.group?(schema), do: Tables.table(schema))

  defp budget_messages(c) do
    secret = Ids.generate()

    [
      message(c, "accounts", secret, "name", "Geheimkonto"),
      message(c, "accounts", secret, "kind", "checking"),
      message(c, "accounts", c.giro.id, "name", "Gekapert"),
      message(c, "kasse_reimbursement_accounts", Ids.generate(), "account_id", c.giro.id)
    ]
  end

  defp assert_budget_unchanged(c) do
    assert Repo.get!(Account, c.giro.id).name == "Girokonto"
    assert Repo.aggregate(Account, :count) == 1
    assert Repo.all(ReimbursementAccount) == []
    user_id = c.ben.user.id

    for schema <- [Account, Category, CategoryGroup],
        do: refute(Repo.exists?(from r in schema, where: r.user_id == ^user_id))

    refute Repo.exists?(from m in Message, where: m.user_id == ^user_id)
  end

  test "a participant without the budget signs in as their participant, not the budget's owner",
       c do
    assert %{participant_id: id, budget_owner: false} = c.tokens
    assert id == c.h.ben
  end

  test "a participant's device gets the group's rows and messages and none of the budget's", c do
    snapshot = snapshot(c)

    assert length(snapshot["tables"]["kasse_participants"]) == 3
    for table <- budget_tables(), do: assert(snapshot["tables"][table] == [], table)
    assert_budget_unchanged(c)

    {:ok, _giro} = Abakus.Ledger.update_account(c.owner, c.giro, %{name: "Giro"})

    expense =
      create!(equal(c.h, "Markt", 3000, "2026-11-09", c.h.anna, [c.h.anna, c.h.ben]), c.h.anna)

    answer = sync(c, snapshot["cursor"])

    assert %{"participant_id" => ben, "budget_owner" => false} = answer
    assert ben == c.h.ben
    assert Enum.all?(answer["messages"], &Tables.group?(Tables.schema(&1["table"])))
    assert Enum.any?(answer["messages"], &(&1["row_id"] == expense.id))
  end

  test "a participant's messages for the budget's tables change nothing", c do
    expense =
      create!(equal(c.h, "Markt", 3000, "2026-11-09", c.h.anna, [c.h.anna, c.h.ben]), c.h.anna)

    sync(c, 0, [
      message(c, "kasse_expenses", expense.id, "title", "Wochenmarkt") | budget_messages(c)
    ])

    assert Repo.get!(Expense, expense.id).title == "Wochenmarkt"
    assert_budget_unchanged(c)
  end

  test "an archived participant's device gets neither, and its messages change nothing", c do
    archive(c.h.anna, c.h.ben)

    expense =
      create!(equal(c.h, "Markt", 3000, "2026-11-09", c.h.anna, [c.h.anna, c.h.cleo]), c.h.anna)

    answer =
      sync(c, 0, [
        message(c, "kasse_expenses", expense.id, "title", "Wochenmarkt") | budget_messages(c)
      ])

    assert %{"messages" => [], "participant_id" => nil, "budget_owner" => false} = answer
    assert Repo.get!(Expense, expense.id).title == "Markt"
    assert_budget_unchanged(c)

    assert Enum.all?(snapshot(c)["tables"], fn {_table, rows} -> rows == [] end)

    assert Devices.authorize(scope_of(c.h.ben), client(), "iPad", challenge(verifier())) ==
             {:error, :not_allowed}
  end

  test "a device that archives its own participant is answered as nobody, without the group's messages",
       c do
    archived = DateTime.to_iso8601(~U[2026-11-10 09:01:00.000000Z])

    answer =
      sync(c, 0, [message(c, "kasse_participants", c.h.ben, "archived_at", archived)])

    assert %{"messages" => [], "participant_id" => nil, "budget_owner" => false} = answer
    assert Participants.for_user(c.ben.user) == nil
  end

  test "a participant brought back is named again at their device's next sync, which gets the group again",
       c do
    archive(c.h.anna, c.h.ben)
    assert %{"participant_id" => nil} = answer = sync(c, 0)

    {:ok, _back} =
      Participants.reactivate_participant(
        scope_of(c.h.anna),
        Participants.get_participant!(Scope.system(), c.h.ben)
      )

    assert %{"participant_id" => ben, "budget_owner" => false} = sync(c, answer["cursor"])
    assert ben == c.h.ben
    assert length(snapshot(c)["tables"]["kasse_participants"]) == 3
  end

  test "a device that archives a participant ends that user's open web pages", c do
    conn = log_in_participant(build_conn(), c.h.cleo)
    topic = "users_sessions:#{Base.url_encode64(get_session(conn, :user_token))}"
    AbakusWeb.Endpoint.subscribe(topic)
    {:ok, _view, _html} = live(conn, ~p"/kasse")

    archived = DateTime.to_iso8601(~U[2026-11-10 09:01:00.000000Z])
    sync(c, 0, [message(c, "kasse_participants", c.h.cleo, "archived_at", archived)])

    assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}
  end

  test "a waiting sync request answers at once with no messages when its participant is archived",
       c do
    Application.put_env(:abakus, :sync_wait, 5_000)
    on_exit(fn -> Application.put_env(:abakus, :sync_wait, 100) end)

    cursor = Sync.cursor(c.ben)
    waiting = Task.async(fn -> sync(c, cursor) end)
    await_subscribed(waiting.pid)

    archive(c.h.anna, c.h.ben)

    assert %{"messages" => [], "cursor" => ^cursor, "participant_id" => nil} =
             Task.await(waiting, 1_000)
  end

  defp await_subscribed(pid, tries \\ 100) do
    subscribed? =
      pid in Enum.map(Registry.lookup(Abakus.PubSub, "sync:group:written"), &elem(&1, 0))

    cond do
      subscribed? -> :ok
      tries == 0 -> flunk("the sync request does not wait")
      true -> Process.sleep(10) && await_subscribed(pid, tries - 1)
    end
  end
end
