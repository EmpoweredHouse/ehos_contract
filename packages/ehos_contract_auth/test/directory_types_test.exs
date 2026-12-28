defmodule EhosContract.Auth.DirectoryTypesTest do
  @moduledoc """
  #475: every implementation of `People.Directory` and `Grants.Granter` but EHOS's answers
  what the callbacks' types allow, each called through `Hammox.protect/3`, which raises on
  an argument or an answer outside them. A host's Hammox mock stubbed with one of them
  checks the same, but `stub_with/2` checks nothing by itself, so these are held here.
  EHOS's own are held to EHOS's answers by `people_test.exs` and `grants_test.exs`.
  """

  use ExUnit.Case, async: true

  import EhosContract.Auth.Testing, only: [stub_people: 1, stub_grants: 1]

  alias EhosContract.Auth.Grants.{Granter, Local}
  alias EhosContract.Auth.People.Directory
  alias EhosContract.Auth.People.Directory.{Static, Unconfigured}
  alias EhosContract.Auth.Testing

  @ada %{id: "6f1c0a1e-0000-4000-8000-000000000001", email: "ada@example.com", name: "Ada"}
  @directories [Static, Unconfigured, Testing.People]
  @granters [Local, EhosContract.Auth.Grants.Unconfigured, Testing.Grants]

  for directory <- @directories do
    test "#{inspect(directory)} answers within People.Directory's types" do
      stub_people([@ada])

      %{list_1: list, get_1: get, get_2: get_within, check_1: check} =
        Hammox.protect(unquote(directory), Directory, list: 1, get: 1, get: 2, check: 1)

      for opts <- [
            [],
            [q: "ad", state: [:invited, :joined], limit: 50],
            [in: :company, deadline: 100],
            [in: :application, capabilities: ["shop.approve"]],
            [after: Base.url_encode64("after=c", padding: false)]
          ],
          do: list.(opts)

      get.(@ada.id)
      get.("6f1c0a1e-0000-4000-8000-00000000000f")
      get_within.(@ada.id, deadline: 100)

      for id <- [@ada.id, "6f1c0a1e-0000-4000-8000-00000000000f"],
          do: check.(people: [id], capabilities: ["shop.approve"], deadline: 100)
    end
  end

  for granter <- @granters do
    test "#{inspect(granter)} answers within Grants.Granter's types" do
      %{grant_2: grant, revoke_3: revoke} =
        Hammox.protect(unquote(granter), Granter, grant: 2, revoke: 3)

      grant.(%{}, email: "ada@example.com", name: "Ada", role: "clinic.client")
      revoke.(%{}, @ada.id, "clinic.client")
    end
  end

  test "the tests' stand-ins answer a refusal within the types too" do
    stub_people({:error, :not_agreed})
    stub_grants({:error, :beyond_rule})

    %{list_1: list} = Hammox.protect(Testing.People, Directory, list: 1)
    %{grant_2: grant} = Hammox.protect(Testing.Grants, Granter, grant: 2)

    assert list.([]) == {:error, :not_agreed}
    assert grant.(%{}, email: "ada@example.com", role: "clinic.client") == {:error, :beyond_rule}
  end

  test "the tests' stand-in answers a check from its people, or that nobody could tell" do
    stub_people([Map.put(@ada, :capabilities, ["shop.approve"])])
    %{check_1: check} = Hammox.protect(Testing.People, Directory, check: 1)
    asked = [people: [@ada.id], capabilities: ["shop.approve"]]

    assert check.(asked) == {:ok, %{@ada.id => true}}

    stub_people({:error, :unavailable})
    assert check.(asked) == {:error, :unavailable}
  end

  test "a directory written before get/2 and check/1 still holds the behaviour" do
    assert Enum.sort(Directory.behaviour_info(:optional_callbacks)) == [check: 1, get: 2]
  end

  test "a reason outside the types is caught, as a host's mock would catch it" do
    stub_people({:error, :timeout})
    %{list_1: list} = Hammox.protect(Testing.People, Directory, list: 1)

    assert_raise Hammox.TypeMatchError, fn -> list.([]) end
  end
end
