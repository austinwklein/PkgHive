defmodule PkgHiveDashboardWeb.SettingsLive do
  use PkgHiveDashboardWeb, :live_view
  alias PkgHiveDashboard.Mock
  alias PkgHiveDashboardWeb.Toast

  # key => {min, max, step}
  @ranges %{
    versions: {1, 10, 1}, cache_gb: {1, 50, 1}, free_gb: {0, 30, 1},
    vault_versions: {1, 12, 1}, vault_gb: {50, 2048, 50}
  }
  @all_releases ["F44", "F43", "F42", "F41"]

  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Settings", s: Mock.default_settings(), saved: Mock.default_settings())}
  end

  def handle_event("set", %{"key" => key, "v" => v}, socket) do
    k = String.to_existing_atom(key)
    val = case Integer.parse(v) do {n, _} -> n; :error -> Map.fetch!(socket.assigns.s, k) end
    val = case @ranges[k] do {lo, hi, _} -> val |> max(lo) |> min(hi); nil -> max(val, 1024) end
    {:noreply, update(socket, :s, &Map.put(&1, k, val))}
  end

  def handle_event("toggle", %{"k" => k}, socket) when k in ~w(fill_peers mirror_sync use_peers serve subnet_only),
    do: {:noreply, update(socket, :s, &Map.update!(&1, String.to_existing_atom(k), fn v -> !v end))}

  def handle_event("role", %{"r" => r}, socket), do: {:noreply, update(socket, :s, &Map.put(&1, :role, String.to_existing_atom(r)))}
  def handle_event("evict", %{"e" => e}, socket), do: {:noreply, update(socket, :s, &Map.put(&1, :eviction, String.to_existing_atom(e)))}

  def handle_event("release", %{"r" => r}, socket) when r in @all_releases do
    update(socket, :s, fn s ->
      rels = if r in s.releases, do: List.delete(s.releases, r), else: Enum.filter(@all_releases, &(&1 in [r | s.releases]))
      %{s | releases: rels}
    end)
    |> then(&{:noreply, &1})
  end

  def handle_event("save", _, socket),
    do: {:noreply, socket |> assign(:saved, socket.assigns.s) |> Toast.push("Saved to /etc/pkghive/config.toml (mock — nothing written)")}

  def handle_event("reset", _, socket),
    do: {:noreply, socket |> assign(:s, Mock.default_settings()) |> Toast.push("Defaults loaded · press Save to keep them")}

  def handle_event(_, _, socket), do: {:noreply, socket}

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

  def render(assigns) do
    assigns = assign(assigns, pv: Mock.preview(assigns.s), all_releases: @all_releases, dirty: assigns.s != assigns.saved)
    ~H"""
    <Layouts.shell active={:settings} title="Settings" sub="Same options as the terminal UI · syncs to /etc/pkghive/config.toml" toast={@toast}>
      <div class="grid cols-set" style="align-items:start">
        <div class="grid">
          <div class="card"><h3>Appearance <small>saved in this browser</small></h3><div id="appearance" phx-update="ignore"></div></div>
          <div class="card"><h3>Node role <small>decentralized · optional</small></h3>
            <div class="seg" style="align-self:flex-start;margin-bottom:18px"><button class={@s.role == :peer && "on"} phx-click="role" phx-value-r="peer">Peer</button><button class={@s.role == :archive && "on"} phx-click="role" phx-value-r="archive">Archive (vault)</button></div>
            <div class="list" :if={@s.role == :archive}>
              <.slider k={:vault_versions} label="Versions kept per package" help="Archive nodes keep this many versions back, not just the latest." value={@s.vault_versions} shown={"#{@s.vault_versions}"} />
              <.slider k={:vault_gb} label="Storage allotted" help="Oldest versions roll off first once this is full." value={@s.vault_gb} shown={gb_label(@s.vault_gb)} />
              <div class="it"><div style="flex:1"><div class="t">Releases to keep</div><div class="s" style="margin-bottom:8px">Each file is tagged release · arch · repo.</div>
                <button :for={r <- @all_releases} class={["chip range-chip", r in @s.releases && "a"]} style="margin-right:6px" phx-click="release" phx-value-r={r}>{r}</button></div></div>
              <.tog k={:fill_peers} on={@s.fill_peers} label="Fill from peers" help="Copy verified packages other nodes download." />
              <.tog k={:mirror_sync} on={@s.mirror_sync} label="Scheduled mirror sync" help="Run dnf reposync nightly for tracked releases." />
            </div>
            <div class="note" :if={@s.role == :peer}>This node only caches what it downloads itself. Switch to <b>Archive</b> to keep older versions for the whole hive.</div>
          </div>
          <div class="card"><h3>Storage <small>rolling cache</small></h3><div class="list">
            <.slider k={:versions} label="Versions to keep per package" help="Older cached RPMs past this count are pruned first." value={@s.versions} shown={"#{@s.versions}"} />
            <.slider k={:cache_gb} label="Cache size limit" help="Evicts files when the cache grows past this." value={@s.cache_gb} shown={"#{@s.cache_gb} GB"} />
            <.slider k={:free_gb} label="Keep disk free" help="Also evict when free space drops below this." value={@s.free_gb} shown={"#{@s.free_gb} GB"} />
            <div class="it"><div><div class="t">Eviction policy</div><div class="s">Which files go first when over the limit.</div></div><div class="r"><div class="seg"><button :for={{k, l} <- [oldest: "Oldest", largest: "Largest", lru: "LRU"]} class={@s.eviction == k && "on"} phx-click="evict" phx-value-e={k}>{l}</button></div></div></div></div></div>
          <div class="card"><h3>Sharing &amp; discovery</h3><div class="list">
            <.tog k={:use_peers} on={@s.use_peers} label="Fetch from LAN peers" help="Off means dnf always uses the mirror." />
            <.tog k={:serve} on={@s.serve} label="Serve my cache to peers" help="Let other nodes download from this machine." />
            <.tog k={:subnet_only} on={@s.subnet_only} label="Only share on this subnet" help="Ignore nodes outside 192.168.1.0/24." />
            <div class="it"><div><div class="t">Node server port</div><div class="s">Next free port is used if busy.</div></div><div class="r"><form phx-change="set" id="f-port"><input type="hidden" name="key" value="port" /><input class="pill ghost" style="width:96px;text-align:center" type="number" name="v" min="1024" max="65535" value={@s.port} phx-debounce="400" /></form></div></div></div></div>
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
