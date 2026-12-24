defmodule BackendWeb.ChatChannel do
  use Phoenix.Channel

  alias Backend.ChatManager

  @impl true
  def join("chat:" <> conversation_id, _params, socket) do
    # socket.assigns[:conversation_id] = "abc123"
    {:ok, assign(socket, :conversation_id, conversation_id)}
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
