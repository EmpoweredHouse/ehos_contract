defmodule EhosContract.Auth.TestRepo.Migrations.UpgradeEhosContractAuthToV5 do
  @moduledoc """
  V05, the client and who acted on each decision, as a separate migration — the
  upgrade shape `EhosContract.Auth.Migrations` prescribes.
  """

  use Ecto.Migration

  def up, do: EhosContract.Auth.Migrations.up(version: 5)
  def down, do: EhosContract.Auth.Migrations.down(version: 5)
end
