defmodule Abakus.Sync.GroupMessagesMigrationTest do
  use ExUnit.Case

  alias Abakus.{Repo, TestMigrations}

  @moduletag :tmp_dir
  @before 20_261_218_120_000
  @now "2026-12-01T10:00:00.000000Z"

  setup %{tmp_dir: dir} do
    repo = TestMigrations.start_repo!(dir)
    TestMigrations.run!(repo, to: @before)
    %{repo: repo}
  end

  test "keeps every message with its number and takes the group's without a user", %{repo: repo} do
    Repo.query!(
      "INSERT INTO users (id, email, passkey_handle, inserted_at, updated_at, budget_owner) VALUES (1, 'anna@example.com', x'01', ?1, ?1, 1)",
      [@now]
    )

    Repo.query!(
      ~s|INSERT INTO sync_messages (id, user_id, "table", row_id, "column", value, clock, device, inserted_at) | <>
        "VALUES (41, 1, 'payees', 'p', 'name', '\"Rewe\"', 'c', 'server', ?1)",
      [@now]
    )

    TestMigrations.run!(repo)

    Repo.query!(
      ~s|INSERT INTO sync_messages (user_id, "table", row_id, "column", value, clock, device, inserted_at) | <>
        "VALUES (NULL, 'kasse_expenses', 'e', 'title', '\"Markt\"', 'd', 'server', ?1)",
      [@now]
    )

    assert Repo.query!(~s|SELECT id, user_id, "table" FROM sync_messages ORDER BY id|).rows ==
             [[41, 1, "payees"], [42, nil, "kasse_expenses"]]
  end
end
