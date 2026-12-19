defmodule Abakus.Kasse.ExportExamplesTest do
  @moduledoc "The exports of `sync/examples/kasse_export.json`, which the apps write alike."

  use Abakus.DataCase

  import Abakus.KasseFixtures

  alias Abakus.Ids
  alias Abakus.Kasse.Categories.Category
  alias Abakus.Kasse.Expenses.{Expense, ExpenseShare}
  alias Abakus.Kasse.{Exports, Settings}
  alias Abakus.Kasse.Participants.Participant
  alias Abakus.Kasse.Recurring.RecurringExpense
  alias Abakus.Users.Scope

  @path Path.expand("../../../sync/examples/kasse_export.json", __DIR__)
  @external_resource @path
  @example @path |> File.read!() |> JSON.decode!()
  @deleted_at ~U[2026-09-30 12:00:00.000000Z]

  setup do
    for participant <- @example["participants"], do: insert_participant(participant)

    {:ok, _settings} =
      Settings.update_settings(Scope.system(), %{group_name: @example["group_name"]})

    for category <- @example["categories"] do
      Repo.insert!(%Category{
        id: category["id"],
        name: category["name"],
        archived_at: if(category["archived"], do: @deleted_at)
      })
    end

    for rule <- @example["recurring_expenses"] do
      Repo.insert!(%RecurringExpense{
        id: rule["id"],
        template: %RecurringExpense.Template{},
        frequency: :monthly,
        start_date: ~D[2026-09-15],
        next_date: ~D[2026-10-15],
        deleted_at: if(rule["deleted"], do: @deleted_at)
      })
    end

    for expense <- @example["expenses"], do: insert_expense(expense)
    :ok
  end

  defp insert_participant(participant) do
    person = person!(participant["name"])

    Repo.update_all(where(Participant, id: ^person.id),
      set: [id: participant["id"], archived_at: if(participant["archived"], do: @deleted_at)]
    )
  end

  defp insert_expense(expense) do
    Repo.insert!(%Expense{
      id: expense["id"],
      date: Date.from_iso8601!(expense["date"]),
      title: expense["title"],
      title_folded: String.downcase(expense["title"]),
      category_id: expense["category_id"],
      paid_by_id: expense["paid_by_id"],
      notes: expense["notes"],
      reimbursement: expense["reimbursement"],
      split_mode: String.to_existing_atom(expense["split_mode"]),
      amount_cents: expense["amount_cents"],
      original_amount: expense["original_amount"],
      original_currency: expense["original_currency"],
      fx_rate: String.to_float(expense["fx_rate"]),
      fx_source: expense["fx_source"] && String.to_existing_atom(expense["fx_source"]),
      recurring_expense_id: expense["recurring_expense_id"],
      deleted_at: if(expense["deleted"], do: @deleted_at),
      inserted_at: moment(expense["created_at"]),
      updated_at: moment(expense["updated_at"])
    })

    for share <- expense["shares"] do
      Repo.insert!(%ExpenseShare{
        id: Ids.kasse_expense_share(expense["id"], share["participant_id"]),
        expense_id: expense["id"],
        participant_id: share["participant_id"],
        weight: share["weight"],
        amount_cents: share["amount_cents"]
      })
    end
  end

  defp moment(text) do
    {:ok, moment, 0} = DateTime.from_iso8601(text)
    moment
  end

  defp date(nil), do: nil
  defp date(text), do: Date.from_iso8601!(text)

  for {export, index} <- Enum.with_index(@example["exports"]) do
    @export export

    test "export #{index + 1}, from #{inspect(export["from"])} to #{inspect(export["to"])}" do
      period = %{from: date(@export["from"]), to: date(@export["to"])}
      opts = [now: moment(@example["exported_at"]), today: date(@example["today"])]

      for {format, export} <- [csv: &Exports.expenses_csv/3, json: &Exports.expenses_json/3] do
        file = export.(Scope.system(), period, opts)
        expected = @export[Atom.to_string(format)]
        assert %{"filename" => file.filename, "body" => file.body} == expected
      end
    end
  end
end
