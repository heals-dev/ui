defmodule HealsUI.TestStore do
  @moduledoc "A HealsUI.Store in an Agent, for the tests; `fail: true` refuses every write."
  @behaviour HealsUI.Store

  def start(changes \\ []), do: Agent.start_link(fn -> Map.new(changes, &{&1.id, &1}) end)

  @impl true
  def all(opts), do: opts[:agent] |> Agent.get(& &1) |> Map.values()

  @impl true
  def put(c, opts) do
    if opts[:fail],
      do: {:error, :disk_full},
      else: Agent.update(opts[:agent], &Map.put(&1, c.id, c))
  end
end

defmodule HealsUI.TestRepo do
  @moduledoc "The Ecto store's tests' repo."
  use Ecto.Repo, otp_app: :heals_ui, adapter: Ecto.Adapters.Postgres
end
