defmodule HealsUI.Limit do
  @moduledoc """
  How many requests a user may make a minute, across all their pages: each
  one is a model call, and a hosted model costs money. A fixed window per
  user and minute, in an ETS table this process owns and sweeps.
  """
  use GenServer

  @table __MODULE__

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "`:ok` and counts one, or `{:error, :rate_limited}` past `per_minute`."
  @spec take(String.t(), pos_integer()) :: :ok | {:error, :rate_limited}
  def take(user, per_minute) do
    n = :ets.update_counter(@table, {user, minute()}, 1, {{user, minute()}, 0})
    if n <= per_minute, do: :ok, else: {:error, :rate_limited}
  end

  defp minute, do: div(System.monotonic_time(:second), 60)

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    schedule()
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, s) do
    now = minute()
    :ets.select_delete(@table, [{{{:_, :"$1"}, :_}, [{:<, :"$1", now}], [true]}])
    schedule()
    {:noreply, s}
  end

  defp schedule, do: Process.send_after(self(), :sweep, 60_000)
end
