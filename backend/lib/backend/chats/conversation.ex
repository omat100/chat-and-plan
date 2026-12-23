defmodule Backend.Chats.Conversation do
  use Ecto.Schema

  @primary_key {:conversation_id, :binary_id, autogenerate: true}

  schema "conversations" do
    field(:group_name, :string)
    # field(:created_at, :utc_datetime)

    many_to_many(:members, Backend.Accounts.User,
      join_through: "conversation_members",
      join_keys: [conversation_id: :conversation_id, user_id: :user_id]
    )

    timestamps()
  end
end
