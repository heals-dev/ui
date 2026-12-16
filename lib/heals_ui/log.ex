defmodule HealsUI.Change do
  @moduledoc """
  One recorded change: its patches, who asked (`by`), for whom (`audience`,
  and `scope`: the user or team it is for; nil for everyone), for how long,
  and its state: `:applied`, `:pending` (waiting for the owner), `:undone`
  or `:rejected`. `request` is what the user asked, kept for the owner.
  """
  @type state :: :applied | :pending | :undone | :rejected
  @type t :: %__MODULE__{
          id: pos_integer() | nil,
          patches: [HealsUI.Patch.t()],
          by: String.t(),
          audience: HealsUI.Policy.audience(),
          scope: String.t() | nil,
          lifetime: HealsUI.Policy.lifetime(),
          state: state(),
          request: String.t(),
          history: [{atom(), String.t(), DateTime.t()}]
        }
  defstruct [:id, :by, :audience, :scope, :lifetime, :state, :request, patches: [], history: []]
end

defmodule HealsUI.Log do
  @moduledoc """
  Every change, with undo. In memory for now (a process holding a map);
  a store the app owns comes with saved changes. Only `:applied` changes
  are shown (`active/2`); undoing or rejecting one is recorded, never
  deleted, so the owner sees the whole history.
  """
  use Agent

  alias HealsUI.Change

  def start_link(opts \\ []),
    do: Agent.start_link(fn -> %{next: 1, changes: %{}} end, name: opts[:name] || __MODULE__)

  @doc "Records a change; returns it with its id."
  @spec record(Change.t(), GenServer.server()) :: Change.t()
  def record(%Change{} = c, log \\ __MODULE__) do
    Agent.get_and_update(log, fn %{next: n} = s ->
      c = %{c | id: n, history: [{c.state, c.by, DateTime.utc_now()}]}
      {c, %{s | next: n + 1, changes: Map.put(s.changes, n, c)}}
    end)
  end

  @doc "A change by id."
  @spec get(pos_integer(), GenServer.server()) :: Change.t() | nil
  def get(id, log \\ __MODULE__), do: Agent.get(log, &Map.get(&1.changes, id))

  @doc "The owner approves a pending change: it applies."
  @spec approve(pos_integer(), String.t(), GenServer.server()) ::
          {:ok, Change.t()} | {:error, term()}
  def approve(id, by, log \\ __MODULE__), do: move(log, id, by, :pending, :applied)

  @doc "The owner rejects a pending change."
  @spec reject(pos_integer(), String.t(), GenServer.server()) ::
          {:ok, Change.t()} | {:error, term()}
  def reject(id, by, log \\ __MODULE__), do: move(log, id, by, :pending, :rejected)

  @doc "Undoes an applied change."
  @spec undo(pos_integer(), String.t(), GenServer.server()) ::
          {:ok, Change.t()} | {:error, term()}
  def undo(id, by, log \\ __MODULE__), do: move(log, id, by, :applied, :undone)

  defp move(log, id, by, from, to) do
    Agent.get_and_update(log, fn s ->
      case Map.fetch(s.changes, id) do
        {:ok, %Change{state: ^from} = c} ->
          c = %{c | state: to, history: c.history ++ [{to, by, DateTime.utc_now()}]}
          {{:ok, c}, put_in(s.changes[id], c)}

        {:ok, %Change{state: other}} ->
          {{:error, {:not, from, other}}, s}

        :error ->
          {{:error, :not_found}, s}
      end
    end)
  end

  @doc """
  The applied changes a user sees, oldest first: their own (`:me`), their
  teams' and everyone's.
  """
  @spec active(%{user: String.t(), teams: [String.t()]}, GenServer.server()) :: [Change.t()]
  def active(%{user: user, teams: teams}, log \\ __MODULE__) do
    Agent.get(log, fn s ->
      s.changes
      |> Map.values()
      |> Enum.filter(&(&1.state == :applied and for?(&1, user, teams)))
      |> Enum.sort_by(& &1.id)
    end)
  end

  defp for?(%Change{audience: :me, scope: scope}, user, _teams), do: scope == user
  defp for?(%Change{audience: :team, scope: scope}, _user, teams), do: scope in teams
  defp for?(%Change{audience: :everyone}, _user, _teams), do: true
end
