if Code.ensure_loaded?(Ecto.Adapters.SQL) do
  defmodule HealsUI.Store.Ecto do
    @moduledoc """
    Keeps changes in the app's Postgres, through its Ecto repo: one row a
    change, its `HealsUI.Change.to_map/1` as `jsonb`. Options: `repo:` (the
    app's repo), `table:` (default `heals_ui_changes`).

    The table comes from the app's own migration:

        defmodule MyApp.Repo.Migrations.HealsUI do
          use Ecto.Migration
          def change, do: HealsUI.Store.Ecto.Migration.change()
        end

    Needs `ecto_sql` (an optional dependency of heals_ui) and Postgres.
    """
    @behaviour HealsUI.Store

    alias Ecto.Adapters.SQL
    alias HealsUI.Change

    @table ~r/\A[a-z_][a-z0-9_]{0,62}\z/

    @impl true
    def all(opts) do
      %{rows: rows} =
        SQL.query!(opts[:repo], "SELECT data FROM #{table(opts)} ORDER BY id", [])

      Enum.map(rows, fn [data] -> Change.from_map(data) end)
    end

    @impl true
    def put(%Change{id: id} = c, opts) when is_integer(id) do
      sql = """
      INSERT INTO #{table(opts)} (id, data, updated_at) VALUES ($1, $2, now())
      ON CONFLICT (id) DO UPDATE SET data = EXCLUDED.data, updated_at = now()
      """

      case SQL.query(opts[:repo], sql, [id, Change.to_map(c)]) do
        {:ok, _} -> :ok
        {:error, e} -> {:error, e}
      end
    end

    @doc false
    def table(opts) do
      t = opts[:table] || "heals_ui_changes"
      if t =~ @table, do: t, else: raise(ArgumentError, "table: a plain SQL name")
    end

    defmodule Migration do
      @moduledoc "The table `HealsUI.Store.Ecto` writes, for the app's migration."
      use Ecto.Migration

      @doc "Creates the table (`table`: default `heals_ui_changes`)."
      def change(table \\ "heals_ui_changes") do
        create table(table, primary_key: false) do
          add(:id, :bigint, primary_key: true)
          add(:data, :map, null: false)
          add(:updated_at, :utc_datetime_usec, null: false)
        end
      end
    end
  end
end
