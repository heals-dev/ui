defmodule HealsUI.Socket do
  @moduledoc """
  The link between a page and the library: a `WebSock` handler, so it runs
  under Phoenix or plain Plug (Bandit, Cowboy) alike. The app signs the
  user in, then upgrades with who they are; the socket never authenticates
  anyone itself:

      conn
      |> WebSockAdapter.upgrade(HealsUI.Socket,
           %{user: user.id, teams: user.teams, session: session_id, config: MyApp.UI.config()},
           timeout: 60_000)

  `config`: `surface`, `model` (`{module, opts}`), and optionally `policy`,
  `log`, `agent`, `asks_per_minute` (per user, default 10).

  Frames are JSON. The page sends:

    * `{"t": "ask", "ref": n, "request": text, "audience": "me" | "team" |
      "everyone", "scope": team, "lifetime": ..., "page": text}`; one at a
      time per page, and at most `asks_per_minute` per user;
    * `{"t": "undo", "ref": n, "change": id}`: the user's own `me` changes
      only; others' are the owner's to undo.

  The socket sends `hello` (the changes the page shows, on connect),
  `result` and `error` (for a `ref`), `apply` (a change for this user
  applied: the owner approved it, or another page of theirs asked) and
  `remove` (a change was undone, rejected or ended). A change whose
  elements the surface no longer has is left out: it stops applying, it
  never lands somewhere else.
  """
  @behaviour WebSock

  alias HealsUI.{Change, Limit, Log, Patch}

  @frame_bytes 32_000
  @page_bytes 20_000

  @impl true
  def init(%{user: user, config: config} = args) when is_binary(user) do
    log = config[:log] || Log
    view = %{user: user, teams: args[:teams] || [], session: args[:session]}
    Enum.each(Log.keys(log, view), &Registry.register(HealsUI.Registry, &1, nil))

    s = %{view: view, config: config, log: log, ask: nil}
    changes = log |> then(&Log.active(view, &1)) |> Enum.filter(&current?(&1, s))
    {:push, frame(%{"t" => "hello", "changes" => Enum.map(changes, &Change.to_wire/1)}), s}
  end

  @impl true
  def handle_in({text, opcode: :text}, s) when byte_size(text) <= @frame_bytes do
    case Jason.decode(text) do
      {:ok, %{"t" => "ask", "ref" => ref} = m} when is_integer(ref) ->
        ask(m, ref, s)

      {:ok, %{"t" => "undo", "ref" => ref, "change" => id}} when is_integer(ref) ->
        undo(id, ref, s)

      _ ->
        {:push, error(nil, "bad_frame"), s}
    end
  end

  def handle_in(_frame, s), do: {:push, error(nil, "bad_frame"), s}

  defp ask(_m, ref, %{ask: {_, _}} = s), do: {:push, error(ref, "busy"), s}

  defp ask(m, ref, s) do
    with {:ok, opts} <- ask_opts(m, s),
         :ok <- Limit.take(s.view.user, s.config[:asks_per_minute] || 10) do
      request = m["request"]
      task = Task.Supervisor.async_nolink(HealsUI.Tasks, fn -> HealsUI.change(request, opts) end)
      {:ok, %{s | ask: {task.ref, ref}}}
    else
      {:error, why} -> {:push, error(ref, why), s}
    end
  end

  defp ask_opts(m, s) do
    with {:ok, audience} <- pick(m["audience"] || "me", ~w(me team everyone)a, :bad_audience),
         {:ok, lifetime} <- pick(m["lifetime"], ~w(preview session saved)a, :bad_lifetime),
         true <- is_binary(m["request"]) || {:error, :bad_request},
         true <- page?(m["page"]) || {:error, :bad_page} do
      c = s.config

      {:ok,
       [
         surface: Keyword.fetch!(c, :surface),
         model: Keyword.fetch!(c, :model),
         policy: c[:policy],
         agent: c[:agent],
         log: s.log,
         user: s.view.user,
         teams: s.view.teams,
         session: s.view.session,
         audience: audience,
         scope: m["scope"],
         lifetime: lifetime,
         page: m["page"]
       ]}
    end
  end

  defp pick(nil, _allowed, _why), do: {:ok, nil}

  defp pick(v, allowed, why) do
    case Enum.find(allowed, &(Atom.to_string(&1) == v)) do
      nil -> {:error, why}
      a -> {:ok, a}
    end
  end

  defp page?(nil), do: true
  defp page?(p), do: is_binary(p) and byte_size(p) <= @page_bytes and String.valid?(p)

  defp undo(id, ref, s) do
    case Log.get(id, s.log) do
      %Change{by: by, audience: :me} when by == s.view.user ->
        case Log.undo(id, by, s.log) do
          {:ok, _} -> {:push, frame(%{"t" => "result", "ref" => ref, "undone" => id}), s}
          {:error, why} -> {:push, error(ref, why), s}
        end

      _ ->
        {:push, error(ref, "not_yours"), s}
    end
  end

  @impl true
  def handle_info({task_ref, result}, %{ask: {task_ref, ref}} = s) do
    Process.demonitor(task_ref, [:flush])
    s = %{s | ask: nil}

    case result do
      {:ok, c} ->
        {:push, frame(%{"t" => "result", "ref" => ref, "change" => Change.to_wire(c)}), s}

      {:error, why} ->
        {:push, error(ref, why), s}
    end
  end

  def handle_info({:DOWN, task_ref, :process, _, _}, %{ask: {task_ref, ref}} = s),
    do: {:push, error(ref, "failed"), %{s | ask: nil}}

  def handle_info({:heals_ui, log, %Change{} = c}, %{log: log} = s) do
    cond do
      not Log.for?(c, s.view) ->
        {:ok, s}

      c.state == :applied and current?(c, s) ->
        {:push, frame(%{"t" => "apply", "change" => Change.to_wire(c)}), s}

      c.state in [:undone, :rejected, :ended] ->
        {:push, frame(%{"t" => "remove", "id" => c.id}), s}

      true ->
        {:ok, s}
    end
  end

  def handle_info(_msg, s), do: {:ok, s}

  @impl true
  def terminate(_reason, _s), do: :ok

  # Every patch still fits the surface (a release may have removed an element).
  defp current?(%Change{patches: ps}, s) do
    surface = Keyword.fetch!(s.config, :surface)

    Enum.all?(ps, fn p ->
      match?({:ok, _}, Patch.cast(Patch.to_wire(p), surface))
    end)
  end

  defp frame(m), do: {:text, Jason.encode!(m)}

  defp error(ref, why), do: frame(%{"t" => "error", "ref" => ref, "error" => reason(why)})

  defp reason(why) when is_binary(why), do: why
  defp reason({:refused, why}) when is_atom(why), do: "refused: #{why}"
  defp reason({:invalid_patch, _}), do: "invalid_patch"
  defp reason({:model, _}), do: "model_failed"
  defp reason({:store, _}), do: "not_kept"
  defp reason({:not, :applied, _}), do: "not_applied"
  defp reason(why) when is_atom(why), do: Atom.to_string(why)
  defp reason(_), do: "failed"
end
