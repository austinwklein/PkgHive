defmodule PkgHiveDashboard.ControlTest do
  use PkgHiveDashboardWeb.ConnCase
  import Phoenix.LiveViewTest
  alias PkgHiveDashboard.Hive
  alias PkgHiveDashboard.Hive.{Build, Client, Control, Demo, View}

  setup do
    on_exit(fn ->
      Application.delete_env(:pkghive_dashboard, :control_fun)
      Application.delete_env(:pkghive_dashboard, :hive)
      Hive.put_snapshot(Demo.snapshot())
    end)

    :ok
  end

  defp stub(pid) do
    Application.put_env(:pkghive_dashboard, :control_fun, fn action, body ->
      send(pid, {:control, action, body})
      {:ok, %{"ok" => true}}
    end)
  end

  describe "buttons" do
    test "without control they explain how to do it by hand", %{conn: conn} do
      refute Control.available?()
      {:ok, lv, _} = live(conn, "/")
      assert lv |> element("button", "Fetch from peers") |> render_click() =~ "pkghive upgrade"
    end

    test "with control they call the node", %{conn: conn} do
      stub(self())
      assert Control.available?()
      {:ok, lv, _} = live(conn, "/")
      assert lv |> element("button", "Fetch from peers") |> render_click() =~ "Fetching pending upgrades"
      assert_received {:control, "upgrade", %{}}
      assert lv |> element("button", "Prune now") |> render_click() =~ "Pruning the cache"
      assert_received {:control, "prune", %{}}
    end

    test "a node error is shown", %{conn: conn} do
      Application.put_env(:pkghive_dashboard, :control_fun, fn _, _ -> {:error, "The node rejected the token."} end)
      {:ok, lv, _} = live(conn, "/")
      assert lv |> element("button", "Prune now") |> render_click() =~ "rejected the token"
    end
  end

  describe "settings" do
    test "save writes through the control channel in live mode", %{conn: conn} do
      {:ok, snap} = Build.snapshot(PkgHiveDashboard.FakeCore, "http://core:5000", nil, true, "Test hive")
      :ok = Hive.put_snapshot(snap)
      stub(self())
      {:ok, lv, _} = live(conn, "/settings")
      html = lv |> element("button", "Save") |> render_click()
      assert html =~ "Saved on"
      assert_received {:control, "config", %{"settings" => settings}}
      assert settings["warming"]["schedule"] == "0 3 * * *"
      assert settings["storage"]["max_cache_gb"] == 20.0
      refute html =~ "Config to apply"
    end

    test "control_settings only holds keys the node accepts" do
      s = View.settings(%{config: nil})
      m = View.control_settings(s)
      assert Map.keys(m) |> Enum.sort() == ["sharing", "storage", "vault", "warming"]
      assert is_float(m["storage"]["min_free_gb"]) and is_binary(m["storage"]["eviction"])
    end
  end

  describe "TLS pinning" do
    setup do
      dir = Path.join(System.tmp_dir!(), "pkghive-tls-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf(dir) end)
      {:ok, dir: dir}
    end

    defp make_cert(dir, name) do
      cert = Path.join(dir, name <> ".pem")
      key = Path.join(dir, name <> ".key")

      {_, 0} =
        System.cmd("openssl", ~w(req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes
           -keyout #{key} -out #{cert} -days 2 -subj /CN=#{name}), stderr_to_stdout: true)

      [{:Certificate, der, _}] = :public_key.pem_decode(File.read!(cert))
      {cert, key, der}
    end

    # Answers every request with the Authorization header it saw, as JSON.
    defp serve(cert, key) do
      {:ok, _} = Application.ensure_all_started(:ssl)
      {:ok, lsock} = :ssl.listen(0, certfile: cert, keyfile: key, reuseaddr: true, active: false)
      {:ok, {_, port}} = :ssl.sockname(lsock)

      spawn_link(fn -> accept(lsock) end)
      port
    end

    defp accept(lsock) do
      with {:ok, sock} <- :ssl.transport_accept(lsock, 5000),
           {:ok, sock} <- :ssl.handshake(sock, 5000) do
        with {:ok, req} <- :ssl.recv(sock, 0, 5000) do
          auth = (Regex.run(~r/authorization: ([^\r\n]*)/i, to_string(req)) || [nil, ""]) |> Enum.at(1)
          body = Jason.encode!(%{"auth" => auth, "ok" => true})
          :ssl.send(sock, "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n#{body}")
        end

        :ssl.close(sock)
      end

      accept(lsock)
    end

    test "the pinned node is trusted, another certificate is not, and the token goes only to the pinned node", %{dir: dir} do
      {cert, key, der} = make_cert(dir, "node")
      {_, _, other_der} = make_cert(dir, "impostor")
      port = serve(cert, key)
      base = "https://127.0.0.1:#{port}"

      Application.put_env(:pkghive_dashboard, :hive, core_url: base, core_cert: der, core_token: "s3cret")
      assert {:ok, %{"ok" => true}} = Client.get(base, "/status")
      assert {:ok, %{"auth" => "Bearer s3cret"}} = Client.post(base, "/control/prune", %{})
      assert Control.available?()

      # the same server, but we pinned some other certificate: the handshake must fail
      Application.put_env(:pkghive_dashboard, :hive, core_url: base, core_cert: other_der, core_token: "s3cret")
      assert Client.get(base, "/status") == :error
      assert {:error, _} = Client.post(base, "/control/prune", %{})
    end

    test "other nodes are read without verification and never receive the token", %{dir: dir} do
      {cert, key, der} = make_cert(dir, "peer")
      port = serve(cert, key)
      peer = "https://127.0.0.1:#{port}"
      Application.put_env(:pkghive_dashboard, :hive, core_url: "https://core:5000", core_cert: der, core_token: "s3cret")
      assert {:ok, %{"ok" => true}} = Client.get(peer, "/status")
      assert {:error, msg} = Client.post(peer, "/control/prune", %{})
      assert msg =~ "core node"
    end

    test "no token over plain http or an unpinned https core" do
      Application.put_env(:pkghive_dashboard, :hive, core_url: "http://core:5000", core_token: "t")
      refute Control.available?()
      assert {:error, msg} = Client.post("http://core:5000", "/control/prune", %{})
      assert msg =~ "TLS"
      Application.put_env(:pkghive_dashboard, :hive, core_url: "https://core:5000", core_token: "t")
      refute Control.available?()
    end
  end
end
