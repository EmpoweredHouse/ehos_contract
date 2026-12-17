defmodule EhosContract.Auth.TestHost.VisitLive do
  @moduledoc """
  A clinic's visit page, signed in through EHOS (#815). `mount/3` takes the actor from
  `EhosContract.Auth.Session.actor/2`, as a host's page does, and the event
  `"record_payment"` issues `clinic.record_payment` with it through `EhosContract.call/3`.

  What the test puts in the session under `"test_host"` names the session's sign-in child
  and key process (`:session`) and the contracts the page serves (`:contracts`), which the
  test declares in its own file, where the engine's scan does not find them. The
  route's action says how the page behaves: `:show` issues the command; `:silent` never
  does; `:guarded` also asks `EhosContract.Auth` at mount whether to offer the button,
  which `live/2` runs twice.
  """
  use Phoenix.LiveView

  alias EhosContract.Auth.Session

  @impl true
  def mount(%{"visit_id" => visit_id}, session, socket) do
    %{session: opts, contracts: contracts} = Map.fetch!(session, "test_host")
    {:ok, actor} = Session.actor(session, opts)

    offered? =
      socket.assigns.live_action != :guarded or
        EhosContract.Auth.authorize(actor, request(hd(contracts))) == :ok

    {:ok,
     assign(socket, actor: actor, contracts: contracts, visit_id: visit_id, offered?: offered?)}
  end

  @impl true
  def handle_event("record_payment", _params, %{assigns: %{live_action: :silent}} = socket),
    do: {:noreply, socket}

  def handle_event("record_payment", _params, socket) do
    result =
      EhosContract.call(
        {:command, "clinic.record_payment"},
        %{"visit_id" => socket.assigns.visit_id},
        actor: socket.assigns.actor,
        contracts: socket.assigns.contracts
      )

    {:noreply, assign(socket, :result, result)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <p>Visit {@visit_id}</p>
    <button :if={@offered?} phx-click="record_payment">Record payment</button>
    """
  end

  defp request(contract) do
    %EhosContract.Authorizer.Request{
      kind: :command,
      capability: "clinic.record_payment",
      contract: contract,
      contract_id: EhosContract.Model.fetch(contract).id,
      version: "test"
    }
  end
end

defmodule EhosContract.Auth.TestHost.Router do
  @moduledoc "The visit's page, behind `EhosContract.Auth.Session`."
  use Phoenix.Router

  import Phoenix.LiveView.Router

  pipeline :signed_in do
    plug(:fetch_session)
    plug(:session)
  end

  scope "/" do
    pipe_through(:signed_in)

    live("/visits/:visit_id", EhosContract.Auth.TestHost.VisitLive, :show)
    live("/visits/:visit_id/silent", EhosContract.Auth.TestHost.VisitLive, :silent)
    live("/visits/:visit_id/guarded", EhosContract.Auth.TestHost.VisitLive, :guarded)
  end

  # The session plug with the sign-in child and key process the test names, which a host
  # writes once in its router.
  defp session(conn, _opts) do
    opts = (get_session(conn, "test_host") || %{})[:session] || []
    EhosContract.Auth.Session.call(conn, EhosContract.Auth.Session.init(opts))
  end
end

defmodule EhosContract.Auth.TestHost.Endpoint do
  @moduledoc "The endpoint the suite's LiveView tests drive; it never listens."
  use Phoenix.Endpoint, otp_app: :ehos_contract_auth

  @session_options [
    store: :cookie,
    key: "_ehos_contract_auth_test_host_key",
    signing_salt: "ehos-contract-auth-test-salt",
    same_site: "Lax"
  ]

  socket("/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session_options]])

  plug(Plug.Session, @session_options)
  plug(EhosContract.Auth.TestHost.Router)
end
