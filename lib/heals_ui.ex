defmodule HealsUI do
  @moduledoc """
  Users change an app's interface by asking; the owner keeps control of
  what sticks. `change/2` runs the agent on a request, checks every patch
  against the owner's surface (`HealsUI.Surface`, `HealsUI.Patch`), decides
  by the owner's policy (`HealsUI.Policy`) whether it applies now, waits
  for the owner, or is refused, and records it with undo (`HealsUI.Log`).

  One invalid patch refuses the whole change: a change applies as the
  user saw it suggested, or not at all.
  """

  alias HealsUI.{Change, Log, Patch, Planner, Policy, Surface}

  @request_bytes 2_000

  @type opts :: [
          surface: Surface.t(),
          policy: Policy.t(),
          model: {module(), keyword()},
          user: String.t(),
          teams: [String.t()] | nil,
          session: String.t() | nil,
          audience: Policy.audience(),
          scope: String.t() | nil,
          lifetime: Policy.lifetime() | nil,
          page: String.t() | nil,
          agent: module(),
          log: GenServer.server()
        ]

  @doc """
  Runs a request. `{:ok, change}` (applied or pending) or `{:error, why}`;
  nothing is recorded for an error.

  `user` asks; `audience` `:team` needs `scope`, a team, and when `teams`
  (the user's teams, from the app) is given it must be one of them.
  `session` is the session the change is asked in (`HealsUI.Log.end_session/2`).
  """
  @spec change(String.t(), opts()) :: {:ok, Change.t()} | {:error, term()}
  def change(request, opts) when is_binary(request) do
    surface = Keyword.fetch!(opts, :surface)
    policy = opts[:policy] || Policy.new()
    audience = opts[:audience] || :me

    with :ok <- request(request),
         :ok <- team(audience, opts),
         {rule, lifetime} when rule in [:apply, :approve] <-
           Policy.decide(policy, audience, opts[:lifetime]),
         {:ok, out, _usage} <-
           (opts[:agent] || Planner).run(
             %{request: request, surface: surface, page: opts[:page]},
             %{model: Keyword.fetch!(opts, :model)}
           ),
         {:ok, patches} <- patches(out.patches, surface) do
      change = %Change{
        patches: patches,
        by: Keyword.fetch!(opts, :user),
        audience: audience,
        scope: scope(audience, opts),
        lifetime: lifetime,
        session: opts[:session],
        state: if(rule == :apply, do: :applied, else: :pending),
        request: request
      }

      Log.record(change, opts[:log] || Log)
    else
      {:refuse, why} -> {:error, {:refused, why}}
      {:error, why, _usage} -> {:error, why}
      {:error, _} = e -> e
    end
  end

  defp request(r) do
    if byte_size(r) in 1..@request_bytes and String.valid?(r),
      do: :ok,
      else: {:error, :bad_request}
  end

  defp team(:team, opts) do
    scope = opts[:scope]

    cond do
      not is_binary(scope) or scope == "" -> {:error, :no_team}
      is_list(opts[:teams]) and scope not in opts[:teams] -> {:error, :not_your_team}
      true -> :ok
    end
  end

  defp team(_audience, _opts), do: :ok

  defp patches([], _surface), do: {:error, :no_patches}

  defp patches(raw, surface) do
    Enum.reduce_while(raw, {:ok, []}, fn p, {:ok, acc} ->
      case Patch.cast(p, surface) do
        {:ok, p} -> {:cont, {:ok, [p | acc]}}
        {:error, why} -> {:halt, {:error, {:invalid_patch, why}}}
      end
    end)
    |> case do
      {:ok, ps} -> {:ok, Enum.reverse(ps)}
      e -> e
    end
  end

  defp scope(:me, opts), do: Keyword.fetch!(opts, :user)
  defp scope(:team, opts), do: Keyword.fetch!(opts, :scope)
  defp scope(:everyone, _), do: nil
end
