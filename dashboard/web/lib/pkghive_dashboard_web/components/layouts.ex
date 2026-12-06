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
  slot :inner_block, required: true

  def shell(assigns) do
    ~H"""
    <aside class="rail">
      <div class="brand"><div class="hex">P</div>PkgHive</div>
      <a class={["nav", @active == :overview && "on"]} href={~p"/"}><.icon name="overview" />Overview</a>
      <a class={["nav", @active == :network && "on"]} href={~p"/network"}><.icon name="network" />Network</a>
      <a class={["nav", @active == :packages && "on"]} href={~p"/packages"}><.icon name="packages" />Packages</a>
      <a class={["nav", @active == :vault && "on"]} href={~p"/vault"}><.icon name="vault" />Vault<span class="tag">ARCHIVE</span></a>
      <a class={["nav", @active == :settings && "on"]} href={~p"/settings"}><.icon name="settings" />Settings</a>
      <div class="foot"><b>Home lab</b>7 nodes · 6 online<br />Fedora 43 · x86_64</div>
    </aside>
    <main>
      <div class="top">
        <div><h1>{@title}</h1><div class="sub">{@sub}</div></div>
        <div class="sp"></div>
        <div class="search">Search packages or nodes…</div>
        <div class="live"><span class="dot"></span>Live</div>
        <button class="iconbtn" id="themeBtn" aria-label="Appearance"><.icon name="palette" /></button>
        <div class="avatar"></div>
        <div class="pop" id="themePop" phx-update="ignore"></div>
      </div>
      {render_slot(@inner_block)}
    </main>
    <div :if={@toast} class={["toast", elem(@toast, 2) == :error && "err"]} id={"toast-#{elem(@toast, 0)}"}>{elem(@toast, 1)}</div>
    """
  end
end
