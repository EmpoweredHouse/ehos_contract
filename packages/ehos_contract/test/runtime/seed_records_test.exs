defmodule EhosContract.SeedRecordsTest do
  @moduledoc """
  What dispatch lets the seed do with a `records:` that `mix ehos_contract.check` refuses
  (#793): dispatch holds to the same rules for a host that skipped the check. In the seed
  run, the seed records a listed event only where it rests on an inbound external system and
  `not_seeded:` does not name it, and a listed command gives it nothing. Each is refused
  `:not_declared` before the transaction.

  The fixture is invented and compiled here, so none of it joins the registry and fails this
  package's own `mix ehos_contract.check`.
  """

  use EhosContract.DslCase, async: false

  alias EhosContract.Actor
  alias EhosContract.SeedRun.EnvironmentMock

  @domain EhosContract.SeedRecordsTest.Depot
  @goods EhosContract.SeedRecordsTest.Goods

  setup_all do
    compile(
      """
      defmodule #{inspect(@domain)} do
        use EhosContract.Domain, name: :depot, language: :en

        subdomain :core, "Core", type: :core
        context :goods, "Goods", subdomain: :core

        external :feed, "Supplier feed", direction: :inbound
        external :mailer, "Mailer", direction: :outbound

        actor :clerk, :human, "Clerk"
        actor :fetch, :system, "Fetch"
        actor :sender, :system, "Sender"

        actor :sample_data, :seed, "Sample data",
          not_seeded: [held: "Held by hand"],
          records: [
            arrived: "A preview reaches no supplier feed",
            archive: "A command",
            mail_sent: "Outbound",
            counted: "No system",
            held: "Also not seeded"
          ]
      end

      defmodule #{inspect(@goods)} do
        use EhosContract.Contract, domain: #{inspect(@domain)}, context: :goods, id: "depot.goods"

        aggregate :parcel, "Parcel" do
          identity :parcel_id

          command :archive, "Archive", by: :fetch, emits: :archived

          event :archived, "Archived"
          event :arrived, "Arrived", recorded_by: :fetch, depends_on: :feed
          event :mail_sent, "Mail sent", recorded_by: :sender, depends_on: :mailer
          event :counted, "Counted", recorded_by: :fetch
          event :held, "Held", recorded_by: :fetch, depends_on: :feed
        end
      end
      """,
      "depot.ex"
    )

    :ok
  end

  setup do
    Hammox.stub(EnvironmentMock, :get, fn
      "EHOS_ISSUER" -> "https://ehos.example.com"
      "EHOS_SEED_RUN" -> "true"
      _other -> nil
    end)

    :ok
  end

  defp recorded(event), do: struct(Module.concat([@goods, Events, event]), parcel_id: "p-1")
  defp record(event), do: EhosContract.record(@goods, recorded(event), actor: seed())
  defp seed, do: Actor.seed(:sample_data)

  test "a listed command gives the seed nothing" do
    command = struct(Module.concat([@goods, Commands, Archive]), parcel_id: "p-1")

    assert EhosContract.dispatch(@goods, command, actor: seed()) == {:error, :not_declared}
  end

  test "a listed event of an outbound system, or of none, is refused" do
    assert record(MailSent) == {:error, :not_declared}
    assert record(Counted) == {:error, :not_declared}
  end

  test "a listed event that not_seeded names too is refused" do
    assert record(Held) == {:error, :not_declared}
  end

  test "the seed's permit for a listed event of an inbound system, without the database" do
    model = EhosContract.Model.fetch(@goods)
    arrived = Enum.find(model.events, &(&1.name == :arrived))

    assert EhosContract.Dispatcher.record_permitted(model, arrived, seed()) == :ok
  end
end
