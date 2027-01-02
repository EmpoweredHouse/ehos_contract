defmodule EhosContract.TestRepo.Migrations.UpgradeEhosContractToV9 do
  use Ecto.Migration

  @moduledoc """
  The engine's storage raised to version 9, byte for byte as the moduledoc of
  `EhosContract.Migrations` tells a consumer to write it.
  """

  def up, do: EhosContract.Migrations.up(version: 9)
  def down, do: EhosContract.Migrations.down(version: 9)
end
