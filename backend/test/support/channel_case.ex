defmodule BackendWeb.ChannelCase do
  @moduledoc """
  This module defines the test case to be used by channel tests.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      @endpoint BackendWeb.Endpoint

      import Phoenix.ChannelTest
      import BackendWeb.ChannelCase
    end
  end

  setup tags do
    Backend.DataCase.setup_sandbox(tags)
    :ok
  end
end
