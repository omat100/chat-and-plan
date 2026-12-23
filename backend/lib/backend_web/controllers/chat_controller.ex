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
        json(conn, %{messages: messages})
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
        json(conn, %{search: searches})
    end
  end
end
