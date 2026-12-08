defmodule PkgHiveDashboardWeb.AccessLive do
  @moduledoc "Who may control the active core: approve or deny requests, revoke keys. Shows this dashboard's own key."
  use PkgHiveDashboardWeb, :live_view
  alias PkgHiveDashboard.Identity
  alias PkgHiveDashboard.Hive.{Control, View}
  alias PkgHiveDashboardWeb.Toast

  def mount(_params, _session, socket) do
    {:ok, socket |> assign(page_title: "Access", me_fp: Identity.fingerprint(), me_name: Identity.name()) |> load()}
  end

  def handle_event(op, %{"key" => key}, socket) when op in ~w(approve deny revoke) do
    socket =
      case Control.call("access", %{"op" => op, "key" => key, "by" => Identity.name()}) do
        {:ok, list} -> socket |> assign_list(list) |> Toast.push(done(op))
        {:error, msg} -> Toast.push(socket, msg, :error)
      end

    {:noreply, socket}
  end

  def handle_event(_, _, socket), do: {:noreply, socket}

  # the hive snapshot arrives every few seconds: pick up new requests and decisions with it
  def handle_info({:hive, _}, socket), do: {:noreply, load(socket)}
  def handle_info(_, socket), do: {:noreply, socket}

  defp load(socket) do
    if Control.available?() do
      case Control.call("access", %{"op" => "list"}) do
        {:ok, list} -> assign_list(socket, list)
        {:error, msg} -> assign(socket, keys: nil, pending: [], problem: msg)
      end
    else
      assign(socket, keys: nil, pending: [], problem: "This dashboard does not have access to the active core yet.")
    end
  end

  defp assign_list(socket, list), do: assign(socket, keys: list["keys"] || [], pending: list["pending"] || [], problem: nil)

  defp done("approve"), do: "Approved."
  defp done("deny"), do: "Denied."
  defp done(_), do: "Access removed."

  def render(assigns) do
    snap = assigns.snap
    me = View.self_node(snap)
    assigns = assign(assigns, me: me)

    ~H"""
    <Layouts.shell active={:settings} snap={@snap} title="Access" sub={"Who may control #{View.label(@me)}"} toast={@toast} cores={@cores} core_confirm={@core_confirm}>
      <div :if={@problem} class="banner">{@problem}</div>

      <div class="card" style="margin-top:20px"><h3>Requests <small>waiting for a decision</small></h3><div class="list">
        <div :for={p <- @pending} class="it">
          <div class="ico" style="background:var(--warn-bg);color:var(--warn-fg)">?</div>
          <div><div class="t">{p["name"]}</div><div class="s mono">{p["fingerprint"]} · from {p["addr"]}</div></div>
          <div class="r"><button class="pill" phx-click="approve" phx-value-key={p["key"]}>Approve</button> <button class="pill ghost" phx-click="deny" phx-value-key={p["key"]}>Deny</button></div>
        </div>
        <div :if={@pending == []} class="note">No requests. A dashboard that asks for access shows up here and in the core's terminal screen (<b>pkghive access</b>).</div>
      </div></div>

      <div :if={@keys} class="card" style="margin-top:20px"><h3>Dashboards with access</h3><div class="list">
        <div :for={k <- @keys} class="it">
          <div class="ico" style="background:var(--ok-bg);color:var(--ok-fg)">✓</div>
          <div><div class="t">{k["name"]} <span :if={k["fingerprint"] == @me_fp} class="chip a">this dashboard</span></div><div class="s mono">{k["fingerprint"]} · approved by {k["by"]}</div></div>
          <div class="r"><button class="pill ghost" phx-click="revoke" phx-value-key={k["key"]} data-confirm={"Remove access for #{k["name"]}?"}>Remove</button></div>
        </div>
      </div></div>

      <div class="card" style="margin-top:20px"><h3>This dashboard <small>{@me_name}</small></h3>
        <div class="s mono" style="margin-top:6px">{@me_fp}</div>
        <div class="note" style="margin-top:12px">Cores know this dashboard by its key. The private half stays in a file only this dashboard can read.</div>
      </div>
    </Layouts.shell>
    """
  end
end
