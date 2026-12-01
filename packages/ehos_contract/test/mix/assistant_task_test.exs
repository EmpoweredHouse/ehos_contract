defmodule Mix.Tasks.EhosContract.AssistantTest do
  @moduledoc """
  #713: `mix ehos_contract.assistant --output` replaces the document whole. The write is
  tested apart from the project the task reads.
  """

  use ExUnit.Case, async: true

  alias Mix.Tasks.EhosContract.Assistant

  @moduletag :tmp_dir

  test "the file holds the exact bytes, and nothing is left beside it", %{tmp_dir: dir} do
    path = Path.join(dir, "assistant.json")
    File.write!(path, "stale")
    text = ~s({"label": "Zwrot książki"}\n)

    assert Assistant.replace!(path, text) == :ok
    assert File.read!(path) == text
    assert File.ls!(dir) == ["assistant.json"]
  end

  test "a symbolic link at the path is replaced by the file, not written through",
       %{tmp_dir: dir} do
    target = Path.join(dir, "target.json")
    path = Path.join(dir, "assistant.json")
    File.write!(target, "kept")
    File.ln_s!(target, path)

    Assistant.replace!(path, "new")

    assert File.read!(target) == "kept"
    assert File.read!(path) == "new"
    assert {:ok, %File.Stat{type: :regular}} = File.lstat(path)
  end

  test "a directory that does not exist is refused under the path given", %{tmp_dir: dir} do
    path = Path.join([dir, "missing", "assistant.json"])

    assert_raise Mix.Error, "cannot write #{path}: no such file or directory", fn ->
      Assistant.replace!(path, "new")
    end
  end

  test "a path that is a directory is refused under the path given, and nothing is left",
       %{tmp_dir: dir} do
    path = Path.join(dir, "docs")
    File.mkdir!(path)
    File.write!(Path.join(path, "kept.json"), "kept")

    error = assert_raise Mix.Error, fn -> Assistant.replace!(path, "new") end

    assert error.message =~ "cannot write #{path}: "
    assert File.ls!(dir) == ["docs"]
    assert File.ls!(path) == ["kept.json"]
  end
end
