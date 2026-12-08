defmodule PkgHiveDashboardWeb.PackagesLive do
  use PkgHiveDashboardWeb, :live_view
  alias PkgHiveDashboard.Hive.View

  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Packages", filter: :all, view: :matrix, arch: nil, dist: nil)}
  end

  def handle_event("filter", %{"f" => f}, socket) when f in ~w(all upgradable lan mirror),
    do: {:noreply, assign(socket, :filter, String.to_existing_atom(f))}

  def handle_event("view", %{"v" => v}, socket) when v in ~w(matrix cards),
    do: {:noreply, assign(socket, :view, String.to_existing_atom(v))}

  # Arch and release are tags: clicking the active one again clears it
  def handle_event("arch", %{"a" => a}, socket),
    do: {:noreply, assign(socket, :arch, if(socket.assigns.arch == a, do: nil, else: a))}

  def handle_event("dist", %{"d" => d}, socket),
    do: {:noreply, assign(socket, :dist, if(socket.assigns.dist == d, do: nil, else: d))}

  def handle_event(_, _, socket), do: {:noreply, socket}

  def render(assigns) do
    m = View.matrix(assigns.snap, filter: assigns.filter, arch: assigns.arch, dist: assigns.dist)
    assigns = assign(assigns, m: m, cols: length(m.nodes))

    ~H"""
    <Layouts.shell active={:packages} snap={@snap} title="Packages" sub="What each node holds, compared with the newest version in the hive" toast={@toast} cores={@cores} core_confirm={@core_confirm}>
      <div style="display:flex;gap:10px;margin-bottom:14px;flex-wrap:wrap;align-items:center">
        <button :for={{k, l} <- [all: "All #{@m.counts.all}", upgradable: "Upgradable #{@m.counts.upgradable}", lan: "On LAN or vault #{@m.counts.lan}", mirror: "Mirror only #{@m.counts.mirror}"]} class={["pill", k != @filter && "ghost"]} phx-click="filter" phx-value-f={k}>{l}</button>
        <div class="sp"></div>
        <div class="seg"><button :for={{k, l} <- [matrix: "Matrix", cards: "Cards"]} class={k == @view && "on"} phx-click="view" phx-value-v={k}>{l}</button></div>
      </div>
      <div :if={@m.dists != [] or @m.arches != []} style="display:flex;gap:8px;margin-bottom:20px;flex-wrap:wrap;align-items:center">
        <span class="eyebrow" style="margin-right:4px">Release</span>
        <button :for={d <- @m.dists} class={["chip range-chip", d == @dist && "a"]} phx-click="dist" phx-value-d={d}>{View.dist_label(d)}</button>
        <span class="eyebrow" style="margin:0 4px 0 12px">Arch</span>
        <button :for={a <- @m.arches} class={["chip range-chip", a == @arch && "a"]} phx-click="arch" phx-value-a={a}>{a}</button>
      </div>

      <div :if={@view == :matrix} class="card" style="overflow-x:auto"><h3>Version matrix <small>✓ = node holds the newest build exactly (same SHA‑256)</small></h3>
        <table><tr><th>Package</th><th :for={n <- @m.nodes}>{View.label(n)}{if n.vault?, do: " ▤"}</th><th style="text-align:right">Size</th></tr>
          <tr :for={p <- @m.rows}>
            <td><div style="font-weight:700">{p.name}</div><div class="mono">{p.ver} · {p.hash}</div><span :if={p.dist != ""} class="ntag rel">{View.dist_label(p.dist)}</span><span class="ntag">{p.repo}</span><span class="ntag">{p.arch}</span></td>
            <td :for={c <- p.cells}><.cell c={c} /></td>
            <td style="text-align:right"><b>{p.size}</b></td>
          </tr>
          <tr :if={@m.rows == []}><td colspan={@cols + 2} style="text-align:center;color:var(--muted)">{if @snap.nodes |> Enum.all?(&(&1.items == [])), do: "No packages yet. Nodes list what dnf keeps in its cache (keepcache=True).", else: "Nothing matches these filters."}</td></tr>
        </table>
        <div class="note" style="margin-top:20px"><b>Why other releases show as "n/a":</b> your node asks for the exact hash listed in <i>its</i> repo metadata. A package built for another Fedora release has a different hash, so it can never match, and it's never offered. Identical bytes would have identical hashes, so a shared file is always safe to use.</div></div>

      <div :if={@view == :cards} class="grid cols-3">
        <div :for={p <- @m.rows} class="card"><h3>{p.name} <small>{p.size}</small></h3>
          <div class="mono">{p.ver}</div><div class="mono" style="margin-bottom:8px">{p.hash}</div>
          <div><span :if={p.dist != ""} class="ntag rel">{View.dist_label(p.dist)}</span><span class="ntag">{p.repo}</span><span class="ntag">{p.arch}</span></div>
          <div class="list" style="margin-top:14px"><div :for={{n, c} <- Enum.zip(@m.nodes, p.cells)} class="it" style="padding:9px 0"><div class="t" style="font-size:13.5px">{View.label(n)}</div><div class="r"><.cell c={c} /></div></div></div>
        </div>
        <div :if={@m.rows == []} class="card"><div class="note">Nothing matches these filters.</div></div>
      </div>
    </Layouts.shell>
    """
  end

  attr :c, :any, required: true
  defp cell(assigns) do
    ~H"""
    <span :if={elem(@c, 0) == :h} class="chip g">✓ match</span>
    <span :if={elem(@c, 0) == :o} class="chip y">older</span>
    <span :if={elem(@c, 0) == :x} class="chip" title="Built for another release; different hash, never used">{elem(@c, 1)} · n/a</span>
    <span :if={elem(@c, 0) == :n} class="mono">—</span>
    """
  end
end
