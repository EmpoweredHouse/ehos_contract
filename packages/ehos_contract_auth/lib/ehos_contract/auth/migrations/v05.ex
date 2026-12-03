defmodule EhosContract.Auth.Migrations.V05 do
  @moduledoc false

  # Through which client the credential behind a decision was issued, and who acted for
  # its subject (#768): its `client_id` and `act`, beside `subject`. Both nullable: a
  # credential may name no client, and no row decided before this version knows them.

  use Ecto.Migration

  @doc false
  @spec up() :: :ok
  def up do
    alter table(:ehos_contract_auth_decisions) do
      add :client_id, :text
      add :act, :map
    end

    :ok
  end

  @doc false
  @spec down() :: :ok
  def down do
    alter table(:ehos_contract_auth_decisions) do
      remove :act
      remove :client_id
    end

    :ok
  end
end
