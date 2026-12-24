defmodule Backend.BoardManager do
  alias Backend.Repo
  alias Backend.Chats.BoardElement
  import Ecto.Query

  # Like ChatManager.send_message, nothing here checks membership.
  # BoardChannel does that once, when the user joins.

  def list_elements(convo_id) do
    Repo.all(
      from(e in BoardElement,
        where: e.convo_id == ^convo_id,
        order_by: [asc: e.inserted_at, asc: e.element_id]
      )
    )
  end

  def add_element(attrs, convo_id, user_id) do
    attrs
    |> build_changeset(convo_id, user_id)
    |> Repo.insert()
  end

  # Validates an unfinished drawing without saving it
  def preview_element(attrs, convo_id, user_id) do
    attrs
    |> build_changeset(convo_id, user_id)
    |> Ecto.Changeset.apply_action(:preview)
  end

  # Only the data (position) can change, so owner, type and order stay the same
  def update_element(element_id, data, convo_id) do
    with {:ok, id} <- Ecto.UUID.cast(element_id),
         %BoardElement{} = element <-
           Repo.get_by(BoardElement, element_id: id, convo_id: convo_id) do
      element
      |> BoardElement.changeset(%{"data" => data})
      # someone may delete it between the read and the update
      |> Repo.update(stale_error_field: :element_id)
    else
      _ -> {:error, "Drawing not found"}
    end
  end

  # Any member can erase any element, but only on their own board.
  # Deleting one that is already gone is fine: two people may erase it at once.
  def delete_element(element_id, convo_id) do
    case Ecto.UUID.cast(element_id) do
      {:ok, id} ->
        Repo.delete_all(
          from(e in BoardElement,
            where: e.element_id == ^id and e.convo_id == ^convo_id
          )
        )

        {:ok, id}

      :error ->
        {:error, "Invalid element id"}
    end
  end

  def clear_board(convo_id) do
    Repo.delete_all(from(e in BoardElement, where: e.convo_id == ^convo_id))
    :ok
  end

  defp build_changeset(attrs, convo_id, user_id) do
    BoardElement.changeset(
      %BoardElement{convo_id: convo_id, user_id: user_id},
      %{
        "element_id" => attrs["id"],
        "type" => attrs["type"],
        "color" => attrs["color"],
        "size" => attrs["size"],
        "data" => attrs["data"]
      }
    )
  end
end
