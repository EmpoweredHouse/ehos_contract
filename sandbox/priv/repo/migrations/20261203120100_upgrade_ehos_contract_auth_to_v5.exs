defmodule EhosContractHost.Repo.Migrations.UpgradeEhosContractAuthToV5 do
  use Ecto.Migration

  @moduledoc """
  The credential package's storage, raised to version 5 as a host raises it.
  """

  def up, do: EhosContract.Auth.Migrations.up(version: 5)

  def down, do: EhosContract.Auth.Migrations.down(version: 5)
end
