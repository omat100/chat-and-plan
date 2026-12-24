defmodule BackendWeb.BoardChannelTest do
  use BackendWeb.ChannelCase

  alias Backend.Accounts.User
  alias Backend.BoardManager
  alias Backend.Chats.Conversation
  alias Backend.Repo
  alias BackendWeb.UserSocket

  setup do
    asha = insert_user("asha")
    ravi = insert_user("ravi")
    convo = Repo.insert!(%Conversation{group_name: "Team", members: [asha, ravi]})

    %{asha: asha, ravi: ravi, convo_id: convo.conversation_id}
  end

  defp insert_user(name) do
    Repo.insert!(%User{username: name, email: "#{name}@example.com", password_hash: "x"})
  end

  defp join_board(user, convo_id) do
    UserSocket
    |> socket(nil, %{user_id: user.user_id, username: user.username})
    |> subscribe_and_join("board:#{convo_id}")
  end

  defp element(overrides \\ %{}) do
    Map.merge(
      %{
        "id" => Ecto.UUID.generate(),
        "type" => "pen",
        "color" => "#1c2233",
        "size" => 3,
        "data" => %{"points" => [[1, 2], [3, 4]]}
      },
      overrides
    )
  end

  defp add!(socket, element) do
    ref = push(socket, "add_element", %{"element" => element})
    assert_reply(ref, :ok)
    element["id"]
  end

  defp saved_ids(convo_id), do: Enum.map(BoardManager.list_elements(convo_id), & &1.element_id)

  test "only members can join", %{convo_id: convo_id} do
    outsider = insert_user("outsider")
    assert {:error, %{reason: "No such user in this convo"}} = join_board(outsider, convo_id)
    assert {:error, %{reason: "No Chat found"}} = join_board(outsider, Ecto.UUID.generate())
  end

  test "saves every type and returns them in drawing order", ctx do
    {:ok, %{elements: []}, socket} = join_board(ctx.asha, ctx.convo_id)
    shape = %{"x1" => 1, "y1" => 2, "x2" => 3, "y2" => 4}

    ids =
      for {type, data} <- [
            {"pen", %{"points" => [[1, 2]]}},
            {"line", shape},
            {"arrow", shape},
            {"rect", shape},
            {"text", %{"x" => 1, "y" => 2, "text" => "hello"}}
          ] do
        element = element(%{"type" => type, "data" => data})
        id = add!(socket, element)
        user_id = ctx.asha.user_id

        assert_broadcast("element_added", %{
          element: %{id: ^id, type: ^type, data: ^data, user_id: ^user_id}
        })

        id
      end

    {:ok, %{elements: elements}, _socket} = join_board(ctx.ravi, ctx.convo_id)
    assert Enum.map(elements, & &1.id) == ids
  end

  test "takes the owner from the socket and drops unknown data", ctx do
    {:ok, _, socket} = join_board(ctx.asha, ctx.convo_id)

    add!(
      socket,
      element(%{
        "user_id" => ctx.ravi.user_id,
        "data" => %{"points" => [[1, 2]], "extra" => "x"}
      })
    )

    assert [saved] = BoardManager.list_elements(ctx.convo_id)
    assert saved.user_id == ctx.asha.user_id
    assert saved.data == %{"points" => [[1, 2]]}
  end

  test "rejects invalid drawings and keeps running", ctx do
    {:ok, _, socket} = join_board(ctx.asha, ctx.convo_id)
    text = fn text -> %{"type" => "text", "data" => %{"x" => 1, "y" => 1, "text" => text}} end

    for overrides <- [
          %{"id" => "nope"},
          %{"id" => nil},
          %{"type" => "circle"},
          %{"color" => "red"},
          %{"size" => 0},
          %{"size" => 65},
          %{"data" => "nope"},
          %{"data" => %{"points" => []}},
          %{"data" => %{"points" => [[1, "2"]]}},
          %{"data" => %{"points" => List.duplicate([1, 1], 2001)}},
          %{"type" => "line"},
          text.(" "),
          text.(String.duplicate("a", 501)),
          text.("a" <> <<0>>)
        ] do
      ref = push(socket, "add_element", %{"element" => element(overrides)})
      assert_reply(ref, :error, %{reason: "Invalid drawing"})
    end

    for {event, payload} <- [
          {"add_element", %{}},
          {"add_element", %{"element" => "x"}},
          {"delete_element", %{}},
          {"unknown", %{}}
        ] do
      ref = push(socket, event, payload)
      assert_reply(ref, :error, %{reason: "Invalid request"})
    end

    assert saved_ids(ctx.convo_id) == []
    add!(socket, element())
  end

  test "an existing id can't be overwritten", ctx do
    {:ok, _, socket} = join_board(ctx.asha, ctx.convo_id)
    id = add!(socket, element())

    ref = push(socket, "add_element", %{"element" => element(%{"id" => id, "size" => 9})})
    assert_reply(ref, :error, %{reason: "Invalid drawing"})
    assert [%{size: 3}] = BoardManager.list_elements(ctx.convo_id)
  end

  test "any member can delete an element", ctx do
    {:ok, _, asha} = join_board(ctx.asha, ctx.convo_id)
    {:ok, _, ravi} = join_board(ctx.ravi, ctx.convo_id)
    id = add!(asha, element())

    ref = push(ravi, "delete_element", %{"id" => id})
    assert_reply(ref, :ok)
    assert_broadcast("element_deleted", %{id: ^id})
    assert saved_ids(ctx.convo_id) == []

    ref = push(ravi, "delete_element", %{"id" => "nope"})
    assert_reply(ref, :error, %{reason: "Invalid element id"})
  end

  test "any member can move an element without changing its owner or order", ctx do
    {:ok, _, asha} = join_board(ctx.asha, ctx.convo_id)
    {:ok, _, ravi} = join_board(ctx.ravi, ctx.convo_id)
    id = add!(asha, element())
    other_id = add!(asha, element())
    moved = %{"points" => [[11, 12], [13, 14]]}

    ref = push(ravi, "update_element", %{"id" => id, "data" => moved})
    assert_reply(ref, :ok)

    asha_id = ctx.asha.user_id
    ravi_id = ctx.ravi.user_id

    assert_broadcast("element_updated", %{
      user_id: ^ravi_id,
      element: %{id: ^id, data: ^moved, user_id: ^asha_id}
    })

    assert [%{element_id: ^id, data: ^moved, user_id: ^asha_id}, %{element_id: ^other_id}] =
             BoardManager.list_elements(ctx.convo_id)
  end

  test "rejects invalid moves", ctx do
    other = Repo.insert!(%Conversation{group_name: "Other", members: [ctx.asha]})
    {:ok, _, other_socket} = join_board(ctx.asha, other.conversation_id)
    {:ok, _, socket} = join_board(ctx.asha, ctx.convo_id)
    other_id = add!(other_socket, element())
    id = add!(socket, element())
    data = %{"points" => [[9, 9]]}

    for bad <- [nil, "x", %{}, %{"points" => []}, %{"x1" => 1, "y1" => 1, "x2" => 2, "y2" => 2}] do
      ref = push(socket, "update_element", %{"id" => id, "data" => bad})
      assert_reply(ref, :error, %{reason: "Invalid drawing"})
    end

    for missing <- [other_id, Ecto.UUID.generate(), "nope", nil] do
      ref = push(socket, "update_element", %{"id" => missing, "data" => data})
      assert_reply(ref, :error, %{reason: "Drawing not found"})
    end

    original = element()["data"]
    assert [%{data: ^original}] = BoardManager.list_elements(ctx.convo_id)
    assert [%{data: ^original}] = BoardManager.list_elements(other.conversation_id)
  end

  test "delete and clear never touch another conversation", ctx do
    other = Repo.insert!(%Conversation{group_name: "Other", members: [ctx.asha]})
    {:ok, _, other_socket} = join_board(ctx.asha, other.conversation_id)
    {:ok, _, socket} = join_board(ctx.ravi, ctx.convo_id)
    other_id = add!(other_socket, element())
    add!(socket, element())

    ref = push(socket, "delete_element", %{"id" => other_id})
    assert_reply(ref, :ok)
    ref = push(socket, "clear_board", %{})
    assert_reply(ref, :ok)
    assert_broadcast("board_cleared", %{})

    assert saved_ids(ctx.convo_id) == []
    assert saved_ids(other.conversation_id) == [other_id]
  end

  test "previews are broadcast but not saved", ctx do
    {:ok, _, socket} = join_board(ctx.asha, ctx.convo_id)
    user_id = ctx.asha.user_id
    element = element()
    id = element["id"]

    push(socket, "preview_element", %{"element" => element})
    assert_broadcast("element_preview", %{user_id: ^user_id, element: %{id: ^id}})

    push(socket, "preview_element", %{"element" => nil})
    assert_broadcast("element_preview", %{user_id: ^user_id, element: nil})

    push(socket, "preview_element", %{"element" => element(%{"type" => "circle"})})
    # A replied push proves the invalid preview was already handled
    add!(socket, element())
    refute_received %Phoenix.Socket.Broadcast{event: "element_preview"}
    assert length(saved_ids(ctx.convo_id)) == 1
  end
end
