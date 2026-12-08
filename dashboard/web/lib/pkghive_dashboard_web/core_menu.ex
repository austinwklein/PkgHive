defmodule PkgHiveDashboardWeb.CoreMenu do
  @moduledoc "The drop-down at the top right: which core is controlled, the others on offer, and how to get access to one."
  use PkgHiveDashboardWeb, :html
  alias PkgHiveDashboard.Hive.View

  attr :cores, :map, required: true
  attr :snap, :map, required: true
  attr :confirm, :any, default: nil

  def menu(assigns) do
    known = Enum.map(assigns.cores.cores, & &1.url)
    active = Enum.find(assigns.cores.cores, & &1.active?)
    assigns = assign(assigns, active: active, others: View.core_candidates(assigns.snap, known))

    ~H"""
    <details class="coremenu" id="coremenu">
      <summary>
        <span class="cm-dot" data-state={state_of(@active)}></span>
        <span class="cm-name">{if @active, do: @active.name, else: "No core"}</span>
        <span class="cm-caret">▾</span>
      </summary>
      <div class="cm-pop">
        <div class="cm-head">Core being controlled</div>
        <div :for={c <- @cores.cores} class="cm-row">
          <button class="cm-pick" phx-click="core:switch" phx-value-url={c.url} disabled={c.active?}>
            <b>{c.name}</b>
            <small>{c.url}</small>
          </button>
          <span class={["chip", chip(c.access)]}>{label(c.access)}</span>
        </div>
        <div :if={@cores.cores == []} class="cm-note">No core yet. Add one below.</div>

        <div :if={@active && @active.access in [:none, :offline]} class="cm-action">
          <button class="pill" phx-click="core:request">Request access</button>
        </div>
        <div :if={@active && @active.access == :pending} class="cm-note">Waiting for the core's owner to approve this dashboard.</div>
        <div :if={@active && @active.access == :approved} class="cm-note"><a href={~p"/access"}>Who has access to this core →</a></div>

        <div :if={@others != []} class="cm-head">Other cores on the network</div>
        <div :for={o <- @others} class="cm-row">
          <div class="cm-pick"><b>{o.name}</b><small>{o.url}</small></div>
          <button class="chip b" phx-click="core:lookup" phx-value-url={o.url} phx-value-fp={o.fp}>Add</button>
        </div>

        <div class="cm-head">Add by address</div>
        <form phx-submit="core:lookup" class="cm-add">
          <input name="url" placeholder="https://host:5000" autocomplete="off" spellcheck="false" />
          <button class="chip b">Look up</button>
        </form>

        <div :if={@confirm} class="cm-confirm" id="core-confirm">
          <b>Is this the right core?</b>
          <div class="cm-fp">{@confirm.url}<br />sha256 <span class="mono">{@confirm.fp}</span></div>
          <div :if={@confirm.advertised && @confirm.advertised == @confirm.fp} class="cm-note">Matches what the network advertised for it.</div>
          <div :if={@confirm.advertised && @confirm.advertised != @confirm.fp} class="cm-note warn">Does not match what the network advertised. Do not trust it unless you know why.</div>
          <div class="cm-note">Compare with <code>pkghive identity --fingerprint</code> on that machine, then trust it.</div>
          <button class="pill" phx-click="core:trust">Trust this core</button>
          <button class="pill ghost" phx-click="core:cancel">Cancel</button>
        </div>
      </div>
    </details>
    """
  end

  defp state_of(nil), do: "none"
  defp state_of(%{access: a}), do: Atom.to_string(a)

  defp chip(:approved), do: "g"
  defp chip(:pending), do: "y"
  defp chip(:offline), do: "r"
  defp chip(_), do: ""

  defp label(:approved), do: "controlling"
  defp label(:pending), do: "waiting"
  defp label(:offline), do: "unreachable"
  defp label(_), do: "no access"
end
