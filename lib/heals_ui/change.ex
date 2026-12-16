defmodule HealsUI.Change do
  @moduledoc """
  One recorded change: its patches, who asked (`by`), for whom (`audience`,
  and `scope`: the user or team it is for; nil for everyone), for how long
  (`lifetime`), the session it was asked in, and its state: `:applied`,
  `:pending` (waiting for the owner), `:undone`, `:rejected` or `:ended`
  (its session ended). `request` is what the user asked, kept for the owner.
  """
  alias HealsUI.Patch

  @type state :: :applied | :pending | :undone | :rejected | :ended
  @type t :: %__MODULE__{
          id: pos_integer() | nil,
          patches: [Patch.t()],
          by: String.t(),
          audience: HealsUI.Policy.audience(),
          scope: String.t() | nil,
          lifetime: HealsUI.Policy.lifetime(),
          session: String.t() | nil,
          state: state(),
          request: String.t(),
          history: [{state(), String.t(), DateTime.t()}]
        }
  defstruct [
    :id,
    :by,
    :audience,
    :scope,
    :lifetime,
    :session,
    :state,
    :request,
    patches: [],
    history: []
  ]

  @states %{
    "applied" => :applied,
    "pending" => :pending,
    "undone" => :undone,
    "rejected" => :rejected,
    "ended" => :ended
  }
  @audiences %{"me" => :me, "team" => :team, "everyone" => :everyone}
  @lifetimes %{"preview" => :preview, "session" => :session, "saved" => :saved}
  @ops Map.new(HealsUI.Surface.ops(), &{Atom.to_string(&1), &1})

  @doc "The change as a store keeps it (JSON-safe)."
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = c) do
    %{
      "id" => c.id,
      "patches" => Enum.map(c.patches, &Patch.to_wire/1),
      "by" => c.by,
      "audience" => to_s(c.audience),
      "scope" => c.scope,
      "lifetime" => to_s(c.lifetime),
      "session" => c.session,
      "state" => to_s(c.state),
      "request" => c.request,
      "history" =>
        Enum.map(c.history, fn {s, by, at} -> [to_s(s), by, DateTime.to_iso8601(at)] end)
    }
  end

  @doc "A change from `to_map/1`'s form; unknown names become nil, never new atoms."
  @spec from_map(map()) :: t()
  def from_map(%{} = m) do
    %__MODULE__{
      id: m["id"],
      patches: Enum.map(m["patches"] || [], &patch/1),
      by: m["by"],
      audience: @audiences[m["audience"]],
      scope: m["scope"],
      lifetime: @lifetimes[m["lifetime"]],
      session: m["session"],
      state: @states[m["state"]],
      request: m["request"],
      history: Enum.map(m["history"] || [], &event/1)
    }
  end

  defp patch(p) do
    %Patch{op: @ops[p["op"]], target: p["target"], text: p["text"], before: p["before"]}
  end

  defp event([s, by, at]) do
    {:ok, at, _} = DateTime.from_iso8601(at)
    {@states[s], by, at}
  end

  @doc "What a user's page gets: the patches and how long they last; not who asked or what."
  @spec to_wire(t()) :: map()
  def to_wire(%__MODULE__{} = c) do
    %{
      "id" => c.id,
      "patches" => Enum.map(c.patches, &Patch.to_wire/1),
      "audience" => to_s(c.audience),
      "lifetime" => to_s(c.lifetime),
      "state" => to_s(c.state)
    }
  end

  defp to_s(nil), do: nil
  defp to_s(a), do: Atom.to_string(a)
end
