defmodule PkgHiveDashboardWeb.OverviewLive do
  use PkgHiveDashboardWeb, :live_view
  alias PkgHiveDashboard.Hive
  alias PkgHiveDashboard.Hive.{Control, View}
  alias PkgHiveDashboardWeb.Toast

  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Overview", range: :m1)}
  end

  def handle_event("range", %{"r" => r}, socket) when r in ~w(w1 m1 m3 all),
    do: {:noreply, assign(socket, :range, String.to_existing_atom(r))}

  def handle_event("fetch", _, socket),
    do: {:noreply, run(socket, "upgrade", "Started: fetching pending upgrades from peers. The result appears under the button.", "Run `pkghive upgrade` on the node, then `dnf upgrade`. Control from the dashboard is not set up (see PKGHIVE_CORE_CERT and the token).")}

  def handle_event("prune", _, socket),
    do: {:noreply, run(socket, "prune", "Started: pruning the cache. The result appears under the button.", "Run `pkghive prune` on the node. Control from the dashboard is not set up.")}

  def handle_event(_, _, socket), do: {:noreply, socket}

  # Start a job on the core node, or say how to do it by hand when control is not configured.
  defp run(socket, action, started_msg, fallback) do
    if Control.available?() do
      case Control.call(action) do
        {:ok, _} ->
          Hive.refresh()
          Toast.push(socket, started_msg)

        {:error, msg} ->
          Toast.push(socket, msg, :error)
      end
    else
      Toast.push(socket, fallback)
    end
  end

  attr :line, :any, default: nil
  defp job_note(assigns) do
    ~H"""
    <div :if={@line} class="note" style={"margin-top:12px;" <> job_style(elem(@line, 0))}>{elem(@line, 1)}</div>
    """
  end

  defp job_style(:error), do: "border-color:var(--bad-fg)"
  defp job_style(:warn), do: "border-color:var(--warn-fg)"
  defp job_style(_), do: ""

  defp greeting do
    case Time.utc_now().hour do
      h when h < 5 -> "Good evening"
      h when h < 12 -> "Good morning"
      h when h < 18 -> "Good afternoon"
      _ -> "Good evening"
    end
  end

  defp ico(:ok), do: "✓"
  defp ico(:mirror), do: "↗"
  defp ico(:rejected), do: "!"
  defp ico_style(:ok), do: "background:var(--ok-bg);color:var(--ok-fg)"
  defp ico_style(:mirror), do: "background:var(--warn-bg);color:var(--warn-fg)"
  defp ico_style(:rejected), do: "background:var(--bad-bg);color:var(--bad-fg)"

  def render(assigns) do
    snap = assigns.snap
    me = View.self_node(snap)
    t = snap.stats.totals
    saved = View.saved(snap, assigns.range)

    assigns =
      assign(assigns,
        me: me,
        saved: saved,
        t: t,
        hit: View.hit_rate(snap.stats),
        up: View.upgrade_counts(snap),
        donors: View.donors(snap),
        acts: View.activity(snap),
        now: System.system_time(:second),
        cache_pct: View.pct(me.bytes, me.cap_bytes),
        online: View.online(snap.nodes)
      )

    ~H"""
    <Layouts.shell active={:overview} snap={@snap} title={greeting()} sub={"#{length(@snap.nodes)} node#{if length(@snap.nodes) != 1, do: "s"} in #{@snap.name} · #{@online} online"} toast={@toast} cores={@cores} core_confirm={@core_confirm}>
      <div class="grid cols-hero">
        <div class="hero" style="display:flex;flex-direction:column">
          <div style="display:flex;justify-content:space-between;align-items:center;gap:10px"><span class="eyebrow">Internet bandwidth saved · {@saved.label}</span><span class="chip">{@saved.delta}</span></div>
          <div class="big" style="margin:18px 0 8px">{View.gb(@saved.bytes)}<small>GB</small></div>
          <div style="opacity:.78;font-size:15px;max-width:440px">Your nodes shared {@t["peer_count"]} package{if @t["peer_count"] != 1, do: "s"} locally instead of downloading {if @t["peer_count"] == 1, do: "it", else: "them"} again.</div>
          <svg viewBox="0 0 640 150" preserveAspectRatio="none" style="width:100%;height:150px;margin-top:auto;padding-top:22px;display:block">
            <defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" style="stop-color:var(--accent)" stop-opacity=".55"/><stop offset="1" style="stop-color:var(--accent)" stop-opacity="0"/></linearGradient></defs>
            <path d={@saved.path <> " V150 H0Z"} fill="url(#g)"/>
            <path d={@saved.path} fill="none" style="stroke:var(--accent)" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" vector-effect="non-scaling-stroke"/>
          </svg>
          <div style="display:flex;gap:10px;margin-top:14px;flex-wrap:wrap">
            <button :for={{k, l} <- [w1: "1W", m1: "1M", m3: "3M", all: "All"]} class="chip range-chip" style={k == @range && "background:#fff;color:#0c1a15"} phx-click="range" phx-value-r={k}>{l}</button>
          </div>
        </div>
        <div class="grid" style="grid-template-rows:1fr 1fr">
          <div class="card stat"><span class="eyebrow">Peer hit rate</span><div class="v">{if @hit, do: "#{@hit}%", else: "—"}</div><div class="bar g"><span style={"width:#{@hit || 0}%"}></span></div><div class="d" style="margin-top:12px">of upgrades came from the LAN or vault, the rest from the mirror</div></div>
          <div class="card stat"><span class="eyebrow">Verified transfers</span><div class="v">{@t["peer_count"]}</div><div class="d">Every file matched its repo SHA‑256. <span class={["chip", if(@t["rejected_count"] == 0, do: "g", else: "r")]} style="margin-left:4px">{@t["rejected_count"]} rejected</span></div></div>
        </div>
      </div>

      <div class="grid cols-3" style="margin-top:20px">
        <div class="card"><h3>Pending upgrades <small>{View.label(@me)} · from dnf</small></h3>
          <div :if={@up.state == "ready"}>
            <div class="big" style="font-size:44px">{@up.total}</div>
            <div style="color:var(--muted);font-size:13px;margin:8px 0 18px">{@up.peer} from peers &amp; cache · {@up.mirror} from mirror</div>
            <div class="bar" style="height:14px"><span :if={@up.total > 0} style={"width:#{@up.peer / @up.total * 100}%;background:linear-gradient(90deg,#7BE0A8,#2fcf7f)"}></span><span :if={@up.total > 0} style={"width:#{@up.mirror / @up.total * 100}%"}></span></div>
          </div>
          <div :if={@up.warnings != []} class="note" style="margin-top:12px;border-color:var(--warn-fg)"><b>Checksums unavailable:</b> {Enum.join(@up.warnings, "; ")}. Packages fall back to the mirror until this is fixed on the node.</div>
          <div :if={@up.state != "ready"} class="note">{if @up.state == "pending", do: "Asking dnf on the node… the first answer takes a minute after it starts.", else: "The node could not list upgrades (is dnf available there?)."}</div>
          <.job_note line={View.job_line(@me.jobs, "upgrade", @now)} />
          <div class="push"><button class="pill" phx-click="fetch">Fetch from peers</button></div></div>
        <div class="card"><h3>Cache storage <small>{View.label(@me)}</small></h3>
          <div style="display:flex;align-items:center;gap:22px">
            <svg class="ring" viewBox="0 0 120 120" width="120"><circle cx="60" cy="60" r="50" fill="none" style="stroke:var(--track)" stroke-width="14"/><circle cx="60" cy="60" r="50" fill="none" style="stroke:var(--accent)" stroke-width="14" stroke-linecap="round" stroke-dasharray="314" stroke-dashoffset={314 - 314 * @cache_pct / 100} transform="rotate(-90 60 60)"/><text x="60" y="66" text-anchor="middle" font-weight="800" font-size="24">{if @cache_pct == 0 and @me.bytes > 0, do: "<1", else: @cache_pct}%</text></svg>
            <div><div style="font-weight:800;font-size:22px">{View.bytes(@me.bytes)}</div><div style="color:var(--muted);font-size:13px;margin-top:4px;line-height:1.5">of {View.bytes(@me.cap_bytes)} limit<br />{@me.rpms} RPM{if @me.rpms != 1, do: "s"}{if @me.versions, do: " · #{@me.versions} versions each"}</div></div></div>
          <.job_note line={View.job_line(@me.jobs, "prune", @now)} />
          <div class="push"><button class="pill ghost" phx-click="prune">Prune now</button></div></div>
        <div class="card"><h3>Top donors <small>all time</small></h3><div class="list">
          <div :for={d <- @donors} class="it"><div class="ico" style="background:var(--soft);color:var(--accent-text)">{View.initials(d.node)}</div><div><div class="t">{View.label(d.node)} <span :if={d.node.role == :archive} class="chip a">archive</span></div><div class="s">{d.files} file{if d.files != 1, do: "s"} served</div></div><div class="r">{View.bytes(d.bytes)}</div></div>
          <div :if={@donors == []} class="note">Nothing served yet. Once a node downloads from another, it shows up here.</div></div></div>
      </div>

      <div class="card" style="margin-top:20px"><h3>Recent activity <small>across the hive</small></h3><div class="list">
        <div :for={{a, i} <- Enum.with_index(@acts)} class="it" id={"act-#{a.t}-#{i}"}>
          <div class="ico" style={ico_style(a.kind)}>{ico(a.kind)}</div>
          <div><div class="t">{a.pkg}
            <span :if={a.kind == :ok} class="chip g">verified</span><span :if={a.kind == :mirror} class="chip y">mirror fallback</span><span :if={a.kind == :rejected} class="chip r">rejected</span>
            <span :if={a.kind != :rejected and a.tag not in [nil, ""]} class="ntag rel">{a.tag}</span></div>
            <div class="s">{a.route}<span :if={a.hash != ""}> · <span class="mono">{a.hash}</span></span></div></div>
          <div class="r">{a.size}<div class="s">{View.ago(a.t, @now)}</div></div>
        </div>
        <div :if={@acts == []} class="note">No transfers yet. Run <b>pkghive upgrade</b> on a node and they appear here.</div>
      </div></div>
    </Layouts.shell>
    """
  end
end
