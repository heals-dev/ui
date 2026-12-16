defmodule HealsUI.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source "https://github.com/heals-dev/ui"

  # Users change an app's interface by asking an agent; the app's owner
  # decides what may change, for whom and for how long. The agent comes from
  # agent_kit (heals-dev/agents), on Hex as heals_agent_kit; AGENT_KIT_PATH
  # points at a checkout instead (CI, and until it is published).
  def project do
    [
      app: :heals_ui,
      version: @version,
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: if(Mix.env() == :test, do: ["lib", "test/support"], else: ["lib"]),
      deps: deps(),
      test_coverage: [summary: [threshold: 95]],
      description:
        "Agent-shaped interfaces: users ask an agent to change the page; owners decide what sticks.",
      package: [
        licenses: ["Apache-2.0"],
        links: %{"Source" => @source, "heals" => "https://heals.dev"},
        files: ~w(lib priv mix.exs README.md LICENSE NOTICE sdk/js/heals-ui.js)
      ],
      source_url: @source,
      docs: [main: "readme", extras: ["README.md"], source_ref: "v#{@version}"]
    ]
  end

  def application, do: [extra_applications: [:logger], mod: {HealsUI.Application, []}]

  defp deps do
    [
      agent_kit(),
      {:jason, "~> 1.4"},
      {:plug, "~> 1.16"},
      {:websock, "~> 0.5"},
      # HealsUI.Store.Ecto, for apps that keep changes in their database.
      {:ecto_sql, "~> 3.12", optional: true},
      {:postgrex, "~> 0.20", only: :test},
      {:ex_doc, "~> 0.38", only: :dev, runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false}
    ]
  end

  defp agent_kit do
    case System.get_env("AGENT_KIT_PATH", "") do
      "" -> {:agent_kit, "~> 0.1", hex: :heals_agent_kit}
      path -> {:agent_kit, path: path}
    end
  end
end
