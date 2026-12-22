defmodule EhosContract.Auth.TestRepo.Migrations.UpgradeEhosContractToV9 do
  @moduledoc """
  The engine's storage raised to version 9, for a test database that an earlier
  migration created at version 8.
  """

  use Ecto.Migration

  def up, do: EhosContract.Migrations.up(version: 9)
  def down, do: EhosContract.Migrations.down(version: 9)
end
