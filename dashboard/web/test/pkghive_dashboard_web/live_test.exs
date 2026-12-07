defmodule PkgHiveDashboardWeb.LiveTest do
  use PkgHiveDashboardWeb.ConnCase
  import Phoenix.LiveViewTest

  test "all pages render", %{conn: conn} do
    for {path, text} <- [{"/", "Good evening"}, {"/network", "Topology"}, {"/packages", "Version matrix"},
                         {"/vault", "archive contributor"}, {"/settings", "Plugins"}] do
      {:ok, _lv, html} = live(conn, path)
      assert html =~ text
    end
  end

  test "overview: range switch, fetch from peers, prune", %{conn: conn} do
    {:ok, lv, html} = live(conn, "/")
    assert html =~ "48.2"
    assert lv |> element("button", "3M") |> render_click() =~ "131.6"
    lv |> element("button", "Fetch from peers") |> render_click()
    assert render(lv) =~ "Fetching…"
    Process.sleep(220 * 21)
    html = render(lv)
    assert html =~ "19 packages fetched"
    assert html =~ "0 from peers"
    assert lv |> element("button", "Prune now") |> render_click() =~ "nothing to prune"
  end

  test "overview: live activity ticks", %{conn: conn} do
    {:ok, lv, _} = live(conn, "/")
    send(lv.pid, :tick)
    assert render(lv) =~ "systemd 256.11-1"
  end

  test "network adapts to node count and selection", %{conn: conn} do
    {:ok, lv, _} = live(conn, "/network")
    assert render(lv) =~ "7 nodes · 6 online"
    assert lv |> element("button[phx-value-n='48']") |> render_click() =~ "+13"
    html = lv |> element("button[phx-value-n='0']") |> render_click()
    assert html =~ "Listening for _pkghive._tcp"
    assert html =~ "1 node ·"
    for n <- [2, 6, 12, 24] do
      html = lv |> element("button[phx-value-n='#{n}']") |> render_click()
      assert html =~ "#{n + 1} nodes"
    end
    html = lv |> element("g.node[phx-value-i='2']") |> render_click()
    assert html =~ "fedora-build"
    assert lv |> element("button", "Ping") |> render_click() =~ "pong from fedora-build"
    send(lv.pid, :discover)
    assert render(lv) =~ "ci-runner joined"
  end

  test "packages filters and cards view", %{conn: conn} do
    {:ok, lv, html} = live(conn, "/packages")
    assert html =~ "gcc" and html =~ "kernel-core"
    html = lv |> element("button", "Mirror only 4") |> render_click()
    assert html =~ "gcc" and not (html =~ "kernel-core")
    html = lv |> element("button", "Cards") |> render_click()
    assert html =~ "vault-01"
  end

  test "vault is a minimal opt-in plugin", %{conn: conn} do
    {:ok, lv, html} = live(conn, "/settings")
    refute html =~ "Vault retention"
    assert html =~ "Local cache"
    html = lv |> element("button[phx-value-on='1']", "Add") |> render_click()
    assert html =~ "Vault retention" and html =~ "dnf install pkghive-vault"
    html = lv |> element("button[phx-value-on='0']", "Remove") |> render_click()
    refute html =~ "Vault retention"
  end

  test "settings interactions + save", %{conn: conn} do
    {:ok, lv, _} = live(conn, "/settings")
    lv |> element("button[phx-value-on='1']") |> render_click()
    html = lv |> form("#f-vault_versions", %{"v" => "5"}) |> render_change()
    assert html =~ "unsaved changes"
    html = lv |> form("#f-cache_gb", %{"v" => "5"}) |> render_change()
    assert html =~ "5 GB" and html =~ "Would prune"
    lv |> element(".toggle[phx-value-k='use_peers']") |> render_click()
    lv |> element("button[phx-value-r='F41']") |> render_click()
    lv |> element("button[phx-value-e='lru'][phx-value-scope='vault']") |> render_click()
    assert lv |> element("button", "Save changes") |> render_click() =~ "Saved to /etc/pkghive/config.toml"
    html = lv |> element("button", "Reset") |> render_click()
    assert html =~ "Defaults loaded" and not (html =~ "Vault retention")
  end

  test "arch tags are open and cache warming has a validated schedule", %{conn: conn} do
    {:ok, lv, _} = live(conn, "/settings")
    lv |> element("button[phx-value-on='1']") |> render_click()
    html = lv |> form("#f-add-arch", %{"tag" => "riscv64"}) |> render_submit()
    assert html =~ "riscv64"
    assert lv |> form("#f-add-arch", %{"tag" => "bad tag!"}) |> render_submit() =~ "Tags use letters"
    refute render(lv) =~ "Next run"
    lv |> element(".toggle[phx-value-k='warm']") |> render_click()
    assert render(lv) =~ "Next run: tomorrow 03:00"
    html = lv |> form("#f-cron", %{"cron" => "nonsense"}) |> render_change()
    assert html =~ "Needs five fields"
    html = lv |> element("button", "Weekly Sun") |> render_click()
    assert html =~ "Next run: Sunday 03:00"
  end

  test "vault ticks", %{conn: conn} do
    {:ok, lv, _} = live(conn, "/vault")
    send(lv.pid, :served)
    assert render(lv) =~ "26.9 GB"
  end
end
