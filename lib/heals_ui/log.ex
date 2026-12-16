defmodule HealsUI.Log do
  @moduledoc """
  Every change, with its history and undo. Undoing, rejecting or ending a
  change is recorded, never deleted, so the owner sees the whole history.

  What a page shows (`visible?/2`, `active/2`): applied changes for that
  user (`:me`), their teams, or everyone, that last: `:saved` ones, and
  `:session` ones until their session ends (`end_session/2`). A `:preview`
  change only reaches the pages open when it applied, and is gone on the
  next load.

  Options: `name`; `store: {module, opts}` (`HealsUI.Store`) for the
  changes that outlive the process, loaded at start; `registry` (default
  `HealsUI.Registry`) to tell open pages (`HealsUI.Socket`) and owner
  screens as changes apply, wait or go. One log per app: run it on one
  node.
  """
  use GenServer

  alias HealsUI.Change

  # Finished changes kept in memory only (preview, session) beyond which
  # the oldest are dropped (option `max_unsaved`).
  @max_unsaved 10_000

  @type view :: %{
          required(:user) => String.t(),
          required(:teams) => [String.t()],
          optional(:session) => String.t() | nil
        }

  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: opts[:name] || __MODULE__)

  @impl true
  def init(opts) do
    store = opts[:store]
    kept = if store, do: elem(store, 0).all(elem(store, 1)), else: []
    changes = Map.new(kept, &{&1.id, &1})

    {:ok,
     %{
       name: opts[:name] || __MODULE__,
       next: Enum.max([0 | Map.keys(changes)]) + 1,
       changes: changes,
       store: store,
       max_unsaved: opts[:max_unsaved] || @max_unsaved,
       registry: opts[:registry] || HealsUI.Registry
     }}
  end

  @doc "Records a change; returns it with its id. `{:error, {:store, why}}` if it couldn't be kept."
  @spec record(Change.t(), GenServer.server()) :: {:ok, Change.t()} | {:error, term()}
  def record(%Change{} = c, log \\ __MODULE__), do: GenServer.call(log, {:record, c})

  @doc "A change by id."
  @spec get(pos_integer(), GenServer.server()) :: Change.t() | nil
  def get(id, log \\ __MODULE__), do: GenServer.call(log, {:get, id})

  @doc "Every change, newest first (for the owner)."
  @spec all(GenServer.server()) :: [Change.t()]
  def all(log \\ __MODULE__), do: GenServer.call(log, :all)

  @doc "The owner approves a pending change: it applies."
  @spec approve(pos_integer(), String.t(), GenServer.server()) ::
          {:ok, Change.t()} | {:error, term()}
  def approve(id, by, log \\ __MODULE__),
    do: GenServer.call(log, {:move, id, by, :pending, :applied})

  @doc "The owner rejects a pending change."
  @spec reject(pos_integer(), String.t(), GenServer.server()) ::
          {:ok, Change.t()} | {:error, term()}
  def reject(id, by, log \\ __MODULE__),
    do: GenServer.call(log, {:move, id, by, :pending, :rejected})

  @doc "Undoes an applied change."
  @spec undo(pos_integer(), String.t(), GenServer.server()) ::
          {:ok, Change.t()} | {:error, term()}
  def undo(id, by, log \\ __MODULE__), do: GenServer.call(log, {:move, id, by, :applied, :undone})

  @doc "A session ended (sign-out): its `:session` changes end; returns how many."
  @spec end_session(String.t(), GenServer.server()) :: non_neg_integer()
  def end_session(session, log \\ __MODULE__) when is_binary(session),
    do: GenServer.call(log, {:end_session, session})

  @doc "The applied changes a page shows on load, oldest first."
  @spec active(view(), GenServer.server()) :: [Change.t()]
  def active(view, log \\ __MODULE__), do: GenServer.call(log, {:active, view})

  @doc "Whether a page for `view` shows `change` on load."
  @spec visible?(Change.t(), view()) :: boolean()
  def visible?(%Change{state: :applied, lifetime: l} = c, view) when l in [:saved, :session],
    do: for?(c, view)

  def visible?(_c, _view), do: false

  @doc "Whether `change` is for the user of `view` (theirs, a team's of theirs, everyone's)."
  @spec for?(Change.t(), view()) :: boolean()
  def for?(%Change{audience: :me, scope: scope}, %{user: user}), do: scope == user
  def for?(%Change{audience: :team, scope: scope}, %{teams: teams}), do: scope in teams
  def for?(%Change{audience: :everyone}, _view), do: true
  def for?(_c, _view), do: false

  @doc """
  The registry keys a page for `view` listens on (`HealsUI.Socket`), and
  the owners' (`:owner`).
  """
  @spec keys(GenServer.server(), view() | :owner) :: [term()]
  def keys(log, :owner), do: [{log, :owner}]

  def keys(log, %{user: user, teams: teams}),
    do: [{log, :user, user}, {log, :everyone} | Enum.map(teams, &{log, :team, &1})]

  # --- Server -----------------------------------------------------------------

  @impl true
  def handle_call({:record, c}, _from, s) do
    now = DateTime.utc_now()
    c = %{c | id: s.next, history: [{c.state, c.by, now}]}

    case keep(c, s) do
      :ok ->
        s = %{s | next: s.next + 1, changes: Map.put(s.changes, c.id, c)} |> prune()
        tell(s, c)
        {:reply, {:ok, c}, s}

      e ->
        {:reply, e, s}
    end
  end

  def handle_call({:get, id}, _from, s), do: {:reply, Map.get(s.changes, id), s}

  def handle_call(:all, _from, s),
    do: {:reply, s.changes |> Map.values() |> Enum.sort_by(& &1.id, :desc), s}

  def handle_call({:active, view}, _from, s) do
    {:reply,
     s.changes |> Map.values() |> Enum.filter(&visible?(&1, view)) |> Enum.sort_by(& &1.id), s}
  end

  def handle_call({:move, id, by, from, to}, _from, s) do
    case Map.fetch(s.changes, id) do
      {:ok, %Change{state: ^from} = c} ->
        c = %{c | state: to, history: c.history ++ [{to, by, DateTime.utc_now()}]}

        case keep(c, s) do
          :ok ->
            tell(s, c)
            {:reply, {:ok, c}, put_in(s.changes[id], c)}

          e ->
            {:reply, e, s}
        end

      {:ok, %Change{state: other}} ->
        {:reply, {:error, {:not, from, other}}, s}

      :error ->
        {:reply, {:error, :not_found}, s}
    end
  end

  def handle_call({:end_session, session}, _from, s) do
    ending =
      for {_, %Change{session: ^session, lifetime: l, state: :applied} = c} <- s.changes,
          l in [:preview, :session],
          do: %{c | state: :ended, history: c.history ++ [{:ended, c.by, DateTime.utc_now()}]}

    Enum.each(ending, fn c ->
      _ = keep(c, s)
      tell(s, c)
    end)

    {:reply, length(ending), %{s | changes: Map.merge(s.changes, Map.new(ending, &{&1.id, &1}))}}
  end

  # Kept by the store: saved changes, and any that ever waited for the owner.
  defp keep(c, %{store: {mod, opts}}) do
    if kept?(c) do
      case mod.put(c, opts) do
        :ok -> :ok
        {:error, why} -> {:error, {:store, why}}
      end
    else
      :ok
    end
  end

  defp keep(_c, _s), do: :ok

  defp kept?(c), do: c.lifetime == :saved or Enum.any?(c.history, &(elem(&1, 0) == :pending))

  # Drops the oldest finished in-memory changes past @max_unsaved.
  defp prune(s) do
    unsaved = for {id, c} <- s.changes, not kept?(c), c.state != :applied, do: id
    extra = length(unsaved) - s.max_unsaved

    if extra > 0,
      do: %{s | changes: Map.drop(s.changes, unsaved |> Enum.sort() |> Enum.take(extra))},
      else: s
  end

  # Tells the open pages in a change's audience, and the owners.
  defp tell(s, %Change{} = c) do
    if Process.whereis(s.registry) do
      msg = {:heals_ui, s.name, c}
      Enum.each([{s.name, :owner} | audience_keys(s.name, c)], &send_all(s.registry, &1, msg))
    end

    :ok
  end

  defp audience_keys(log, %Change{audience: :me, scope: u}), do: [{log, :user, u}]
  defp audience_keys(log, %Change{audience: :team, scope: t}), do: [{log, :team, t}]
  defp audience_keys(log, %Change{audience: :everyone}), do: [{log, :everyone}]
  defp audience_keys(_log, _c), do: []

  defp send_all(registry, key, msg),
    do:
      Registry.dispatch(registry, key, fn entries ->
        for {pid, _} <- entries, do: send(pid, msg)
      end)
end
