defmodule PkgHiveDashboardWeb.VaultLive do
  use PkgHiveDashboardWeb, :live_view
  alias PkgHiveDashboard.Hive.View

  def mount(_params, _session, socket), do: {:ok, assign(socket, page_title: "Vault")}

  @tones [{"var(--soft)", "var(--accent-text)"}, {"var(--info-bg)", "var(--info-fg)"}, {"var(--ok-bg)", "var(--ok-fg)"}]
  defp tone(i), do: Enum.at(@tones, rem(i, 3))

  def render(assigns) do
    assigns = assign(assigns, v: View.vault(assigns.snap), now: System.system_time(:second))

    ~H"""
    <Layouts.shell active={:vault} snap={@snap} title="Vault" sub="An archive contributor keeps older package versions for the whole hive." toast={@toast} cores={@cores} core_confirm={@core_confirm}>
      <div :if={!@v} class="card"><h3>No vault in this hive</h3>
        <div class="note">The Vault is an optional plugin. Run it on an always-on server so older versions stay available after mirrors drop them.<br /><br />
          On a node: <span class="mono">dnf install pkghive-vault</span> (or set <span class="mono">[vault] enabled = true</span> in its config) and restart <b>pkghive serve</b>. It shows up here within a few seconds.</div></div>

      <div :if={@v}>
        <div class="grid cols-hero">
          <div class="hero" style="display:flex;flex-direction:column;gap:6px">
            <div style="display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap"><span class="eyebrow">{if @v.node, do: View.label(@v.node), else: View.short_name(@v.name)} · archive node</span><span class={["chip", !(@v.node && @v.node.on) && "r"]}>{if @v.node && @v.node.on, do: "● Contributing", else: "● Offline"}</span></div>
            <div class="big" style="margin:16px 0 4px">{View.gb(@v.used)}<small>GB of {View.bytes(@v.limit)}</small></div>
            <div style="opacity:.78;font-size:15px;max-width:460px">{@v.rpms} RPM{if @v.rpms != 1, do: "s"} across {length(@v.releases)} release{if length(@v.releases) != 1, do: "s"}, keeping up to <b>{@v.versions} versions</b> back per package.</div>
            <div style="margin-top:auto;padding-top:26px"><div style="display:flex;height:14px;border-radius:99px;overflow:hidden;gap:3px">
              <span :for={{r, i} <- Enum.with_index(@v.releases)} style={"width:#{max(r.pct, 2)}%;border-radius:99px;background:" <> Enum.at(["var(--accent)", "hsl(calc(var(--h) + 190) 50% 62%)", "hsl(calc(var(--h) + 300) 50% 66%)"], rem(i, 3))}></span>
              <span style="flex:1;background:rgba(255,255,255,.14);border-radius:99px"></span></div>
              <div style="display:flex;gap:18px;margin-top:12px;font-size:12.5px;font-weight:600;opacity:.85;flex-wrap:wrap"><span :for={r <- @v.releases}>● {r.tag} · {View.bytes(r.bytes)}</span><span style="opacity:.6">○ {View.bytes(@v.free)} free</span></div></div>
          </div>
          <div class="grid" style="grid-template-rows:1fr 1fr">
            <div class="card stat"><span class="eyebrow">Served to the hive</span><div class="v">{View.bytes(@v.served_bytes)}</div><div class="d">{@v.served_count} file{if @v.served_count != 1, do: "s"} sent to other nodes</div></div>
            <div class="card stat"><span class="eyebrow">Last peer check</span><div class="v" style="font-size:30px">{if @v.last["at"], do: View.ago(@v.last["at"], @now), else: "not yet"}</div><div class="d">{@v.last["fetched"] || 0} stored · <span class={["chip", if((@v.last["rejected"] || 0) == 0, do: "g", else: "r")]}>{@v.last["rejected"] || 0} rejected</span> · {@v.last["pruned"] || 0} pruned</div></div>
          </div>
        </div>

        <div class="grid cols-2" style="margin-top:20px">
          <div class="card"><h3>Releases &amp; repos kept <small>tagged on every file</small></h3><div class="list">
            <div :for={{r, i} <- Enum.with_index(@v.releases)} class="it"><div class="ico" style={"background:#{elem(tone(i), 0)};color:#{elem(tone(i), 1)}"}>{r.tag}</div>
              <div style="flex:1;min-width:0"><div class="t">{r.name} <span :for={a <- r.arches} class="ntag">{a}</span></div><div class="s">{r.repos}</div><div class="bar" style="height:6px;margin-top:9px"><span style={"width:#{r.pct}%"}></span></div></div>
              <div class="r">{View.bytes(r.bytes)}<div class="s">{r.count} RPM{if r.count != 1, do: "s"}</div></div></div>
            <div :if={@v.releases == []} class="note">The vault is empty. It fills from what other nodes hold: it checks peers every few minutes.</div>
          </div>
            <div class="note" style="margin-top:18px"><b>Keeps:</b> {if (@v.keep["releases"] || []) == [], do: "every release", else: Enum.map_join(@v.keep["releases"], ", ", &View.dist_label("fc" <> &1))} · {if (@v.keep["arches"] || []) == [], do: "every arch", else: Enum.join(@v.keep["arches"], ", ")} · signature check: <b>{@v.status["verify"] || "rpm"}</b></div></div>
          <div class="card"><h3>How a request is matched <small>always by hash</small></h3>
            <div class="list">
              <div class="it"><div class="ico" style="background:var(--info-bg);color:var(--info-fg)">1</div><div><div class="t">Beneficiary reads its own repo metadata</div><div class="s">Release · arch · repo → it expects one exact SHA‑256</div></div></div>
              <div class="it"><div class="ico" style="background:var(--info-bg);color:var(--info-fg)">2</div><div><div class="t">Asks the peers it found over mDNS</div><div class="s">Tags describe who holds what; they are not the safety check</div></div></div>
              <div class="it"><div class="ico" style="background:var(--ok-bg);color:var(--ok-fg)">3</div><div><div class="t">Verifies SHA‑256 while downloading</div><div class="s">A build for another release has another hash, so it never matches</div></div></div></div>
            <div class="note push" style="margin-top:18px"><b>Same bytes, any release:</b> an identical hash is the same file, so it's safe to serve regardless of tag.</div></div>
        </div>

        <div class="card" style="margin-top:20px"><h3>Most-archived packages <small>versions held</small></h3>
          <div style="overflow-x:auto"><table><tr><th>Package</th><th>Tag</th><th>Versions held</th><th>Oldest kept</th><th style="text-align:right">Size</th></tr>
            <tr :for={p <- @v.top}>
              <td><b>{p.name}</b></td><td><span class="ntag rel">{View.dist_label(p.dist || "")}</span><span class="ntag">{p.repo}</span></td>
              <td><div class="bar" style="width:140px;height:8px"><span style={"width:#{View.pct(p.held, max(@v.versions, 1))}%"}></span></div> <span class="mono">{p.held} / {@v.versions}</span></td>
              <td class="mono">{p.oldest}</td><td style="text-align:right"><b>{View.bytes(p.bytes)}</b></td></tr>
            <tr :if={@v.top == []}><td colspan="5" style="text-align:center;color:var(--muted)">Nothing archived yet.</td></tr></table></div></div>
      </div>
    </Layouts.shell>
    """
  end
end
