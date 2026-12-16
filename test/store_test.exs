defmodule HealsUI.StoreTest do
  use ExUnit.Case, async: true

  alias Ecto.Adapters.SQL
  alias HealsUI.{Change, Log, Patch, TestRepo, TestStore}
  alias HealsUI.Store.Ecto, as: EctoStore

  defp log(store_opts) do
    start_supervised!(
      {Log, name: :"log-#{System.unique_integer([:positive])}", store: {TestStore, store_opts}},
      id: make_ref()
    )
  end

  defp change(more),
    do:
      struct!(
        %Change{
          by: "ann",
          audience: :me,
          scope: "ann",
          state: :applied,
          lifetime: :saved,
          request: "hide it",
          patches: [%Patch{op: :hide, target: "orders.failed"}]
        },
        more
      )

  test "a change survives its map form" do
    {:ok, agent} = TestStore.start()
    l = log(agent: agent)
    {:ok, c} = Log.record(change(patches: [%Patch{op: :set_text, target: "t", text: "Hi"}]), l)
    assert Change.from_map(Change.to_map(c)) == c
    assert %{"id" => _, "patches" => [_], "state" => "applied"} = w = Change.to_wire(c)
    refute Map.has_key?(w, "by") or Map.has_key?(w, "request")
  end

  test "saved changes and those that waited are kept and loaded at start; others aren't" do
    {:ok, agent} = TestStore.start()
    l = log(agent: agent)
    {:ok, saved} = Log.record(change([]), l)

    {:ok, waited} =
      Log.record(change(state: :pending, lifetime: :preview, audience: :everyone), l)

    {:ok, _brief} = Log.record(change(lifetime: :session, session: "s"), l)
    {:ok, _} = Log.approve(waited.id, "owner", l)

    assert agent |> Agent.get(& &1) |> Map.keys() |> Enum.sort() == [saved.id, waited.id]
    assert %{state: :applied} = Agent.get(agent, & &1[waited.id])

    # A new log carries on from the store, ids after the last.
    again = log(agent: agent)
    assert [%{id: id}] = Log.active(%{user: "ann", teams: []}, again)
    assert id == saved.id
    {:ok, next} = Log.record(change([]), again)
    assert next.id == waited.id + 1
  end

  test "a change the store won't keep isn't recorded" do
    {:ok, agent} = TestStore.start()
    l = log(agent: agent, fail: true)
    assert {:error, {:store, :disk_full}} = Log.record(change([]), l)
    assert Log.all(l) == []
    {:ok, c} = Log.record(change(lifetime: :preview), l)
    assert {:ok, _} = Log.undo(c.id, "ann", l)

    {:ok, p} = Log.record(change(lifetime: :preview, state: :pending), log(agent: agent))
    assert p.id == 1
  end

  test "a store that fails on a move keeps the old state" do
    {:ok, agent} = TestStore.start()
    ok = log(agent: agent)
    {:ok, c} = Log.record(change([]), ok)
    failing = log(agent: agent, fail: true)
    assert {:error, {:store, :disk_full}} = Log.undo(c.id, "ann", failing)
    assert %{state: :applied} = Log.get(c.id, failing)
  end

  describe "Ecto" do
    @describetag :postgres

    setup do
      repo = TestRepo
      table = "heals_ui_changes_#{System.unique_integer([:positive])}"

      Ecto.Migrator.with_repo(repo, fn _ -> :ok end)
      start_supervised!(repo)
      SQL.query!(repo, "DROP TABLE IF EXISTS #{table}", [])

      Ecto.Migrator.run(repo, [{System.unique_integer([:positive]), migration(table)}], :up,
        all: true,
        log: false
      )

      on_exit(fn ->
        {:ok, _, _} =
          Ecto.Migrator.with_repo(repo, fn r ->
            SQL.query!(r, "DROP TABLE IF EXISTS #{table}", [])
          end)
      end)

      %{opts: [repo: repo, table: table]}
    end

    defp migration(table) do
      mod = Module.concat(HealsUI.TestMigration, table)

      unless Code.ensure_loaded?(mod) do
        Module.create(
          mod,
          quote do
            use Ecto.Migration
            def change, do: HealsUI.Store.Ecto.Migration.change(unquote(table))
          end,
          Macro.Env.location(__ENV__)
        )
      end

      mod
    end

    test "keeps changes in the app's Postgres", %{opts: opts} do
      l =
        start_supervised!(
          {Log, name: :"log-#{System.unique_integer([:positive])}", store: {EctoStore, opts}},
          id: make_ref()
        )

      {:ok, c} = Log.record(change([]), l)
      {:ok, _} = Log.undo(c.id, "ann", l)
      assert [%Change{state: :undone, history: [_, _]} = back] = EctoStore.all(opts)
      assert back.patches == c.patches
      assert_raise ArgumentError, fn -> EctoStore.all(table: "x; drop", repo: nil) end
    end
  end
end
