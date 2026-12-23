defmodule Backend.ChatManager do
  alias Backend.Repo
  alias Backend.Chats.Conversation
  alias Backend.Chats.Message
  alias Backend.Accounts
  import Ecto.Query

  def send_message(attrs, token) do
    # This will only send function this wont check if
    # a particular user belongs to the chat or not
    {:ok, user_id} = Accounts.get_jwt_identity(token)

    %Message{
      message: attrs["message"],
      convo_id: attrs["convo_id"],
      sender_id: user_id,
      time: DateTime.utc_now() |> DateTime.truncate(:second)
    }
    |> Repo.insert()
  end

  def check_init(attrs, token) do
    {:ok, user_id} = Accounts.get_jwt_identity(token)

    case Repo.get(Conversation, attrs["convo_id"]) do
      nil ->
        {:error, "No Chat found"}

      chat ->
        chat = Repo.preload(chat, :members)

        exists =
          Enum.any?(chat.members, fn member ->
            member.user_id == user_id
          end)

        if exists do
          {:ok, chat}
        else
          {:error, "No such user in this convo"}
        end
    end

    # if chat === nil do
    #   {:error, "Chat not found"}
    # end
  end

  def read_message(attrs) do
    ## this as well doesnt check if the user
    # belongs in a particular convo or not
    convo_id = attrs["convo_id"]

    messages =
      Repo.all(
        from(m in Message,
          where: m.convo_id == ^convo_id,
          order_by: [desc: m.inserted_at]
        )
      )

    {:ok, messages}
  end
end
