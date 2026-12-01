defmodule EhosContract.OpenAPI do
  @moduledoc """
  An OpenAPI document generated from a contract's HTTP capabilities.

  Paths are relative to the mount of `EhosContract.Plug`: a human command is
  `POST /commands/<capability>` and a query is
  `GET /queries/<capability>`. Commands that only application code may issue have
  no capability and therefore no path. Recorded events are intentionally absent: the
  document describes the command-and-query API, not every route the plug can serve.

  The document uses OpenAPI 3.1.2 so its schemas are JSON Schema and can share the
  exact field projection used by `EhosContract.AsyncAPI`. It describes a bearer
  credential without claiming which issuer or token format the host uses; the host
  owns authentication, while `EhosContract.Plug` receives the verified actor.

  Each contract has its own document and digest. The digest covers the generated
  document without the digest key, so a consumer can compare a build artifact with
  the description served by an instance.
  """

  # Plan E10's projection of the D10 command-and-query API.

  alias EhosContract.{JsonSchema, Model}

  @openapi_version "3.1.2"

  @doc "The OpenAPI document for one contract, including its digest."
  @spec document(module() | map()) :: map()
  def document(contract) do
    body = body(contract)
    put_in(body, ["info", "x-ehos-contract-digest"], digest(body))
  end

  @doc "The stable digest of a document, ignoring the value already in its digest key."
  @spec digest(map()) :: String.t()
  def digest(document) do
    document
    |> update_in(["info"], &Map.delete(&1, "x-ehos-contract-digest"))
    |> EhosContract.Digest.document_hash()
  end

  @doc "Every registered contract, with its contract version and OpenAPI digest."
  @spec index() :: [map()]
  def index do
    for contract <- EhosContract.Registry.contracts(), model = Model.fetch(contract) do
      document = document(contract)

      %{
        "contract" => model.id,
        "module" => inspect(contract),
        "version" => model.version,
        "digest" => document["info"]["x-ehos-contract-digest"]
      }
    end
    |> Enum.sort_by(& &1["contract"])
  end

  defp body(contract) do
    model = Model.fetch(contract)
    domain = Model.fetch(model.domain)

    %{
      "openapi" => @openapi_version,
      "jsonSchemaDialect" => "https://spec.openapis.org/oas/3.1/dialect/base",
      "info" => %{
        "title" => inspect(model.module),
        # Plan DD, P1a (#183): the name the API is asked by, to join with the report.
        "x-ehos-contract-id" => model.id,
        "version" => model.version,
        "x-ehos-contract-engine" => EhosContract.version()
      },
      "paths" => paths(model, domain),
      "security" => [%{"bearerAuth" => []}],
      "components" => %{
        "securitySchemes" => %{
          "bearerAuth" => %{
            "type" => "http",
            "scheme" => "bearer",
            "description" => "A credential verified by the host before EhosContract.Plug."
          }
        }
      }
    }
  end

  defp paths(model, domain) do
    for {capability, access} <- Model.capabilities(model),
        access.kind in [:command, :query],
        into: %{} do
      case access.kind do
        :command -> command_path(model, domain, capability, access)
        :query -> query_path(model, domain, capability, access)
      end
    end
  end

  defp command_path(model, domain, capability, access) do
    command = Enum.find(model.commands, &(&1.name == access.name))
    fields = command_fields(model, command)

    {"/commands/#{capability}",
     %{
       "post" =>
         operation(command, capability, access)
         |> Map.merge(%{
           "operationId" => "command_#{command.name}",
           "parameters" => command_headers(command),
           "requestBody" => %{
             "required" => true,
             "content" => %{
               "application/json" => %{"schema" => JsonSchema.object(fields, domain)}
             }
           },
           "responses" => command_responses(command)
         })
     }}
  end

  defp query_path(model, domain, capability, access) do
    query = Enum.find(model.queries, &(&1.name == access.name))
    read_model = Enum.find(model.read_models, &(&1.name == query.reads))

    {"/queries/#{capability}",
     %{
       "get" =>
         operation(query, capability, access)
         |> Map.merge(%{
           "operationId" => "query_#{query.name}",
           "parameters" => Enum.map(query.params, &query_parameter(&1, domain)),
           "responses" => query_responses(query, read_model, domain)
         })
     }}
  end

  defp operation(declaration, capability, access) do
    %{
      "summary" => declaration.label,
      "x-ehos-contract-capability" => capability,
      "x-ehos-contract-roles" => access.roles,
      "x-ehos-contract-scope" => access.scope && to_string(access.scope)
    }
  end

  # What a request sends: not an identity the library generates, and not a field the
  # host supplies (plan T1), which a request that sends it is refused for.
  defp command_fields(model, command) do
    excluded = EhosContract.Form.excluded(model, command)
    Enum.reject(command.fields, &(&1.name in excluded))
  end

  defp command_headers(command) do
    [
      %{
        "name" => "idempotency-key",
        "in" => "header",
        "required" => Map.get(command, :creates, false),
        "schema" => %{"type" => "string", "pattern" => "^[!-~]{1,255}$"},
        "description" =>
          "Idempotency key, printable ASCII of at most 255 bytes; required when the command " <>
            "creates its aggregate."
      },
      %{
        "name" => "x-correlation-id",
        "in" => "header",
        "required" => false,
        "schema" => %{"type" => "string", "format" => "uuid"}
      }
    ]
  end

  defp query_parameter(field, domain) do
    parameter = %{
      "name" => to_string(field.name),
      "in" => "query",
      "required" => not Map.get(field, :optional, false),
      "schema" => JsonSchema.field(field, domain)
    }

    case query_shape(field.type, domain) do
      :object -> Map.merge(parameter, %{"style" => "deepObject", "explode" => true})
      _scalar_or_array -> Map.merge(parameter, %{"style" => "form", "explode" => true})
    end
  end

  defp query_shape({:list, _inner}, _domain), do: :array

  defp query_shape(type, domain) when is_atom(type) do
    case Enum.find(domain.values, &(&1.name == type)) do
      %{type: nil} -> :object
      %{type: inner} -> query_shape(inner, domain)
      nil -> :scalar
    end
  end

  defp query_shape(_type, _domain), do: :scalar

  # Plan T1: a 503 only where the host supplies a field, so no other command's
  # document, nor its digest, moves.
  defp command_responses(command) do
    if Enum.any?(command.fields, &(Map.get(&1, :supplied_by) == :host)),
      do:
        Map.put(command_responses(), "503", %{
          "description" => "The host could not supply a field; nothing was written"
        }),
      else: command_responses()
  end

  defp command_responses do
    %{
      "200" => %{"description" => "Command accepted", "content" => json(receipt_schema())},
      "400" => %{
        "description" => "Invalid JSON body, correlation identifier or idempotency key"
      },
      "401" => %{"description" => "No verified actor"},
      "403" => %{"description" => "Capability or scope refused"},
      "404" => %{"description" => "Capability not found"},
      "409" => %{"description" => "Conflict or reused idempotency key"},
      "410" => %{"description" => "Personal-data subject erased"},
      "415" => %{"description" => "Body without content-type application/json"},
      "422" => %{
        "description" =>
          "Invalid fields, missing idempotency key, key too long, or invariant rejection"
      }
    }
  end

  defp query_responses(query, read_model, domain) do
    response = query_answer(query, read_model, domain)

    %{
      "200" => %{"description" => "Query answered", "content" => json(response)},
      "401" => %{"description" => "No verified actor"},
      "403" => %{"description" => "Capability or scope refused"},
      "404" => %{"description" => "Capability not found"},
      "422" => %{"description" => "Invalid query parameters"}
    }
  end

  @doc false
  # A query's answer, `{"rows": [...]}` or `{"row": ...}`: the OpenAPI document's response
  # and the assistant document's output (#713).
  @spec query_answer(map(), map(), module() | map()) :: map()
  def query_answer(query, read_model, domain) do
    row = JsonSchema.object(read_model.fields, domain, erased: true)

    {key, answer} =
      if query.returns == :one,
        do: {"row", %{"anyOf" => [row, %{"type" => "null"}]}},
        else: {"rows", %{"type" => "array", "items" => row}}

    %{
      "type" => "object",
      "properties" => %{key => answer},
      "required" => [key],
      "additionalProperties" => false
    }
  end

  defp receipt_schema do
    event = %{
      "type" => "object",
      "properties" => %{
        "type" => %{"type" => "string"},
        "position" => %{"type" => "integer"}
      },
      "required" => ["position", "type"],
      "additionalProperties" => false
    }

    %{
      "type" => "object",
      "properties" => %{
        "command_id" => %{"type" => "string"},
        "identity" => %{"type" => "object", "additionalProperties" => %{"type" => "string"}},
        "positions" => %{"type" => "array", "items" => %{"type" => "integer"}},
        "position" => %{"anyOf" => [%{"type" => "integer"}, %{"type" => "null"}]},
        "duplicate" => %{"type" => "boolean"},
        "events" => %{"type" => "array", "items" => event}
      },
      "required" => ["command_id", "duplicate", "events", "identity", "position", "positions"],
      "additionalProperties" => false
    }
  end

  defp json(schema), do: %{"application/json" => %{"schema" => schema}}
end
