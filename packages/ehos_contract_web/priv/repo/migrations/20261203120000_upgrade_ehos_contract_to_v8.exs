defmodule EhosContract.Web.TestHost.Repo.Migrations.UpgradeEhosContractToV8 do
  use Ecto.Migration

  @moduledoc """
  The engine's storage raised to version 8, as `EhosContract.Migrations`' moduledoc
  tells a host to raise it: a migration of its own.
  """

  def up, do: EhosContract.Migrations.up(version: 8)
  def down, do: EhosContract.Migrations.down(version: 8)
end
