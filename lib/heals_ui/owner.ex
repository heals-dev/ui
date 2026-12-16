defmodule HealsUI.Owner do
  @moduledoc """
  The owner's screen: the changes waiting for them, with what was asked and
  by whom, and the recent ones; approve, reject, undo. A Plug the app
  mounts behind its own owner sign-in:

      forward "/ui-owner", HealsUI.Owner, owner: &MyApp.Auth.ui_owner/1

  `owner` is a function of the conn: `{:ok, owner_id}` or anything else
  (403). Optional `log`.

  Users' text reaches this page, so the page shows it as text only (built
  with `textContent`, never markup), under a CSP that allows its own
  script and style and nothing else. Writes (`POST`) need the header
  `x-heals-ui: 1` and, when the browser sends one, an `Origin` of this
  host: another site can't make the owner's browser approve anything.

    * `GET /`: the page; `GET /owner.js`, `GET /owner.css`;
    * `GET /changes`: JSON, newest first, at most 200;
    * `POST /changes/:id/approve`, `/reject`, `/undo`.
  """
  @behaviour Plug

  import Plug.Conn

  alias HealsUI.{Change, Log}

  @csp "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; " <>
         "img-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
  @external_resource js = Path.join(__DIR__, "../../priv/owner/owner.js")
  @external_resource css = Path.join(__DIR__, "../../priv/owner/owner.css")
  @js File.read!(js)
  @css File.read!(css)
  @max 200

  @impl true
  def init(opts) do
    unless is_function(opts[:owner], 1), do: raise(ArgumentError, "owner: a function of the conn")
    opts
  end

  @impl true
  def call(conn, opts) do
    conn = headers(conn)

    case opts[:owner].(conn) do
      {:ok, owner} when is_binary(owner) -> route(conn, conn.method, conn.path_info, owner, opts)
      _ -> conn |> send_resp(403, "") |> halt()
    end
  end

  defp headers(conn) do
    conn
    |> put_resp_header("content-security-policy", @csp)
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header("cache-control", "no-store")
  end

  defp route(conn, "GET", [], _owner, _opts) do
    base =
      Enum.map_join(conn.script_name, fn seg ->
        "/" <> URI.encode(seg, &URI.char_unreserved?/1)
      end)

    page = """
    <!doctype html>
    <html lang="en"><head><meta charset="utf-8"><title>Interface changes</title>
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <link rel="stylesheet" href="#{base}/owner.css"></head>
    <body><main><h1>Interface changes</h1><p id="status"></p>
    <section><h2>Waiting for you</h2><ol id="pending"></ol></section>
    <section><h2>Recent</h2><ol id="recent"></ol></section></main>
    <script type="module" src="#{base}/owner.js" data-base="#{base}"></script></body></html>
    """

    conn |> put_resp_content_type("text/html") |> send_resp(200, page) |> halt()
  end

  defp route(conn, "GET", ["owner.js"], _owner, _opts),
    do: conn |> put_resp_content_type("text/javascript") |> send_resp(200, @js) |> halt()

  defp route(conn, "GET", ["owner.css"], _owner, _opts),
    do: conn |> put_resp_content_type("text/css") |> send_resp(200, @css) |> halt()

  defp route(conn, "GET", ["changes"], _owner, opts) do
    changes = (opts[:log] || Log) |> Log.all() |> Enum.take(@max) |> Enum.map(&owner_view/1)
    json(conn, 200, %{"changes" => changes})
  end

  defp route(conn, "POST", ["changes", id, action], owner, opts)
       when action in ["approve", "reject", "undo"] do
    with :ok <- same_origin(conn),
         {id, ""} when id > 0 <- Integer.parse(id) do
      log = opts[:log] || Log

      result =
        case action do
          "approve" -> Log.approve(id, owner, log)
          "reject" -> Log.reject(id, owner, log)
          "undo" -> Log.undo(id, owner, log)
        end

      case result do
        {:ok, c} -> json(conn, 200, %{"change" => owner_view(c)})
        {:error, :not_found} -> json(conn, 404, %{"error" => "not_found"})
        {:error, {:not, _, _}} -> json(conn, 409, %{"error" => "state_changed"})
        {:error, _} -> json(conn, 500, %{"error" => "not_kept"})
      end
    else
      :forbidden -> json(conn, 403, %{"error" => "cross_site"})
      _ -> json(conn, 404, %{"error" => "not_found"})
    end
  end

  defp route(conn, _method, _path, _owner, _opts), do: conn |> send_resp(404, "") |> halt()

  defp same_origin(conn) do
    origin = get_req_header(conn, "origin")

    cond do
      get_req_header(conn, "x-heals-ui") != ["1"] -> :forbidden
      origin == [] -> :ok
      origin == [own_origin(conn)] -> :ok
      true -> :forbidden
    end
  end

  defp own_origin(conn) do
    default =
      (conn.scheme == :https and conn.port == 443) or (conn.scheme == :http and conn.port == 80)

    "#{conn.scheme}://#{conn.host}" <> if(default, do: "", else: ":#{conn.port}")
  end

  defp owner_view(%Change{} = c) do
    c
    |> Change.to_map()
    |> Map.take(~w(id patches by audience scope lifetime state request history))
  end

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
    |> halt()
  end
end
