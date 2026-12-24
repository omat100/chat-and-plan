defmodule BackendWeb.UserSocket do
  use Phoenix.Socket

  alias Backend.Accounts

  channel("chat:*", BackendWeb.ChatChannel)
  channel("board:*", BackendWeb.BoardChannel)

  @impl true
  def connect(%{"token" => token}, socket, _connect_info) do
    with {:ok, user_id} <- Accounts.get_jwt_identity(token),
         {:ok, username} <- Accounts.get_user(user_id) do
      socket =
        socket
        |> assign(:user_id, user_id)
        |> assign(:username, username)

      {:ok, socket}
    else
      {:error, _reason} -> :error
    end
  end

  def connect(_params, _socket, _connect_info), do: :error

  @impl true
  def id(_socket), do: nil
end
