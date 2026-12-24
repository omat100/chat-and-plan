defmodule Backend.Chats.BoardElement do
  use Ecto.Schema

  import Ecto.Changeset

  @types ~w(pen line arrow rect text)
  @max_points 2000
  @max_text 500
  @max_coordinate 10_000

  # The client generates the id, so it can show a drawing before it is saved.
  # Ecto.UUID (unlike :binary_id) rejects a malformed id when casting.
  @primary_key {:element_id, Ecto.UUID, autogenerate: false}

  schema "board_elements" do
    field(:type, :string)
    field(:color, :string)
    field(:size, :integer)
    field(:data, :map)

    belongs_to(:conversation, Backend.Chats.Conversation,
      foreign_key: :convo_id,
      references: :conversation_id,
      type: :binary_id
    )

    belongs_to(:user, Backend.Accounts.User,
      foreign_key: :user_id,
      references: :user_id,
      type: :binary_id
    )

    timestamps(type: :utc_datetime_usec)
  end

  # convo_id and user_id are set from the socket, never cast from the client
  def changeset(element, attrs) do
    element
    |> cast(attrs, [:element_id, :type, :color, :size, :data])
    |> validate_required([:element_id, :type, :color, :size, :data])
    |> validate_inclusion(:type, @types)
    |> validate_format(:color, ~r/\A#[0-9a-fA-F]{6}\z/)
    |> validate_number(:size, greater_than_or_equal_to: 1, less_than_or_equal_to: 64)
    |> clean_data()
    |> unique_constraint(:element_id, name: :board_elements_pkey)
  end

  # Keeps only the keys that belong to the type, so nothing extra gets stored
  defp clean_data(changeset) do
    case normalize(get_field(changeset, :type), get_field(changeset, :data)) do
      {:ok, data} -> put_change(changeset, :data, data)
      :error -> add_error(changeset, :data, "is invalid for this type")
    end
  end

  defp normalize("pen", %{"points" => [_ | _] = points}) do
    if length(points) <= @max_points and Enum.all?(points, &point?/1) do
      {:ok, %{"points" => points}}
    else
      :error
    end
  end

  defp normalize(type, %{"x1" => x1, "y1" => y1, "x2" => x2, "y2" => y2})
       when type in ["line", "arrow", "rect"] do
    if Enum.all?([x1, y1, x2, y2], &coordinate?/1) do
      {:ok, %{"x1" => x1, "y1" => y1, "x2" => x2, "y2" => y2}}
    else
      :error
    end
  end

  defp normalize("text", %{"x" => x, "y" => y, "text" => text}) when is_binary(text) do
    # Postgres jsonb can't store null bytes
    if coordinate?(x) and coordinate?(y) and String.trim(text) != "" and
         String.length(text) <= @max_text and not String.contains?(text, <<0>>) do
      {:ok, %{"x" => x, "y" => y, "text" => text}}
    else
      :error
    end
  end

  defp normalize(_type, _data), do: :error

  defp point?([x, y]), do: coordinate?(x) and coordinate?(y)
  defp point?(_point), do: false

  defp coordinate?(value), do: is_number(value) and abs(value) <= @max_coordinate
end
