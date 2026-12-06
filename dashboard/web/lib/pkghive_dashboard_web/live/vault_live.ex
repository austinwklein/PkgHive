defmodule PkgHiveDashboardWeb.VaultLive do
  use PkgHiveDashboardWeb, :live_view
  alias PkgHiveDashboard.Mock

  def mount(_params, _session, socket) do
    if connected?(socket), do: :timer.send_interval(4000, :served)
    {:ok, assign(socket, page_title: "Vault", served: 26.8, files: 311)}
  end

  def handle_info(:served, socket),
    do: {:noreply, assign(socket, served: Float.round(socket.assigns.served + 0.1, 1), files: socket.assigns.files + 1)}

  def handle_info(_, socket), do: {:noreply, socket}

  defp tone(:accent), do: {"var(--soft)", "var(--accent-text)"}
  defp tone(:info), do: {"var(--info-bg)", "var(--info-fg)"}
  defp tone(:ok), do: {"var(--ok-bg)", "var(--ok-fg)"}

  def render(assigns) do
    assigns = assign(assigns, releases: Mock.releases())
    ~H"""
    <Layouts.shell active={:vault} title="Vault" sub="This node is an archive contributor: it keeps older package versions for the whole hive." toast={@toast}>
      <div class="grid cols-hero">
        <div class="hero" style="display:flex;flex-direction:column;gap:6px">
          <div style="display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap"><span class="eyebrow">vault-01 · archive node</span><span class="chip">● Contributing</span></div>
          <div class="big" style="margin:16px 0 4px">412<small>GB of 1 TB</small></div>
          <div style="opacity:.78;font-size:15px;max-width:460px">5,812 RPMs across 3 releases, keeping up to <b>8 versions</b> back per package.</div>
          <div style="margin-top:auto;padding-top:26px"><div style="display:flex;height:14px;border-radius:99px;overflow:hidden;gap:3px">
            <span style="width:52%;background:var(--accent);border-radius:99px"></span><span style="width:30%;background:hsl(calc(var(--h) + 190) 50% 62%);border-radius:99px"></span><span style="width:18%;background:hsl(calc(var(--h) + 300) 50% 66%);border-radius:99px"></span><span style="flex:1;background:rgba(255,255,255,.14);border-radius:99px"></span></div>
            <div style="display:flex;gap:18px;margin-top:12px;font-size:12.5px;font-weight:600;opacity:.85;flex-wrap:wrap"><span>● F43 · 214 GB</span><span>● F42 · 124 GB</span><span>● F44 · 74 GB</span><span style="opacity:.6">○ 588 GB free</span></div></div>
        </div>
        <div class="grid" style="grid-template-rows:1fr 1fr">
          <div class="card stat"><span class="eyebrow">Served to the hive</span><div class="v">{@served} GB</div><div class="d"><span class="up">▲ 12%</span> this month · {@files} files · 4 beneficiaries</div></div>
          <div class="card stat"><span class="eyebrow">Hit rate when asked</span><div class="v">94%</div><div class="bar g"><span style="width:94%"></span></div><div class="d" style="margin-top:12px">Misses fall back to the mirror</div></div>
        </div>
      </div>

      <div class="grid cols-2" style="margin-top:20px">
        <div class="card"><h3>Releases &amp; repos kept <small>tagged on every file</small></h3><div class="list">
          <div :for={r <- @releases} class="it"><div class="ico" style={"background:#{elem(tone(r.tone), 0)};color:#{elem(tone(r.tone), 1)}"}>{r.tag}</div>
            <div style="flex:1;min-width:0"><div class="t">{r.name} <span class="ntag">x86_64</span></div><div class="s">{r.repos}</div><div class="bar" style="height:6px;margin-top:9px"><span style={"width:#{r.pct}%"}></span></div></div>
            <div class="r">{r.size}<div class="s">{r.rpms}</div></div></div>
        </div></div>
        <div class="card"><h3>How a request is matched <small>always by hash</small></h3>
          <div class="list">
            <div class="it"><div class="ico" style="background:var(--info-bg);color:var(--info-fg)">1</div><div><div class="t">Beneficiary reads its own repo metadata</div><div class="s">F43 · x86_64 · updates → expects <span class="mono">3f9a…c21e</span></div></div></div>
            <div class="it"><div class="ico" style="background:var(--info-bg);color:var(--info-fg)">2</div><div><div class="t">Asks only nodes advertising F43 + x86_64</div><div class="s">Tags narrow the search; they are not the safety check</div></div></div>
            <div class="it"><div class="ico" style="background:var(--ok-bg);color:var(--ok-fg)">3</div><div><div class="t">Verifies SHA‑256 while downloading</div><div class="s">An F45 build has another hash, so it never matches an F43 request</div></div></div></div>
          <div class="note push" style="margin-top:18px"><b>Same bytes, any release:</b> an identical hash is the same file, so it's safe to serve regardless of tag.</div></div>
      </div>

      <div class="card" style="margin-top:20px"><h3>Most-archived packages <small>versions held</small></h3>
        <table><tr><th>Package</th><th>Tag</th><th>Versions held</th><th>Oldest kept</th><th style="text-align:right">Size</th></tr>
          <tr :for={{n, rel, repo, held, oldest, size} <- [{"kernel-core", "F43", "updates", 8, "6.11.4-301", "624 MB"}, {"firefox", "F43", "updates", 8, "128.0-1", "512 MB"}, {"libreoffice-core", "F42", "fedora", 4, "24.8.2-1", "388 MB"}]}>
            <td><b>{n}</b></td><td><span class="ntag rel">{rel}</span><span class="ntag">{repo}</span></td>
            <td><div class="bar" style="width:140px;height:8px"><span style={"width:#{held / 8 * 100}%"}></span></div> <span class="mono">{held} / 8</span></td>
            <td class="mono">{oldest}</td><td style="text-align:right"><b>{size}</b></td></tr></table></div>
    </Layouts.shell>
    """
  end
end
