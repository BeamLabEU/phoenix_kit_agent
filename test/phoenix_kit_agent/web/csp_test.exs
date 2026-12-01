defmodule PhoenixKitAgent.Web.CSPTest do
  @moduledoc """
  `PhoenixKitAgent.Web.CSP` feature-detects core's `PhoenixKitWeb.CSP` (absent
  from the older cores the pin allows) and answers `nil` / `""` there. These
  tests run only where core has it; on such a core the dock test also covers
  the hook scripts carrying the nonce.
  """
  use ExUnit.Case, async: true

  alias PhoenixKitAgent.Web.CSP

  if Code.ensure_loaded?(PhoenixKitWeb.CSP) do
    test "on_mount/4 restores the widget session's nonces; nonce/1 and attr/1 read them" do
      socket = %Phoenix.LiveView.Socket{}
      session = %{"phoenix_kit_csp_nonces" => %{"script" => "n-1", "style" => "s-1"}}

      try do
        assert {:cont, ^socket} = CSP.on_mount(:default, %{}, session, socket)
        assert CSP.nonce(:script) == "n-1"
        assert CSP.nonce(:style) == "s-1"
        assert CSP.attr(:script) == ~s( nonce="n-1")
        assert CSP.attr(:style) == ~s( nonce="s-1")
      after
        Process.delete({PhoenixKitWeb.CSP, :nonces})
      end
    end

    test "an empty nonce reads as none" do
      session = %{"phoenix_kit_csp_nonces" => %{"script" => ""}}

      try do
        assert {:cont, _} = CSP.on_mount(:default, %{}, session, %Phoenix.LiveView.Socket{})
        assert CSP.nonce(:script) == nil
        assert CSP.attr(:script) == ""
      after
        Process.delete({PhoenixKitWeb.CSP, :nonces})
      end
    end

    test "a session without nonces leaves none stored" do
      try do
        assert {:cont, _} = CSP.on_mount(:default, %{}, %{}, %Phoenix.LiveView.Socket{})
        assert CSP.nonce(:script) == nil
      after
        Process.delete({PhoenixKitWeb.CSP, :nonces})
      end
    end
  end

  test "nonce/1 and attr/1 take only :script and :style" do
    assert_raise FunctionClauseError, fn -> CSP.nonce(:image) end
    assert_raise FunctionClauseError, fn -> CSP.attr(:image) end
  end
end
