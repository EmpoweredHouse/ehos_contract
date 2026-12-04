defmodule EhosContract.TestRepo.Migrations.UpgradeEhosContractToV8 do
  use Ecto.Migration

  @moduledoc """
  The engine's storage raised to version 8, byte for byte as the moduledoc of
  `EhosContract.Migrations` tells a consumer to write it.
  """

  def up, do: EhosContract.Migrations.up(version: 8)
  def down, do: EhosContract.Migrations.down(version: 8)
end
