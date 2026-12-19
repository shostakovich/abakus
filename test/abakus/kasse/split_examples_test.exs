defmodule Abakus.Kasse.SplitExamplesTest do
  @moduledoc "The splits of `sync/examples/kasse_split.json`, which the apps compute alike."

  use ExUnit.Case, async: true

  alias Abakus.Kasse.Split

  @path Path.expand("../../../sync/examples/kasse_split.json", __DIR__)
  @external_resource @path

  for example <- @path |> File.read!() |> JSON.decode!() |> Map.fetch!("examples") do
    @example example

    test @example["name"] do
      parts =
        for part <- @example["parts"],
            do: %{participant_id: part["participant_id"], weight: part["weight"]}

      result =
        Split.split(String.to_existing_atom(@example["mode"]), @example["total"], parts,
          rotation: Split.rotation(@example["expense_id"]),
          original: @example["original"],
          currency: @example["currency"]
        )

      case @example do
        %{"error" => message} ->
          assert result == {:error, message}

        %{"shares" => shares} ->
          assert {:ok, split} = result
          assert Map.new(split, &{&1.participant_id, &1.amount_cents}) == shares
      end
    end
  end
end
