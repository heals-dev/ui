# The Ecto store's tests need Postgres: HEALS_UI_DB_URL, or the default
# below (heals' dev database server). Without one they are skipped.
url =
  System.get_env(
    "HEALS_UI_DB_URL",
    "postgres://heals:heals-dev-only@localhost:5433/heals_ui_test"
  )

Application.put_env(:heals_ui, HealsUI.TestRepo, url: url, pool_size: 2, log: false)

exclude =
  case HealsUI.TestRepo.__adapter__().storage_up(HealsUI.TestRepo.config()) do
    r when r in [:ok, {:error, :already_up}] ->
      []

    {:error, why} ->
      # CI sets HEALS_UI_REQUIRE_DB: there a missing database is a failure.
      if System.get_env("HEALS_UI_REQUIRE_DB") == "1",
        do: raise("no Postgres for the Ecto store's tests: #{inspect(why)}")

      IO.puts("No Postgres (#{inspect(why)}): skipping the Ecto store's tests")
      [:postgres]
  end

ExUnit.start(exclude: exclude)
