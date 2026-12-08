defmodule PkgHiveDashboard.AccessTest do
  use PkgHiveDashboardWeb.ConnCase
  import Phoenix.LiveViewTest
  alias PkgHiveDashboard.{Hive, Identity}
  alias PkgHiveDashboard.Hive.{Client, Control, Demo}

  setup do
    dir = Path.join(System.tmp_dir!(), "pkghive-acc-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    old = Application.get_env(:pkghive_dashboard, :identity_path)
    Application.put_env(:pkghive_dashboard, :identity_path, Path.join(dir, "key"))

    on_exit(fn ->
      Application.put_env(:pkghive_dashboard, :identity_path, old)
      Application.delete_env(:pkghive_dashboard, :hive)
      Application.delete_env(:pkghive_dashboard, :signing_for)
      Application.delete_env(:pkghive_dashboard, :control_fun)
      Hive.put_snapshot(Demo.snapshot())
      File.rm_rf(dir)
    end)

    :ok
  end

  # A plain-http node that hands back the request it received (headers and body), as JSON.
  defp echo_server do
    {:ok, lsock} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(lsock)

    spawn_link(fn ->
      {:ok, sock} = :gen_tcp.accept(lsock, 5000)
      req = read_request(sock, "")
      [head, body] = String.split(req, "\r\n\r\n", parts: 2)
      reply = Jason.encode!(%{"head" => head, "body" => body, "ok" => true})
      :gen_tcp.send(sock, "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: #{byte_size(reply)}\r\nconnection: close\r\n\r\n#{reply}")
      :gen_tcp.close(sock)
    end)

    "http://127.0.0.1:#{port}"
  end

  defp read_request(sock, acc) do
    case String.split(acc, "\r\n\r\n", parts: 2) do
      [head, body] ->
        len = (Regex.run(~r/content-length: (\d+)/i, head) || [nil, "0"]) |> Enum.at(1) |> String.to_integer()
        if byte_size(body) >= len, do: acc, else: more(sock, acc)

      _ ->
        more(sock, acc)
    end
  end

  defp more(sock, acc) do
    {:ok, data} = :gen_tcp.recv(sock, 0, 5000)
    read_request(sock, acc <> data)
  end

  defp header(head, name), do: Regex.run(~r/#{name}: ([^\r\n]*)/i, head) |> Enum.at(1)

  describe "signed requests" do
    test "an approved core gets a signature it can verify, and no token" do
      base = echo_server()
      Application.put_env(:pkghive_dashboard, :hive, core_url: base, allow_plain_control: true, core_token: "s3cret")
      Application.put_env(:pkghive_dashboard, :signing_for, [base])

      assert {:ok, %{"head" => head, "body" => body}} = Client.post(base, "/control/prune", %{"a" => 1})
      refute head =~ ~r/authorization/i

      key = header(head, "x-pkghive-key")
      assert key == Identity.public_hex()
      ts = header(head, "x-pkghive-time") |> String.to_integer()
      assert abs(ts - System.os_time(:second)) < 5

      msg = Identity.signing_message("POST", "/control/prune", ts, header(head, "x-pkghive-nonce"), body)
      sig = header(head, "x-pkghive-signature") |> Base.decode16!(case: :lower)
      assert :crypto.verify(:eddsa, :none, msg, sig, [Base.decode16!(key, case: :lower), :ed25519])
    end

    test "before approval the local token is used, and with neither there is a clear message" do
      base = echo_server()
      Application.put_env(:pkghive_dashboard, :hive, core_url: base, allow_plain_control: true, core_token: "s3cret")
      assert {:ok, %{"head" => head}} = Client.post(base, "/control/prune", %{})
      assert head =~ "Bearer s3cret"
      refute head =~ ~r/x-pkghive-key/i

      Application.put_env(:pkghive_dashboard, :hive, core_url: base, allow_plain_control: true)
      assert {:error, msg} = Client.post(base, "/control/prune", %{})
      assert msg =~ "does not have access"
      refute Control.available?()
      Application.put_env(:pkghive_dashboard, :signing_for, [base])
      assert Control.available?()
    end

    test "the token never goes to a core it does not belong to" do
      base = echo_server()
      Application.put_env(:pkghive_dashboard, :hive,
        core_url: base, allow_plain_control: true, core_token: "s3cret", token_url: "https://other:5000")

      assert {:error, msg} = Client.post(base, "/control/prune", %{})
      assert msg =~ "does not have access"
    end
  end

  describe "pages" do
    test "the core menu is on every page", %{conn: conn} do
      for path <- ["/", "/network", "/packages", "/settings"] do
        {:ok, _lv, html} = live(conn, path)
        assert html =~ "coremenu"
        assert html =~ "Add by address"
      end
    end

    test "a bad address is refused with a message", %{conn: conn} do
      {:ok, lv, _} = live(conn, "/")
      assert lv |> form("form.cm-add", %{"url" => "http://insecure:5000"}) |> render_submit() =~ "https"
    end

    test "the access page lists requests and sends decisions", %{conn: conn} do
      pid = self()
      key = String.duplicate("ab", 32)

      Application.put_env(:pkghive_dashboard, :control_fun, fn "access", body ->
        send(pid, {:access, body})
        {:ok, %{"ok" => true, "keys" => [],
                "pending" => [%{"key" => key, "name" => "laptop", "fingerprint" => "SHA256:abc", "addr" => "10.0.0.9"}]}}
      end)

      {:ok, lv, html} = live(conn, "/access")
      assert html =~ "laptop" and html =~ "SHA256:abc"
      assert lv |> element("button", "Approve") |> render_click() =~ "Approved"
      assert_received {:access, %{"op" => "approve", "key" => ^key}}
      assert lv |> element("button", "Deny") |> render_click() =~ "Denied"
      assert_received {:access, %{"op" => "deny", "key" => ^key}}
    end

    test "without access the page says so", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/access")
      assert html =~ "does not have access"
    end
  end
end
