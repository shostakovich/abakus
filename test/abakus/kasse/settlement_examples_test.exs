defmodule Abakus.Kasse.SettlementExamplesTest do
  @moduledoc "The balances and settlements of `sync/examples/kasse_settlement.json`, which the apps compute alike."

  use ExUnit.Case, async: true

  alias Abakus.Kasse.Ledger

  @path Path.expand("../../../sync/examples/kasse_settlement.json", __DIR__)
  @external_resource @path

  for example <- @path |> File.read!() |> JSON.decode!() |> Map.fetch!("examples") do
    @example example

    test @example["name"] do
      entries =
        for expense <- @example["expenses"] do
          %{
            paid_by_id: expense["paid_by_id"],
            amount_cents: expense["amount_cents"],
            shares:
              for(
                {id, cents} <- expense["shares"],
                do: %{participant_id: id, amount_cents: cents}
              )
          }
        end

      balances = Ledger.balances(entries)

      settlement =
        for reimbursement <- @example["settlement"] do
          %{
            from: reimbursement["from"],
            to: reimbursement["to"],
            amount_cents: reimbursement["amount_cents"]
          }
        end

      assert balances == @example["balances"]
      assert Ledger.settle(balances) == settlement
    end
  end
end
