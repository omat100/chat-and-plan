defmodule Backend.Chats.Conversation do
  use Ecto.Schema

  @primary_key {:conversation_id, :binary_id, autogenerate: true}

  schema "conversations" do
    field(:group_name, :string)
    # field(:created_at, :utc_datetime)

    belongs_to(:member, Backend.Accounts.User,
      foreign_key: :member_id,
      references: :user_id,
      type: :binary_id
    )

    timestamps()
  end
end
