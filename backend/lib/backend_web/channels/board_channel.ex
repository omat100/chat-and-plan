defmodule BackendWeb.BoardChannel do
  use Phoenix.Channel

  alias Backend.BoardManager
  alias Backend.ChatManager

  @impl true
  def join("board:" <> conversation_id, _params, socket) do
    case ChatManager.check_membership(conversation_id, socket.assigns.user_id) do
      {:error, reason} ->
        {:error, %{reason: reason}}

      {:ok, _user_id} ->
        elements =
          conversation_id
          |> BoardManager.list_elements()
          |> Enum.map(&serialize_element/1)

        {:ok, %{elements: elements}, assign(socket, :conversation_id, conversation_id)}
    end
  end

  # The sender already shows its own changes, so every broadcast skips it
  @impl true
  def handle_in("add_element", %{"element" => element}, socket) when is_map(element) do
    case BoardManager.add_element(
           element,
           socket.assigns.conversation_id,
           socket.assigns.user_id
         ) do
      {:ok, saved} ->
        broadcast_from!(socket, "element_added", %{element: serialize_element(saved)})
        {:reply, {:ok, %{}}, socket}

      {:error, _changeset} ->
        {:reply, {:error, %{reason: "Invalid drawing"}}, socket}
    end
  end

  def handle_in("update_element", %{"id" => id, "data" => data}, socket) do
    case BoardManager.update_element(id, data, socket.assigns.conversation_id) do
      {:ok, updated} ->
        # user_id is who moved it, element.user_id is who drew it
        broadcast_from!(socket, "element_updated", %{
          user_id: socket.assigns.user_id,
          element: serialize_element(updated)
        })

        {:reply, {:ok, %{}}, socket}

      {:error, reason} when is_binary(reason) ->
        {:reply, {:error, %{reason: reason}}, socket}

      {:error, _changeset} ->
        {:reply, {:error, %{reason: "Invalid drawing"}}, socket}
    end
  end

  def handle_in("delete_element", %{"id" => id}, socket) do
    case BoardManager.delete_element(id, socket.assigns.conversation_id) do
      {:ok, id} ->
        broadcast_from!(socket, "element_deleted", %{id: id})
        {:reply, {:ok, %{}}, socket}

      {:error, reason} ->
        {:reply, {:error, %{reason: reason}}, socket}
    end
  end

  def handle_in("clear_board", _payload, socket) do
    :ok = BoardManager.clear_board(socket.assigns.conversation_id)
    broadcast_from!(socket, "board_cleared", %{})
    {:reply, {:ok, %{}}, socket}
  end

  # nil means the drawing was cancelled
  def handle_in("preview_element", %{"element" => nil}, socket) do
    broadcast_preview(socket, nil)
    {:noreply, socket}
  end

  def handle_in("preview_element", %{"element" => element}, socket) when is_map(element) do
    case BoardManager.preview_element(
           element,
           socket.assigns.conversation_id,
           socket.assigns.user_id
         ) do
      {:ok, preview} -> broadcast_preview(socket, serialize_element(preview))
      {:error, _changeset} -> :ok
    end

    {:noreply, socket}
  end

  def handle_in(_event, _payload, socket) do
    {:reply, {:error, %{reason: "Invalid request"}}, socket}
  end

  defp broadcast_preview(socket, element) do
    broadcast_from!(socket, "element_preview", %{
      user_id: socket.assigns.user_id,
      element: element
    })
  end

  defp serialize_element(element) do
    %{
      id: element.element_id,
      type: element.type,
      color: element.color,
      size: element.size,
      data: element.data,
      user_id: element.user_id
    }
  end
end
