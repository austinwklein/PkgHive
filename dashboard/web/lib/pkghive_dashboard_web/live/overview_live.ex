defmodule PkgHiveDashboardWeb.OverviewLive do
  use PkgHiveDashboardWeb, :live_view
  alias PkgHiveDashboard.Mock
  alias PkgHiveDashboardWeb.Toast

  @ranges %{
    w1: %{gb: "11.4", label: "7 days", delta: "▲ 9% vs last week",
          path: "M0 100 C60 96 90 80 140 88 S230 60 280 70 360 50 420 58 520 34 580 40 620 30 640 26"},
    m1: %{gb: "48.2", label: "December", delta: "▲ 18% vs Nov",
          path: "M0 120 C60 110 90 90 140 96 S230 70 280 78 360 40 420 52 520 24 580 30 620 18 640 14"},
    m3: %{gb: "131.6", label: "last 3 months", delta: "▲ 22% vs prior",
          path: "M0 130 C60 126 90 110 140 112 S230 96 280 84 360 80 420 60 520 46 580 36 620 28 640 18"},
    all: %{gb: "402.9", label: "all time", delta: "▲ since June",
          path: "M0 140 C80 138 120 130 180 120 S280 100 340 84 440 60 500 44 600 26 640 12"}
  }
  @ago ["just now", "2 min ago", "9 min ago", "24 min ago"]

  def mount(_params, _session, socket) do
    if connected?(socket), do: :timer.send_interval(5000, :tick)

    {:ok,
     assign(socket,
       page_title: "Overview",
       range: :m1,
       extra_gb: 0.0,
       verified: 312,
       acts: Enum.map(0..3, &Mock.activity_at/1),
       next_act: 4,
       pending: 23,
       peers_left: 19,
       fetching: nil
     )}
  end

  def handle_event("range", %{"r" => r}, socket),
    do: {:noreply, assign(socket, :range, String.to_existing_atom(r))}

  def handle_event("fetch", _, %{assigns: %{fetching: nil, peers_left: 0}} = socket),
    do: {:noreply, Toast.push(socket, "Everything available from peers is already cached")}

  def handle_event("fetch", _, %{assigns: %{fetching: nil}} = socket) do
    Process.send_after(self(), :fetch_step, 220)
    {:noreply, assign(socket, :fetching, 0)}
  end

  def handle_event("fetch", _, socket), do: {:noreply, socket}

  def handle_event("prune", _, socket),
    do: {:noreply, Toast.push(socket, "Cache is within limits · nothing to prune (mock)")}

  def handle_info(:fetch_step, %{assigns: %{fetching: done, peers_left: left}} = socket) when is_integer(done) do
    if left <= 1 do
      {:noreply,
       socket
       |> assign(fetching: nil, peers_left: 0, pending: 4, verified: socket.assigns.verified + 1)
       |> Toast.push("19 packages fetched from peers · all SHA‑256 verified")}
    else
      Process.send_after(self(), :fetch_step, 220)
      {:noreply, assign(socket, fetching: done + 1, peers_left: left - 1, pending: socket.assigns.pending - 1,
                                verified: socket.assigns.verified + 1)}
    end
  end

  def handle_info(:tick, socket) do
    i = socket.assigns.next_act
    acts = Enum.take([Mock.activity_at(i) | socket.assigns.acts], 4)
    gain = if Mock.activity_at(i).kind == :ok, do: 0.1, else: 0.0
    {:noreply,
     assign(socket,
       acts: acts,
       next_act: i + 1,
       extra_gb: Float.round(socket.assigns.extra_gb + gain, 1),
       verified: socket.assigns.verified + if(gain > 0, do: 1, else: 0)
     )}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  defp r(range), do: Map.fetch!(@ranges, range)
  defp gb(range, extra) when range == :m1, do: Float.to_string(Float.round(48.2 + extra, 1))
  defp gb(range, _), do: r(range).gb
  defp ago(i), do: Enum.at(@ago, i)

  def render(assigns) do
    assigns = assign(assigns, :cur, r(assigns.range))
    ~H"""
    <Layouts.shell active={:overview} title="Good evening, Austin" sub="Your hive has been busy this week." toast={@toast}>
      <div class="grid cols-hero">
        <div class="hero" style="display:flex;flex-direction:column">
          <div style="display:flex;justify-content:space-between;align-items:center;gap:10px"><span class="eyebrow">Internet bandwidth saved · {@cur.label}</span><span class="chip">{@cur.delta}</span></div>
          <div class="big" style="margin:18px 0 8px">{gb(@range, @extra_gb)}<small>GB</small></div>
          <div style="opacity:.78;font-size:15px;max-width:440px">Your nodes shared {@verified} packages locally instead of downloading them again.</div>
          <svg viewBox="0 0 640 150" preserveAspectRatio="none" style="width:100%;height:150px;margin-top:auto;padding-top:22px;display:block">
            <defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" style="stop-color:var(--accent)" stop-opacity=".55"/><stop offset="1" style="stop-color:var(--accent)" stop-opacity="0"/></linearGradient></defs>
            <path d={@cur.path <> " V150 H0Z"} fill="url(#g)"/>
            <path d={@cur.path} fill="none" style="stroke:var(--accent)" stroke-width="3" stroke-linecap="round" vector-effect="non-scaling-stroke"/>
          </svg>
          <div style="display:flex;gap:10px;margin-top:14px">
            <button :for={{k, l} <- [w1: "1W", m1: "1M", m3: "3M", all: "All"]} class="chip range-chip" style={k == @range && "background:#fff;color:#0c1a15"} phx-click="range" phx-value-r={k}>{l}</button>
          </div>
        </div>
        <div class="grid" style="grid-template-rows:1fr 1fr">
          <div class="card stat"><span class="eyebrow">Peer hit rate</span><div class="v">87%</div><div class="bar g"><span style="width:87%"></span></div><div class="d" style="margin-top:12px"><span class="up">▲ 6%</span> served from LAN or vault, rest from mirror</div></div>
          <div class="card stat"><span class="eyebrow">Verified transfers</span><div class="v">{@verified} <span style="font-size:15px;color:var(--muted);font-weight:600">/ {@verified}</span></div><div class="d">Every file matched its repo SHA‑256. <span class="chip g" style="margin-left:4px">0 rejected</span></div></div>
        </div>
      </div>

      <div class="grid cols-3" style="margin-top:20px">
        <div class="card"><h3>Pending upgrades <small>Fedora 43 · from dnf</small></h3>
          <div class="big" style="font-size:44px">{@pending}</div>
          <div style="color:var(--muted);font-size:13px;margin:8px 0 18px">{@peers_left} from peers &amp; vault · 4 from mirror (1.1 GB)</div>
          <div class="bar" style="height:14px"><span style={"width:#{@peers_left / 23 * 100}%;background:linear-gradient(90deg,#7BE0A8,#2fcf7f)"}></span><span style={"width:#{4 / 23 * 100}%"}></span></div>
          <div class="push"><button class="pill" phx-click="fetch" disabled={@fetching != nil}>{if @fetching, do: "Fetching… #{@fetching}/19", else: "Fetch from peers"}</button></div></div>
        <div class="card"><h3>Cache storage <small>this node</small></h3>
          <div style="display:flex;align-items:center;gap:22px">
            <svg class="ring" viewBox="0 0 120 120" width="120"><circle cx="60" cy="60" r="50" fill="none" style="stroke:var(--track)" stroke-width="14"/><circle cx="60" cy="60" r="50" fill="none" style="stroke:var(--accent)" stroke-width="14" stroke-linecap="round" stroke-dasharray="314" stroke-dashoffset="188" transform="rotate(-90 60 60)"/><text x="60" y="66" text-anchor="middle" font-weight="800" font-size="24">40%</text></svg>
            <div><div style="font-weight:800;font-size:22px">8.1 GB</div><div style="color:var(--muted);font-size:13px;margin-top:4px;line-height:1.5">of 20 GB limit<br />112 RPMs · 3 versions each</div></div></div>
          <div class="push"><button class="pill ghost" phx-click="prune">Prune now</button></div></div>
        <div class="card"><h3>Top donors <small>this month</small></h3><div class="list">
          <div class="it"><div class="ico" style="background:var(--soft);color:var(--accent-text)">vt</div><div><div class="t">vault-01 <span class="chip a">archive</span></div><div class="s">311 files · F42, F43</div></div><div class="r">26.8 GB</div></div>
          <div class="it"><div class="ico" style="background:var(--warn-bg);color:var(--warn-fg)">fb</div><div><div class="t">fedora-build</div><div class="s">142 files</div></div><div class="r">21.4 GB</div></div>
          <div class="it"><div class="ico" style="background:var(--ok-bg);color:var(--ok-fg)">nc</div><div><div class="t">nextcloud-vm</div><div class="s">96 files</div></div><div class="r">14.9 GB</div></div></div></div>
      </div>

      <div class="card" style="margin-top:20px"><h3>Recent activity <small>live</small></h3><div class="list">
        <div :for={{a, i} <- Enum.with_index(@acts)} class={["it", i == 0 && @next_act > 4 && "fadein"]} id={"act-#{a.id}"}>
          <div class="ico" style={ico_style(a.kind)}>{ico(a.kind)}</div>
          <div><div class="t">{a.pkg}
            <span :if={a.kind == :ok} class="chip g">verified</span><span :if={a.kind == :mirror} class="chip y">mirror fallback</span><span :if={a.kind == :rejected} class="chip r">rejected</span>
            <span :if={a.kind != :rejected} class="ntag rel">{a.tag}</span></div>
            <div class="s">{a.route}<span :if={a.hash != ""}> · <span class="mono">{a.hash}</span></span></div></div>
          <div class="r">{a.size}<div class="s">{if a.kind == :rejected, do: "1 hr ago", else: ago(i)}</div></div>
        </div>
      </div></div>
    </Layouts.shell>
    """
  end

  defp ico(:ok), do: "✓"
  defp ico(:mirror), do: "↗"
  defp ico(:rejected), do: "!"
  defp ico_style(:ok), do: "background:var(--ok-bg);color:var(--ok-fg)"
  defp ico_style(:mirror), do: "background:var(--warn-bg);color:var(--warn-fg)"
  defp ico_style(:rejected), do: "background:var(--bad-bg);color:var(--bad-fg)"
end
