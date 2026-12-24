defmodule Backend.Repo.Migrations.CreateBoardElements do
  use Ecto.Migration

  def change do
    create table(:board_elements, primary_key: false) do
      add(:element_id, :binary_id, primary_key: true)
      add(:type, :string, null: false)
      add(:color, :string, null: false)
      add(:size, :integer, null: false)
      add(:data, :map, null: false)

      add(
        :convo_id,
        references(:conversations,
          column: :conversation_id,
          type: :binary_id,
          on_delete: :delete_all
        ),
        null: false
      )

      add(
        :user_id,
        references(:users,
          column: :user_id,
          type: :binary_id
        ),
        null: false
      )

      # microseconds, so quick strokes keep their drawing order
      timestamps(type: :utc_datetime_usec)
    end

    create(index(:board_elements, [:convo_id, :inserted_at]))
  end
end
