defmodule BackendWeb.ChatChannel do
  use Phoenix.Channel

  alias Backend.ChatManager
  alias Backend.Accounts

  @impl true
  def join("chat:" <> conversation_id, _params, socket) do
    # socket.assigns[:conversation_id] = "abc123"
    {:ok, assign(socket, :conversation_id, conversation_id)}
  end

  @impl true
  def connect(%{"token" => token}, socket, _connect_info) do
    case Accounts.get_jwt_identity(token) do
      {:error, _reason} ->
        :error

      {:ok, user_id} ->
        {:ok, assign(socket, :user_id, user_id)}
    end
  end

  def connect(_params, _socket, _connect_info) do
    :error
  end

  @impl true
  def handle_in("new_message", %{"message" => message}, socket)
      when is_binary(message) do
    # ChatManager.send_message(message, )
    broadcast!(socket, "message_received", %{
      message: message,
      conversation_id: socket.assigns.conversation_id
    })

    {:noreply, socket}
  end

  def handle_in("new_message", _payload, socket) do
    {:reply, {:error, %{reason: "Invalid message"}}, socket}
  end
end
