defmodule PkgHiveDashboardWeb.OriginTest do
  use ExUnit.Case, async: false
  alias PkgHiveDashboardWeb.Origin

  setup do
    old = {System.get_env("PHX_HOST"), System.get_env("PHX_ORIGINS")}
    System.put_env("PHX_HOST", "pkghive.example")
    System.put_env("PHX_ORIGINS", "alt.example, other.example")
    on_exit(fn ->
      {h, o} = old
      if h, do: System.put_env("PHX_HOST", h), else: System.delete_env("PHX_HOST")
      if o, do: System.put_env("PHX_ORIGINS", o), else: System.delete_env("PHX_ORIGINS")
    end)
  end

  test "accepts the public name, extra names, localhost and IPs" do
    for h <- ["pkghive.example", "alt.example", "other.example", "localhost", "10.0.0.5", "::1"] do
      assert Origin.allowed?(%URI{host: h}), h
    end
  end

  test "rejects other sites" do
    refute Origin.allowed?(%URI{host: "evil.example"})
    refute Origin.allowed?(%URI{host: nil})
  end
end
