defmodule HealsUI.Patch do
  @moduledoc """
  One change to an interface, the only kind there is: the patch vocabulary
  is the security boundary. An agent's output is untrusted (it read the
  page, and the page holds other people's data), so every patch is checked
  here against the owner's `HealsUI.Surface` before it is stored or sent,
  and the browser SDK checks it again before applying it.

    * `set_text`: `target`, `text`: replaces the element's text. Text only,
      put in as text (`textContent`), never markup: at most 500 bytes of
      valid UTF-8 without control characters.
    * `hide` / `show`: `target`.
    * `move`: `target`, `before`: puts the element before another one with
      the same parent. Both must allow `move`.

  There is no op that adds markup, scripts, styles, URLs or event handlers,
  and none that reads or changes data.
  """

  alias HealsUI.Surface

  @text_bytes 500

  @type t :: %__MODULE__{
          op: Surface.op(),
          target: String.t(),
          text: String.t() | nil,
          before: String.t() | nil
        }
  @enforce_keys [:op, :target]
  defstruct [:op, :target, :text, :before]

  @doc "A patch from an agent's JSON object, checked against `surface`."
  @spec cast(term(), Surface.t()) :: {:ok, t()} | {:error, term()}
  def cast(%{"op" => op, "target" => target} = m, %Surface{} = surface) do
    with {:ok, op} <- op(op),
         :ok <- target(target, op, surface) do
      fields(op, target, m, surface)
    end
  end

  def cast(_, _), do: {:error, :not_a_patch}

  defp op(op) when is_binary(op) do
    case Enum.find(Surface.ops(), &(Atom.to_string(&1) == op)) do
      nil -> {:error, {:unknown_op, String.slice(op, 0, 32)}}
      op -> {:ok, op}
    end
  end

  defp op(_), do: {:error, :not_a_patch}

  defp target(target, op, surface) do
    cond do
      not Surface.id?(target) -> {:error, :bad_target}
      not Surface.member?(surface, target) -> {:error, {:unknown_target, target}}
      not Surface.allows?(surface, target, op) -> {:error, {:not_allowed, target, op}}
      true -> :ok
    end
  end

  defp fields(:set_text, target, %{"text" => text}, _surface) do
    if text?(text),
      do: {:ok, %__MODULE__{op: :set_text, target: target, text: text}},
      else: {:error, :bad_text}
  end

  defp fields(:set_text, _, _, _), do: {:error, :bad_text}

  defp fields(:move, target, %{"before" => before}, surface) do
    cond do
      before == target ->
        {:error, :bad_before}

      Surface.id?(before) and Surface.allows?(surface, before, :move) ->
        {:ok, %__MODULE__{op: :move, target: target, before: before}}

      true ->
        {:error, :bad_before}
    end
  end

  defp fields(:move, _, _, _), do: {:error, :bad_before}
  defp fields(op, target, _, _), do: {:ok, %__MODULE__{op: op, target: target}}

  defp text?(t),
    do:
      is_binary(t) and byte_size(t) <= @text_bytes and String.valid?(t) and
        not String.match?(t, ~r/[\x00-\x1F\x7F]/u)

  @doc "The patch as the browser SDK takes it."
  @spec to_wire(t()) :: map()
  def to_wire(%__MODULE__{} = p) do
    %{"op" => Atom.to_string(p.op), "target" => p.target}
    |> put("text", p.text)
    |> put("before", p.before)
  end

  defp put(m, _k, nil), do: m
  defp put(m, k, v), do: Map.put(m, k, v)
end
