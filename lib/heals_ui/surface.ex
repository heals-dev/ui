defmodule HealsUI.Surface do
  @moduledoc """
  What an app's owner lets users change: the elements, each by a stable id
  the app puts on it (`data-ui-id` in HTML), and the operations allowed on
  each. Nothing else on the page can be touched, whatever an agent asks for:
  a patch names an element here or it is refused (`HealsUI.Patch`).

      HealsUI.Surface.new!(%{
        "orders.title" => %{label: "Orders heading", ops: [:set_text]},
        "orders.failed" => %{label: "Failed orders panel", ops: [:hide, :show, :move]}
      })

  Ids are stable across releases on purpose: a saved change names ids, not
  CSS selectors, so when a release removes an element its changes stop
  applying and say so, instead of landing somewhere else.
  """

  @ops [:set_text, :hide, :show, :move]
  @id ~r/\A[a-z0-9][a-z0-9_.-]{0,63}\z/
  @label_bytes 120

  @type op :: :set_text | :hide | :show | :move
  @type element :: %{label: String.t(), ops: [op()]}
  @type t :: %__MODULE__{elements: %{String.t() => element()}}
  defstruct elements: %{}

  @doc "The operations a surface can allow."
  @spec ops() :: [op()]
  def ops, do: @ops

  @doc "Whether `id` has the shape of an element id."
  @spec id?(term()) :: boolean()
  def id?(id), do: is_binary(id) and Regex.match?(@id, id)

  @doc "A surface from the owner's map; raises on anything it can't take."
  @spec new!(map()) :: t()
  def new!(elements) when is_map(elements) do
    %__MODULE__{elements: Map.new(elements, fn {id, e} -> element!(id, e) end)}
  end

  defp element!(id, %{ops: ops} = e) when is_list(ops) and ops != [] do
    unless id?(id),
      do: raise(ArgumentError, "element id #{inspect(id)}: a-z, 0-9, _ . -, at most 64")

    unless Enum.all?(ops, &(&1 in @ops)),
      do: raise(ArgumentError, "#{id}: ops are #{inspect(@ops)}")

    label = Map.get(e, :label, id)

    unless is_binary(label) and byte_size(label) <= @label_bytes and String.valid?(label),
      do: raise(ArgumentError, "#{id}: label is text of at most #{@label_bytes} bytes")

    {id, %{label: label, ops: Enum.uniq(ops)}}
  end

  defp element!(id, _), do: raise(ArgumentError, "#{inspect(id)}: needs ops: [...]")

  @doc "Whether the surface allows `op` on element `id`."
  @spec allows?(t(), String.t(), op()) :: boolean()
  def allows?(%__MODULE__{elements: els}, id, op) do
    case Map.fetch(els, id) do
      {:ok, %{ops: ops}} -> op in ops
      :error -> false
    end
  end

  @doc "Whether element `id` is on the surface."
  @spec member?(t(), String.t()) :: boolean()
  def member?(%__MODULE__{elements: els}, id), do: Map.has_key?(els, id)

  @doc "The surface as an agent is told it: one line per element, sorted."
  @spec describe(t()) :: String.t()
  def describe(%__MODULE__{elements: els}) do
    els
    |> Enum.sort()
    |> Enum.map_join("\n", fn {id, %{label: l, ops: ops}} ->
      "- #{id} (#{l}): #{Enum.map_join(ops, ", ", &Atom.to_string/1)}"
    end)
  end
end
