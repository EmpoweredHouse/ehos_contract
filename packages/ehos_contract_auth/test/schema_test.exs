defmodule EhosContract.Auth.SchemaTest.Host do
  @moduledoc "A host's migration, as the moduledoc of `EhosContract.Auth.Migrations` tells one to write."

  use Ecto.Migration

  def up, do: EhosContract.Auth.Migrations.up()
  def down, do: EhosContract.Auth.Migrations.down()
end

defmodule EhosContract.Auth.SchemaTest.HostCreatingSchema do
  @moduledoc """
  A host's migration that creates its schema itself, queued before the package's: the
  first schema of the repo's `search_path`, which does not exist until it runs.
  """

  use Ecto.Migration

  def up do
    [[path]] = repo().query!("SHOW search_path").rows
    [schema | _] = String.split(path, ", ")
    execute "CREATE SCHEMA #{schema}"
    EhosContract.Auth.Migrations.up()
  end

  def down, do: EhosContract.Auth.Migrations.down()
end

defmodule EhosContract.Auth.SchemaTest.HostAtV03 do
  @moduledoc "A host that migrated before V04 renamed the tables (#428), then upgrades."

  use Ecto.Migration

  def up, do: EhosContract.Auth.Migrations.up(version: 3)
  def down, do: EhosContract.Auth.Migrations.down()
end

defmodule EhosContract.Auth.SchemaTest.HostToV04 do
  @moduledoc "The host's upgrade to V04, a migration of its own."

  use Ecto.Migration

  def up, do: EhosContract.Auth.Migrations.up(version: 4)
  def down, do: EhosContract.Auth.Migrations.down(version: 4)
end

defmodule EhosContract.Auth.SchemaTest.HostToV06 do
  @moduledoc "A host's upgrade to a version a newer release has, run on this one."

  use Ecto.Migration

  def up, do: EhosContract.Auth.Migrations.up(version: 6)
  def down, do: EhosContract.Auth.Migrations.down(version: 6)
end

defmodule EhosContract.Auth.SchemaTest.HostDownToV06 do
  @moduledoc "A host's migration that rolls back to a version above the storage's."

  use Ecto.Migration

  def up, do: EhosContract.Auth.Migrations.down(version: 6)
  def down, do: :ok
end

defmodule EhosContract.Auth.SchemaTest.HostDownToV00 do
  @moduledoc "A host's migration that rolls back below the first version."

  use Ecto.Migration

  def up, do: EhosContract.Auth.Migrations.down(version: 0)
  def down, do: :ok
end

defmodule EhosContract.Auth.SchemaTest do
  @moduledoc """
  Issue #51: **the package's tables in a schema other than `public`**, as EHOS gives
  an application one. The schema belongs to an owner role that
  runs the migrations and has no `CREATE` on `public`. The application runs as a
  second role with `SELECT`, `INSERT`, `UPDATE` and `DELETE` on the schema's tables
  and `USAGE` on its sequences, by default privileges, and nothing else. Both reach
  the schema only through the connection's `search_path`.

  `public` of this database already holds the package's tables at their current version, and
  that is what the defect hid behind: the version was read from `public` by name.

  Migrations commit, so the setup runs on a connection of its own as the database's
  superuser, outside the sandbox. Roles belong to the whole cluster, so each test's
  are named at random and dropped with its schema.
  """

  use EhosContract.Auth.KeyCase, async: false

  alias EhosContract.{Actor, Auth, Authorizer}
  alias EhosContract.Auth.{Keys, SchemaRepo, TestRepo}

  alias EhosContract.Auth.SchemaTest.{
    Host,
    HostAtV03,
    HostCreatingSchema,
    HostDownToV00,
    HostDownToV06,
    HostToV04,
    HostToV06
  }

  @tables [
    "ehos_contract_auth_decisions",
    "ehos_contract_auth_keys",
    "ehos_contract_auth_session_credentials",
    "ehos_contract_auth_sessions",
    "schema_migrations"
  ]

  setup do
    schema =
      "ehos_contract_auth_schema_" <> Base.encode16(:crypto.strong_rand_bytes(4), case: :lower)

    owner = schema <> "_owner"
    app = schema <> "_app"
    password = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)

    # Before anything is created, so a failure halfway leaves nothing behind.
    on_exit(fn -> drop!(schema, [owner, app]) end)

    admin!([
      "CREATE ROLE #{owner} LOGIN PASSWORD '#{password}'",
      "CREATE ROLE #{app} LOGIN PASSWORD '#{password}'"
    ])

    # What EHOS's operator and its grants Job do.
    admin!([
      "CREATE SCHEMA #{schema} AUTHORIZATION #{owner}",
      "GRANT USAGE ON SCHEMA #{schema} TO #{app}",
      "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} " <>
        "GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO #{app}",
      "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} " <>
        "GRANT USAGE, SELECT ON SEQUENCES TO #{app}"
    ])

    # Not assumed: a database that let either create elsewhere would prove nothing.
    assert admin!([
             {"SELECT has_schema_privilege($1, 'public', 'CREATE'), " <>
                "has_database_privilege($1, current_database(), 'CREATE'), " <>
                "has_schema_privilege($2, $3, 'CREATE')", [owner, app, schema]}
           ]) == [[false, false, false]]

    %{schema: schema, owner: owner, app: app, password: password}
  end

  # Each call on a connection of its own, which a test's end does not take down; the
  # rows of the last statement. A statement is SQL, or SQL with its parameters.
  defp admin!(statements) do
    config = Keyword.take(TestRepo.config(), [:hostname, :port, :username, :password, :database])
    {:ok, conn} = Postgrex.start_link(config)

    try do
      statements
      |> Enum.map(fn
        {sql, params} -> Postgrex.query!(conn, sql, params)
        sql -> Postgrex.query!(conn, sql, [])
      end)
      |> List.last()
      |> Map.fetch!(:rows)
    after
      GenServer.stop(conn)
    end
  end

  defp drop!(schema, roles) do
    admin!([
      {"SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE usename = ANY($1)", [roles]},
      "DROP SCHEMA IF EXISTS #{schema} CASCADE"
    ])

    for role <- roles, admin!([{"SELECT 1 FROM pg_roles WHERE rolname = $1", [role]}]) != [] do
      # Revokes the grants and default privileges, which the drop would otherwise
      # refuse over.
      admin!(["DROP OWNED BY #{role}", "DROP ROLE #{role}"])
    end
  end

  defp connect(%{password: password}, role, path) do
    config =
      Keyword.take(TestRepo.config(), [:hostname, :port, :database]) ++
        [username: role, password: password, pool_size: 2, parameters: [search_path: path]]

    start_supervised!({SchemaRepo, config}, id: role)
  end

  defp migrate(direction),
    do: Ecto.Migrator.run(SchemaRepo, [{1, Host}], direction, all: true, log: false)

  defp tables(schema) do
    admin!([
      {"SELECT table_name FROM information_schema.tables WHERE table_schema = $1 ORDER BY 1",
       [schema]}
    ])
    |> List.flatten()
  end

  defp version(schema) do
    [[version]] =
      admin!([
        {"SELECT obj_description(to_regclass($1), 'pg_class')",
         [schema <> ".ehos_contract_auth_keys"]}
      ])

    version
  end

  # The oldest version that runs on the storage, as it records it (#769).
  defp oldest(schema) do
    [[oldest]] =
      admin!([
        {"SELECT obj_description(to_regclass($1), 'pg_class')",
         [schema <> ".ehos_contract_auth_decisions"]}
      ])

    oldest
  end

  # Every table, index and constraint of `schema` under a prefix, by name.
  defp named(schema, prefix) do
    admin!([
      {"""
       SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
       WHERE n.nspname = $1 AND starts_with(c.relname, $2)
       UNION
       SELECT k.conname FROM pg_constraint k JOIN pg_namespace n ON n.oid = k.connamespace
       WHERE n.nspname = $1 AND starts_with(k.conname, $2)
       ORDER BY 1
       """, [schema, prefix]}
    ])
    |> List.flatten()
  end

  defp owned(role),
    do: admin!([{"SELECT count(*) FROM pg_class WHERE relowner = $1::text::regrole", [role]}])

  # Issue #428: the package was `eh_os_contract_auth`, and V01–V03 named its storage so.
  test "V04 renames every table, index and constraint V01–V03 created, and its down names them back",
       %{schema: schema, owner: owner} = context do
    connect(context, owner, schema)
    Ecto.Migrator.run(SchemaRepo, [{1, HostAtV03}], :up, all: true, log: false)

    old = named(schema, "eh_os_contract_auth_")
    assert "eh_os_contract_auth_keys" in old
    assert "eh_os_contract_auth_decisions_decided_at_index" in old
    assert named(schema, "ehos_contract_auth_") == []

    Ecto.Migrator.run(SchemaRepo, [{1, HostAtV03}, {2, HostToV04}], :up, all: true, log: false)

    assert version(schema) == "4"
    assert named(schema, "eh_os_contract_auth_") == []

    assert named(schema, "ehos_contract_auth_") ==
             old
             |> Enum.map(
               &String.replace_prefix(&1, "eh_os_contract_auth_", "ehos_contract_auth_")
             )
             |> Enum.sort()

    Ecto.Migrator.run(SchemaRepo, [{1, HostAtV03}, {2, HostToV04}], :down, to: 2, log: false)

    assert named(schema, "eh_os_contract_auth_") == old
    assert named(schema, "ehos_contract_auth_") == []
  end

  test "an owner that cannot create in public migrates the schema up, down and up again",
       %{schema: schema, owner: owner} = context do
    public = tables("public")
    connect(context, owner, schema)

    migrate(:up)
    assert tables(schema) == @tables
    assert version(schema) == "5"
    assert oldest(schema) == "4", "V05 only adds, so a release of version 4 runs on it"

    # A host's second call reads the schema's "5", and creates nothing twice.
    assert Ecto.Migrator.up(SchemaRepo, 2, Host, log: false) == :ok
    admin!(["DELETE FROM #{schema}.schema_migrations WHERE version = 2"])

    migrate(:down)
    assert tables(schema) == ["schema_migrations"]

    migrate(:up)
    assert tables(schema) == @tables
    assert version(schema) == "5"
    assert tables("public") == public
  end

  # Issue #773: a newer release's version may remove or rename what this one knows,
  # and issue #774: a host or a tool may write its own comment where the version is.
  test "storage this release cannot read the version of is refused, up and down",
       %{schema: schema, owner: owner} = context do
    connect(context, owner, schema)
    migrate(:up)

    for {comment, refused} <- [
          {"6",
           ~r/records version 6, and this release of ehos_contract_auth knows versions up to 5/},
          {"the keys EHOS signs with",
           ~r/the comment on table ehos_contract_auth_keys is "the keys EHOS signs with", which/}
        ] do
      admin!(["COMMENT ON TABLE #{schema}.ehos_contract_auth_keys IS '#{comment}'"])

      assert_raise ArgumentError, refused, fn ->
        Ecto.Migrator.up(SchemaRepo, 2, Host, log: false)
      end

      assert_raise ArgumentError, refused, fn ->
        Ecto.Migrator.down(SchemaRepo, 1, Host, log: false)
      end

      # Nothing ran: the tables are there, and the database still says what it said.
      assert tables(schema) == @tables
      assert version(schema) == comment
    end
  end

  # Issue #776: a migration of a newer release, or a mistake, run on this release.
  test "a version this release does not have is refused as a target, up and down",
       %{schema: schema, owner: owner} = context do
    connect(context, owner, schema)
    migrate(:up)

    # `down(version: 6)` on storage at 5 did nothing before, and is refused as well.
    for {host, version, cause} <- [
          {HostToV06, 6, "a migration calling it is of a newer release."},
          {HostDownToV06, 6, "a migration calling it is of a newer release."},
          {HostDownToV00, 0, "correct the version the migration calls."}
        ] do
      refused =
        "ehos_contract_auth has migration versions 1 to 5, and #{version} is not one of " <>
          "them: " <> cause

      assert_raise ArgumentError, refused, fn ->
        Ecto.Migrator.run(SchemaRepo, [{1, Host}, {2, host}], :up, all: true, log: false)
      end
    end
  end

  # `public` holds the package's tables at "5" here, and the owner may read them.
  test "with public on the path too, the version is the schema's, and public is left alone",
       %{schema: schema, owner: owner} = context do
    public = tables("public")
    connect(context, owner, schema <> ", public")

    migrate(:up)
    assert tables(schema) == @tables
    assert version(schema) == "5"

    migrate(:down)
    assert tables(schema) == ["schema_migrations"]
    assert tables("public") == public
    assert version("public") == "5"
  end

  # As the database's superuser, since the owner may not create a schema. `public` is
  # on the path and holds the tables at "5". Ecto records the migration in
  # `public.schema_migrations`, since it reads its table before the schema exists, so
  # the version is one of the test's own and its row goes after it.
  test "a schema the host's own migration creates gets the tables" do
    new =
      "ehos_contract_auth_created_" <> Base.encode16(:crypto.strong_rand_bytes(4), case: :lower)

    version = 900_000_000 + :rand.uniform(99_999_999)

    on_exit(fn ->
      admin!([
        "DROP SCHEMA IF EXISTS #{new} CASCADE",
        {"DELETE FROM public.schema_migrations WHERE version = $1", [version]}
      ])
    end)

    superuser = %{password: TestRepo.config()[:password]}
    connect(superuser, TestRepo.config()[:username], new <> ", public")
    Ecto.Migrator.run(SchemaRepo, [{version, HostCreatingSchema}], :up, all: true, log: false)

    assert tables(new) == @tables -- ["schema_migrations"]
    assert version(new) == "5"
  end

  test "the role the application runs as keeps the keys and records the decisions",
       %{schema: schema, owner: owner, app: app} = context do
    connect(context, owner, schema)
    migrate(:up)
    stop_supervised!(owner)
    connect(context, app, schema)
    assert owned(app) == [[0]]

    # Loaded from the table, fetched, stored; refreshed, stored again.
    first = key_pair()
    second = key_pair()
    ehos = ehos({:keys, [first]})
    keys = start_keys(ehos, repo: SchemaRepo)
    assert {:ok, _} = Auth.verify(credential(first), keys: keys)

    answer(ehos, {:keys, [second]})
    :ok = Keys.refresh(keys)
    assert SchemaRepo.query!("SELECT kid FROM ehos_contract_auth_keys").rows == [[second.kid]]

    # A failed write is only logged, so this is what shows the table was written:
    # a restart without EHOS verifies with what it holds.
    stop_supervised!(keys)
    answer(ehos, :down)
    keys = start_keys(ehos, repo: SchemaRepo, name: keys)
    assert {:ok, _} = Auth.verify(credential(second), keys: keys)

    previous = Application.fetch_env!(:ehos_contract, :repo)
    Application.put_env(:ehos_contract, :repo, SchemaRepo)
    on_exit(fn -> Application.put_env(:ehos_contract, :repo, previous) end)

    request = %Authorizer.Request{
      kind: :command,
      capability: "clinic.record_payment",
      contract: Clinic.Contracts.VisitSettlement,
      contract_id: "clinic.visit_settlement",
      version: "3f2a",
      scope: nil
    }

    assert Auth.authorize(Actor.credential("u-anna", ["clinic.record_payment"]), request) == :ok

    assert Auth.authorize(Actor.credential("u-bartek", []), request) ==
             {:error, :missing_capability}

    assert SchemaRepo.query!(
             "SELECT subject, outcome FROM ehos_contract_auth_decisions ORDER BY id"
           ).rows == [["u-anna", "allowed"], ["u-bartek", "refused"]]

    # Nothing ran as this role created anything, not even a temporary table.
    assert owned(app) == [[0]]
  end
end
