defmodule Mix.Tasks.EhosContract.EiExport do
  @shortdoc "Writes the ehos.ei_export/v1 document: what of the read models EHOS's reader takes"

  @moduledoc """
  Writes the `ehos.ei_export/v1` document of the application: which of its read models
  EHOS's reader may read, what each field that leaves is, and which values leave as
  pseudonyms (`EhosContract.EiExport.Document`).

      mix ehos_contract.ei_export --output ei_export.json
      mix ehos_contract.ei_export --domain lending

  | Option | Value |
  | --- | --- |
  | `--domain` | the domain's `name:`, when the configured applications have more than one. |
  | `--output` | a file for the document. Without it, the document goes to the standard output. |

  The task compiles the project and reads the domains and the contracts of
  `config :ehos_contract, applications:`, as `mix ehos_contract.assistant` does; it
  starts nothing. EHOS deploys one application from one document, the document of one
  domain: with more than one configured, `--domain` names it.

  What leaves is decided in the contract: `ei:` on a read model lets it leave, and `ei:` on
  its row fields and `ei: :blocked` on a domain value say what of it does. The compiler
  refuses a marked read model that would send free text nobody decided on (`P8`). The
  document only reports it: a read model without a mark is not in it. `--output` replaces the file whole, as the assistant task's
  does. Use `--output`: labels are in the client's language, and Erlang keeps the
  standard output in latin1 when it is not a terminal.
  """

  use Boundary, classify_to: EhosContract
  use Mix.Task

  alias EhosContract.EiExport.Document
  alias Mix.Tasks.EhosContract.Assistant

  @impl Mix.Task
  def run(args) do
    :io.setopts(:standard_io, encoding: :unicode)

    {opts, rest} = OptionParser.parse!(args, strict: [domain: :string, output: :string])

    if rest != [], do: Mix.raise("unexpected arguments: #{Enum.join(rest, " ")}")
    if opts[:output] == "", do: Mix.raise("--output needs a file")

    Mix.Task.run("compile")
    Application.load(:ehos_contract)
    EhosContract.Registry.load!()

    domain = domain!(EhosContract.Registry.domains(), opts[:domain])

    document =
      try do
        Document.build(domain, EhosContract.Registry.contracts())
      rescue
        error in ArgumentError -> Mix.raise(Exception.message(error))
      end

    text = Document.encode(document, pretty: true) <> "\n"
    open = Enum.count(document["views"], & &1["exportable"])

    case opts[:output] do
      nil ->
        Mix.shell().info(text)

      path ->
        Assistant.replace!(path, text)

        Mix.shell().info(
          "written: #{path}; EHOS's reader may read #{open} of the " <>
            "#{length(document["views"])} read models that the contracts mark with ei:"
        )
    end
  end

  defp domain!([], _name), do: Mix.raise("no domain in config :ehos_contract, applications:")
  defp domain!([domain], nil), do: domain

  defp domain!(domains, nil) do
    Mix.raise(
      "config :ehos_contract, applications: has #{length(domains)} domains (#{names(domains)}); " <>
        "EHOS deploys one application from one document, so name its domain with --domain"
    )
  end

  defp domain!(domains, name) do
    Enum.find(domains, &(Atom.to_string(EhosContract.Model.fetch(&1).name) == name)) ||
      Mix.raise("--domain #{name} names none of the configured domains: #{names(domains)}")
  end

  defp names(domains),
    do: Enum.map_join(domains, ", ", &Atom.to_string(EhosContract.Model.fetch(&1).name))
end
