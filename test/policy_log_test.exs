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

    {:ok, mine} =
      Log.record(
        %Change{by: "ann", audience: :me, scope: "ann", state: :applied, lifetime: :saved},
        log
      )

    {:ok, team} =
      Log.record(
        %Change{by: "ann", audience: :team, scope: "ops", state: :pending, lifetime: :saved},
        log
      )

    {:ok, all} =
      Log.record(%Change{by: "bob", audience: :everyone, state: :applied, lifetime: :saved}, log)

    assert [mine.id, all.id] == Enum.map(Log.active(%{user: "ann", teams: ["ops"]}, log), & &1.id)
    assert [all.id] == Enum.map(Log.active(%{user: "cid", teams: []}, log), & &1.id)

    assert {:ok, %{state: :applied}} = Log.approve(team.id, "owner", log)
    assert length(Log.active(%{user: "ann", teams: ["ops"]}, log)) == 3
    assert {:error, {:not, :pending, :applied}} = Log.approve(team.id, "owner", log)

    assert {:ok, %{state: :undone, history: h}} = Log.undo(mine.id, "ann", log)
    assert [{:applied, "ann", _}, {:undone, "ann", _}] = h
    assert {:error, :not_found} = Log.undo(999, "ann", log)

    {:ok, pending} =
      Log.record(%Change{by: "ann", audience: :everyone, state: :pending, lifetime: :saved}, log)

    assert {:ok, %{state: :rejected}} = Log.reject(pending.id, "owner", log)
    assert %Change{state: :rejected} = Log.get(pending.id, log)
    assert [_ | _] = Log.all(log)
  end

  test "preview changes never show on load; session ones until the session ends" do
    log = start_supervised!({Log, name: :"log-#{System.unique_integer([:positive])}"})
    me = %{user: "ann", teams: [], session: "s1"}

    {:ok, _} =
      Log.record(
        %Change{
          by: "ann",
          audience: :me,
          scope: "ann",
          state: :applied,
          lifetime: :preview,
          session: "s1"
        },
        log
      )

    {:ok, sess} =
      Log.record(
        %Change{
          by: "ann",
          audience: :me,
          scope: "ann",
          state: :applied,
          lifetime: :session,
          session: "s1"
        },
        log
      )

    {:ok, _} =
      Log.record(
        %Change{
          by: "ann",
          audience: :me,
          scope: "ann",
          state: :applied,
          lifetime: :session,
          session: "s2"
        },
        log
      )

    assert length(Log.active(me, log)) == 2
    assert Log.end_session("s1", log) == 2
    assert [%{session: "s2"}] = Log.active(me, log)
    assert %Change{state: :ended} = Log.get(sess.id, log)
    assert Log.end_session("s1", log) == 0
  end

  test "finished in-memory changes are dropped past max_unsaved, oldest first; no registry is fine" do
    log =
      start_supervised!(
        {Log, name: :"log-#{System.unique_integer([:positive])}", max_unsaved: 2, registry: :none}
      )

    ids =
      for _ <- 1..4 do
        {:ok, c} =
          Log.record(
            %Change{by: "a", audience: :me, scope: "a", state: :applied, lifetime: :preview},
            log
          )

        {:ok, _} = Log.undo(c.id, "a", log)
        c.id
      end

    {:ok, _} =
      Log.record(
        %Change{by: "a", audience: :me, scope: "a", state: :applied, lifetime: :preview},
        log
      )

    assert log |> Log.all() |> Enum.map(& &1.id) |> Enum.sort() ==
             Enum.drop(ids, 2) ++ [List.last(ids) + 1]

    refute Log.visible?(%Change{state: :pending}, %{user: "a", teams: []})
    refute Log.for?(%Change{audience: nil}, %{user: "a", teams: []})
  end

  test "the per-user limit counts a minute and sweeps old minutes" do
    user = "limit-#{System.unique_integer([:positive])}"
    assert :ok = HealsUI.Limit.take(user, 2)
    assert :ok = HealsUI.Limit.take(user, 2)
    assert {:error, :rate_limited} = HealsUI.Limit.take(user, 2)
    send(HealsUI.Limit, :sweep)
    # The sweep ran (the call queues behind it); this minute is kept.
    _ = :sys.get_state(HealsUI.Limit)
    assert {:error, :rate_limited} = HealsUI.Limit.take(user, 2)
  end
end
