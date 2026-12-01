defmodule Abakus.MixProject do
  use Mix.Project

  def project do
    [
      app: :abakus,
      version: "0.1.0",
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      releases: [abakus: [include_executables_for: [:unix]]],
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader]
    ]
  end

  def application do
    [
      mod: {Abakus.Application, []},
      extra_applications: [:logger, :runtime_tools, :crypto, :public_key, :inets, :ssl, :xmerl]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:phoenix, "~> 1.8.15"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_view, "~> 1.2.0"},
      {:phoenix_ecto, "~> 4.6"},
      # 3.15.0 rejects the :collate and :check column options of ecto_sqlite3
      {:ecto_sql, "~> 3.14.0"},
      {:ecto_sqlite3, "~> 0.22"},
      {:bandit, "~> 1.5"},
      {:swoosh, "~> 1.16"},
      # Swoosh's SMTP adapter.
      {:gen_smtp, "~> 1.2"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.5", runtime: Mix.env() == :dev},
      # daisyUI's plugin for Tailwind, which Setzkasten builds on; only its bundle is fetched.
      {:daisyui,
       github: "saadeghi/daisyui",
       tag: "v5.8.2",
       sparse: "packages/bundle",
       app: false,
       compile: false,
       depth: 1},
      # The UI's components, themes and icons.
      {:setzkasten, github: "shostakovich/setzkasten"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:lazy_html, ">= 0.1.0", only: :test},
      # Property tests for the budget math.
      {:stream_data, "~> 1.4", only: :test}
    ]
  end

  defp aliases do
    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["compile", "tailwind abakus", "esbuild abakus"],
      "assets.deploy": [
        # The colocated hooks and CSS that app.js and app.css import are written by the compiler.
        "compile",
        "tailwind abakus --minify",
        "esbuild abakus --minify",
        "phx.digest"
      ]
    ]
  end
end
