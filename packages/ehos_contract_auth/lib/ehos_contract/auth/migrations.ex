defmodule EhosContract.Auth.Migrations do
  @moduledoc """
  The tables this package owns, as a migration a consumer calls — the shape of
  `EhosContract.Migrations`, for the reason it gives: a library that owns storage
  ships the migration for it.

      mix ecto.gen.migration add_ehos_contract_auth

      defmodule MyApp.Repo.Migrations.AddEhosContractAuth do
        use Ecto.Migration

        def up, do: EhosContract.Auth.Migrations.up()
        def down, do: EhosContract.Auth.Migrations.down()
      end

  A later release that raises `current_version/0` is another generated migration
  calling `up(version: n)`, never an edit to the one above.

  The version is recorded in a comment on `ehos_contract_auth_keys`, as the engine
  records its own on `ehos_contract_events` — and, like it, through the connection's
  `search_path` rather than in `public` by name, so the tables work in a schema of the
  application's own ("In a schema other than `public`" in `EhosContract.Migrations`).

  **`EhosContract.Auth` does not start on storage at another version.** Below
  `current_version/0`, each call would fail on a column this release writes and the
  database lacks. Each version also records the oldest release that runs on it, as
  the comment of `ehos_contract_auth_decisions`: a version that only adds keeps the
  one of the version before it. On a newer version, this release starts when that
  record names this version or an older one, and logs a warning. Version 5 only adds,
  so it records version 4. Run the migration before you deploy the release that needs it.
  """

  use Ecto.Migration

  require Logger

  @initial_version 1
  @current_version 5

  # The oldest version that runs on storage at each version, where it is not the
  # version itself: a version that only adds keeps the one before it (#769).
  @oldest_runs_on %{5 => 4}

  # In `current_schema()`, where `CREATE TABLE` puts the tables, and not the first
  # match on the path, as `EhosContract.Migrations.migrated_version/0` reads its own.
  @version_query """
  SELECT pg_catalog.obj_description(pg_class.oid, 'pg_class')
  FROM pg_class
  JOIN pg_namespace ON pg_namespace.oid = pg_class.relnamespace
  WHERE pg_class.relname IN ('ehos_contract_auth_keys', 'eh_os_contract_auth_keys')
  AND pg_namespace.nspname = current_schema()
  """

  @oldest_query """
  SELECT pg_catalog.obj_description(pg_class.oid, 'pg_class')
  FROM pg_class
  JOIN pg_namespace ON pg_namespace.oid = pg_class.relnamespace
  WHERE pg_class.relname = 'ehos_contract_auth_decisions'
  AND pg_namespace.nspname = current_schema()
  """

  @doc "The oldest version this module can create."
  @spec initial_version() :: pos_integer()
  def initial_version, do: @initial_version

  @doc "The version `up/1` migrates to when no version is given."
  @spec current_version() :: pos_integer()
  def current_version, do: @current_version

  @doc """
  Runs every version between what the database has and `:version`, which defaults
  to `current_version/0`. A database already there is left alone.
  """
  @spec up(keyword()) :: :ok
  def up(opts \\ []) when is_list(opts) do
    target = Keyword.get(opts, :version, @current_version)
    # What the host queued before this call has to have run before the version is
    # read: a `CREATE SCHEMA` or `SET search_path` changes which schema it is read in.
    flush()
    recorded = migrated_version()

    if recorded < target, do: change(max(recorded + 1, @initial_version)..target, :up), else: :ok
  end

  @doc """
  Rolls back from what the database has down to and including `:version`, which
  defaults to `initial_version/0`: the package's storage dropped entirely.
  """
  @spec down(keyword()) :: :ok
  def down(opts \\ []) when is_list(opts) do
    target = Keyword.get(opts, :version, @initial_version)
    flush()
    recorded = migrated_version()

    if recorded >= target, do: change(recorded..target//-1, :down), else: :ok
  end

  @doc "The version the database is at, or `0` when the package's storage is absent."
  @spec migrated_version() :: non_neg_integer()
  def migrated_version do
    case repo().query(@version_query, [], log: false) do
      {:ok, %{rows: [[version]]}} when is_binary(version) -> String.to_integer(version)
      _ -> 0
    end
  end

  # Refuses to start on storage at another version than `current_version/0`, unless a
  # newer version records this one or an older as the oldest that runs on it (#769).
  # Called when `EhosContract.Auth.Keys` starts, with the host's repo, outside any
  # migration. Raises `ArgumentError` naming both versions and what to do; an error of
  # the database raises as itself.
  @doc false
  @spec check!(module()) :: :ok
  def check!(repo) do
    case read!(repo, @version_query) do
      nil ->
        raise ArgumentError,
              "the database has no ehos_contract_auth storage in its current schema: add a " <>
                "migration calling EhosContract.Auth.Migrations.up() and run it"

      recorded when recorded < @current_version ->
        raise ArgumentError,
              "the database's ehos_contract_auth storage is at version #{recorded}, and " <>
                "this release needs version #{@current_version}: add a migration calling " <>
                "EhosContract.Auth.Migrations.up(version: #{@current_version}) and run it"

      recorded when recorded > @current_version ->
        newer!(repo, recorded)

      @current_version ->
        :ok
    end
  end

  # Storage of a version before 4 records no oldest release, so it is its own.
  defp newer!(repo, recorded) do
    case read!(repo, @oldest_query) || recorded do
      oldest when oldest <= @current_version ->
        Logger.warning(
          "the database's ehos_contract_auth storage is at version #{recorded}, newer than " <>
            "version #{@current_version}, which this release knows; it records that " <>
            "version #{oldest} and later run on it, so this release starts"
        )

      _newer ->
        raise ArgumentError,
              "the database's ehos_contract_auth storage is at version #{recorded}, newer " <>
                "than version #{@current_version}, which this release of ehos_contract_auth " <>
                "knows: run the release that migrated it, or roll the storage back with " <>
                "EhosContract.Auth.Migrations.down(version: #{@current_version + 1}) from " <>
                "that release"
    end
  end

  defp read!(repo, query) do
    case repo.query!(query, [], log: false) do
      %{rows: [[value]]} when is_binary(value) -> String.to_integer(value)
      _no_table_or_no_comment -> nil
    end
  end

  defp change(range, direction) do
    for index <- range do
      [__MODULE__, "V" <> String.pad_leading(to_string(index), 2, "0")]
      |> Module.concat()
      |> apply(direction, [])
    end

    case direction do
      :up -> record_version(Enum.max(range))
      :down -> record_version(Enum.min(range) - 1)
    end
  end

  defp record_version(0), do: :ok

  # Versions 1 to 3 are recorded on the table's name until V04 renamed it (#428).
  defp record_version(version) when version < 4 do
    execute("COMMENT ON TABLE eh_os_contract_auth_keys IS '#{version}'")
  end

  defp record_version(version) do
    execute("COMMENT ON TABLE ehos_contract_auth_keys IS '#{version}'")
    oldest = Map.get(@oldest_runs_on, version, version)
    execute("COMMENT ON TABLE ehos_contract_auth_decisions IS '#{oldest}'")
  end
end
