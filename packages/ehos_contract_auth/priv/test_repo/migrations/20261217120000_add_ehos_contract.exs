defmodule EhosContract.Auth.TestRepo.Migrations.AddEhosContract do
  @moduledoc """
  The engine's own tables, as a host has them beside this package's: the suite's page
  dispatches a command, and `EhosContract.Auth.Testing.assert_every_entry_refuses/3`
  holds the engine's log to unchanged (#815).
  """

  use Ecto.Migration

  def up, do: EhosContract.Migrations.up()
  def down, do: EhosContract.Migrations.down()
end
