defmodule HealsUI.PolicyLogTest do
  use ExUnit.Case, async: true

  alias HealsUI.{Change, Log, Policy}

  test "by default: for me at once, for others the owner decides; lifetimes capped" do
    p = Policy.new()
    assert {:apply, :preview} = Policy.decide(p, :me, nil)
    assert {:apply, :saved} = Policy.decide(p, :me, :saved)
    assert {:approve, :session} = Policy.decide(p, :everyone, :session)

    p =
      Policy.new(
        rules: [everyone: :refuse],
        max_lifetime: [team: :session],
        default_lifetime: :session
      )

    assert {:refuse, :audience_not_allowed} = Policy.decide(p, :everyone, nil)
    assert {:refuse, :lifetime_too_long} = Policy.decide(p, :team, :saved)
    assert {:approve, :session} = Policy.decide(p, :team, nil)
    assert {:refuse, :unknown_audience} = Policy.decide(p, :world, nil)
    assert {:refuse, :unknown_lifetime} = Policy.decide(p, :me, :forever)

    assert_raise ArgumentError, fn -> Policy.new(rules: [me: :sure]) end
  end

  test "the log keeps every change and its history; only applied ones show" do
    log = start_supervised!({Log, name: :"log-#{System.unique_integer([:positive])}"})
    mine = Log.record(%Change{by: "ann", audience: :me, scope: "ann", state: :applied}, log)
    team = Log.record(%Change{by: "ann", audience: :team, scope: "ops", state: :pending}, log)
    all = Log.record(%Change{by: "bob", audience: :everyone, state: :applied}, log)

    assert [mine.id, all.id] == Enum.map(Log.active(%{user: "ann", teams: ["ops"]}, log), & &1.id)
    assert [all.id] == Enum.map(Log.active(%{user: "cid", teams: []}, log), & &1.id)

    assert {:ok, %{state: :applied}} = Log.approve(team.id, "owner", log)
    assert length(Log.active(%{user: "ann", teams: ["ops"]}, log)) == 3
    assert {:error, {:not, :pending, :applied}} = Log.approve(team.id, "owner", log)

    assert {:ok, %{state: :undone, history: h}} = Log.undo(mine.id, "ann", log)
    assert [{:applied, "ann", _}, {:undone, "ann", _}] = h
    assert {:error, :not_found} = Log.undo(999, "ann", log)

    pending = Log.record(%Change{by: "ann", audience: :everyone, state: :pending}, log)
    assert {:ok, %{state: :rejected}} = Log.reject(pending.id, "owner", log)
    assert %Change{state: :rejected} = Log.get(pending.id, log)
  end
end
