defmodule EhosContract.EiExport do
  @moduledoc """
  The export of an application's read models to EHOS's reader: what of them leaves, and
  the door it reads them through.

  **What leaves** is decided in the contract and the domain, by `ei:` on a read model,
  on its row fields and on a domain value, and written for EHOS by
  `mix ehos_contract.ei_export` (`EhosContract.EiExport.Document`). A read model with a
  `table:` leaves unless it says `ei: :blocked`; the compiler refuses one that would
  send free text nobody decided on (`P8`).

  **The door** is a query every application serves and no contract declares,
  `ehos_export`:

      EhosContract.call({:query, "ehos_export"},
        %{"view" => "clinic_payments", "limit" => "500", "cursor" => cursor},
        actor: actor)

  and over HTTP, through `EhosContract.Plug`,
  `GET <mount>/queries/ehos_export?view=<table>&limit=<n>&cursor=<cursor>`. Only EHOS's
  reader holds its capability, `capability/0`, scoped to the views it may read
  (`EhosContract.Auth` verifies its credential). A page answers

      %{format: "3f2a9c41d0e7", rows: [%{"key" => [...], "values" => %{...}}], next: cursor}

  the rows in their key's order, at most `limit` of them (1 to 1000, 500 by default) and
  about 1 MiB, always at least one; `next` is the cursor of the next page, `nil` after
  the last. Values are in the log's form, only those that leave; a personal value that
  leaves and whose subject was erased is `nil`.

  **A read model marked `ei: :document`** is also read as documents, with
  `"kind" => "documents"`: the same page, each row as

      %{"key" => [...], "title" => "North branch", "label" => "Branches",
        "attributes" => [%{"field" => "name", "label" => "Name", "type" => "string",
                           "value" => "North branch"}, ...]}

  under `documents:` instead of `rows:`. Its `title` is the value of its `title:` field;
  each attribute is a field that leaves, with its `label:`. An enum's value is its
  member's label, and a reference that leaves as it is shows the title of the document
  it refers to, when a document view the reader may read is keyed by its referent and
  holds it; otherwise it stays the id. The compiler refuses a document view that could
  not be read as one (`P9`).

  It answers `{:error, reason}`, and the Plug the status beside it:

  | Reason | Status | When |
  | --- | --- | --- |
  | `:no_actor` | 401 | no credential |
  | `:missing_capability`, or the `EhosContract.Authorizer`'s | 403 | not EHOS's reader, or a view not granted |
  | `:not_found` | 404 | no read model of the application that leaves has that table |
  | `:invalid_kind`, `:invalid_limit`, `:invalid_cursor` | 400 | a kind other than `rows` or `documents`, or documents of a read model that is not `ei: :document`; a limit or a cursor it cannot read |
  | `:format_changed` | 409 | the cursor is of another format or version of the read model: start over |
  | `{:not_ready, state}` | 503 | the read model, or a document view whose titles a page of documents shows, does not hold its log now: `:rebuilding`, `:stale`, `:failing`, `:forgetting` while an erasure has not reached it, or `:busy` when a page could not have a lock in 2 seconds, or did not finish its reads in 10 seconds |

  Every page is checked, so a reader that meets a 503 or a 409 starts its scan over.
  """

  @capability "ehos_export"

  @typedoc "Why the export answers no page: the table above."
  @type reason ::
          :no_actor
          | :not_found
          | :invalid_kind
          | :invalid_limit
          | :invalid_cursor
          | :format_changed
          | {:not_ready, :rebuilding | :stale | :failing | :forgetting | :busy}
          | EhosContract.Authorizer.reason()

  @doc """
  The capability of EHOS's reader, `"ehos_export"`. No declaration has it: it has no dot,
  so no capability a contract derives can equal it, and no role of a domain grants it.
  """
  @spec capability() :: String.t()
  def capability, do: @capability
end
