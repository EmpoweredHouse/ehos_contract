defmodule EhosContractHost.EiExportDocumentTest do
  @moduledoc """
  #808: what of the case studies' read models leaves for EHOS's reader, as
  `mix ehos_contract.ei_export --domain <name>` writes it. Only `Lending`'s member
  directory has a table: its membership leaves as a pseudonym of its own, since nobody
  typed it, its member as one of the member, and the member's name and email stay.
  Every domain's document holds to its schema.
  """

  use ExUnit.Case, async: true

  alias EhosContract.EiExport.Document

  defp document(domain), do: Document.build(domain, EhosContract.Registry.contracts())

  test "Lending's member directory sends its ids as pseudonyms, and nothing personal" do
    views = for v <- document(Lending.Domain)["views"], v["exportable"], do: v

    assert [%{"name" => "lending_member_directory", "key" => ["membership_id"]} = view] = views

    assert for(f <- view["fields"], do: {f["name"], f["exit"], f["schema"]["x-ehos-pseudonym"]}) ==
             [
               {"membership_id", "pseudonym", "untyped:lending_member_directory.membership_id"},
               {"member_id", "pseudonym", "member"}
             ]

    assert document(Lending.Domain)["untyped_ids"] == [
             %{
               "view" => "lending_member_directory",
               "field" => "membership_id",
               "path" => [],
               "exit" => "pseudonym"
             }
           ]
  end

  test "every domain's document holds to its JSON Schema" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()

    for domain <- EhosContract.Registry.domains() do
      decoded = domain |> document() |> Document.encode() |> Jason.decode!()

      case JSV.validate(decoded, schema) do
        {:ok, _valid} -> :ok
        {:error, error} -> flunk("#{inspect(domain)}: #{inspect(JSV.normalize_error(error))}")
      end
    end
  end
end
