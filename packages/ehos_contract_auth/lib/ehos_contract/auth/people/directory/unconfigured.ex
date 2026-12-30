defmodule EhosContract.Auth.People.Directory.Unconfigured do
  @moduledoc """
  The `EhosContract.Auth.People.Directory` of a release started without EHOS's
  credentials, and `EhosContract.Auth.People.directory/0`'s answer there: every call
  answers `{:error, :unavailable}`, which a page already says in words, rather than an
  empty list that reads as a company with nobody in it.
  """

  @behaviour EhosContract.Auth.People.Directory

  @impl true
  @doc "`{:error, :unavailable}`."
  @spec list(keyword()) :: {:error, :unavailable}
  def list(_opts \\ []), do: {:error, :unavailable}

  @impl true
  @doc "`{:error, :unavailable}`."
  @spec get(String.t(), keyword()) :: {:error, :unavailable}
  def get(_id, _opts \\ []), do: {:error, :unavailable}

  @impl true
  @doc """
  `{:error, :unavailable}`, for every person and never a `false`.

      {:error, :unavailable} =
        EhosContract.Auth.People.Directory.Unconfigured.check(
          people: ["6f1c0a1e-0000-4000-8000-000000000001"],
          capabilities: ["shop.approve_order"]
        )
  """
  @spec check(keyword()) :: {:error, :unavailable}
  def check(_opts), do: {:error, :unavailable}
end
