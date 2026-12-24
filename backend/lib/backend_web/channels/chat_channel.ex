defmodule BackendWeb.ChatChannel do
  use Phoenix.Channel

  alias Backend.ChatManager
  alias Backend.Accounts

  @impl true
  def join("chat:" <> conversation_id, _params, socket) do
    # socket.assigns[:conversation_id] = "abc123"
    case ChatManager.check_membership(conversation_id, socket.assigns.user_id) do
      {:error, reason} ->
        {:error, reason}

      {:ok, _user_id} ->
        message = ChatManager.read_message(conversation_id)
        {:ok, %{messages: messages}, assign(socket, :conversation_id, conversation_id)}
    end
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
    case ChatManager.send_message(
           message,
           socket.assigns.conversation_id,
           socket.assigns.user_id
         ) do
      {:error, _changeset} ->
        {:reply, {:error, %{reason: "Could not save message"}}, socket}

      {:ok, saved_message} ->
        broadcast!(socket, "message_received", %{
          message: saved_message.message,
          conversation_id: socket.assigns.conversation_id
        })

        {:noreply, socket}
    end
  end

  def handle_in("new_message", _payload, socket) do
    {:reply, {:error, %{reason: "Invalid message"}}, socket}
  end
end
