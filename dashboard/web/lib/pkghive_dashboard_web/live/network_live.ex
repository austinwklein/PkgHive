defmodule PkgHiveDashboardWeb.NetworkLive do
  use PkgHiveDashboardWeb, :live_view
  alias PkgHiveDashboard.Mock
  alias PkgHiveDashboard.Hive.{Demo, View}
  alias PkgHiveDashboardWeb.Toast

  def mount(params, _session, socket) do
    demo_n = params |> Map.get("n") |> parse_n()
    snap = socket.assigns.snap

    {:ok,
     socket
     |> assign(page_title: "Network", demo_n: demo_n, log: [entry("Watching #{length(snap.nodes)} node#{if length(snap.nodes) != 1, do: "s"}", true)],
               seen: seen(snap.nodes), sel: 1)
     |> set_peers()}
  end

  defp parse_n(nil), do: nil
  defp parse_n(v), do: with({n, _} <- Integer.parse(v), do: min(n, 200), else: (:error -> nil))

  # Peers shown: the real ones, or a demo count while the dashboard is in demo mode
  defp set_peers(%{assigns: %{snap: snap, demo_n: dn}} = socket) do
    peers = if snap.mode == :demo and dn, do: Demo.peers(dn), else: View.peers(snap)
    n = length(peers)
    sel = socket.assigns.sel |> min(n) |> max(if(n == 0, do: 0, else: 0))
    assign(socket, peers: peers, n: n, lay: Mock.layout(n), sel: sel)
  end

  def handle_event("demo", %{"n" => n}, socket),
    do: {:noreply, socket |> assign(demo_n: String.to_integer(n), sel: 1) |> set_peers()}

  def handle_event("select", %{"i" => "more"}, socket), do: {:noreply, socket}
  def handle_event("select", %{"i" => i}, socket), do: {:noreply, assign(socket, :sel, String.to_integer(i))}

  def handle_event("ping", _, socket) do
    n = selected(socket.assigns)
    msg = cond do
      not n.on -> "#{View.label(n)} is offline"
      n.role == :self -> "#{View.label(n)} is the node this dashboard talks to"
      true -> "#{View.label(n)} answered in #{n.ms} ms"
    end
    {:noreply, Toast.push(socket, msg, if(n.on, do: :ok, else: :error))}
  end

  def handle_event(_, _, socket), do: {:noreply, socket}

  # Keep a short join/leave log by comparing each new snapshot with the last one seen
  def handle_info({:hive, snap}, socket) do
    now = seen(snap.nodes)
    old = socket.assigns.seen

    entries =
      for n <- snap.nodes, n.role != :self, reduce: [] do
        acc ->
          case {Map.get(old, n.id), n.on} do
            {nil, true} -> [entry("#{View.label(n)} joined", true) | acc]
            {nil, false} -> [entry("#{View.label(n)} announced but is not answering", false) | acc]
            {true, false} -> [entry("#{View.label(n)} went offline", false) | acc]
            {false, true} -> [entry("#{View.label(n)} is back online", true) | acc]
            _ -> acc
          end
      end

    gone = for {id, _} <- old, not Map.has_key?(now, id), do: entry("a node left", false)
    log = Enum.take(entries ++ gone ++ socket.assigns.log, 6)
    {:noreply, socket |> assign(seen: now, log: log) |> set_peers()}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  defp seen(nodes), do: Map.new(nodes, &{&1.id, &1.on})
  defp entry(msg, on), do: {msg, on, Calendar.strftime(DateTime.utc_now(), "%H:%M")}

  defp selected(%{sel: 0, snap: snap}), do: View.self_node(snap)
  defp selected(%{peers: peers, sel: sel, snap: snap}), do: Enum.at(peers, sel - 1) || View.self_node(snap)

  defp shown(peers, n), do: if(n > 36, do: Enum.take(peers, 35), else: peers)
  defp over(n), do: if(n > 36, do: n - 35, else: 0)

  defp fill(%{on: false}), do: "color-mix(in srgb,var(--muted) 45%,transparent)"
  defp fill(%{role: :archive}), do: "var(--hero2)"
  defp fill(n), do: "hsl(calc(var(--h) + #{View.hue_offset(n.name)}) 38% 40%)"

  defp tag_chips(tags) do
    rel = View.release_label(tags)
    first = for {k, v} <- Enum.sort(tags), k not in ["release"], do: v
    if rel, do: [rel | first], else: first
  end

  def render(assigns) do
    {pos, r, dense} = assigns.lay
    items = Enum.zip(shown(assigns.peers, assigns.n), pos)
    sel_node = selected(assigns)
    me = View.self_node(assigns.snap)

    assigns =
      assign(assigns,
        pos: pos, r: r, dense: dense, sel_node: sel_node, items: items, over: over(assigns.n), me: me,
        cr: min(r * 1.3, 58),
        pct: View.pct(sel_node.bytes, sel_node.cap_bytes),
        served: get_in(sel_node.stats, ["totals", "served_bytes"]) || 0,
        dots: for(i <- [0, 2, 5], {n, p} = Enum.at(items, i) || {nil, nil}, n && n.on, do: {i, p}),
        more: Enum.at(pos, 35) || %{x: 0.0, y: 0.0},
        total: assigns.n + 1,
        online: View.online([me | assigns.peers]),
        demo?: assigns.snap.mode == :demo
      )

    ~H"""
    <Layouts.shell active={:network} snap={@snap} title="Network" sub={"Nodes discovered over mDNS · #{@me.ip}"} toast={@toast} cores={@cores} core_confirm={@core_confirm}>
      <div class="grid cols-net">
        <div class="card map">
          <div class="map-h"><div><span class="eyebrow">Topology</span><div style="font-weight:800;font-size:20px;margin-top:4px">{@total} node{if @total != 1, do: "s"} · {@online} online</div></div>
            <div :if={@demo?} style="display:flex;gap:10px;align-items:center;flex-wrap:wrap"><span class="eyebrow">Demo nodes</span>
              <div class="seg"><button :for={v <- [0, 2, 6, 12, 24, 48]} class={v == @n && "on"} phx-click="demo" phx-value-n={v}>{v}</button></div></div></div>
          <div class="hint">Swipe sideways to see the whole map. Tap a node for details.</div>
          <div class="mapwrap"><svg id="map" class={@dense && "dense"} viewBox="0 0 820 600" role="img" aria-label="Network topology">
            <g :if={@n == 0}>
              <circle cx="410" cy="300" r="170" fill="none" stroke="var(--line)" stroke-width="2" stroke-dasharray="4 8"><animate attributeName="r" values="120;190;120" dur="4s" repeatCount="indefinite"/><animate attributeName="stroke-opacity" values="1;.2;1" dur="4s" repeatCount="indefinite"/></circle>
              <text class="empty" x="410" y="450" text-anchor="middle">Listening for _pkghive._tcp nodes…</text>
            </g>
            <line :for={{n, p} <- @items} class={["edge", !n.on && "off"]} x1="410" y1="300" x2={Mock.f(p.x)} y2={Mock.f(p.y)}/>
            <g :for={{i, p} <- @dots}>
              <circle r={if @dense, do: 3.5, else: 5} style={"fill:" <> if(rem(i, 2) == 1, do: "#2fcf7f", else: "var(--accent)")}><animateMotion dur={"#{2.4 + i * 0.4}s"} repeatCount="indefinite" path={"M#{Mock.f(p.x)} #{Mock.f(p.y)}L410 300"}/></circle>
            </g>
            <g :for={{{n, p}, idx} <- Enum.with_index(@items, 1)} class={["node", !n.on && "off", idx == @sel && "sel"]} transform={"translate(#{Mock.f(p.x)} #{Mock.f(p.y)})"} phx-click="select" phx-value-i={idx}>
              <title>{n.name}</title>
              <polygon class="halo" points={Mock.hex_points(@r + 9)} fill="none" style="stroke:var(--accent)" stroke-width="3"/>
              <g class="hx"><polygon points={Mock.hex_points(@r)} style={if n.role == :archive and n.on, do: "stroke:var(--accent);stroke-width:3.5;fill:var(--hero2)", else: "fill:" <> fill(n)}/>
                <text y={Mock.f(@r * 0.13)} text-anchor="middle" fill="#fff" font-weight="800" font-size={Mock.f(max(11, @r * 0.34))}>{View.initials(n)}</text></g>
              <text class="lbl" y={@r + 18} text-anchor="middle" font-size="13">{View.label(n)}</text>
              <text class="sublbl" y={@r + 33} text-anchor="middle" font-size="11">{if n.on, do: "#{View.bytes(n.bytes)}", else: "offline"}</text>
            </g>
            <g :if={@over > 0} class="node" transform={"translate(#{Mock.f(@more.x)} #{Mock.f(@more.y)})"} phx-click="select" phx-value-i="more">
              <title>{@over} more nodes</title>
              <polygon points={Mock.hex_points(@r)} style="fill:var(--card);stroke:var(--accent);stroke-width:2.5;stroke-dasharray:5 4"/>
              <text y="5" text-anchor="middle" style="fill:var(--accent-text)" font-weight="800" font-size="14">+{@over}</text>
            </g>
            <g class={["node", @sel == 0 && "sel"]} transform="translate(410 300)" phx-click="select" phx-value-i="0">
              <title>{@me.name}</title>
              <polygon class="halo" points={Mock.hex_points(@cr + 9)} fill="none" style="stroke:var(--accent)" stroke-width="3"/>
              <g class="hx"><polygon points={Mock.hex_points(@cr)} style="fill:var(--accent)"/>
                <text y={Mock.f(@cr * 0.13)} text-anchor="middle" style="fill:var(--on-accent)" font-weight="800" font-size={Mock.f(max(11, @cr * 0.34))}>{View.initials(@me)}</text></g>
              <text class="lbl" y={@cr + 18} text-anchor="middle" font-size="13">{View.label(@me)}</text>
              <text class="sublbl" y={@cr + 33} text-anchor="middle" font-size="11">{View.bytes(@me.bytes)} · core</text>
            </g>
          </svg></div>
          <div class="legend"><span><i style="background:var(--accent)"></i>Core (dashboard reads this node)</span><span><i style="background:var(--hero2);outline:2px solid var(--accent)"></i>Archive (vault)</span><span><i style="background:hsl(calc(var(--h) + 190) 38% 40%)"></i>Peer</span><span><i style="background:var(--muted);opacity:.4"></i>Offline</span></div>
        </div>
        <div class="grid" style="align-content:start">
          <div class="card" :if={@sel_node}>
            <div style="display:flex;gap:14px;align-items:center;flex-wrap:wrap"><div class="ico" style="background:var(--hero2);color:#fff;width:52px;height:52px;border-radius:18px">{View.initials(@sel_node)}</div>
              <div><div style="font-weight:800;font-size:19px">{View.label(@sel_node)} <span :if={@sel_node.role == :archive or @sel_node.vault?} class="chip a">archive</span><span :if={@sel_node.role == :self} class="chip b">core</span></div><div class="mono">{@sel_node.ip}:{@sel_node.port}</div></div>
              <span class={["chip", if(@sel_node.on, do: "g", else: "r")]} style="margin-left:auto">{if @sel_node.on, do: "online", else: "offline"}</span></div>
            <div class="grid" style="grid-template-columns:1fr 1fr;margin:22px 0;gap:14px">
              <div><div class="eyebrow">Cache</div><div style="font-weight:800;font-size:24px;margin-top:4px">{View.bytes(@sel_node.bytes)}</div></div>
              <div><div class="eyebrow">RPMs</div><div style="font-weight:800;font-size:24px;margin-top:4px">{@sel_node.rpms}</div></div>
              <div><div class="eyebrow">Served</div><div style="font-weight:800;font-size:24px;margin-top:4px">{View.bytes(@served)}</div></div>
              <div><div class="eyebrow">Latency</div><div style="font-weight:800;font-size:24px;margin-top:4px">{if @sel_node.ms, do: "#{@sel_node.ms} ms", else: "—"}</div></div></div>
            <div :if={@sel_node.cap_bytes > 0}><div class="bar"><span style={"width:#{@pct}%"}></span></div><div style="font-size:12.5px;color:var(--muted);margin:8px 0 14px">{@pct}% of {View.bytes(@sel_node.cap_bytes)} limit</div></div>
            <div class="eyebrow" style="margin-bottom:6px">Advertises</div>
            <div><span :for={t <- tag_chips(@sel_node.tags)} class="ntag rel">{t}</span><span :for={p <- @sel_node.plugins} class="ntag">{p}</span><span :if={@sel_node.vault? and @sel_node.versions} class="ntag">{@sel_node.versions} versions back</span></div>
            <div class="push" style="display:flex;gap:10px"><a class="pill" href={~p"/packages"}>View packages</a><button class="pill ghost" phx-click="ping">Ping</button></div>
          </div>
          <div class="card"><h3>Discovery log <small>mDNS</small></h3><div class="list">
            <div :for={{msg, on, t} <- @log} class="it"><span class={["dot", !on && "off"]}></span><div class="t" style="font-size:13.5px">{msg}</div><div class="r s" style="font-weight:500">{t}</div></div></div></div>
        </div>
      </div>
    </Layouts.shell>
    """
  end
end
