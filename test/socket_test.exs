defmodule HealsUI.SocketTest do
  use ExUnit.Case, async: true

  alias AgentKit.Model.Scripted
  alias HealsUI.{Change, Log, Patch, Socket, Surface}

  @surface Surface.new!(%{
             "orders.title" => %{label: "Orders heading", ops: [:set_text]},
             "orders.failed" => %{label: "Failed orders", ops: [:hide, :show]}
           })

  setup do
    name = :"log-#{System.unique_integer([:positive])}"
    start_supervised!({Log, name: name})
    user = "u#{System.unique_integer([:positive])}"
    %{log: name, user: user}
  end

  defp model(json),
    do:
      {Scripted,
       [script: fn _ -> {:ok, %{text: json, tool_calls: [], usage: %{input: 1, output: 1}}} end]}

  @hide ~s({"patches": [{"op": "hide", "target": "orders.failed"}]})

  defp connect(ctx, more \\ []) do
    config =
      Keyword.merge([surface: @surface, model: model(@hide), log: ctx.log], more[:config] || [])

    args = %{
      user: more[:user] || ctx.user,
      teams: more[:teams] || ["ops"],
      session: "s1",
      config: config
    }

    {:push, {:text, hello}, s} = Socket.init(args)
    {Jason.decode!(hello), s}
  end

  defp send_in(s, m), do: Socket.handle_in({Jason.encode!(m), opcode: :text}, s)

  defp pushed({:push, {:text, t}, s}), do: {Jason.decode!(t), s}

  # The task's reply arrives in this (the socket's) process.
  defp await(s) do
    receive do
      {ref, _} = msg when is_reference(ref) -> pushed(Socket.handle_info(msg, s))
    after
      2_000 -> flunk("no reply")
    end
  end

  test "hello carries what the page shows, minus changes the surface lost", ctx do
    keep = %Change{
      by: ctx.user,
      audience: :me,
      scope: ctx.user,
      state: :applied,
      lifetime: :saved,
      patches: [%Patch{op: :hide, target: "orders.failed"}]
    }

    {:ok, kept} = Log.record(keep, ctx.log)
    {:ok, _} = Log.record(%{keep | patches: [%Patch{op: :hide, target: "gone.element"}]}, ctx.log)

    {hello, _} = connect(ctx)

    assert %{"t" => "hello", "changes" => [%{"id" => id, "patches" => [%{"op" => "hide"}]}]} =
             hello

    assert id == kept.id
  end

  test "ask: one at a time, then the result; the change is the user's", ctx do
    {_, s} = connect(ctx)
    {:ok, s} = send_in(s, %{t: "ask", ref: 1, request: "hide failed", lifetime: "saved"})

    assert {%{"t" => "error", "error" => "busy"}, s} =
             pushed(send_in(s, %{t: "ask", ref: 2, request: "x"}))

    assert {%{"t" => "result", "ref" => 1, "change" => %{"state" => "applied", "id" => id}}, s} =
             await(s)

    assert %Change{by: by, session: "s1"} = Log.get(id, ctx.log)
    assert by == ctx.user

    # Another page of the same user hears it applied.
    assert_received {:heals_ui, _, %Change{id: ^id}} = msg
    assert {%{"t" => "apply", "change" => %{"id" => ^id}}, s} = pushed(Socket.handle_info(msg, s))

    # Their own change they may undo; the page hears it go.
    assert {%{"t" => "result", "undone" => ^id}, s} =
             pushed(send_in(s, %{t: "undo", ref: 3, change: id}))

    assert_received {:heals_ui, _, %Change{id: ^id, state: :undone}} = msg
    assert {%{"t" => "remove", "id" => ^id}, _} = pushed(Socket.handle_info(msg, s))
  end

  test "bad frames, audiences, teams, pages, and errors come back by ref", ctx do
    {_, s} = connect(ctx)

    assert {%{"error" => "bad_frame"}, s} =
             pushed(Socket.handle_in({"not json", opcode: :text}, s))

    assert {%{"error" => "bad_frame"}, s} = pushed(Socket.handle_in({"x", opcode: :binary}, s))

    assert {%{"error" => "bad_audience"}, s} =
             pushed(send_in(s, %{t: "ask", ref: 1, request: "x", audience: "world"}))

    assert {%{"error" => "bad_lifetime"}, s} =
             pushed(send_in(s, %{t: "ask", ref: 1, request: "x", lifetime: "forever"}))

    assert {%{"error" => "bad_request"}, s} = pushed(send_in(s, %{t: "ask", ref: 1, request: 5}))

    assert {%{"error" => "bad_page"}, s} =
             pushed(
               send_in(s, %{t: "ask", ref: 1, request: "x", page: String.duplicate("a", 20_001)})
             )

    {:ok, s} = send_in(s, %{t: "ask", ref: 4, request: "x", audience: "team", scope: "finance"})
    assert {%{"ref" => 4, "error" => "not_your_team"}, s} = await(s)

    {:ok, s} =
      send_in(s, %{t: "ask", ref: 5, request: "x", audience: "everyone", lifetime: "saved"})

    assert {%{"ref" => 5, "change" => %{"state" => "pending"}}, _} = await(s)
  end

  test "model failures, crashed asks and refusals", ctx do
    down = {Scripted, [script: fn _ -> {:error, :down} end]}
    {_, s} = connect(ctx, config: [model: down])
    {:ok, s} = send_in(s, %{t: "ask", ref: 1, request: "x"})
    assert {%{"error" => "model_failed"}, s} = await(s)

    {_, s2} = connect(ctx, config: [policy: HealsUI.Policy.new(rules: [me: :refuse])])
    {:ok, s2} = send_in(s2, %{t: "ask", ref: 1, request: "x"})
    assert {%{"error" => "refused: audience_not_allowed"}, _} = await(s2)

    bad = ~s({"patches": [{"op": "hide", "target": "nope"}]})
    {_, s3} = connect(ctx, config: [model: model(bad)])
    {:ok, s3} = send_in(s3, %{t: "ask", ref: 1, request: "x"})
    assert {%{"error" => "invalid_patch"}, _} = await(s3)

    ref = make_ref()
    s = %{s | ask: {ref, 9}}

    assert {%{"ref" => 9, "error" => "failed"}, %{ask: nil}} =
             pushed(Socket.handle_info({:DOWN, ref, :process, self(), :boom}, s))
  end

  test "users can't undo others' changes, and asks are rate-limited per user", ctx do
    {:ok, theirs} =
      Log.record(
        %Change{by: "bob", audience: :everyone, state: :applied, lifetime: :saved},
        ctx.log
      )

    {_, s} = connect(ctx, config: [asks_per_minute: 1])

    assert {%{"error" => "not_yours"}, s} =
             pushed(send_in(s, %{t: "undo", ref: 1, change: theirs.id}))

    assert {%{"error" => "not_yours"}, s} =
             pushed(send_in(s, %{t: "undo", ref: 1, change: 999_999}))

    {:ok, s} = send_in(s, %{t: "ask", ref: 2, request: "x"})
    {%{"change" => %{"id" => id}}, s} = await(s)

    assert {%{"error" => "rate_limited"}, s} =
             pushed(send_in(s, %{t: "ask", ref: 3, request: "x"}))

    {:ok, _} = Log.undo(id, "owner", ctx.log)

    assert {%{"error" => "not_applied"}, _} =
             pushed(send_in(s, %{t: "undo", ref: 4, change: id}))
  end

  test "broadcasts for other users, other logs or pending changes are ignored", ctx do
    {_, s} = connect(ctx)
    other = %Change{id: 1, by: "bob", audience: :me, scope: "bob", state: :applied}
    assert {:ok, _} = Socket.handle_info({:heals_ui, ctx.log, other}, s)
    assert {:ok, _} = Socket.handle_info({:heals_ui, :elsewhere, other}, s)
    pending = %Change{id: 2, by: "bob", audience: :team, scope: "ops", state: :pending}
    assert {:ok, _} = Socket.handle_info({:heals_ui, ctx.log, pending}, s)
    assert {:ok, _} = Socket.handle_info(:other, s)
    assert :ok = Socket.terminate(:normal, s)
  end
end
