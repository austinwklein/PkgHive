defmodule PkgHiveDashboardWeb.LiveTest do
  use PkgHiveDashboardWeb.ConnCase
  import Phoenix.LiveViewTest
  alias PkgHiveDashboard.Hive
  alias PkgHiveDashboard.Hive.{Build, Demo, View}

  # A fake core node: same JSON the Python node serves
  defmodule FakeClient do
    @today Date.to_iso8601(Date.utc_today())
    @now System.system_time(:second)

    def item(name, version, release, size, repo \\ "updates") do
      file = "#{name}-#{version}-#{release}.x86_64.rpm"
      %{"sha256" => :crypto.hash(:sha256, file) |> Base.encode16(case: :lower), "file" => file, "size" => size,
        "repo" => repo, "name" => name, "version" => version, "release" => release, "arch" => "x86_64",
        "dist" => hd(Regex.run(~r/fc\d+/, release))}
    end

    def status("core"), do: %{
      "id" => "c1", "name" => "pkghive-core-aaaaaa", "host" => "core", "version" => "0.1.0-dev", "ip" => "10.0.0.1",
      "port" => 5000, "tags" => %{"os" => "fedora", "release" => "45", "arch" => "x86_64"}, "plugins" => ["core"],
      "plugin_status" => %{}, "uptime_s" => 100,
      "cache" => %{"packages" => 2, "bytes" => 746_568, "limit_bytes" => 20_000_000_000, "versions" => 3, "disk_free_bytes" => 50_000_000_000},
      "sharing" => %{"use_peers" => true, "serve" => true},
      "stats" => %{"totals" => %{"peer_bytes" => 3_000_000_000, "peer_count" => 3, "fallback_count" => 1, "rejected_count" => 0,
                                 "served_bytes" => 500, "served_count" => 1},
                   "days" => %{@today => 3_000_000_000},
                   "events" => [%{"t" => @now - 30, "kind" => "peer", "pkg" => "htop-3.5.3-1.fc45.x86_64", "route" => "10.0.0.2:5000 → this node",
                                  "sha" => "a1b2c3d4e5f6", "size" => 231_042, "tag" => "fedora"}]}}

    def status("vault"), do: %{
      "id" => "v1", "name" => "pkghive-vault-01-bbbbbb", "host" => "vault-01", "version" => "0.1.0-dev", "ip" => "10.0.0.2",
      "port" => 5000, "tags" => %{"os" => "fedora", "release" => "45", "arch" => "x86_64"}, "plugins" => ["core", "vault"],
      "plugin_status" => %{"vault" => %{"enabled" => true, "packages" => 3, "bytes" => 3_000_000_000, "versions" => 8, "max_gb" => 1000.0,
                                        "verify" => "rpm", "keep" => %{"releases" => ["45"], "arches" => ["x86_64"]},
                                        "last_run" => %{"at" => @now - 60, "fetched" => 2, "rejected" => 0, "pruned" => 0, "errors" => []}}},
      "uptime_s" => 500, "cache" => %{"packages" => 3, "bytes" => 3_000_000_000, "limit_bytes" => 200_000_000_000, "versions" => 8},
      "stats" => %{"totals" => %{"served_bytes" => 9_000_000_000, "served_count" => 40}, "days" => %{}, "events" => []}}

    def get("http://core:5000", "/status"), do: {:ok, status("core")}
    def get("http://core:5000", "/peers") do
      {:ok, %{"peers" => [
        %{"id" => "v1", "name" => "pkghive-vault-01-bbbbbb", "addresses" => ["vault"], "port" => 5000, "plugins" => ["core", "vault"], "tags" => %{}},
        %{"id" => "d1", "name" => "pkghive-dead-cccccc", "addresses" => ["dead"], "port" => 5000, "plugins" => ["core"], "tags" => %{}}]}}
    end
    def get("http://core:5000", "/inventory"), do: {:ok, %{"items" => [item("curl", "8.21.0", "12.fc45", 251_330), item("libcurl", "8.21.0", "12.fc45", 495_238)]}}
    def get("http://core:5000", "/config") do
      {:ok, %{"path" => "/etc/pkghive/config.toml", "tags" => %{},
              "vault_keep" => %{"releases" => ["45"], "arches" => ["x86_64"]},
              "settings" => %{"storage" => %{"max_versions" => 5, "max_cache_gb" => 20.0, "min_free_gb" => 5.0, "eviction" => "oldest"},
                              "sharing" => %{"port" => 5000, "use_peers" => true, "serve" => true},
                              "vault" => %{"enabled" => false, "versions" => 8, "max_gb" => 1000.0, "fill_peers" => true}}}}
    end
    def get("http://core:5000", "/upgrades") do
      {:ok, %{"state" => "ready", "at" => @now, "error" => nil, "items" => [
        %{"name" => "curl", "version" => "8.21.0", "release" => "12.fc45", "arch" => "x86_64", "repo" => "updates", "sha256" => "ab12" <> String.duplicate("0", 60), "state" => "peer"},
        %{"name" => "gcc", "version" => "16.0.1", "release" => "1.fc45", "arch" => "x86_64", "repo" => "fedora", "sha256" => "cd34" <> String.duplicate("0", 60), "state" => "mirror"}]}}
    end
    def get("http://vault:5000", "/status"), do: {:ok, status("vault")}
    def get("http://vault:5000", "/inventory"), do: {:ok, %{"items" => [item("curl", "8.21.0", "12.fc45", 251_330), item("curl", "8.20.0", "10.fc45", 250_000), item("curl", "8.19.0", "1.fc44", 240_000)]}}
    def get("http://vault:5000", "/vault/inventory"), do: {:ok, %{"items" => [item("curl", "8.21.0", "12.fc45", 251_330), item("curl", "8.20.0", "10.fc45", 250_000), item("curl", "8.19.0", "1.fc44", 240_000)]}}
    def get(_, _), do: :error
  end

  setup do
    on_exit(fn -> Hive.put_snapshot(Demo.snapshot()) end)
    :ok
  end

  defp go_live do
    {:ok, snap} = Build.snapshot(FakeClient, "http://core:5000", nil, true, "Test hive")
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
      assert Build.snapshot(FakeClient, "http://nowhere:1", nil, true, "x") == :error
    end

    test "overview shows the real numbers", %{conn: conn} do
      go_live()
      {:ok, lv, html} = live(conn, "/")
      assert html =~ "Test hive"
      assert html =~ "Your nodes shared 3 packages locally"
      assert html =~ "75%"            # hit rate: 3 peer / (3 + 1 fallback)
      assert html =~ "htop-3.5.3-1.fc45.x86_64"
      assert html =~ "1 from peers &amp; cache · 1 from mirror"
      assert html =~ "vault-01-bbbbbb"  # top donor
      refute html =~ "Demo"
      assert lv |> element("button", "1W") |> render_click() =~ "7 days"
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
      {:ok, snap} = Build.snapshot(FakeClient, "http://core:5000", nil, true, "Test hive")
      back = %{snap | nodes: Enum.map(snap.nodes, &if(&1.id == "d1", do: %{&1 | on: true}, else: &1))}
      Hive.put_snapshot(back)
      assert render(lv) =~ "is back online"
    end

    test "packages matrix compares against the newest build", %{conn: conn} do
      go_live()
      {:ok, lv, html} = live(conn, "/packages")
      assert html =~ "curl" and html =~ "✓ match"
      assert html =~ "gcc"  # pending upgrade nobody holds is still listed
      html = lv |> element("button", "Mirror only") |> render_click()
      assert html =~ "gcc" and not (html =~ "libcurl")
      html = lv |> element("button", "All") |> render_click()
      html = lv |> element("button[phx-value-a='x86_64']") |> render_click()
      assert html =~ "curl"
      html = lv |> element("button[phx-value-d='fc44']") |> render_click()
      assert html =~ "Nothing matches" or html =~ "curl"
    end

    test "vault page reads the vault node", %{conn: conn} do
      go_live()
      {:ok, _lv, html} = live(conn, "/vault")
      assert html =~ "vault-01-bbbbbb" and html =~ "Contributing"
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

    test "formatting" do
      assert View.bytes(746_568) == "747 KB"
      assert View.bytes(8_100_000_000) == "8.1 GB"
      assert View.dist_label("fc45") == "F45"
      assert View.ago(100, 100) == "just now" and View.ago(0, 7200) == "2 hr ago"
    end
  end
end
