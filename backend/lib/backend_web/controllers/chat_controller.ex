defmodule BackendWeb.ChatController do
  use BackendWeb, :controller

  alias Backend.ChatManager

  def chat_getter(conn, params) do
    convo_id = params["convo_id"]

    token =
      conn
      |> get_req_header("authorization")
      |> List.first()
      |> String.replace_prefix("Bearer ", "")

    case ChatManager.check_init(convo_id, token) do
      {:error, reason} ->
        json(conn, %{error: reason})

      {:ok, _} ->
        {:ok, messages} = ChatManager.read_message(convo_id)
        json(conn, %{messages: Enum.map(messages, &serialize_message/1)})
    end
  end

  def message_sender(conn, params) do
    convo_id = params["convo_id"]

    token =
      conn
      |> get_req_header("authorization")
      |> List.first()
      |> String.replace_prefix("Bearer ", "")

    case ChatManager.check_init(convo_id, token) do
      {:error, reason} ->
        json(conn, %{error: reason})

      {:ok, user_id} ->
        message = params["message"]
        {:ok, _} = ChatManager.send_message(message, convo_id, user_id)
        json(conn, %{ok: "Message sent successfully"})
    end
  end

  def create_chat(conn, params) do
    token =
      conn
      |> get_req_header("authorization")
      |> List.first()
      |> String.replace_prefix("Bearer ", "")

    case ChatManager.create_chat(params, token) do
      {:error, reason} -> json(conn, %{error: reason})
      {:ok, chat} -> json(conn, %{ok: chat.conversation_id})
    end
  end

  def add_member(conn, params) do
    token =
      conn
      |> get_req_header("authorization")
      |> List.first()
      |> String.replace_prefix("Bearer ", "")

    case ChatManager.add_user(params, token) do
      {:error, reason} -> json(conn, %{error: reason})
      {:ok, chat} -> json(conn, %{ok: "member added to #{chat.conversation_id}"})
    end
  end

  def get_members(conn, params) do
    token =
      conn
      |> get_req_header("authorization")
      |> List.first()
      |> String.replace_prefix("Bearer ", "")

    case ChatManager.check_init(params["convo_id"], token) do
      {:error, reason} ->
        json(conn, %{error: reason})

      {:ok, _user_id} ->
        case ChatManager.get_members(params) do
          {:ok, chat} ->
            json(conn, %{
              conversation_id: chat.conversation_id,
              group_name: chat.group_name,
              members:
                Enum.map(chat.members, fn user ->
                  %{
                    user_id: user.user_id,
                    username: user.username
                  }
                end)
            })
        end
    end
  end

  def search_user(conn, params) do
    case ChatManager.search_users(params["username"]) do
      [] ->
        json(conn, %{error: "No such user found"})

      users ->
        users =
          Enum.map(users, fn user ->
            %{user_id: user.user_id, username: user.username, email: user.email}
          end)

        json(conn, %{users: users})
    end
  end

  def search_by_text(conn, params) do
    token =
      conn
      |> get_req_header("authorization")
      |> List.first()
      |> String.replace_prefix("Bearer ", "")

    case ChatManager.check_init(params["convo_id"], token) do
      {:error, reason} ->
        json(conn, %{error: reason})

      {:ok, _user_id} ->
        searches = ChatManager.search_messages(params["convo_id"], params["text"])
        json(conn, %{search: Enum.map(searches, &serialize_message/1)})
    end
  end

  def get_chats(conn, _params) do
    # so this basically gets all the chat in which the user is involved
    token =
      conn
      |> get_req_header("authorization")
      |> List.first()
      |> String.replace_prefix("Bearer ", "")

    case ChatManager.get_chats_helper(token) do
      {:error, reason} ->
        json(conn, %{error: reason})

      {:ok, chats} ->
        json(conn, %{chats: Enum.map(chats, &serialize_chat/1)})
    end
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

  defp serialize_chat(chat) do
    %{
      conversation_id: chat.conversation_id,
      group_name: chat.group_name,
      members:
        Enum.map(chat.members, fn user ->
          %{
            user_id: user.user_id,
            username: user.username
          }
        end)
    }
  end
end
