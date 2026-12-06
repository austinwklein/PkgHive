defmodule PkgHiveDashboardWeb.PackagesLive do
  use PkgHiveDashboardWeb, :live_view
  alias PkgHiveDashboard.Mock

  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Packages", filter: :all, view: :matrix)}
  end

  def handle_event("filter", %{"f" => f}, socket), do: {:noreply, assign(socket, :filter, String.to_existing_atom(f))}
  def handle_event("view", %{"v" => v}, socket), do: {:noreply, assign(socket, :view, String.to_existing_atom(v))}

  defp rows(filter) do
    Enum.filter(Mock.packages(), fn p ->
      case filter do
        :all -> true
        :upgradable -> p.upg
        :lan -> Mock.lan?(p)
        :mirror -> not Mock.lan?(p)
      end
    end)
  end

  def render(assigns) do
    assigns = assign(assigns, rows: rows(assigns.filter), nodes: Mock.pkg_nodes())
    ~H"""
    <Layouts.shell active={:packages} title="Packages" sub="What each node holds, compared with your repo metadata" toast={@toast}>
      <div style="display:flex;gap:10px;margin-bottom:20px;flex-wrap:wrap;align-items:center">
        <button :for={{k, l} <- [all: "All 112", upgradable: "Upgradable 23", lan: "On LAN or vault 19", mirror: "Mirror only 4"]} class={["pill", k != @filter && "ghost"]} phx-click="filter" phx-value-f={k}>{l}</button>
        <div class="sp"></div><span class="chip a">Release F43</span><span class="chip">x86_64</span><span class="chip">fedora · updates</span>
        <div class="seg"><button :for={{k, l} <- [matrix: "Matrix", cards: "Cards"]} class={k == @view && "on"} phx-click="view" phx-value-v={k}>{l}</button></div>
      </div>

      <div :if={@view == :matrix} class="card" style="overflow-x:auto"><h3>Version matrix <small>✓ = node holds the exact SHA‑256 your dnf expects</small></h3>
        <table><tr><th>Package</th><th :for={n <- @nodes}>{n}{if n == "vault-01", do: " ▤"}</th><th style="text-align:right">Size</th></tr>
          <tr :for={p <- @rows}>
            <td><div style="font-weight:700">{p.name}</div><div class="mono">{p.ver} · {p.hash}</div><span class="ntag rel">F43</span><span class="ntag">{p.repo}</span><span class="ntag">x86_64</span></td>
            <td :for={c <- p.cells}><.cell c={c} /></td>
            <td style="text-align:right"><b>{p.size}</b></td>
          </tr>
          <tr :if={@rows == []}><td colspan="6" style="text-align:center;color:var(--muted)">Nothing here.</td></tr>
        </table>
        <div class="note" style="margin-top:20px"><b>Why F42 builds show as "n/a":</b> your node asks for the exact hash listed in <i>your</i> repo metadata. A package built for another Fedora release has a different hash, so it can never match, and it's never offered. Identical bytes would have identical hashes, so a shared file is always safe to use.</div></div>

      <div :if={@view == :cards} class="grid cols-3">
        <div :for={p <- @rows} class="card"><h3>{p.name} <small>{p.size}</small></h3>
          <div class="mono">{p.ver}</div><div class="mono" style="margin-bottom:8px">{p.hash}</div>
          <div><span class="ntag rel">F43</span><span class="ntag">{p.repo}</span><span class="ntag">x86_64</span></div>
          <div class="list" style="margin-top:14px"><div :for={{n, c} <- Enum.zip(@nodes, p.cells)} class="it" style="padding:9px 0"><div class="t" style="font-size:13.5px">{n}</div><div class="r"><.cell c={c} /></div></div></div>
        </div>
      </div>
    </Layouts.shell>
    """
  end

  attr :c, :atom, required: true
  defp cell(assigns) do
    ~H"""
    <span :if={@c == :h} class="chip g">✓ match</span>
    <span :if={@c == :o} class="chip y">older</span>
    <span :if={@c == :x} class="chip" title="Built for another Fedora release; different hash, never used">F42 · n/a</span>
    <span :if={@c == :n} class="mono">—</span>
    """
  end
end
