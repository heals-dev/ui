defmodule HealsUI.OwnerTest do
  use ExUnit.Case, async: true
  import Plug.Test
  import Plug.Conn

  alias HealsUI.{Change, Log, Owner, Patch}

  setup do
    name = :"log-#{System.unique_integer([:positive])}"
    start_supervised!({Log, name: name})
    opts = Owner.init(owner: &owner/1, log: name)
    %{log: name, opts: opts}
  end

  defp owner(conn) do
    case get_req_header(conn, "x-test-owner") do
      [id] -> {:ok, id}
      _ -> :error
    end
  end

  defp call(ctx, method, path, headers \\ [{"x-test-owner", "olga"}]) do
    conn = conn(method, path)
    conn = Enum.reduce(headers, conn, fn {k, v}, c -> put_req_header(c, k, v) end)
    Owner.call(conn, ctx.opts)
  end

  defp pending(ctx) do
    {:ok, c} =
      Log.record(
        %Change{
          by: "ann",
          audience: :everyone,
          state: :pending,
          lifetime: :saved,
          request: "<script>alert(1)</script>",
          patches: [%Patch{op: :hide, target: "a"}]
        },
        ctx.log
      )

    c
  end

  test "only the owner; the page carries no user text and a strict CSP", ctx do
    assert call(ctx, :get, "/", []).status == 403
    pending(ctx)
    conn = call(ctx, :get, "/")
    assert conn.status == 200
    refute conn.resp_body =~ "alert"
    assert [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "script-src 'self'" and csp =~ "frame-ancestors 'none'"
    assert call(ctx, :get, "/owner.js").resp_body =~ "textContent"
    refute call(ctx, :get, "/owner.js").resp_body =~ "innerHTML"
    assert call(ctx, :get, "/owner.css").status == 200
    assert call(ctx, :get, "/nope").status == 404
    assert_raise ArgumentError, fn -> Owner.init([]) end
  end

  test "the list, then approve, undo, reject", ctx do
    c = pending(ctx)
    body = Jason.decode!(call(ctx, :get, "/changes").resp_body)

    assert [%{"by" => "ann", "request" => "<script>alert(1)</script>", "state" => "pending"}] =
             body["changes"]

    write = [{"x-test-owner", "olga"}, {"x-heals-ui", "1"}, {"origin", "http://www.example.com"}]
    conn = call(ctx, :post, "/changes/#{c.id}/approve", write)
    assert %{"change" => %{"state" => "applied"}} = Jason.decode!(conn.resp_body)
    assert call(ctx, :post, "/changes/#{c.id}/approve", write).status == 409

    assert call(ctx, :post, "/changes/#{c.id}/undo", write).status == 200

    assert %{state: :undone, history: [_, {:applied, "olga", _}, {:undone, "olga", _}]} =
             Log.get(c.id, ctx.log)

    c2 = pending(ctx)
    assert call(ctx, :post, "/changes/#{c2.id}/reject", write).status == 200
    assert call(ctx, :post, "/changes/999/reject", write).status == 404
    assert call(ctx, :post, "/changes/abc/reject", write).status == 404
  end

  test "writes need the header and this origin", ctx do
    c = pending(ctx)
    me = {"x-test-owner", "olga"}
    assert call(ctx, :post, "/changes/#{c.id}/approve", [me]).status == 403

    assert call(ctx, :post, "/changes/#{c.id}/approve", [
             me,
             {"x-heals-ui", "1"},
             {"origin", "https://evil.example"}
           ]).status == 403

    assert %{state: :pending} = Log.get(c.id, ctx.log)
    # No Origin (same-origin fetches may omit it): the header suffices.
    assert call(ctx, :post, "/changes/#{c.id}/approve", [me, {"x-heals-ui", "1"}]).status == 200
  end

  test "a store failure is a 500, never a half-done state" do
    {:ok, agent} = HealsUI.TestStore.start()
    name = :"log-#{System.unique_integer([:positive])}"
    start_supervised!({Log, name: name, store: {HealsUI.TestStore, agent: agent}}, id: :ok_log)

    {:ok, c} =
      Log.record(%Change{by: "ann", audience: :everyone, state: :pending, lifetime: :saved}, name)

    failing = :"log-#{System.unique_integer([:positive])}"

    start_supervised!({Log, name: failing, store: {HealsUI.TestStore, agent: agent, fail: true}},
      id: :bad_log
    )

    opts = Owner.init(owner: fn _ -> {:ok, "olga"} end, log: failing)

    conn =
      conn(:post, "/changes/#{c.id}/approve")
      |> put_req_header("x-heals-ui", "1")
      |> Owner.call(opts)

    assert conn.status == 500
  end

  test "the SDK is served from the library" do
    conn = HealsUI.JS.call(conn(:get, "/heals-ui.js"), HealsUI.JS.init([]))
    assert conn.status == 200
    assert conn.resp_body == HealsUI.JS.source()
    assert conn.resp_body =~ "export function connect"
    assert ["text/javascript" <> _] = get_resp_header(conn, "content-type")
  end
end
