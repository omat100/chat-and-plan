defmodule Backend.Repo.Migrations.CreateMessages do
  use Ecto.Migration

  def change do
    create table(:messages, primary_key: false) do
      add(:message_id, :binary_id, primary_key: true)
      add(:message, :text)
      add(:time, :utc_datetime)

      add(
        :convo_id,
        references(:conversations,
          column: :conversation_id,
          type: :binary_id
        )
      )

      add(
        :sender_id,
        references(:users,
          column: :user_id,
          type: :binary_id
        )
      )

      timestamps()
    end
  end
end
