defmodule Backend.ChatManager do
  alias Backend.Repo
  alias Backend.Chats.Conversation
  alias Backend.Chats.Message
  alias Backend.Accounts
  import Ecto.Query

  def send_message(message, convo_id, user_id) do
    # This will only send function this wont check if
    # a particular user belongs to the chat or not
    # {:ok, user_id} = Accounts.get_jwt_identity(token)

    %Message{
      message: message,
      convo_id: convo_id,
      sender_id: user_id,
      time: DateTime.utc_now() |> DateTime.truncate(:second)
    }
    |> Repo.insert()

    # {:ok, message}
  end

  def check_init(convo_id, token) do
    case Accounts.get_jwt_identity(token) do
      {:error, reason} ->
        {:error, reason}

      {:ok, user_id} ->
        chat_exists? =
          Repo.exists?(from(c in Conversation, where: c.conversation_id == ^convo_id))

        cond do
          not chat_exists? ->
            {:error, "No Chat found"}

          Repo.exists?(
            from(c in Conversation,
              join: m in assoc(c, :members),
              where: c.conversation_id == ^convo_id and m.user_id == ^user_id
            )
          ) ->
            {:ok, user_id}

          true ->
            {:error, "No such user in this convo"}
        end
    end

    # if chat === nil do
    #   {:error, "Chat not found"}
    # end
  end

  def check_membership(convo_id, user_id) do
    ## this is basically check_init without the token
    # this part is created for the socket
    chat_exists? =
      Repo.exists?(from(c in Conversation, where: c.conversation_id == ^convo_id))

    cond do
      not chat_exists? ->
        {:error, "No Chat found"}

      Repo.exists?(
        from(c in Conversation,
          join: m in assoc(c, :members),
          where: c.conversation_id == ^convo_id and m.user_id == ^user_id
        )
      ) ->
        {:ok, user_id}

      true ->
        {:error, "No such user in this convo"}
    end
  end

  def read_message(convo_id) do
    ## this as well doesnt check if the user
    # belongs in a particular convo or not
    # convo_id = attrs["convo_id"]

    messages =
      Repo.all(
        from(m in Message,
          where: m.convo_id == ^convo_id,
          order_by: [desc: m.inserted_at]
        )
      )

    {:ok, messages}
  end

  def create_chat(attrs, token) do
    case Accounts.get_jwt_identity(token) do
      {:error, reason} ->
        {:error, reason}

      {:ok, user_id} ->
        user = Repo.get(Backend.Accounts.User, user_id)

        %Conversation{
          group_name: attrs["group_name"]
        }
        |> Ecto.Changeset.change()
        |> Ecto.Changeset.put_assoc(:members, [user])
        |> Repo.insert()
    end
  end

  def add_user(attrs, token) do
    # check if the user exists in the convo
    case check_init(attrs["convo_id"], token) do
      {:error, reason} ->
        {:error, reason}

      {:ok, _user_id} ->
        to_add = attrs["username_to_add"]
        ### check if the user already exists
        chat = Repo.get(Conversation, attrs["convo_id"])
        chat = Repo.preload(chat, :members)

        exists =
          Enum.any?(chat.members, fn member ->
            member.username == to_add
          end)

        if exists do
          {:error, "The user already exists"}
        else
          case Repo.get_by(Backend.Accounts.User, username: to_add) do
            nil ->
              {:error, "No such user found"}

            user ->
              chat
              |> Ecto.Changeset.change()
              |> Ecto.Changeset.put_assoc(:members, chat.members ++ [user])
              |> Repo.update()
          end
        end
    end
  end

  def get_members(attrs) do
    # this just gets members
    # it doesnt check if either that user is a part of the
    # convo or not
    # will call check_init before this is called

    chat = Repo.get(Conversation, attrs["convo_id"])
    chat = Repo.preload(chat, :members)
    {:ok, chat}
  end

  def search_users(username) do
    Repo.all(
      from(u in Backend.Accounts.User,
        where: ilike(u.username, ^"%#{username}%")
      )
    )
  end

  def search_messages(convo_id, search_text) do
    Repo.all(
      from(m in Message,
        where: m.convo_id == ^convo_id,
        where: ilike(m.message, ^"%#{search_text}%"),
        order_by: [desc: m.inserted_at]
      )
    )
  end

  def get_chats_helper(token) do
    case Accounts.get_jwt_identity(token) do
      {:error, reason} ->
        {:error, reason}

      {:ok, user_id} ->
        chats =
          Repo.all(
            from(c in Conversation,
              join: u in assoc(c, :members),
              where: u.user_id == ^user_id,
              preload: [:members]
            )
          )

        {:ok, chats}
    end
  end
end
