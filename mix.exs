defmodule HealsUI.MixProject do
  use Mix.Project

  # Users change an app's interface by asking an agent; the app's owner
  # decides what may change, for whom and for how long. The agent comes from
  # agent_kit (heals-dev/agents), a path dependency next to this checkout
  # until agent_kit is on Hex: Mix can't fetch git dependencies from that
  # repository (SHA-256).
  def project do
    [
      app: :heals_ui,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      test_coverage: [summary: [threshold: 95]],
      description: "Agent-shaped interfaces: users ask, owners decide what sticks."
    ]
  end

  def application, do: [extra_applications: [:logger], mod: {HealsUI.Application, []}]

  defp deps do
    [
      {:agent_kit, path: System.get_env("AGENT_KIT_PATH", "../agents/agent_kit")},
      {:jason, "~> 1.4"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false}
    ]
  end
end
