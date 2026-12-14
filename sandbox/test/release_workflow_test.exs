defmodule EhosContractHost.ReleaseWorkflowTest do
  @moduledoc """
  The rules `release-pull-request.yml` lives by, as ehos-tools' `set-up-a-repository.md` gives
  them (#709). The release App's key can push a release branch and make a tag, and the
  environment `release-app` that holds it admits any workflow on `main`. So the key stays safe
  only while one workflow here names its secrets, and that workflow hands them only to the stages
  of ehos-tools' release that take them, `ehos-release-open.yml` and `ehos-release-tag.yml`, at the
  commit an `ehos_release` tag names. The workflows are read as text:
  the rules are about names, and hold against a mistake, not against a change to this test.
  """

  use ExUnit.Case, async: true

  @workflows Path.expand("../../.github/workflows", __DIR__)
  @caller "release-pull-request.yml"
  @secrets ~w(RELEASE_APP_CLIENT_ID RELEASE_APP_PRIVATE_KEY)
  @reusable ~r{uses: EmpoweredHouse/ehos-tools/\.github/workflows/(ehos-release-open|ehos-release-merged|ehos-release-tag|ehos-pins)\.yml@(\S+)(.*)}

  test "only release-pull-request.yml names the release App's secrets, and no workflow passes " <>
         "every secret" do
    for {name, text} <- workflows(), secret <- @secrets, name != @caller do
      refute text =~ secret, "#{name} names #{secret}, which only #{@caller} may"
    end

    for {name, text} <- workflows() do
      refute text =~ ~r/secrets:\s*inherit/, "#{name} passes every secret to a called workflow"
    end
  end

  test "no workflow names the environment release-app, which ehos-tools' jobs name" do
    for {name, text} <- workflows() do
      refute text =~ "release-app", "#{name} names the environment release-app"
    end
  end

  test "release-pull-request.yml hands the secrets to the stages open and tag alone, by name" do
    text = workflows()[@caller]

    for secret <- @secrets do
      handed = Regex.scan(~r/^\s+#{secret}: \$\{\{ secrets\.#{secret} \}\}$/m, text)

      assert length(handed) == 2,
             "#{@caller} hands #{secret} to the stages open and tag, by name, and nowhere else"
    end

    assert Regex.scan(@reusable, text) |> Enum.map(&Enum.at(&1, 1)) ==
             ["ehos-release-open", "ehos-release-merged", "ehos-release-tag"]

    # Each job starts at `  <name>:`; the stage merged needs no secret.
    merged =
      text |> String.split(~r/^  (?=\w+:$)/m) |> Enum.find(&String.starts_with?(&1, "merged:"))

    refute merged =~ "secrets", "#{@caller} hands a secret to the stage merged"
  end

  # The three stages move together: a tag stage older than the open stage refuses a release the
  # newer one accepts.
  test "every call into ehos-tools' release workflows names one commit, with its tag beside it" do
    calls = for {_name, text} <- workflows(), call <- Regex.scan(@reusable, text), do: call

    assert length(calls) == 4

    assert [{commit, tag}] =
             calls
             |> Enum.map(fn [_, _, ref, comment] -> {ref, String.trim(comment)} end)
             |> Enum.uniq()

    assert commit =~ ~r/\A[0-9a-f]{40}\z/, "the workflows pin #{commit}, not a commit"

    assert tag =~ ~r/\A# ehos_release-v\d+\.\d+\.\d+\z/,
           "the pin's comment names no ehos_release tag"
  end

  test "ci.yml can be called on a release's merge commit, and restores no cache there" do
    text = workflows()["ci.yml"]

    assert text =~ ~r/^  workflow_call:\n    inputs:\n      commit:/m
    assert text =~ ~r/^      release:\n/m

    # Each step of a job starts at `      - `; every one that uses actions/cache is held.
    caches =
      text
      |> String.split(~r/^      - /m)
      |> Enum.filter(&(&1 =~ ~r/^\s+uses: actions\/cache@/m))

    assert caches != []

    for step <- caches do
      assert step =~ ~r/^        if: \$\{\{ !inputs\.release \}\}$/m,
             "a step restores a cache in a release's run: #{step |> String.split("\n") |> hd()}"
    end
  end

  # The release App's pull request is the one it opens from this repository's `release/…`, a
  # branch only it can push. changelog.yml lets it change notes, changelogs and versions, and needs
  # no fragment from it, because it raises the requirement lines of packages it does not release.
  # A test of the shape alone would admit any pull request that adds notes and a version.
  test "changelog.yml knows the release's pull request as pr-links-issue.yml does" do
    release =
      ~r/github\.event\.pull_request\.user\.type == 'Bot'\s*&&\s*startsWith\(github\.event\.pull_request\.head\.ref, 'release\/'\)\s*&&\s*github\.event\.pull_request\.head\.repo\.full_name == github\.repository/

    assert workflows()["pr-links-issue.yml"] =~ release

    changelog = workflows()["changelog.yml"]
    assert length(Regex.scan(release, changelog)) == 2

    assert changelog =~
             ~r/^          RELEASE: \$\{\{ github\.event\.pull_request\.user\.type == 'Bot'/m

    assert changelog =~ ~r/if \[ "\$RELEASE" = "true" \]; then/

    assert changelog =~
             ~r/if: \$\{\{ !cancelled\(\) && !\(github\.event\.pull_request\.user\.type == 'Bot'/
  end

  # GitHub runs a step with `bash -e`, so a command that ends with a status other than 0 stops it
  # with no message: a text test cannot see that, so the two steps run here, on a merge commit of
  # a pull request that adds a fragment, of one that adds a fragment the release would refuse by
  # its name, and of one that edits a released changelog.
  @tag :tmp_dir
  test "changelog.yml's steps pass an ordinary pull request under bash -e, and refuse a " <>
         "misnamed fragment and an edited changelog",
       %{tmp_dir: dir} do
    git = fn args -> {_, 0} = System.cmd("git", ["-C", dir | args], stderr_to_stdout: true) end
    git.(["init", "-q"])
    File.mkdir_p!(Path.join(dir, "packages/ehos_contract"))
    File.write!(Path.join(dir, "packages/ehos_contract/CHANGELOG.md"), "# Changelog\n")
    File.write!(Path.join(dir, "packages/ehos_contract/mix.exs"), "  @version \"0.19.0\"\n")
    git.(["add", "-A"])
    git.(["-c", "user.email=t@example.invalid", "-c", "user.name=t", "commit", "-qm", "base"])
    File.mkdir_p!(Path.join(dir, ".changes/unreleased"))

    File.write!(
      Path.join(dir, ".changes/unreleased/ehos_contract-Fixed-20261214-120000.yaml"),
      "project: ehos_contract\nkind: Fixed\n"
    )

    git.(["add", "-A"])
    git.(["-c", "user.email=t@example.invalid", "-c", "user.name=t", "commit", "-qm", "fragment"])

    only_release =
      step("changelog.yml", "Only a release changes a changelog, its notes or a version")

    fragment = step("changelog.yml", "A change a host can see adds a fragment for its package")

    for release <- ["false", "true"] do
      assert {_, 0} = bash(dir, only_release, [{"RELEASE", release}])
    end

    env =
      [{"EHOS_CONTRACT", "true"}, {"BODY", ""}] ++
        for(p <- ~w(AUTH WEB GRAPH), do: {"EHOS_CONTRACT_#{p}", "false"})

    assert {output, 0} = bash(dir, fragment, env)
    assert output =~ "ehos_contract: a fragment has the change."

    # ehos_release reads the package from the name, so a name that gives another package, or none,
    # stops the release when it opens.
    for name <- ~w(ehos_contract_auth-Fixed-20261214-120500.yaml fix.yaml ehos_contract-Fixed.yml) do
      git.(["reset", "-q", "--hard", "HEAD^1"])
      File.mkdir_p!(Path.join(dir, ".changes/unreleased"))

      File.write!(
        Path.join(dir, ".changes/unreleased/#{name}"),
        "project: ehos_contract\nkind: Fixed\n"
      )

      git.(["add", "-A"])

      git.([
        "-c",
        "user.email=t@example.invalid",
        "-c",
        "user.name=t",
        "commit",
        "-qm",
        "misnamed"
      ])

      assert {output, 1} = bash(dir, fragment, env)

      assert output =~
               "::error::The fragment .changes/unreleased/#{name} is not named for its package"
    end

    File.write!(Path.join(dir, "packages/ehos_contract/CHANGELOG.md"), "# Changelog\n\nEdited.\n")
    git.(["-c", "user.email=t@example.invalid", "-c", "user.name=t", "commit", "-qam", "edit"])

    assert {output, 1} = bash(dir, only_release, [{"RELEASE", "false"}])
    assert output =~ "::error::The pull request changes packages/ehos_contract/CHANGELOG.md"
  end

  defp bash(dir, script, env),
    do: System.cmd("bash", ["-e", "-c", script], cd: dir, env: env, stderr_to_stdout: true)

  # The `run:` of the named step, as the YAML block scalar gives it to bash.
  defp step(file, name) do
    lines = workflows()[file] |> String.split("\n")
    from = Enum.find_index(lines, &String.starts_with?(&1, "      - name: #{name}"))
    run = from + Enum.find_index(Enum.drop(lines, from), &(&1 == "        run: |"))

    lines
    |> Enum.drop(run + 1)
    |> Enum.take_while(&(&1 == "" or String.starts_with?(&1, "          ")))
    |> Enum.map_join("\n", &String.replace_prefix(&1, "          ", ""))
  end

  defp workflows do
    for file <- File.ls!(@workflows), Path.extname(file) in [".yml", ".yaml"], into: %{} do
      {file, File.read!(Path.join(@workflows, file))}
    end
  end
end
