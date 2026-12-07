# Canned JSON in the shape the Python node serves. Used by tests and for screenshots.
defmodule PkgHiveDashboard.FakeCore do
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
