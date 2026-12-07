defmodule PkgHiveDashboardWeb.LiveTest do
  use PkgHiveDashboardWeb.ConnCase
  import Phoenix.LiveViewTest
  alias PkgHiveDashboard.Hive
  alias PkgHiveDashboard.Hive.{Build, Demo, View}

  # A fake core node: same JSON the Python node serves

  setup do
    on_exit(fn -> Hive.put_snapshot(Demo.snapshot()) end)
    :ok
  end

  defp go_live do
    {:ok, snap} = Build.snapshot(PkgHiveDashboard.FakeCore, "http://core:5000", nil, true, "Test hive")
    :ok = Hive.put_snapshot(snap)
    snap
  end

  describe "demo mode" do
    test "all pages render", %{conn: conn} do
      for {path, text} <- [{"/", "Internet bandwidth saved"}, {"/network", "Topology"}, {"/packages", "Version matrix"},
                           {"/vault", "archive node"}, {"/settings", "Plugins"}] do
        {:ok, _lv, html} = live(conn, path)
        assert html =~ text
        assert html =~ "Demo"
      end
    end

    test "overview range switch and action hints", %{conn: conn} do
      {:ok, lv, _} = live(conn, "/")
      assert lv |> element("button", "3M") |> render_click() =~ "90 days"
      assert lv |> element("button", "Fetch from peers") |> render_click() =~ "pkghive upgrade"
      assert lv |> element("button", "Prune now") |> render_click() =~ "pkghive prune"
    end

    test "network adapts to demo node count and selection", %{conn: conn} do
      {:ok, lv, _} = live(conn, "/network")
      assert render(lv) =~ "7 nodes · 6 online"
      assert lv |> element("button[phx-value-n='48']") |> render_click() =~ "+13"
      html = lv |> element("button[phx-value-n='0']") |> render_click()
      assert html =~ "Listening for _pkghive._tcp" and html =~ "1 node ·"

      for n <- [2, 6, 12, 24] do
        html = lv |> element("button[phx-value-n='#{n}']") |> render_click()
        assert html =~ "#{n + 1} nodes"
      end

      lv |> element("button[phx-value-n='6']") |> render_click()
      html = lv |> element("g.node[phx-value-i='2']") |> render_click()
      assert html =~ "nextcloud-vm"
      assert lv |> element("button", "Ping") |> render_click() =~ "answered in"
    end

    test "packages filters", %{conn: conn} do
      {:ok, lv, html} = live(conn, "/packages")
      assert html =~ "kernel-core"
      html = lv |> element("button", "Mirror only") |> render_click()
      assert html =~ "gcc"
      html = lv |> element("button[phx-value-v='cards']") |> render_click()
      assert html =~ "gcc"
    end

    test "settings interactions + generated config", %{conn: conn} do
      {:ok, lv, html} = live(conn, "/settings")
      refute html =~ "Vault retention"
      html = lv |> element("button[phx-value-on='1']", "Add") |> render_click()
      assert html =~ "Vault retention" and html =~ "dnf install pkghive-vault"
      html = lv |> form("#f-cache_gb", %{"v" => "5"}) |> render_change()
      assert html =~ "5 GB" and html =~ "unsaved changes"
      lv |> element("button[phx-value-r='F41']") |> render_click()
      html = lv |> form("#f-add-arch", %{"tag" => "riscv64"}) |> render_submit()
      assert html =~ "riscv64"
      assert lv |> form("#f-add-arch", %{"tag" => "bad tag!"}) |> render_submit() =~ "Tags use letters"
      lv |> element(".toggle[phx-value-k='warm']") |> render_click()
      assert render(lv) =~ "Next run: tomorrow 03:00"
      assert lv |> form("#f-cron", %{"cron" => "nonsense"}) |> render_change() =~ "Needs five fields"
      html = lv |> element("button", "Save changes") |> render_click()
      assert html =~ "Config to apply" and html =~ "max_cache_gb = 5.0" and html =~ "enabled = true"
      assert html =~ ~s("riscv64")
      assert lv |> element("button", "Reset") |> render_click() =~ "Reloaded from the node"
    end
  end

  describe "live data" do
    test "builds a snapshot from the core's JSON" do
      snap = go_live()
      assert snap.mode == :live and length(snap.nodes) == 3
      [core, vault, dead] = snap.nodes
      assert core.role == :self and vault.role == :archive and vault.vault?
      assert dead.on == false and vault.on == true
      assert snap.stats.totals["peer_count"] == 3
      assert snap.vault.node == "pkghive-vault-01-bbbbbb" and length(snap.vault.items) == 3
    end

    test "unreachable core gives :error" do
      assert Build.snapshot(PkgHiveDashboard.FakeCore, "http://nowhere:1", nil, true, "x") == :error
    end

    test "overview shows the real numbers", %{conn: conn} do
      go_live()
      {:ok, lv, html} = live(conn, "/")
      assert html =~ "Test hive"
      assert html =~ "Your nodes shared 3 packages locally"
      assert html =~ "75%"            # hit rate: 3 peer / (3 + 1 fallback)
      assert html =~ "htop-3.5.3-1.fc45.x86_64"
      assert html =~ "1 from peers &amp; cache · 1 from mirror"
      assert html =~ "vault-01"  # top donor, shown by hostname
      refute html =~ "Demo"
      assert lv |> element("button", "1W") |> render_click() =~ "7 days"
    end

    test "overview says why checksums are missing", %{conn: conn} do
      snap = go_live()
      Hive.put_snapshot(%{snap | upgrades: Map.put(snap.upgrades, "warnings", ["cannot read primary.xml.zck: unzck not found"])})
      {:ok, _lv, html} = live(conn, "/")
      assert html =~ "Checksums unavailable" and html =~ "unzck not found"
    end

    test "network shows real peers, marks the dead one, no demo switch", %{conn: conn} do
      go_live()
      {:ok, lv, html} = live(conn, "/network")
      assert html =~ "3 nodes · 2 online"
      refute html =~ "Demo nodes"
      html = lv |> element("g.node[phx-value-i='2']") |> render_click()
      assert html =~ "offline"
      assert lv |> element("button", "Ping") |> render_click() =~ "offline"
      # a new snapshot with the dead node answering logs it
      {:ok, snap} = Build.snapshot(PkgHiveDashboard.FakeCore, "http://core:5000", nil, true, "Test hive")
      back = %{snap | nodes: Enum.map(snap.nodes, &if(&1.id == "d1", do: %{&1 | on: true}, else: &1))}
      Hive.put_snapshot(back)
      assert render(lv) =~ "is back online"
    end

    test "packages matrix compares against the newest build", %{conn: conn} do
      go_live()
      {:ok, lv, html} = live(conn, "/packages")
      assert html =~ "curl" and html =~ "✓ match"
      assert html =~ "8.21.0-12.fc45"  # the newest build, not the older ones the vault also keeps
      assert html =~ "gcc"  # pending upgrade nobody holds is still listed
      html = lv |> element("button", "Mirror only") |> render_click()
      assert html =~ "gcc" and not (html =~ "libcurl")
      lv |> element("button", "All") |> render_click()
      html = lv |> element("button[phx-value-a='x86_64']") |> render_click()
      assert html =~ "curl"
      refute html =~ ~s(phx-value-d="fc44")  # only the newest build's release is offered as a filter
      html = lv |> element("button[phx-value-d='fc45']") |> render_click()
      assert html =~ "curl"
    end

    test "vault page reads the vault node", %{conn: conn} do
      go_live()
      {:ok, _lv, html} = live(conn, "/vault")
      assert html =~ "vault-01 · archive node" and html =~ "Contributing"
      assert html =~ "F45" and html =~ "F44"
      assert html =~ "3 RPMs"
      assert html =~ "every arch" or html =~ "x86_64"
    end

    test "settings come from the node's config", %{conn: conn} do
      go_live()
      {:ok, lv, html} = live(conn, "/settings")
      assert html =~ ~s(value="5")   # max_versions slider
      html = lv |> element("button", "Save changes") |> render_click()
      assert html =~ "max_versions = 5"
    end
  end

  describe "View" do
    test "rpm version ordering" do
      for {newer, older} <- [{"1.1", "1.0"}, {"1.10", "1.9"}, {"1.0a", "1.0"}, {"1.0", "1.0~rc1"}, {"1.0^g1", "1.0"},
                             {"3.5.3", "3.4.1"}, {"1.fc45", "1.fc44"}, {"10", "9"}] do
        assert View.rpmvercmp(newer, older) == 1, "#{newer} > #{older}"
        assert View.rpmvercmp(older, newer) == -1
      end
    end

    test "initials tell numbered nodes apart" do
      assert View.initials(%{name: "pkghive-node1-aa", host: "node1", role: :peer}) == "N1"
      assert View.initials(%{name: "pkghive-node2-bb", host: "node2", role: :peer}) == "N2"
      assert View.initials(%{name: "pkghive-lab-dns", host: nil, role: :peer}) == "LA"
    end

    test "formatting" do
      assert View.bytes(746_568) == "729 KB"
      assert View.bytes(8_100_000_000) == "7.5 GB"
      assert View.dist_label("fc45") == "F45"
      assert View.ago(100, 100) == "just now" and View.ago(0, 7200) == "2 hr ago"
    end
  end
end
