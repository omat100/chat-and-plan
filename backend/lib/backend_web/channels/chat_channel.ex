defmodule BackendWeb.ChatChannel do
  use Phoenix.Channel

  alias Backend.ChatManager

  @impl true
  def join("chat:" <> conversation_id, _params, socket) do
    case ChatManager.check_membership(conversation_id, socket.assigns.user_id) do
      {:error, reason} ->
        {:error, %{reason: reason}}

      {:ok, _user_id} ->
        {:ok, messages} = ChatManager.read_message(conversation_id)
        messages = Enum.map(messages, &serialize_message/1)
        {:ok, %{messages: messages}, assign(socket, :conversation_id, conversation_id)}
    end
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
        broadcast!(socket, "message_received", serialize_message(saved_message))
        {:reply, {:ok, %{message_id: saved_message.message_id}}, socket}
    end
  end

  def handle_in("typing", %{"is_typing" => is_typing}, socket) do
    broadcast_from!(socket, "user_typing", %{
      user_id: socket.assigns.user_id,
      username: socket.assigns.username,
      is_typing: is_typing
    })

    {:noreply, socket}
  end

  def handle_in("new_message", _payload, socket) do
    {:reply, {:error, %{reason: "Invalid message"}}, socket}
  end

  defp serialize_message(message) do
    %{
      message_id: message.message_id,
      message: message.message,
      convo_id: message.convo_id,
      sender_id: message.sender_id,
      time: format_datetime(message.time),
      inserted_at: format_datetime(message.inserted_at)
    }
  end

  defp format_datetime(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  defp format_datetime(%NaiveDateTime{} = dt), do: NaiveDateTime.to_iso8601(dt)
  defp format_datetime(nil), do: nil
end
