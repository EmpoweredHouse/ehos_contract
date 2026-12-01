defmodule Mix.Tasks.EhosContract.Assistant do
  @shortdoc "Writes the ehos.assistant/v1 document: what the application opens to an AI assistant"

  @moduledoc """
  Writes the `ehos.assistant/v1` document of the application: which commands, queries
  and recorded events its contracts and domains open to an AI assistant, with their
  guidance, whether a person confirms them, and the JSON Schema of what a call sends
  (`EhosContract.Assistant.Document`).

      mix ehos_contract.assistant --output assistant.json
      mix ehos_contract.assistant

  | Option | Value |
  | --- | --- |
  | `--output` | a file for the document. Without it, the document goes to the standard output. |

  The task compiles the project and reads the contracts and process modules of
  `config :ehos_contract, applications:`, as `mix ehos_contract.graph` does; it starts
  nothing. A contract opens a capability by implementing `EhosContract.Assistant`, and
  a domain by implementing it as the default for its contracts. With neither, every
  capability stays hidden, and the document lists none.

  The `:ehos_contract` compiler refuses what the document cannot hold: a domain that
  features a capability, an answer a callback may not give, guidance that is blank or
  longer than 1,000 characters, more than five featured capabilities. The task refuses the
  same, naming each answer. The two can count the five over different contracts: the
  compiler counts those of the project it compiles, and the task those of
  `config :ehos_contract, applications:`, which can name more than one application.

  `--output` replaces the file whole: the task writes the document beside it and renames it
  into place, so a run that fails leaves the earlier document as it was.

  Use `--output`: Erlang keeps the standard output in latin1 when it is not a terminal,
  and labels are in the client's language. Mix also prints the compile to the standard
  output before the task runs.
  """

  use Boundary, classify_to: EhosContract
  use Mix.Task

  alias EhosContract.Assistant.Document

  @impl Mix.Task
  def run(args) do
    :io.setopts(:standard_io, encoding: :unicode)

    {opts, rest} = OptionParser.parse!(args, strict: [output: :string])

    if rest != [], do: Mix.raise("unexpected arguments: #{Enum.join(rest, " ")}")
    if opts[:output] == "", do: Mix.raise("--output needs a file")

    Mix.Task.run("compile")
    Application.load(:ehos_contract)
    EhosContract.Registry.load!()

    document =
      try do
        Document.build(EhosContract.Registry.contracts(), EhosContract.Registry.processes())
      rescue
        error in ArgumentError -> Mix.raise(Exception.message(error))
      end

    text = Document.encode(document, pretty: true) <> "\n"
    open = length(document["capabilities"])

    case opts[:output] do
      nil ->
        Mix.shell().info(text)

      path ->
        replace!(path, text)
        Mix.shell().info("written: #{path}, #{open} capabilities open to an assistant")
    end
  end

  # Written beside the file, then renamed over it: a write that fails or is cut short leaves
  # the earlier document whole, never half of the new one in its place.
  defp replace!(path, text) do
    temporary = "#{path}.#{System.unique_integer([:positive])}.tmp"

    try do
      File.write!(temporary, text)
      File.rename!(temporary, path)
    after
      File.rm(temporary)
    end
  end
end
