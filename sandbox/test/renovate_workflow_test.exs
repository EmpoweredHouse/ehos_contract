defmodule EhosContractHost.RenovateWorkflowTest do
  @moduledoc """
  The rules `renovate.yml` lives by. The Renovate App's key can write this repository's contents,
  workflows and pull requests, and the environment `renovate` that holds it admits any workflow on
  `main`. So the key stays safe only while one workflow names that environment and its secrets, and
  only `main`'s own schedule or a person with write access starts it. GitHub reads an environment's
  and a secret's name in any case, so no other workflow names Renovate at all. A reusable workflow
  called from another repository can name the environment too: the calls into ehos-tools are
  trusted at the commit `ReleaseWorkflowTest` holds them to. The workflows are read as text: the
  rules are about names, and hold against a mistake, not against a change to this test.
  """

  use ExUnit.Case, async: true

  @workflows Path.expand("../../.github/workflows", __DIR__)
  @caller "renovate.yml"
  @secrets ~w(RENOVATE_APP_CLIENT_ID RENOVATE_APP_PRIVATE_KEY)

  test "only renovate.yml names Renovate, its App's secrets and its environment" do
    for {name, text} <- workflows(), name != @caller do
      refute text =~ ~r/renovate/i,
             "#{name} names Renovate, whose environment and secrets only #{@caller} may"
    end
  end

  test "renovate.yml starts only on main's schedule or by hand, and runs on main alone" do
    text = workflows()[@caller]

    # Up to the next key at the top level: a blank or a comment line does not end the block.
    assert [triggers] =
             Regex.run(~r/^on:\n((?:(?:[ \t].*|#.*)?\n)+)/m, text, capture: :all_but_first)

    assert Regex.scan(~r/^  ["']?([\w-]+)["']?\s*:/m, triggers, capture: :all_but_first) ==
             [["schedule"], ["workflow_dispatch"]]

    assert text =~ ~r/^    if: github\.ref == 'refs\/heads\/main'$/m
    assert text =~ ~r/^permissions: \{\}$/m

    for secret <- @secrets do
      assert length(Regex.scan(~r/secrets\.#{secret}\b/i, text)) == 1,
             "#{@caller} hands #{secret} to one step"
    end
  end

  test "renovate.yml never lets Renovate merge" do
    assert workflows()[@caller] =~ ~r/^          RENOVATE_FORCE: '\{"automerge": false\}'$/m
  end

  defp workflows do
    for file <- File.ls!(@workflows), Path.extname(file) in [".yml", ".yaml"], into: %{} do
      {file, File.read!(Path.join(@workflows, file))}
    end
  end
end
