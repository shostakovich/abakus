defmodule Abakus.Kasse.SuggestionsExamplesTest do
  @moduledoc "The category suggestions of `sync/examples/kasse_suggestions.json`, which the apps compute alike."

  use ExUnit.Case, async: true

  alias Abakus.Kasse.Suggestions

  @path Path.expand("../../../sync/examples/kasse_suggestions.json", __DIR__)
  @external_resource @path
  @examples @path |> File.read!() |> JSON.decode!()

  test "the keys of titles" do
    for %{"title" => title, "key" => key} <- @examples["keys"],
        do: assert(Suggestions.title_key(title) == key, "key of #{inspect(title)}")
  end

  for example <- @examples["examples"] do
    @example example

    test @example["name"] do
      suggestions =
        @example["history"]
        |> Enum.flat_map(&List.duplicate({&1["title"], &1["category_id"]}, &1["times"]))
        |> Suggestions.build()

      for {title, category_id} <- @example["suggestions"] do
        assert Suggestions.suggest(suggestions, title) == category_id,
               "suggestion for #{inspect(title)}"
      end
    end
  end
end
