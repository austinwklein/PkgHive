defmodule PkgHiveDashboardWeb.Layouts do
  @moduledoc "Root layout plus the app shell (rail + top bar) shared by every page."
  use PkgHiveDashboardWeb, :html

  embed_templates "layouts/*"

  attr :name, :string, required: true
  def icon(assigns) do
    ~H"""
    <svg class="ic"><use href={"#i-" <> @name} /></svg>
    """
  end

  attr :active, :atom, required: true
  attr :title, :string, required: true
  attr :sub, :string, required: true
  attr :toast, :any, default: nil
  attr :cores, :map, default: %{active: nil, cores: []}
  attr :core_confirm, :any, default: nil
  attr :snap, :map, required: true
  slot :inner_block, required: true

  def shell(assigns) do
    me = PkgHiveDashboard.Hive.View.self_node(assigns.snap)
    assigns = assign(assigns, me: me, online: PkgHiveDashboard.Hive.View.online(assigns.snap.nodes))

    ~H"""
    <aside class="rail">
      <div class="brand"><div class="hex">P</div>PkgHive</div>
      <a class={["nav", @active == :overview && "on"]} href={~p"/"}><.icon name="overview" /><span class="nl">Overview</span></a>
      <a class={["nav", @active == :network && "on"]} href={~p"/network"}><.icon name="network" /><span class="nl">Network</span></a>
      <a class={["nav", @active == :packages && "on"]} href={~p"/packages"}><.icon name="packages" /><span class="nl">Packages</span></a>
      <a class={["nav", @active == :vault && "on"]} href={~p"/vault"}><.icon name="vault" /><span class="nl">Vault</span><span :if={@snap.vault} class="tag">ARCHIVE</span></a>
      <a class={["nav", @active == :settings && "on"]} href={~p"/settings"}><.icon name="settings" /><span class="nl">Settings</span></a>
      <div class="foot"><b>{@snap.name}</b>{length(@snap.nodes)} node{if length(@snap.nodes) != 1, do: "s"} · {@online} online<br />{PkgHiveDashboard.Hive.View.release_label(@me.tags) || "—"} · {@me.tags["arch"] || "—"}</div>
    </aside>
    <main>
      <div class="top">
        <div><h1>{@title}</h1><div class="sub">{@sub}</div></div>
        <div class="sp"></div>
        <div class="search">Search packages or nodes…</div>
        <div class={["live", (@snap.mode == :demo || @snap.stale) && "off"]} title={@snap.error}><span class="dot"></span>{cond do @snap.stale -> "Offline"; @snap.mode == :demo -> "Demo"; true -> "Live" end}</div>
        <button class="iconbtn" id="themeBtn" aria-label="Appearance"><.icon name="palette" /></button>
        <PkgHiveDashboardWeb.CoreMenu.menu cores={@cores} snap={@snap} confirm={@core_confirm} />
        <div class="pop" id="themePop" phx-update="ignore"></div>
      </div>
      <div :if={@snap.error} class="banner">{@snap.error}</div>
      {render_slot(@inner_block)}
    </main>
    <div :if={@toast} class={["toast", elem(@toast, 2) == :error && "err"]} id={"toast-#{elem(@toast, 0)}"}>{elem(@toast, 1)}</div>
    """
  end
end
