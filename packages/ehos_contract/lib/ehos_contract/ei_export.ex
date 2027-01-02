defmodule EhosContract.EiExport do
  @moduledoc """
  The export of an application's read models to EHOS's reader: what of them leaves, and
  the door it reads them through.

  **What leaves** is decided in the contract and the domain, by `ei:` on a read model,
  on its row fields and on a domain value, and written for EHOS by
  `mix ehos_contract.ei_export` (`EhosContract.EiExport.Document`). A read model leaves
  only when its contract marks it: `ei: :rows`, `ei: :document` or `ei: :transcript`.
  Without a mark, nothing of it leaves. The compiler refuses a marked one that would send
  free text nobody decided on (`P8`).

  **The door** is a query every application serves and no contract declares,
  `ehos_export`:

      EhosContract.call({:query, "ehos_export"},
        %{"view" => "clinic_payments", "limit" => "500", "cursor" => cursor},
        actor: actor)

  and over HTTP, through `EhosContract.Plug`,
  `GET <mount>/queries/ehos_export?view=<table>&limit=<n>&cursor=<cursor>`. Only EHOS's
  reader holds its capability, `capability/0`, scoped to the views it may read
  (`EhosContract.Auth` verifies its credential). A page answers

      %{format: "3f2a9c41d0e7", rows: [%{"key" => [...], "values" => %{...}}],
        removed: [], read_at: "2026-12-22T09:10:00.123456Z", next: cursor}

  the rows in their key's order, at most `limit` of them (1 to 1000, 500 by default) and
  about 1 MiB, always at least one; `next` is the cursor of the next page, `nil` after
  the last. Values are in the log's form, only those that leave; a personal value that
  leaves and whose subject was erased is `nil`.

  **A read by changes** sends `"since"` on its first page: the `read_at` of an earlier
  read, sent back as it came. Its pages hold each row whose last change is at or after
  that date. Their `removed` holds the key of each row that left the view since then and
  is not in it now. Rows and keys come in one key order, and `limit` counts both. A later
  page sends only its `cursor`, which carries the rest. `read_at` is the same on every
  page of one read: the date to send next time, in UTC with microseconds. It is `nil`
  only in a whole read, when the application has no date to give:

  - the table keeps no record of changes (`EhosContract.Migrations.record_changes/2`);
  - the read runs inside a caller's transaction;
  - another transaction was writing to the table for 2 seconds.

  Every change committed before a read's first page is in that read or an earlier one.

  **A read model marked `ei: :document` or `ei: :transcript`** is also read as documents,
  with `"kind" => "documents"`: the same page, each row as

      %{"key" => [...], "title" => "North branch", "label" => "Branches",
        "attributes" => [%{"field" => "name", "label" => "Name", "type" => "string",
                           "value" => "North branch"}, ...]}

  under `documents:` instead of `rows:`. Its `title` is the value of its `title:` field;
  each attribute is a field that leaves, with its `label:`. An enum's value is its
  member's label, and a reference that leaves as it is shows the title of the document
  it refers to, when a document view the reader may read is keyed by its referent and
  holds it; otherwise it stays the id. The compiler refuses a document view that could
  not be read as one (`P9`).

  No page says what a number counts, which field dates a document, nor whether a document
  is speech (`ei: :transcript`). The export document does, for each field and each view
  (`EhosContract.EiExport.Document`).

  It answers `{:error, reason}`, and the Plug the status beside it:

  | Reason | Status | When |
  | --- | --- | --- |
  | `:no_actor` | 401 | no credential |
  | `:missing_capability`, or the `EhosContract.Authorizer`'s | 403 | not EHOS's reader, or a view not granted |
  | `:not_found` | 404 | no read model of the application that leaves has that table |
  | `:invalid_kind`, `:invalid_limit`, `:invalid_cursor` | 400 | a kind other than `rows` or `documents`, or documents of a read model that is neither `ei: :document` nor `ei: :transcript`; a limit or a cursor it cannot read |
  | `:invalid_since` | 400 | a `since` it cannot read as an RFC 3339 instant, beside a `cursor`, or with documents |
  | `:format_changed` | 409 | the cursor is of another format or version of the read model: start over |
  | `:unknown_since` | 409 | the record of changes cannot say what changed since that date: it begins later, the date is later than any it gave out, the table keeps none, or the read runs inside a caller's transaction. Read the view whole |
  | `{:not_ready, state}` | 503 | the read model, or a document view whose titles a page of documents shows, does not hold its log now: `:rebuilding`, `:stale`, `:failing`, `:forgetting` while an erasure has not reached it, or `:busy` when a page could not have a lock in 2 seconds, did not finish its reads in 10 seconds, or began a read by changes while a transaction held the table to write for 2 seconds |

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
          | :invalid_since
          | :format_changed
          | :unknown_since
          | {:not_ready, :rebuilding | :stale | :failing | :forgetting | :busy}
          | EhosContract.Authorizer.reason()

  @doc """
  The capability of EHOS's reader, `"ehos_export"`. No declaration has it: it has no dot,
  so no capability a contract derives can equal it, and no role of a domain grants it.
  """
  @spec capability() :: String.t()
  def capability, do: @capability
end
