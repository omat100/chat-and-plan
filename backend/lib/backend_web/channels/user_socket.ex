defmodule BackendWeb.UserSocket do
  use Phoenix.Socket

  alias Backend.Accounts

  channel("chat:*", BackendWeb.ChatChannel)

  @impl true
  def connect(%{"token" => token}, socket, _connect_info) do
    case Accounts.get_jwt_identity(token) do
      {:ok, user_id} -> {:ok, assign(socket, :user_id, user_id)}
      {:error, _reason} -> :error
    end
  end

  def connect(_params, _socket, _connect_info), do: :error

  @impl true
  def id(_socket), do: nil
end
