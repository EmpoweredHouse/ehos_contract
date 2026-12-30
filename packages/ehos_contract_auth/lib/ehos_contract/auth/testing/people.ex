defmodule EhosContract.Auth.Testing.People do
  @moduledoc """
  The `EhosContract.Auth.People.Directory` of a host's tests: the people
  `EhosContract.Auth.Testing.stub_people/1` gave the test, nobody when it gave none. It
  answers as `EhosContract.Auth.People.Directory.Static` does over them.

      # config/test.exs
      config :ehos_contract_auth, people_directory: EhosContract.Auth.Testing.People
  """

  @behaviour EhosContract.Auth.People.Directory

  alias EhosContract.Auth.People
  alias EhosContract.Auth.People.Directory.Static
  alias EhosContract.Auth.People.Person
  alias EhosContract.Auth.Testing

  @impl true
  @doc "The test's people `opts` match, on one page."
  @spec list([People.list_option()]) ::
          {:ok, %{people: [Person.t()], next: nil}} | {:error, People.reason()}
  def list(opts \\ []) do
    case Testing.stubbed!(:people, []) do
      {:error, reason} -> {:error, reason}
      people -> Static.list(opts, people)
    end
  end

  @impl true
  @doc "The test's person `id` names."
  @spec get(String.t(), [People.call_option()]) ::
          {:ok, Person.t()} | {:error, People.reason()}
  def get(id, opts \\ []) do
    case Testing.stubbed!(:people, []) do
      {:error, reason} -> {:error, reason}
      people -> Static.get(id, opts, people)
    end
  end

  @impl true
  @doc """
  Whether each of the people named holds every one of the capabilities, which
  `capabilities:` gives each of the test's people.

      ada = "6f1c0a1e-0000-4000-8000-000000000001"

      EhosContract.Auth.Testing.stub_people([
        %{id: ada, email: "ada@example.com", capabilities: ["shop.approve_order"]}
      ])

      {:ok, %{^ada => true}} =
        EhosContract.Auth.Testing.People.check(
          people: [ada],
          capabilities: ["shop.approve_order"]
        )

  An id that none of the test's people has makes the whole call `{:error, :unknown_person}`.
  An error the test gave to `stub_people/1` is the answer as it is.
  """
  @spec check([People.check_option()]) ::
          {:ok, %{String.t() => boolean()}} | {:error, People.reason()}
  def check(opts) do
    case Testing.stubbed!(:people, []) do
      {:error, reason} -> {:error, reason}
      people -> Static.check(opts, people)
    end
  end
end
