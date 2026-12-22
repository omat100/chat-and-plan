defmodule Backend.Chats.Message do
  use Ecto.Schema

  @primary_key {:message_id, :binary_id, autogenerate: true}

  schema "messages" do
    field(:message, :string)
    field(:time, :utc_datetime)

    belongs_to(:conversation, Backend.Chats.Conversation,
      foreign_key: :conversation,
      references: :conversation_id,
      type: :binary_id
    )

    belongs_to(:sender_id, Backend.Accounts.User,
      foreign_key: :sender_id,
      references: :user_id,
      type: :binary_id
    )

    timestamps()
  end
end
