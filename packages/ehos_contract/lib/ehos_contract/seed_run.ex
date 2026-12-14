defmodule EhosContract.SeedRun do
  @moduledoc """
  Whether this process may act as the domain's `:seed` actor (`EhosContract.Actor.seed/1`).

  The seed loads sample data into an environment made for previews. It may do what a person
  of the domain may. So where EHOS runs the process, the engine accepts the seed only in the
  seed run that EHOS starts. In a release that EHOS does not run, the engine refuses the seed.
  Elsewhere, the engine accepts the seed only under Mix in `:dev` or `:test`, and only if the
  configuration allows it. When the seed is not accepted, `EhosContract.dispatch/3` and
  `EhosContract.record/3` refuse it with `{:error, :outside_seed_run}`, before they read the
  log and with no row.

    * **Where EHOS runs the process**, `EHOS_ISSUER` or `EHOS_AUDIENCE` is set. The seed is
      accepted only if `EHOS_SEED_RUN` is exactly `"true"`. If `EHOS_SEED_RUN` is not set, or
      is `"false"` or any other value, the seed is refused. The configuration does not change
      this.
    * **In a release that EHOS does not run**, `RELEASE_NAME` or `RELEASE_ROOT` is set and
      neither variable of EHOS is. The seed is refused. The configuration does not change
      this. To load sample data on your own machine, use `mix run`, not a release.
    * **Elsewhere**, the seed is accepted only if Mix runs the process in `:dev` or `:test`, as
      in `mix phx.server`, `mix run` or `mix test` on a developer's machine, and only if the
      configuration allows it. Under `MIX_ENV=prod mix phx.server`, the engine refuses the
      seed:

          # config/dev.exs and config/test.exs only: never config/config.exs, which every
          # environment imports, and never config/prod.exs or config/runtime.exs
          config :ehos_contract, allow_seed: true

      `EHOS_ENVIRONMENT` does not count: a developer sets it to run the seed on their own
      machine.

  The engine reads these variables from the environment of the operating system on each
  call, never from the application's configuration, so no setting can hide them.

  **The limit.** Code of the application can set a variable of its own process. The mark
  keeps the seed out of production and out of the serving processes of an ephemeral
  environment when code acts as the seed by mistake. It does not stop code that sets the
  mark on purpose.
  """

  alias EhosContract.Config

  # The library's own suite replaces the environment with a mock, so that it does not
  # change the process environment of its tests. A dependency compiles in `:prod` unless
  # its host says otherwise, so a host's build reads the real environment. A host that
  # compiles it in `:test` has no mock module, and a seed's call raises there. Not an
  # option of `dispatch/3` or a key of the configuration, the seam a library usually
  # takes: either would let the application's code or configuration hide the mark.
  @environment if Mix.env() == :test,
                 do: EhosContract.SeedRun.EnvironmentMock,
                 else: EhosContract.SeedRun.EnvironmentImpl

  @doc """
  Whether the seed may act in this process: in a process EHOS runs, only when the seed run's
  mark is set; in a release EHOS does not run, never; elsewhere, only under Mix in `:dev` or
  `:test`, and only when `allow_seed: true` is configured.
  """
  @spec permitted?() :: boolean()
  def permitted? do
    cond do
      any_set?(~w(EHOS_ISSUER EHOS_AUDIENCE)) -> @environment.get("EHOS_SEED_RUN") == "true"
      any_set?(~w(RELEASE_NAME RELEASE_ROOT)) -> false
      # Mix's environment also catches a release started without its boot script.
      @environment.mix_env() not in [:dev, :test] -> false
      true -> Config.get(:allow_seed) == true
    end
  end

  # The same signs that `ehos_contract_auth` refuses its development mode on.
  defp any_set?(names), do: Enum.any?(names, &(@environment.get(&1) != nil))
end

defmodule EhosContract.SeedRun.Environment do
  @moduledoc false

  @doc "The value of the variable `name` in the environment of the operating system, or nil."
  @callback get(name :: String.t()) :: String.t() | nil

  @doc """
  Mix's environment, or nil where the :mix application is not started or no Mix project is
  loaded, as in a release.
  """
  @callback mix_env() :: atom() | nil
end

defmodule EhosContract.SeedRun.EnvironmentImpl do
  @moduledoc false
  @behaviour EhosContract.SeedRun.Environment

  @impl true
  def get(name), do: System.get_env(name)

  # `Mix.env/0` raises where Mix is not started, as in `iex` without `-S mix`. A release can
  # carry Mix, and there `Mix.env/0` is `:dev` when `MIX_ENV` is not set, but it loads no
  # project.
  @impl true
  def mix_env do
    if List.keymember?(Application.started_applications(), :mix, 0) and Mix.Project.get() != nil,
      do: Mix.env()
  end
end
