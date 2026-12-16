defmodule HealsUI.JS do
  @moduledoc """
  Serves the browser SDK (`sdk/js/heals-ui.js`, built into the library), so
  an app needn't copy it out of `deps/`:

      get "/heals-ui.js", to: HealsUI.JS

  The page then imports `connect` from that path.
  """
  @behaviour Plug

  import Plug.Conn

  @external_resource path = Path.join(__DIR__, "../../sdk/js/heals-ui.js")
  @source File.read!(path)
  @etag "\"" <> Base.encode16(:crypto.hash(:sha256, @source), case: :lower) <> "\""

  @doc "The SDK's source."
  @spec source() :: String.t()
  def source, do: @source

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    conn
    |> put_resp_content_type("text/javascript")
    |> put_resp_header("etag", @etag)
    |> put_resp_header("x-content-type-options", "nosniff")
    |> send_resp(200, @source)
    |> halt()
  end
end
