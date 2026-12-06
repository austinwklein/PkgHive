defmodule PkgHiveDashboardWeb.NetworkLive do
  use PkgHiveDashboardWeb, :live_view
  alias PkgHiveDashboard.Mock
  alias PkgHiveDashboardWeb.Toast

  @log [{"media-vm joined", true, "12:04"}, {"test-vm went offline", false, "11:41"}, {"vault-01 announced · role=archive", true, "11:02"}]
  @joins ["ci-runner joined", "kube-w1 re-announced", "dev-sandbox re-announced", "pi-hole joined", "backup-box re-announced"]

  def mount(params, _session, socket) do
    n = params |> Map.get("n", "6") |> Integer.parse() |> then(fn {v, _} -> v; :error -> 6 end) |> min(200)
    if connected?(socket), do: :timer.send_interval(7000, :discover)
    {:ok, socket |> assign(page_title: "Network", log: @log, join_i: 0) |> set_n(n)}
  end

  defp set_n(socket, n) do
    assign(socket, n: n, sel: if(n == 0, do: 0, else: 1), nodes: Mock.nodes(n), lay: Mock.layout(n))
  end

  def handle_event("demo", %{"n" => n}, socket), do: {:noreply, set_n(socket, String.to_integer(n))}
  def handle_event("select", %{"i" => "more"}, socket), do: {:noreply, socket}
  def handle_event("select", %{"i" => i}, socket), do: {:noreply, assign(socket, :sel, String.to_integer(i))}

  def handle_event("ping", _, socket) do
    n = selected(socket.assigns)
    {:noreply, Toast.push(socket, if(n.on, do: "pong from #{n.name} · #{n.ms} ms", else: "#{n.name} is offline"), if(n.on, do: :ok, else: :error))}
  end

  def handle_info(:discover, socket) do
    i = socket.assigns.join_i
    entry = {Enum.at(@joins, rem(i, length(@joins))), true, clock(12, 4 + 3 * (i + 1))}
    {:noreply, assign(socket, log: Enum.take([entry | socket.assigns.log], 5), join_i: i + 1)}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  defp clock(h, m), do: "#{h}:#{String.pad_leading("#{rem(m, 60)}", 2, "0")}"

  defp selected(%{sel: 0}), do: Mock.self_node()
  defp selected(%{nodes: nodes, sel: sel}), do: Enum.at(nodes, sel - 1) || List.first(nodes)

  defp shown(nodes, n), do: if(n > 36, do: Enum.take(nodes, 35), else: nodes)
  defp over(n), do: if(n > 36, do: n - 35, else: 0)
  defp online(nodes), do: Enum.count(nodes, & &1.on) + 1

  defp fill(%{on: false}), do: "color-mix(in srgb,var(--muted) 45%,transparent)"
  defp fill(%{role: :archive}), do: "var(--hero2)"
  defp fill(%{off: off}), do: "hsl(calc(var(--h) + #{off}) 38% 40%)"

  def render(assigns) do
    {pos, r, dense} = assigns.lay
    items = Enum.zip(shown(assigns.nodes, assigns.n), pos)
    sel_node = selected(assigns)

    assigns =
      assign(assigns,
        pos: pos, r: r, dense: dense, sel_node: sel_node, items: items, over: over(assigns.n),
        cr: min(r * 1.3, 58),
        pct: sel_node && round(sel_node.gb / sel_node.cap * 100),
        dots: for(i <- [0, 2, 5], {n, p} = Enum.at(items, i) || {nil, nil}, n && n.on, do: {i, p}),
        more: Enum.at(pos, 35) || %{x: 0.0, y: 0.0}
      )
    ~H"""
    <Layouts.shell active={:network} title="Network" sub="Nodes discovered over mDNS on 192.168.1.0/24" toast={@toast}>
      <div class="grid cols-net">
        <div class="card map">
          <div class="map-h"><div><span class="eyebrow">Topology</span><div style="font-weight:800;font-size:20px;margin-top:4px">{@n + 1} node{if @n > 0, do: "s"} · {online(@nodes)} online</div></div>
            <div style="display:flex;gap:10px;align-items:center;flex-wrap:wrap"><span class="eyebrow">Demo nodes</span>
              <div class="seg"><button :for={v <- [0, 2, 6, 12, 24, 48]} class={v == @n && "on"} phx-click="demo" phx-value-n={v}>{v}</button></div></div></div>
          <svg id="map" class={@dense && "dense"} viewBox="0 0 820 600" role="img" aria-label="Network topology">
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
                <text y={Mock.f(@r * 0.13)} text-anchor="middle" fill="#fff" font-weight="800" font-size={Mock.f(max(11, @r * 0.34))}>{Mock.initials(n)}</text></g>
              <text class="lbl" y={@r + 18} text-anchor="middle" font-size="13">{n.name}</text>
              <text class="sublbl" y={@r + 33} text-anchor="middle" font-size="11">{if n.on, do: "#{n.gb} GB", else: "offline"}</text>
            </g>
            <g :if={@over > 0} class="node" transform={"translate(#{Mock.f(@more.x)} #{Mock.f(@more.y)})"} phx-click="select" phx-value-i="more">
              <title>{@over} more nodes</title>
              <polygon points={Mock.hex_points(@r)} style="fill:var(--card);stroke:var(--accent);stroke-width:2.5;stroke-dasharray:5 4"/>
              <text y="5" text-anchor="middle" style="fill:var(--accent-text)" font-weight="800" font-size="14">+{@over}</text>
            </g>
            <g class={["node", @sel == 0 && "sel"]} transform="translate(410 300)" phx-click="select" phx-value-i="0">
              <title>this-node</title>
              <polygon class="halo" points={Mock.hex_points(@cr + 9)} fill="none" style="stroke:var(--accent)" stroke-width="3"/>
              <g class="hx"><polygon points={Mock.hex_points(@cr)} style="fill:var(--accent)"/>
                <text y={Mock.f(@cr * 0.13)} text-anchor="middle" style="fill:var(--on-accent)" font-weight="800" font-size={Mock.f(max(11, @cr * 0.34))}>TN</text></g>
              <text class="lbl" y={@cr + 18} text-anchor="middle" font-size="13">this-node</text>
              <text class="sublbl" y={@cr + 33} text-anchor="middle" font-size="11">8.1 GB · you</text>
            </g>
          </svg>
          <div class="legend"><span><i style="background:var(--accent)"></i>This node</span><span><i style="background:var(--hero2);outline:2px solid var(--accent)"></i>Archive (vault)</span><span><i style="background:hsl(calc(var(--h) + 190) 38% 40%)"></i>Peer</span><span><i style="background:var(--muted);opacity:.4"></i>Offline</span></div>
        </div>
        <div class="grid" style="align-content:start">
          <div class="card" :if={@sel_node}>
            <div style="display:flex;gap:14px;align-items:center;flex-wrap:wrap"><div class="ico" style="background:var(--hero2);color:#fff;width:52px;height:52px;border-radius:18px">{String.slice(@sel_node.name, 0, 2)}</div>
              <div><div style="font-weight:800;font-size:19px">{@sel_node.name} <span :if={@sel_node.role == :archive} class="chip a">archive</span><span :if={@sel_node.role == :self} class="chip b">you</span></div><div class="mono">{@sel_node.ip}:5000</div></div>
              <span class={["chip", if(@sel_node.on, do: "g", else: "r")]} style="margin-left:auto">{if @sel_node.on, do: "online", else: "offline"}</span></div>
            <div class="grid" style="grid-template-columns:1fr 1fr;margin:22px 0;gap:14px">
              <div><div class="eyebrow">Cache</div><div style="font-weight:800;font-size:24px;margin-top:4px">{@sel_node.gb} GB</div></div>
              <div><div class="eyebrow">RPMs</div><div style="font-weight:800;font-size:24px;margin-top:4px">{@sel_node.rpms}</div></div>
              <div><div class="eyebrow">Served</div><div style="font-weight:800;font-size:24px;margin-top:4px">{@sel_node.served} GB</div></div>
              <div><div class="eyebrow">Latency</div><div style="font-weight:800;font-size:24px;margin-top:4px">{@sel_node.ms} ms</div></div></div>
            <div class="bar"><span style={"width:#{@pct}%"}></span></div><div style="font-size:12.5px;color:var(--muted);margin:8px 0 14px">{@pct}% of {if @sel_node.cap >= 1000, do: "1 TB", else: "#{@sel_node.cap} GB"} limit</div>
            <div class="eyebrow" style="margin-bottom:6px">Advertises</div>
            <div><span :for={r <- @sel_node.rel} class="ntag rel">{r}</span><span class="ntag">x86_64</span><span class="ntag">fedora</span><span class="ntag">updates</span><span :if={@sel_node.role == :archive} class="ntag">8 versions back</span></div>
            <div class="push" style="display:flex;gap:10px"><a class="pill" href={~p"/packages"}>View packages</a><button class="pill ghost" phx-click="ping">Ping</button></div>
          </div>
          <div class="card" :if={!@sel_node}><h3>No peers yet</h3><div class="note">Start <b>pkghive serve</b> on another Fedora machine. It will appear here within a few seconds.</div></div>
          <div class="card"><h3>Discovery log <small>mDNS</small></h3><div class="list">
            <div :for={{msg, on, t} <- @log} class="it"><span class={["dot", !on && "off"]}></span><div class="t" style="font-size:13.5px">{msg}</div><div class="r s" style="font-weight:500">{t}</div></div></div></div>
        </div>
      </div>
    </Layouts.shell>
    """
  end
end
