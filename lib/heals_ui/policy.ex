defmodule HealsUI.Policy do
  @moduledoc """
  The owner's rules: for each audience (who sees a change: `:me`, `:team`,
  `:everyone`), whether a change applies at once (`:apply`), waits for the
  owner (`:approve`) or isn't allowed (`:refuse`), and the longest lifetime
  it may have (`:preview`, gone on refresh; `:session`, until sign-out;
  `:saved`, until someone removes it).

  The default: users may change things for themselves at once and save
  them; a change for a team or for everyone waits for the owner, because it
  is one user's text shown to others. A change asks for a lifetime, else
  gets `default_lifetime` (`:preview`), and never more than its audience's
  maximum.
  """

  @audiences [:me, :team, :everyone]
  @lifetimes [:preview, :session, :saved]

  @type audience :: :me | :team | :everyone
  @type lifetime :: :preview | :session | :saved
  @type rule :: :apply | :approve | :refuse
  @type t :: %__MODULE__{
          rules: %{audience() => rule()},
          max_lifetime: %{audience() => lifetime()},
          default_lifetime: lifetime()
        }
  defstruct rules: %{me: :apply, team: :approve, everyone: :approve},
            max_lifetime: %{me: :saved, team: :saved, everyone: :saved},
            default_lifetime: :preview

  @doc "A policy: the defaults, with the owner's overrides."
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    p = %__MODULE__{}

    p = %{
      p
      | rules: Map.merge(p.rules, Map.new(opts[:rules] || [])),
        max_lifetime: Map.merge(p.max_lifetime, Map.new(opts[:max_lifetime] || [])),
        default_lifetime: opts[:default_lifetime] || p.default_lifetime
    }

    unless Enum.all?(p.rules, fn {a, r} ->
             a in @audiences and r in [:apply, :approve, :refuse]
           end) and
             Enum.all?(p.max_lifetime, fn {a, l} -> a in @audiences and l in @lifetimes end) and
             p.default_lifetime in @lifetimes,
           do:
             raise(
               ArgumentError,
               "policy: audiences #{inspect(@audiences)}, lifetimes #{inspect(@lifetimes)}"
             )

    p
  end

  @doc """
  What happens to a change for `audience` asking for `lifetime` (nil: the
  default): `{:apply | :approve, lifetime}` or `{:refuse, reason}`.
  """
  @spec decide(t(), audience(), lifetime() | nil) ::
          {:apply | :approve, lifetime()} | {:refuse, atom()}
  def decide(%__MODULE__{} = p, audience, lifetime) do
    lifetime = lifetime || p.default_lifetime

    cond do
      audience not in @audiences -> {:refuse, :unknown_audience}
      lifetime not in @lifetimes -> {:refuse, :unknown_lifetime}
      p.rules[audience] == :refuse -> {:refuse, :audience_not_allowed}
      rank(lifetime) > rank(p.max_lifetime[audience]) -> {:refuse, :lifetime_too_long}
      true -> {p.rules[audience], lifetime}
    end
  end

  defp rank(l), do: Enum.find_index(@lifetimes, &(&1 == l))
end
