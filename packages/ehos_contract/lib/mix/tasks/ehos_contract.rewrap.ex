defmodule Mix.Tasks.EhosContract.Rewrap do
  @shortdoc "Rewraps the data keys of the subjects with the current master key"

  @moduledoc """
  Rewraps each data key that an old master key wraps, with the current master key
  of the vault. Run it in step 3 of
  [a rotation](master-keys.md), before you remove the old key.

  > **The task starts the whole application.**
  > Run it only with the code that is deployed. The task records a deployment. It starts
  > the subscriptions, the relays, the inboxes and Oban. So effects can call external
  > systems from where you run it, and an inbox can take messages from the transport. If
  > your code differs from the deployed code, the engine rebuilds each changed process
  > manager at once. It also rebuilds each changed read model that has `reset/0`. A
  > rebuilt read model is empty until it catches up. A rebuilt process manager forgets
  > its runs, and learns them again from the log. An event appended before it reaches
  > the head never gets a reaction. A timer due by then is dropped, unless its job is
  > still in the queue. The deployed nodes then rebuild the same consumers again at
  > their next boot.

      mix ehos_contract.rewrap --expect 2026-09

  `--expect` is required. It names the new key. If the first key of the list is
  another key, the task stops before it changes a data key.

  The task unwraps each data key with the key that wrapped it, and wraps it again.
  It does not rewrite an event. At the end, it prints the count and the id of the
  key that it used:

      120 data keys rewrapped with 2026-09

  > **The task refuses a list whose first key is not the key of `--expect`.**
  > The task wraps with the first key of the list that it reads. With the
  > configuration of step 1, that key is the old key, not the key of `--expect`. The
  > task stops and changes no data key. Remove the old key only when the task ended
  > without an error, and each row of `ehos_contract_subject_keys` names the new key or a
  > key that `destroyed:` names.
  > [Manage the keys and the backups of personal data](master-keys.md) gives each step
  > of a rotation.

  - The task works in batches of 500 data keys. Each batch is a transaction of its
    own. If the task stops, run it again.
  - Each batch skips the rows that another run or an erasure holds.
  - The task leaves the data keys of each master key that
    `config :ehos_contract, EhosContract.Vault, destroyed:` names. Nothing can unwrap
    them.
  - If a data key of another master key is left at the end, the task raises. Another
    run or an erasure holds that key, or a node wrote it with the old key during the
    run. Run the
    task again when each node runs the new configuration.
  - If the vault does not hold the key that wraps a row, the task raises. Put that
    key back in the list, deploy, and run the task again.
  - If a vault of your own wraps with a key other than `current/0`, the task raises.
  - Do not remove the old key while the task raises.
    [Manage the keys and the backups of personal data](master-keys.md) gives each
    message, and what to do.
  - An erasure of a subject in the current batch waits for that batch. It holds the
    append lock while it waits, so each other append waits too. Run the task at a
    quiet time.
  - The task needs the master keys.
    [Which process needs the master key?](master-keys.md#which-process-needs-the-master-key)
    tells how to give them to it in production.
  - A release has no `mix`. From a release, call
    `EhosContract.Personal.rewrap!(MyApp.Repo, "2026-09")` in a running node, with
    `rpc`.
  """

  use Boundary, classify_to: EhosContract
  use Mix.Task

  @impl Mix.Task
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [expect: :string])

    expect =
      opts[:expect] ||
        Mix.raise(
          "name the master key the data keys move to, the new key of the rotation: " <>
            "mix ehos_contract.rewrap --expect <key id>"
        )

    Mix.Task.run("app.start")
    repo = EhosContract.Config.fetch!(:repo)
    count = EhosContract.Personal.rewrap!(repo, expect)
    Mix.shell().info("#{count} data keys rewrapped with #{expect}")
  end
end
