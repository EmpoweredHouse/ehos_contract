defmodule EhosContract.Migrations.V08 do
  @moduledoc false

  # Through which client a credential's actor issued a command, and who acted for its
  # subject (#768): the credential's `client_id` and `act`, beside `issued_by`. Both
  # nullable: an actor of the application's own has neither, and no row written
  # before this version knows them. Nothing is backfilled, since nothing knows what
  # to backfill with. An event keeps them in its `metadata`, which needs no column.

  use Ecto.Migration

  @doc false
  @spec up() :: :ok
  def up do
    alter table(:ehos_contract_commands) do
      add :client_id, :text
      add :act, :map
    end

    :ok
  end

  @doc false
  @spec down() :: :ok
  def down do
    alter table(:ehos_contract_commands) do
      remove :act
      remove :client_id
    end

    :ok
  end
end
