defmodule SeedRig.Domain do
  @moduledoc """
  **Invented**, like the rest of `SeedRig`. A clerk is a person with a credential scoped
  to a shop; a manager is a person whose credential holds in every shop; the nightly job
  is the application's own code, a `:system` actor, and so is the job that fetches what
  the supplier's feed says arrived; sample data is the seed, which may do what a person may
  except refund an order, and may record goods received in place of the feed.
  """

  use EhosContract.Domain, name: :seed_rig, language: :en

  context :shop, "Shop", subdomain: :core

  actor :clerk, :human, "Clerk", scope: [:shop_id]
  actor :manager, :human, "Manager"
  actor :nightly_job, :system, "Nightly job"
  actor :feed_fetch, :system, "Feed fetch", backed_by: :supplier_feed

  actor :sample_data, :seed, "Sample data",
    not_seeded: [refund_order: "A refund moves a client's money"],
    records: [goods_received: "A preview reaches no supplier's feed"]

  external :supplier_feed, "Supplier's feed", direction: :inbound

  subdomain :core, "Core", type: :core
end
