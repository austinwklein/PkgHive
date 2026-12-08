defmodule PkgHiveDashboardWeb.SettingsLive do
  use PkgHiveDashboardWeb, :live_view
  alias PkgHiveDashboard.Hive
  alias PkgHiveDashboard.Hive.{Control, View}
  alias PkgHiveDashboardWeb.Toast

  # key => {min, max, step}
  @ranges %{
    versions: {1, 10, 1}, cache_gb: {1, 50, 1}, free_gb: {0, 30, 1},
    vault_versions: {1, 12, 1}, vault_gb: {50, 2048, 50}
  }
  @all_releases ["F44", "F43", "F42", "F41"]
  @cron_presets ["0 * * * *", "0 3 * * *", "0 3 * * 0"]
  @preset_labels [{"0 * * * *", "Hourly"}, {"0 3 * * *", "Nightly 03:00"}, {"0 3 * * 0", "Weekly Sun"}]

  def mount(_params, _session, socket) do
    s = View.settings(socket.assigns.snap)
    {:ok, assign(socket, page_title: "Settings", s: s, saved: s, toml: nil)}
  end

  def handle_event("set", %{"key" => key, "v" => v}, socket) do
    k = String.to_existing_atom(key)
    val = case Integer.parse(v) do {n, _} -> n; :error -> Map.fetch!(socket.assigns.s, k) end
    val = case @ranges[k] do {lo, hi, _} -> val |> max(lo) |> min(hi); nil -> max(val, 1024) end
    {:noreply, update(socket, :s, &Map.put(&1, k, val))}
  end

  def handle_event("toggle", %{"k" => k}, socket) when k in ~w(fill_peers mirror_sync use_peers serve warm warm_mirror),
    do: {:noreply, update(socket, :s, &Map.update!(&1, String.to_existing_atom(k), fn v -> !v end))}

  # Plugins: core + dashboard are always on; the vault can be added or removed.
  def handle_event("vault", %{"on" => "1"}, socket),
    do: {:noreply, socket |> update(:s, &%{&1 | vault: true}) |> Toast.push("Vault plugin added () · would run: dnf install pkghive-vault")}

  def handle_event("vault", _, socket),
    do: {:noreply, socket |> update(:s, &%{&1 | vault: false}) |> Toast.push("Vault plugin removed () · stored packages are kept on disk")}

  def handle_event("evict", %{"e" => e, "scope" => scope}, socket) when e in ~w(oldest largest lru) and scope in ~w(cache vault) do
    key = if scope == "vault", do: :vault_eviction, else: :eviction
    {:noreply, update(socket, :s, &Map.put(&1, key, String.to_existing_atom(e)))}
  end

  def handle_event("release", %{"r" => r}, socket) when r in @all_releases do
    update(socket, :s, fn s ->
      rels = if r in s.releases, do: List.delete(s.releases, r), else: Enum.filter(@all_releases, &(&1 in [r | s.releases]))
      %{s | releases: rels}
    end)
    |> then(&{:noreply, &1})
  end

  # Arch is just another tag: any value can be added, nothing is hardcoded.
  def handle_event("arch", %{"a" => a}, socket) do
    {:noreply, update(socket, :s, fn s ->
      %{s | arches: if(a in s.arches, do: List.delete(s.arches, a), else: s.arches ++ [a])}
    end)}
  end

  def handle_event("add_arch", %{"tag" => tag}, socket) do
    tag = tag |> String.trim() |> String.downcase()

    cond do
      not Regex.match?(~r/^[a-z0-9][a-z0-9_.-]{0,31}$/, tag) ->
        {:noreply, Toast.push(socket, "Tags use letters, digits, . _ - (max 32)")}

      tag in socket.assigns.s.known_arches ->
        {:noreply, socket}

      true ->
        {:noreply, update(socket, :s, &%{&1 | known_arches: &1.known_arches ++ [tag], arches: &1.arches ++ [tag]})}
    end
  end

  def handle_event("preset", %{"cron" => cron}, socket) when cron in @cron_presets,
    do: {:noreply, update(socket, :s, &%{&1 | warm_cron: cron})}

  def handle_event("cron", %{"cron" => cron}, socket),
    do: {:noreply, update(socket, :s, &%{&1 | warm_cron: String.trim(cron)})}

  # With control set up, Save writes the settings on the core node. Without it, Save produces the exact
  # config.toml text to put on the node by hand.
  def handle_event("save", _, socket) do
    me = View.self_node(socket.assigns.snap)
    s = socket.assigns.s

    if Control.available?() and socket.assigns.snap.mode == :live do
      case Control.call("config", %{"settings" => View.control_settings(s)}) do
        {:ok, reply} ->
          Hive.refresh()
          note = restart_note(reply)
          {:noreply, socket |> assign(saved: s, toml: nil) |> Toast.push("Saved on #{View.label(me)}#{note}")}

        {:error, msg} ->
          {:noreply, Toast.push(socket, msg, :error)}
      end
    else
      path = get_in(socket.assigns.snap, [:config, "path"]) || "/etc/pkghive/config.toml"

      {:noreply,
       socket
       |> assign(saved: s, toml: View.to_toml(s))
       |> Toast.push("Config generated for #{View.label(me)} · copy it to #{path}")}
    end
  end

  def handle_event("reset", _, socket) do
    s = View.settings(socket.assigns.snap)
    {:noreply, socket |> assign(s: s, toml: nil) |> Toast.push("Reloaded from the node · press Save to generate a config")}
  end

  def handle_event(_, _, socket), do: {:noreply, socket}

  defp restart_note(%{"restart_needed" => [_ | _] = keys}), do: " · restart the node to apply #{Enum.join(keys, ", ")}"
  defp restart_note(_), do: ""

  defp gb_label(gb) when gb >= 1000, do: "#{Float.round(gb / 1000, 1) |> trim()} TB"
  defp gb_label(gb), do: "#{gb} GB"
  defp trim(f), do: if(f == trunc(f), do: trunc(f), else: f)
  defp pct(key, v), do: (case @ranges[key] do {_, hi, _} -> Float.round(v / hi * 100, 1) end)

  attr :k, :atom, required: true
  attr :label, :string, required: true
  attr :help, :string, required: true
  attr :value, :integer, required: true
  attr :shown, :string, required: true
  defp slider(assigns) do
    {lo, hi, step} = @ranges[assigns.k]
    assigns = assign(assigns, lo: lo, hi: hi, step: step, pct: pct(assigns.k, assigns.value))
    ~H"""
    <div class="it" style="display:block"><div style="display:flex;justify-content:space-between;font-weight:700"><span>{@label}</span><span>{@shown}</span></div>
      <div class="s" style="margin:4px 0 12px">{@help}</div>
      <div class="bar slide" style="height:8px"><span style={"width:#{@pct}%"}></span>
        <form phx-change="set" id={"f-#{@k}"}><input type="hidden" name="key" value={@k} /><input type="range" name="v" min={@lo} max={@hi} step={@step} value={@value} /></form></div></div>
    """
  end

  attr :k, :atom, required: true
  attr :on, :boolean, required: true
  attr :label, :string, required: true
  attr :help, :string, required: true
  defp tog(assigns) do
    ~H"""
    <div class="it"><div><div class="t">{@label}</div><div class="s">{@help}</div></div><div class="r"><div class={["toggle", @on && "on"]} phx-click="toggle" phx-value-k={@k}></div></div></div>
    """
  end

  attr :scope, :string, required: true
  attr :value, :atom, required: true
  defp evict(assigns) do
    ~H"""
    <div class="it"><div><div class="t">Eviction policy</div><div class="s">Which files go first when over the limit.</div></div><div class="r"><div class="seg"><button :for={{k, l} <- [oldest: "Oldest", largest: "Largest", lru: "LRU"]} class={@value == k && "on"} phx-click="evict" phx-value-e={k} phx-value-scope={@scope}>{l}</button></div></div></div>
    """
  end

  # Five space-separated cron fields of digits, * , - /  (the real node validates properly)
  defp cron_ok?(c), do: Regex.match?(~r"^([0-9*/,\-]+ ){4}[0-9*/,\-]+$", c)

  # Mock: only the presets have a believable next-run text
  defp next_run("0 * * * *"), do: "in about 40 minutes"
  defp next_run("0 3 * * *"), do: "tomorrow 03:00"
  defp next_run("0 3 * * 0"), do: "Sunday 03:00"
  defp next_run(_), do: "per schedule"

  def render(assigns) do
    assigns = assign(assigns, pv: View.preview(assigns.snap, assigns.s), all_releases: @all_releases, preset_labels: @preset_labels, dirty: assigns.s != assigns.saved)
    ~H"""
    <Layouts.shell active={:settings} title="Settings" sub="Read from the node · Save writes them on the node when control is set up" snap={@snap} toast={@toast} cores={@cores} core_confirm={@core_confirm}>
      <div class="grid cols-set" style="align-items:start">
        <div class="grid">
          <div class="card"><h3>Appearance <small>saved in this browser</small></h3><div id="appearance" phx-update="ignore"></div></div>
          <div class="card"><h3>Plugins <small>core is required · the rest are optional</small></h3><div class="list">
            <div class="it"><div><div class="t">Core <span class="chip g">installed</span></div><div class="s">Node server, discovery and the cache. Every machine runs this.</div></div></div>
            <div class="it"><div><div class="t">Dashboard <span class="chip g">this page</span></div><div class="s">The web UI. Run it on one or two always-on machines.</div></div></div>
            <div class="it" :if={@s.vault}><div><div class="t">Vault <span class="chip a">archive</span></div><div class="s">Keeps older versions for the whole hive. Best on an always-on server.</div></div><div class="r"><button class="pill ghost" phx-click="vault" phx-value-on="0">Remove</button></div></div>
            <div class="it" :if={!@s.vault}><div><div class="t">Vault</div><div class="s">Optional. Keeps older versions for the whole hive.</div></div><div class="r"><button class="pill ghost" phx-click="vault" phx-value-on="1">Add</button></div></div></div></div>
          <div class="card"><h3>Local cache <small>every node · rolling storage</small></h3><div class="list">
            <.slider k={:versions} label="Versions to keep per package" help="Older cached RPMs past this count are pruned first." value={@s.versions} shown={"#{@s.versions}"} />
            <.slider k={:cache_gb} label="Cache size limit" help="Evicts files when the cache grows past this." value={@s.cache_gb} shown={"#{@s.cache_gb} GB"} />
            <.slider k={:free_gb} label="Keep disk free" help="Also evict when free space drops below this." value={@s.free_gb} shown={"#{@s.free_gb} GB"} />
            <.evict scope="cache" value={@s.eviction} /></div></div>
          <div class="card" :if={@s.vault}><h3>Vault retention <small>archive · always-on server</small></h3><div class="list">
            <.slider k={:vault_versions} label="Versions kept per package" help="The vault keeps this many versions back, not just the latest." value={@s.vault_versions} shown={"#{@s.vault_versions}"} />
            <.slider k={:vault_gb} label="Storage allotted" help="Oldest versions roll off first once this is full." value={@s.vault_gb} shown={gb_label(@s.vault_gb)} />
            <div class="it" style="display:block"><div class="t">What to keep <small class="s">release × arch · any tag works</small></div>
              <div class="s" style="margin:4px 0 8px">Each file is tagged release · arch · repo. Only checked combinations are stored.</div>
              <div style="margin-bottom:6px"><button :for={r <- @all_releases} class={["chip range-chip", r in @s.releases && "a"]} style="margin-right:6px" phx-click="release" phx-value-r={r}>{r}</button></div>
              <div><button :for={a <- @s.known_arches} class={["chip range-chip", a in @s.arches && "a"]} style="margin-right:6px" phx-click="arch" phx-value-a={a}>{a}</button>
                <form phx-submit="add_arch" id="f-add-arch" style="display:inline-flex;gap:6px"><input class="pill ghost" style="width:120px" name="tag" placeholder="+ tag (riscv64)" autocomplete="off" /></form></div></div>
            <.tog k={:fill_peers} on={@s.fill_peers} label="Fill from peers" help="Copy verified packages other nodes download." />
            <.tog k={:mirror_sync} on={@s.mirror_sync} label="Scheduled mirror sync" help="Planned: run dnf reposync nightly for tracked releases. Not saved yet." /></div></div>
          <div class="card"><h3>Cache warming <small>pre-caching</small></h3><div class="list">
            <.tog k={:warm} on={@s.warm} label="Fetch pending upgrades ahead of time" help="On a schedule, download pending updates so nodes find them locally; peers are asked first." />
            <div :if={@s.warm}>
              <div class="it"><div><div class="t">Schedule</div><div class="s">Cron syntax: minute hour day month weekday.</div></div><div class="r"><div class="seg"><button :for={{c, l} <- @preset_labels} class={@s.warm_cron == c && "on"} phx-click="preset" phx-value-cron={c}>{l}</button></div></div></div>
              <div class="it"><div><div class="t">Custom</div><div class="s" :if={cron_ok?(@s.warm_cron)}>Next run: {next_run(@s.warm_cron)}</div><div class="s" :if={!cron_ok?(@s.warm_cron)} style="color:var(--bad-fg)">Needs five fields, e.g. 30 2 * * 1-5</div></div><div class="r"><form phx-change="cron" id="f-cron"><input class="pill ghost mono" style="width:150px;text-align:center" name="cron" value={@s.warm_cron} phx-debounce="400" autocomplete="off" /></form></div></div>
              <.tog k={:warm_mirror} on={@s.warm_mirror} label="Download the rest from the mirror" help="Off = only copy what peers already hold." /></div></div></div>
          <div class="card"><h3>Sharing &amp; discovery</h3><div class="list">
            <.tog k={:use_peers} on={@s.use_peers} label="Fetch from LAN peers" help="Off means dnf always uses the mirror." />
            <.tog k={:serve} on={@s.serve} label="Serve my cache to peers" help="Let other nodes download from this machine." />
            <div class="it"><div><div class="t">Node server port</div><div class="s">Next free port is used if busy.</div></div><div class="r"><form phx-change="set" id="f-port"><input type="hidden" name="key" value="port" /><input class="pill ghost" style="width:96px;text-align:center" type="number" name="v" min="1024" max="65535" value={@s.port} phx-debounce="400" /></form></div></div></div></div>
          <div class="card" :if={@toml}><h3>Config to apply <small>copy to the node</small></h3>
            <div class="s" style="margin-bottom:10px">The dashboard only reads from nodes, so it cannot change their files. Put this in <span class="mono">/etc/pkghive/config.toml</span> on the node (or run <span class="mono">pkghive settings</span> there), then restart <b>pkghive serve</b>. Extra tables like <span class="mono">[tags]</span> and <span class="mono">[peers]</span> stay as they are if you merge by hand.</div>
            <pre class="mono" style="white-space:pre-wrap;background:var(--card2);border:1px solid var(--line);border-radius:14px;padding:14px;font-size:12.5px;overflow-x:auto;margin:0">{@toml}</pre></div>
        </div>
        <div class="card" style="position:sticky;top:24px"><h3>Preview <small>{if @dirty, do: "unsaved changes", else: "if saved now"}</small></h3>
          <div style="text-align:center;padding:10px 0 20px"><svg class="ring" viewBox="0 0 120 120" width="150"><circle cx="60" cy="60" r="50" fill="none" style="stroke:var(--track)" stroke-width="14"/><circle cx="60" cy="60" r="50" fill="none" style="stroke:var(--accent)" stroke-width="14" stroke-linecap="round" stroke-dasharray="314" stroke-dashoffset={314 - 314 * @pv.pct / 100} transform="rotate(-90 60 60)"/><text x="60" y="66" text-anchor="middle" font-weight="800" font-size="24">{@pv.pct}%</text></svg><div style="font-weight:800;font-size:20px">{@pv.used} / {@s.cache_gb} GB</div></div>
          <div class="list"><div class="it"><div class="t">Would prune</div><div class="r">{@pv.prune_files} files</div></div><div class="it"><div class="t">Disk free after</div><div class="r">{@pv.free_after} GB</div></div></div>
          <div class="push" style="display:flex;gap:10px"><button class="pill" phx-click="save">Save changes</button><button class="pill ghost" phx-click="reset">Reset</button></div></div>
      </div>
    </Layouts.shell>
    """
  end
end
