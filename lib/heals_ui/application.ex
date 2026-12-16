defmodule HealsUI.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      {Registry, keys: :duplicate, name: HealsUI.Registry},
      {Task.Supervisor, name: HealsUI.Tasks},
      HealsUI.Limit,
      {HealsUI.Log, Application.get_env(:heals_ui, :log, [])}
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: HealsUI.Supervisor)
  end
end
