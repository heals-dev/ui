defmodule HealsUI.Store do
  @moduledoc """
  Where the log keeps the changes that outlive the process: every `:saved`
  change, and every change that ever waited for the owner (so a restart
  never loses one the owner hasn't seen). `preview` and `session` changes
  that applied at once are kept in memory only.

  The app gives its own store: `{module, opts}` as the log's `store:`
  option. `HealsUI.Store.Ecto` keeps them in the app's database. Without a
  store, nothing outlives the process.
  """
  alias HealsUI.Change

  @doc "Every change kept, any order."
  @callback all(opts :: keyword()) :: [Change.t()]

  @doc "Keeps a change (inserted, or replacing the one with its id)."
  @callback put(Change.t(), opts :: keyword()) :: :ok | {:error, term()}
end
