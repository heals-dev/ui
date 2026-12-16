defmodule HealsUI.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args),
    do: Supervisor.start_link([HealsUI.Log], strategy: :one_for_one, name: HealsUI.Supervisor)
end
