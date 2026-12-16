defmodule HealsUI.SurfacePatchTest do
  use ExUnit.Case, async: true

  alias HealsUI.{Patch, Surface}

  @surface Surface.new!(%{
             "orders.title" => %{label: "Orders heading", ops: [:set_text]},
             "orders.failed" => %{label: "Failed orders", ops: [:hide, :show, :move]},
             "orders.all" => %{ops: [:move]}
           })

  test "a surface takes ids, ops and labels, and nothing else" do
    assert Surface.allows?(@surface, "orders.title", :set_text)
    refute Surface.allows?(@surface, "orders.title", :hide)
    refute Surface.allows?(@surface, "nope", :hide)
    assert Surface.describe(@surface) =~ "- orders.all (orders.all): move"

    for bad <- [
          %{"Bad Id" => %{ops: [:hide]}},
          %{"x" => %{ops: [:eval]}},
          %{"x" => %{ops: []}},
          %{"x" => %{label: String.duplicate("a", 200), ops: [:hide]}},
          %{"x" => %{}}
        ] do
      assert_raise ArgumentError, fn -> Surface.new!(bad) end
    end
  end

  test "patches the surface allows" do
    assert {:ok, %Patch{op: :set_text, text: "Failed today"}} =
             Patch.cast(
               %{"op" => "set_text", "target" => "orders.title", "text" => "Failed today"},
               @surface
             )

    assert {:ok, %Patch{op: :hide}} =
             Patch.cast(%{"op" => "hide", "target" => "orders.failed"}, @surface)

    assert {:ok, %Patch{op: :move, before: "orders.all"} = p} =
             Patch.cast(
               %{"op" => "move", "target" => "orders.failed", "before" => "orders.all"},
               @surface
             )

    assert Patch.to_wire(p) == %{
             "op" => "move",
             "target" => "orders.failed",
             "before" => "orders.all"
           }
  end

  test "anything else is refused, with why" do
    cases = [
      {%{"op" => "set_html", "target" => "orders.title"}, {:unknown_op, "set_html"}},
      {%{"op" => "hide", "target" => "orders.title"}, {:not_allowed, "orders.title", :hide}},
      {%{"op" => "hide", "target" => "body"}, {:unknown_target, "body"}},
      {%{"op" => "hide", "target" => "a[onclick]"}, :bad_target},
      {%{"op" => "set_text", "target" => "orders.title"}, :bad_text},
      {%{"op" => "set_text", "target" => "orders.title", "text" => "a\u0000b"}, :bad_text},
      {%{"op" => "set_text", "target" => "orders.title", "text" => String.duplicate("x", 501)},
       :bad_text},
      {%{"op" => "set_text", "target" => "orders.title", "text" => <<0xFF>>}, :bad_text},
      {%{"op" => "move", "target" => "orders.failed"}, :bad_before},
      {%{"op" => "move", "target" => "orders.failed", "before" => "orders.failed"}, :bad_before},
      {%{"op" => "move", "target" => "orders.failed", "before" => "orders.title"}, :bad_before},
      {%{"op" => 1, "target" => "x"}, :not_a_patch},
      {"hide everything", :not_a_patch}
    ]

    for {raw, why} <- cases, do: assert({:error, ^why} = Patch.cast(raw, @surface))
  end
end
