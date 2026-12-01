defmodule EhosContract.Assistant do
  @moduledoc """
  What a contract opens to an AI assistant: which of its commands, queries and
  recorded events an assistant may see, with what guidance, and whether a person
  confirms a command or a recording before it is sent.

  A contract implements this behaviour for its own capabilities, in its own module:

      defmodule Lending.Contracts.Circulation do
        use EhosContract.Contract,
          domain: Lending.Domain,
          context: :circulation,
          id: "lending.circulation"

        @behaviour EhosContract.Assistant

        alias EhosContract.Assistant.Capability

        # aggregate :loan … query :overdue_loans …

        @impl EhosContract.Assistant
        def exposure(%Capability{name: :overdue_loans}), do: :featured
        def exposure(%Capability{name: :lend_book}), do: :listed
        def exposure(_capability), do: :hidden

        @impl EhosContract.Assistant
        def guidance(%Capability{name: :lend_book}),
          do: "Ask for the reader's card number; never guess it from a name."

        def guidance(_capability), do: nil

        @impl EhosContract.Assistant
        def confirm?(%Capability{kind: :command}), do: true
        def confirm?(_capability), do: false
      end

  Only what a person may do is asked about: each capability of
  `EhosContract.Model.capabilities/1` but a subscription. A command or a query only
  the application's own code issues has no capability and is never opened.

  ## A domain's default

  A domain (`EhosContract.Domain`) may implement the same behaviour, as the default for
  every contract that names it. Each callback is decided on its own: the contract's
  answer where it implements that callback, else the domain's, else `:hidden`, no
  guidance and no confirmation. Two limits keep a domain from opening what a
  contract's author did not choose:

  - a domain's `exposure/1` answers `:hidden` or `:listed`, never `:featured`;
  - a command or a recording confirms when either the contract or the domain says so:
    the contract's `false` does not undo its domain's `true`.

      defmodule Lending.Domain do
        use EhosContract.Domain, name: :lending, language: :en

        @behaviour EhosContract.Assistant

        @impl EhosContract.Assistant
        def exposure(%EhosContract.Assistant.Capability{kind: :query}), do: :listed
        def exposure(_capability), do: :hidden
      end

  A module implements the behaviour only when it declares it with `@behaviour`: a
  function of the same name in a module that does not is not asked.

  **The callbacks run at compile time.** The `:ehos_contract` compiler calls them on each
  compile, `mix ehos_contract.assistant` calls them too, and so does `mix ehos_contract.check`
  in a project without that compiler,
  before the application starts. Answer from the capability alone: read no database, no
  configuration of the running application and no network. A callback that raises is
  refused, and one that waits slows every compile.

  ## What is refused

  The `:ehos_contract` compiler asks each callback about each capability after Elixir
  compiles the project, and fails the compile (codes `E1` to `E4`) on a domain's
  `:featured`, an answer a callback may not give or a callback that raises, guidance
  that is blank or longer than 1,000 characters, and more than five featured
  capabilities in the application. A `description:` longer than 500 Unicode code points
  does not compile either (`E5`), whether or not its capability is open.
  `mix ehos_contract.assistant` writes what the answers open.
  """

  defmodule Capability do
    @moduledoc """
    The capability a callback of `EhosContract.Assistant` is asked about.

    - `contract`, the `id:` of the contract that declares it, `"lending.circulation"`;
    - `kind`, `:command`, `:query`, or `:record` for an event an actor records
      (`recorded_by:`);
    - `name`, its name in the contract, `:lend_book`, unique in the domain;
    - `capability`, the name the platform grants it by, `"lending.lend_book"`.
    """

    @enforce_keys [:contract, :kind, :name, :capability]
    defstruct [:contract, :kind, :name, :capability]

    @typedoc "A capability as the callbacks receive it."
    @type t :: %__MODULE__{
            contract: String.t(),
            kind: :command | :query | :record,
            name: atom(),
            capability: String.t()
          }
  end

  @typedoc "Whether an assistant sees a capability, and how."
  @type exposure :: :hidden | :listed | :featured

  @doc """
  Whether an assistant sees the capability: `:hidden`, the default; `:listed`, found
  when the assistant searches; or `:featured`, offered to the assistant as a tool of
  its own. A domain never answers `:featured`.
  """
  @callback exposure(Capability.t()) :: exposure()

  @doc """
  Text for the assistant beyond the capability's own label and description: when to
  use it, what to ask the person first, what to avoid. At most 1,000 characters, or
  `nil` for none.
  """
  @callback guidance(Capability.t()) :: String.t() | nil

  @doc """
  Whether the person confirms a command or a recording before the assistant sends it.
  Asked only for a command or a recording; a query is never confirmed.
  """
  @callback confirm?(Capability.t()) :: boolean()

  @optional_callbacks exposure: 1, guidance: 1, confirm?: 1

  @doc "The most characters `c:guidance/1` may answer."
  @spec max_guidance() :: pos_integer()
  def max_guidance, do: 1_000

  @doc """
  The most characters a `description:` may hold, on a command, a query, an event, or in
  the `use` of a contract or a process module, counted in Unicode code points. A longer
  one does not compile.
  """
  @spec max_description() :: pos_integer()
  def max_description, do: 500

  @doc "The most capabilities an application may feature."
  @spec max_featured() :: pos_integer()
  def max_featured, do: 5
end
