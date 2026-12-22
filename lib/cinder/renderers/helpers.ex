# SPDX-FileCopyrightText: 2026 Cinder contributors <https://github.com/sevenseacat/cinder/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule Cinder.Renderers.Helpers do
  @moduledoc false

  import Phoenix.Component, only: [assign_new: 3]

  alias Cinder.Selection

  # Resolve optional assigns outside HEEx so LiveView can track each dependency.
  def renderer_defaults(assigns) do
    assigns
    |> assign_new(:filter_columns, fn -> Map.get(assigns, :query_columns, assigns.columns) end)
    |> assign_new(:raw_filter_params, fn -> %{} end)
    |> assign_new(:controls_slot, fn -> [] end)
    |> assign_new(:item_class, fn -> nil end)
    |> assign_new(:total_count, fn -> nil end)
    |> assign_new(:selectable, fn -> false end)
    |> assign_new(:selected_ids, fn -> MapSet.new() end)
    |> assign_new(:id_field, fn -> :id end)
  end

  @doc """
  Builds the CSS classes for a selectable row/item.

  Merges the user-supplied `item_class` onto the theme's base class, adds the
  clickable cursor when a click handler is present or the row is toggleable,
  and appends `selected_class` when the row is currently selected.
  """
  def selection_classes(
        base,
        item_class,
        click,
        selectable,
        selected_ids,
        item,
        id_field,
        selected_class
      ) do
    selected? = Selection.item_selected?(selected_ids, item, id_field)

    clickable =
      click != nil or Selection.item_toggleable?(selectable, selected_ids, item, id_field)

    classes = [base, resolve_item_class(item_class, item)]
    classes = if clickable, do: classes ++ ["cursor-pointer"], else: classes

    if selected?, do: classes ++ [selected_class], else: classes
  end

  @doc """
  Builds the `phx-click` action for a selectable row/item.

  Returns the caller's click handler when one is given; otherwise pushes a
  `toggle_select` event when the row is toggleable.
  """
  def selection_click_action(click, _selectable, _selected_ids, item, _id_field, _myself)
      when click != nil do
    click.(item)
  end

  def selection_click_action(nil, selectable, selected_ids, item, id_field, myself) do
    if Selection.item_toggleable?(selectable, selected_ids, item, id_field) do
      Phoenix.LiveView.JS.push("toggle_select",
        value: %{id: to_string(Map.get(item, id_field))},
        target: myself
      )
    end
  end

  @doc """
  Checks whether a slot assign contains any provided slot content.
  """
  def has_slot?(assigns, key) do
    case Map.get(assigns, key) do
      slots when is_list(slots) and slots != [] -> true
      _ -> false
    end
  end

  @doc """
  Resolves a user-supplied row/item class for the given item.

  A `fn item -> class end` function is called with the item; any other value
  (string, list, or nil) is returned unchanged, to be merged with the theme's
  base row/item class.
  """
  def resolve_item_class(fun, item) when is_function(fun, 1), do: fun.(item)
  def resolve_item_class(class, _item), do: class

  @doc """
  Builds context map passed to the empty slot via `:let`.

  The `filtered?` field is true when any filter has a meaningful value
  (using `Cinder.Filter.has_filter_value?/1`) or a search term is active.
  """
  def empty_context(assigns) do
    filters = Map.get(assigns, :filters, %{})
    search_term = Map.get(assigns, :search_term, "")

    has_active_filters =
      Enum.any?(filters, fn {_key, filter} ->
        Cinder.Filter.has_filter_value?(filter.value)
      end)

    %{
      filtered?: has_active_filters or search_term != "",
      filters: filters,
      search_term: search_term
    }
  end
end
