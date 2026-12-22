# SPDX-FileCopyrightText: 2025 Cinder contributors <https://github.com/sevenseacat/cinder/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule Cinder.LiveComponent do
  @moduledoc """
  Shared LiveComponent for all Cinder data layouts (Table, List, etc.).

  This component handles all data management logic:
  - State management (filters, sorting, pagination)
  - Event handling (filter_change, toggle_sort, goto_page, etc.)
  - Async data loading, with an optional synchronous first load
  - URL state synchronization

  The actual HTML rendering is delegated to a renderer module passed via
  the `renderer` assign. Each renderer implements a `render/1` function
  that receives the assigns and returns HEEx.
  """

  use Phoenix.LiveComponent
  require Logger
  use Cinder.Messages

  @impl true
  def mount(socket) do
    {:ok, socket}
  end

  @impl true
  def update(%{loading: true} = assigns, socket) do
    # Keep existing data visible while loading
    {:ok, assign(socket, Map.take(assigns, [:loading]))}
  end

  def update(%{refresh: true} = assigns, socket) do
    # Force refresh of data
    silent? =
      Map.get(assigns, :silent, false) == true and
        socket.assigns[:data] not in [nil, []]

    socket =
      socket
      |> assign(Map.drop(assigns, [:refresh, :silent]))
      |> assign_defaults()
      |> assign_column_definitions()
      |> load_data(silent?)

    {:ok, socket}
  end

  def update(%{__update_item__: {id, update_fn}}, socket) do
    id_field = socket.assigns[:id_field] || :id

    updated_data =
      Enum.map(socket.assigns.data || [], fn item ->
        if Map.get(item, id_field) == id, do: update_fn.(item), else: item
      end)

    {:ok, assign(socket, :data, updated_data)}
  end

  def update(%{__update_items__: {ids, update_fn}}, socket) do
    id_field = socket.assigns[:id_field] || :id
    id_set = MapSet.new(ids)

    updated_data =
      Enum.map(socket.assigns.data || [], fn item ->
        if Map.get(item, id_field) in id_set, do: update_fn.(item), else: item
      end)

    {:ok, assign(socket, :data, updated_data)}
  end

  def update(%{__remove_items__: ids}, socket) when is_list(ids) do
    id_field = socket.assigns[:id_field] || :id
    id_set = MapSet.new(ids, &to_string/1)
    data = socket.assigns.data || []

    updated_data =
      Enum.reject(data, fn item ->
        MapSet.member?(id_set, to_string(Map.get(item, id_field)))
      end)

    removed = length(data) - length(updated_data)
    selected_ids = socket.assigns[:selected_ids] || MapSet.new()
    updated_selected_ids = MapSet.difference(selected_ids, id_set)

    socket =
      socket
      |> assign(:data, updated_data)
      |> assign(:selected_ids, updated_selected_ids)
      |> assign(:page, drop_removed_from_page(socket.assigns[:page], updated_data, removed))
      |> update(:total_count, &(&1 && max(&1 - removed, 0)))

    socket =
      if MapSet.equal?(selected_ids, updated_selected_ids) do
        socket
      else
        notify_selection_change(socket, :remove)
      end

    socket =
      if updated_data == [] and data != [] do
        reload_emptied_page(socket)
      else
        socket
      end

    {:ok, socket}
  end

  # Single item update - raw item passed (has id field)
  def update(%{__update_item_if_visible__: {%{} = raw_item, update_fn}}, socket) do
    id_field = socket.assigns[:id_field] || :id
    id = Map.get(raw_item, id_field)
    do_update_item_if_visible(socket, id, raw_item, update_fn, id_field)
  end

  # Single item update - just ID passed
  def update(%{__update_item_if_visible__: {id, update_fn}}, socket) do
    id_field = socket.assigns[:id_field] || :id
    do_update_item_if_visible(socket, id, nil, update_fn, id_field)
  end

  # Single raw item passed (not in a list)
  def update(%{__update_items_if_visible__: {%{} = item, update_fn}}, socket) do
    id_field = socket.assigns[:id_field] || :id
    items_by_id = %{Map.get(item, id_field) => item}
    do_update_items_if_visible(socket, items_by_id, update_fn, id_field)
  end

  # List of raw items passed
  def update(%{__update_items_if_visible__: {[%{} | _] = items, update_fn}}, socket) do
    id_field = socket.assigns[:id_field] || :id
    items_by_id = Map.new(items, &{Map.get(&1, id_field), &1})
    do_update_items_if_visible(socket, items_by_id, update_fn, id_field)
  end

  # List of IDs passed (use old table data)
  def update(%{__update_items_if_visible__: {ids, update_fn}}, socket) when is_list(ids) do
    id_field = socket.assigns[:id_field] || :id
    do_update_items_if_visible(socket, nil, ids, update_fn, id_field)
  end

  def update(assigns, socket) do
    prev_state = data_state(socket.assigns)

    socket =
      socket
      |> assign(assigns)
      |> assign_defaults()
      |> assign_column_definitions()
      |> decode_url_state(assigns)
      |> load_data_if_needed(prev_state)
      |> clear_stale_selection(prev_state)

    {:ok, socket}
  end

  @scope_keys [:query, :actor_id, :tenant_id, :scope_id]

  # A new base query, actor, tenant or scope means a different set of records, so a
  # selection made in the old one is cleared: otherwise it would count records the
  # bulk actions can no longer reach. The user's own filters, sort and page are left
  # alone, since a selection is meant to survive those.
  #
  # Turning selection off clears it too: otherwise the rows still show as
  # selected, and the old selection comes back if it's turned on again.
  defp clear_stale_selection(socket, prev_state) do
    scope_changed? =
      Map.take(data_state(socket.assigns), @scope_keys) != Map.take(prev_state, @scope_keys)

    clear? = scope_changed? or not Cinder.Selection.enabled?(socket.assigns[:selectable])

    if clear? and MapSet.size(socket.assigns[:selected_ids] || MapSet.new()) > 0 do
      socket
      |> assign(:selected_ids, MapSet.new())
      |> notify_selection_change(:clear)
    else
      socket
    end
  end

  defp do_update_item_if_visible(socket, id, raw_item, update_fn, id_field) do
    data = socket.assigns.data || []

    case Enum.find(data, &(Map.get(&1, id_field) == id)) do
      nil ->
        {:ok, socket}

      old_item ->
        input = raw_item || old_item
        updated = update_fn.(input)
        updated_data = Enum.map(data, &if(Map.get(&1, id_field) == id, do: updated, else: &1))
        {:ok, assign(socket, :data, updated_data)}
    end
  end

  # When raw items provided as map
  defp do_update_items_if_visible(socket, items_by_id, update_fn, id_field) do
    do_update_items_if_visible(socket, items_by_id, Map.keys(items_by_id), update_fn, id_field)
  end

  defp do_update_items_if_visible(socket, items_by_id, ids, update_fn, id_field) do
    data = socket.assigns.data || []
    id_set = MapSet.new(ids)
    visible_ids = data |> Enum.map(&Map.get(&1, id_field)) |> MapSet.new()
    ids_to_update = MapSet.intersection(id_set, visible_ids)

    if MapSet.size(ids_to_update) == 0 do
      {:ok, socket}
    else
      input_items = get_input_items(data, items_by_id, ids_to_update, id_field)
      updated_by_id = update_fn.(input_items) |> to_map_by_id(id_field)

      updated_data =
        Enum.map(data, fn item ->
          id = Map.get(item, id_field)
          Map.get(updated_by_id, id, item)
        end)

      {:ok, assign(socket, :data, updated_data)}
    end
  end

  # Get input items from raw data if provided, otherwise from table data
  defp get_input_items(_data, items_by_id, ids_to_update, _id_field) when is_map(items_by_id) do
    ids_to_update |> Enum.map(&items_by_id[&1]) |> Enum.filter(& &1)
  end

  defp get_input_items(data, nil, ids_to_update, id_field) do
    Enum.filter(data, &(Map.get(&1, id_field) in ids_to_update))
  end

  # Normalize function return to map
  defp to_map_by_id(items, id_field) when is_list(items) do
    Map.new(items, &{Map.get(&1, id_field), &1})
  end

  defp to_map_by_id(items, _id_field) when is_map(items), do: items

  @impl true
  def render(assigns) do
    assigns =
      assign(
        assigns,
        :show_loading_state,
        assigns.loading and not Map.get(assigns, :silent, false)
      )

    # Delegate rendering to the renderer module
    assigns.renderer.render(assigns)
  end

  # ============================================================================
  # EVENT HANDLERS
  # ============================================================================

  @impl true
  def handle_event("goto_page", %{"page" => page}, socket) do
    with :offset <- socket.assigns.pagination_mode,
         {parsed, ""} when parsed > 0 <- Integer.parse(to_string(page)) do
      socket =
        socket
        |> assign(:current_page, parsed)
        |> notify_state_change()
        |> load_data()

      {:noreply, socket}
    else
      _ -> {:noreply, socket}
    end
  end

  # Keyset pagination: Navigate to next page
  @impl true
  def handle_event("next_page", _params, socket) do
    if socket.assigns.pagination_mode == :keyset do
      socket =
        socket
        |> assign(:after_keyset, socket.assigns.last_keyset)
        |> assign(:before_keyset, nil)
        |> notify_state_change()
        |> load_data()

      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  # Keyset pagination: Navigate to previous page
  @impl true
  def handle_event("prev_page", _params, socket) do
    if socket.assigns.pagination_mode == :keyset do
      socket =
        socket
        |> assign(:before_keyset, socket.assigns.first_keyset)
        |> assign(:after_keyset, nil)
        |> notify_state_change()
        |> load_data()

      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("change_page_size", %{"page_size" => page_size}, socket) do
    with {parsed, ""} <- Integer.parse(to_string(page_size)),
         validated when validated == parsed <-
           Cinder.PageSize.validate(parsed, socket.assigns.page_size_config) do
      updated_config = %{socket.assigns.page_size_config | selected_page_size: validated}

      socket =
        socket
        |> assign(:page_size, validated)
        |> assign(:page_size_config, updated_config)
        |> assign(:current_page, 1)
        # Clear keyset cursors to restart from beginning when page size changes
        |> assign(:after_keyset, nil)
        |> assign(:before_keyset, nil)
        |> notify_state_change()
        |> load_data()

      {:noreply, socket}
    else
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("clear_filter", %{"key" => "search"}, socket) do
    socket =
      socket
      |> assign(:search_term, "")
      |> assign(:current_page, 1)
      |> assign(:after_keyset, nil)
      |> assign(:before_keyset, nil)
      |> load_data()
      |> notify_state_change()

    {:noreply, socket}
  end

  @impl true
  def handle_event("clear_filter", %{"key" => key}, socket) do
    new_filters = Cinder.FilterManager.clear_filter(socket.assigns.filters, key)

    # Also clear the autocomplete search term for this field
    old_raw_filter_params = Map.get(socket.assigns, :raw_filter_params, %{})
    autocomplete_search_key = "#{key}_autocomplete_search"
    raw_filter_params = Map.delete(old_raw_filter_params, autocomplete_search_key)

    # Clearing an input that holds only a partially entered value changes nothing here
    if new_filters == socket.assigns.filters and raw_filter_params == old_raw_filter_params do
      {:noreply, socket}
    else
      socket =
        socket
        |> assign(:filters, new_filters)
        |> assign(:raw_filter_params, raw_filter_params)
        |> assign(:current_page, 1)
        |> assign(:after_keyset, nil)
        |> assign(:before_keyset, nil)
        |> load_data()

      socket = notify_state_change(socket, new_filters)

      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("toggle_sort", %{"key" => key}, socket) do
    # The key is client-supplied. Anything that isn't a declared sortable column
    # is ignored: otherwise it reaches query validation, which would mint an atom
    # per distinct key (atom exhaustion) and let clients sort by hidden fields.
    case Enum.find(socket.assigns.columns, &(&1.field == key)) do
      %{sortable: true} = column -> {:noreply, toggle_sort(socket, column)}
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    {:noreply, load_data(socket)}
  end

  @impl true
  def handle_event("clear_all_filters", _params, socket) do
    new_filters = Cinder.FilterManager.clear_all_filters(socket.assigns.filters)

    if new_filters == socket.assigns.filters do
      {:noreply, socket}
    else
      socket =
        socket
        |> assign(:filters, new_filters)
        |> assign(:current_page, 1)
        |> assign(:after_keyset, nil)
        |> assign(:before_keyset, nil)
        |> load_data()
        |> notify_state_change()

      {:noreply, socket}
    end
  end

  # ============================================================================
  # SELECTION EVENT HANDLERS
  # ============================================================================

  @impl true
  def handle_event("toggle_select", %{"id" => id}, socket) do
    selected_ids = socket.assigns.selected_ids

    new_selected =
      cond do
        MapSet.member?(selected_ids, id) -> MapSet.delete(selected_ids, id)
        id_selectable?(socket, id) -> MapSet.put(selected_ids, id)
        true -> selected_ids
      end

    if MapSet.equal?(new_selected, selected_ids) do
      {:noreply, socket}
    else
      socket =
        socket
        |> assign(:selected_ids, new_selected)
        |> notify_selection_change(:toggle)

      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("toggle_select_all_page", _params, socket) do
    id_field = socket.assigns[:id_field] || :id
    selectable = socket.assigns[:selectable] || false

    page_ids =
      socket.assigns.data
      |> Enum.filter(&Cinder.Selection.item_selectable?(selectable, &1))
      |> Enum.map(&to_string(Map.get(&1, id_field)))
      |> MapSet.new()

    all_selected? =
      not Enum.empty?(page_ids) and MapSet.subset?(page_ids, socket.assigns.selected_ids)

    new_selected =
      if all_selected? do
        MapSet.difference(socket.assigns.selected_ids, page_ids)
      else
        MapSet.union(socket.assigns.selected_ids, page_ids)
      end

    socket =
      socket
      |> assign(:selected_ids, new_selected)
      |> notify_selection_change(:select_all)

    {:noreply, socket}
  end

  @impl true
  def handle_event("clear_selection", _params, socket) do
    socket =
      socket
      |> assign(:selected_ids, MapSet.new())
      |> notify_selection_change(:clear)

    {:noreply, socket}
  end

  # ============================================================================
  # BULK ACTION EVENT HANDLERS
  # ============================================================================

  @impl true
  # The index comes from the client, so it has to name one of the actions: a forged
  # one (a string, a negative index aliasing the last action) does nothing
  def handle_event("bulk_action_execute", %{"index" => index}, socket)
      when is_integer(index) and index >= 0 do
    slots = socket.assigns[:bulk_action_slots] || []
    slot = Enum.at(slots, index)

    if slot do
      execute_bulk_action(slot, socket)
    else
      Logger.warning("Cinder: Bulk action slot not found at index #{index}")
      {:noreply, socket}
    end
  end

  def handle_event("bulk_action_execute", params, socket) do
    Logger.warning("Cinder: Ignoring a bulk action with an invalid index: #{inspect(params)}")
    {:noreply, socket}
  end

  @impl true
  def handle_event("filter_change", params, socket) do
    query_columns = Map.get(socket.assigns, :query_columns, socket.assigns.columns)

    raw_filter_params = Map.get(params, "filters", %{})

    new_filters =
      raw_filter_params
      |> Cinder.FilterManager.params_to_filters(query_columns)

    search_term =
      case Map.get(params, "search") do
        nil -> socket.assigns.search_term
        term -> term
      end

    url_sync_enabled = socket.assigns[:url_sync] == true

    changed? = new_filters != socket.assigns.filters or search_term != socket.assigns.search_term

    socket =
      socket
      |> assign(:filters, new_filters)
      |> assign(:raw_filter_params, raw_filter_params)
      |> assign(:search_term, search_term)

    # A change that leaves the filters and search as they were, such as typing in an
    # autocomplete filter's search box, only redraws the filters: no reset, no reload.
    socket =
      if changed? do
        socket =
          socket
          |> assign(:current_page, 1)
          |> assign(:after_keyset, nil)
          |> assign(:before_keyset, nil)

        socket =
          if url_sync_enabled,
            do: assign(socket, :__reload_requested__, true),
            else: load_data(socket)

        notify_state_change(socket, new_filters)
      else
        socket
      end

    {:noreply, socket}
  end

  # ============================================================================
  # BULK ACTION HELPERS
  # ============================================================================

  defp toggle_sort(socket, column) do
    new_sort =
      Cinder.QueryBuilder.toggle_sort_with_cycle(
        socket.assigns.sort_by,
        column.field,
        column.sort_cycle,
        socket.assigns.sort_mode
      )

    # Check if URL sync is enabled
    url_sync_enabled = socket.assigns[:url_sync] == true

    socket =
      socket
      |> assign(:sort_by, new_sort)
      |> assign(:current_page, 1)
      |> assign(:after_keyset, nil)
      |> assign(:before_keyset, nil)
      |> assign(:user_has_interacted, true)

    socket =
      if url_sync_enabled do
        assign(socket, :__reload_requested__, true)
      else
        load_data(socket)
      end

    notify_state_change(socket)
  end

  defp execute_bulk_action(slot, socket) do
    action = slot[:action]
    selected_ids = socket.assigns.selected_ids |> MapSet.to_list()

    if selected_ids == [] do
      {:noreply, socket}
    else
      resource = extract_resource(socket.assigns)

      if resource do
        # The base query, not just its resource: its filters, tenant and read action
        # bound what the action can touch, so a selected record that has since left
        # the collection's scope isn't acted on
        result =
          Cinder.BulkActionExecutor.execute(action,
            resource: socket.assigns.query,
            ids: selected_ids,
            id_field: socket.assigns[:id_field] || :id,
            actor: socket.assigns[:actor],
            tenant: socket.assigns[:tenant],
            scope: socket.assigns[:scope],
            action_opts: slot[:action_opts] || []
          )

        handle_bulk_action_result(result, slot, socket)
      else
        Logger.error("Cinder: No resource configured for bulk action")
        {:noreply, socket}
      end
    end
  end

  defp handle_bulk_action_result(result, slot, socket) do
    case result do
      {:ok, bulk_result} ->
        handle_bulk_action_success(slot, socket, bulk_result)

      {:error, reason} ->
        handle_bulk_action_error(slot, socket, reason)

      # Some records changed and some didn't: an error, but the data and selection
      # are stale either way (without `return_records?` there's no telling which ids
      # failed, and keeping them would re-apply the action to the ones that worked)
      {:partial_success, %Ash.BulkResult{errors: errors}} ->
        socket =
          socket
          |> assign(:selected_ids, MapSet.new())
          |> notify_selection_change(:clear)
          |> load_data()

        handle_bulk_action_error(slot, socket, errors || [], partial: true)
    end
  end

  defp handle_bulk_action_success(slot, socket, result) do
    selected_count = MapSet.size(socket.assigns.selected_ids)

    socket =
      socket
      |> assign(:selected_ids, MapSet.new())
      |> notify_selection_change(:clear)
      |> load_data()

    if event_name = slot[:on_success] do
      send(
        self(),
        {event_name,
         %{
           component_id: socket.assigns.id,
           action: slot[:action],
           count: selected_count,
           result: result
         }}
      )
    end

    {:noreply, socket}
  end

  defp handle_bulk_action_error(slot, socket, reason, opts \\ []) do
    partial? = Keyword.get(opts, :partial, false)

    Logger.error(
      "Cinder: Bulk action #{if partial?, do: "partly failed", else: "failed"}: #{inspect(reason)}"
    )

    if event_name = slot[:on_error] do
      send(
        self(),
        {event_name,
         %{
           component_id: socket.assigns.id,
           action: slot[:action],
           reason: reason,
           partial: partial?
         }}
      )
    end

    {:noreply, socket}
  end

  defp extract_resource(assigns) do
    case assigns[:query] do
      %Ash.Query{resource: resource} -> resource
      resource when is_atom(resource) and not is_nil(resource) -> resource
      _ -> nil
    end
  end

  # The footer reads page.results and page.count
  defp drop_removed_from_page(%{results: _} = page, updated_data, removed) do
    page = %{page | results: updated_data}

    case Map.get(page, :count) do
      count when is_integer(count) -> %{page | count: max(count - removed, 0)}
      _ -> page
    end
  end

  defp drop_removed_from_page(page, _updated_data, _removed), do: page

  # A removal that empties the page reads it again, so the following rows move up
  # instead of the empty state showing. If the emptied page was the last offset page,
  # step back to the one before it.
  defp reload_emptied_page(socket) do
    %{pagination_mode: mode, current_page: current_page, page_size: page_size} =
      socket.assigns

    remaining = socket.assigns[:total_count]

    if mode == :offset and current_page > 1 and is_integer(remaining) and
         remaining <= (current_page - 1) * page_size do
      socket
      |> assign(:current_page, current_page - 1)
      |> load_data()
      |> notify_state_change()
    else
      load_data(socket)
    end
  end

  # A column's slot (or a raw slot's inner_block) is a HEEx closure over the parent
  # LiveView's assigns. The query never reads it, and carrying it into the async load
  # copies those assigns into the task once per column (process copies do not keep
  # sharing), which reached gigabytes on a busy page.
  defp without_slots(columns) do
    Enum.map(columns, fn column ->
      column |> Map.delete(:inner_block) |> Map.replace(:slot, nil)
    end)
  end

  # Taken from the display columns: query_columns only has filterable and searchable ones
  defp tiebreakers(columns) do
    for %{sortable: true, field: field, sort_then: [_ | _] = then} <- columns,
        into: %{},
        do: {field, then}
  end

  # The columns' inferred loads go in alongside any explicit ones: `Ash.Query.load/2`
  # merges each `:load`, so neither replaces the other
  defp with_loads(query_opts, []), do: query_opts
  defp with_loads(query_opts, loads), do: query_opts ++ [load: loads]

  defp maybe_notify_query_change(socket, nil), do: socket

  # An async count isn't known when the page loads; a second notification carries
  # it once it arrives (see `apply_count_result/2`).
  defp maybe_notify_query_change(socket, query) do
    count = if socket.assigns.count_mode == :async, do: nil, else: socket.assigns.total_count
    notify_query_change(socket, query, count)
  end

  defp notify_query_change(socket, query, count) do
    if event_name = socket.assigns[:on_query_change] do
      send(self(), {event_name, %{query: query, count: count, id: socket.assigns.id}})
    end

    socket
  end

  # The count Ash already returned for the page that was just loaded, so parents
  # can render a total without counting the same filter a second time. nil when
  # the read did not produce one.
  defp page_count(%Ash.Page.Offset{count: count}), do: count
  defp page_count(%Ash.Page.Keyset{count: count}), do: count
  defp page_count(%{results: results}) when is_list(results), do: length(results)
  defp page_count(_page), do: nil

  # The checkbox is only disabled client-side for non-selectable rows, and the
  # client can send arbitrary ids — re-check against the served page data.
  defp id_selectable?(socket, id) do
    selectable = socket.assigns[:selectable] || false
    id_field = socket.assigns[:id_field] || :id

    case Enum.find(socket.assigns.data, &(to_string(Map.get(&1, id_field)) == id)) do
      nil -> false
      item -> Cinder.Selection.item_selectable?(selectable, item)
    end
  end

  defp notify_selection_change(socket, action) do
    if event_name = socket.assigns[:on_selection_change] do
      payload = %{
        component_id: socket.assigns.id,
        selected_ids: socket.assigns.selected_ids,
        selected_count: MapSet.size(socket.assigns.selected_ids),
        action: action
      }

      send(self(), {event_name, payload})
    end

    socket
  end

  # ============================================================================
  # ASYNC HANDLERS
  # ============================================================================

  def handle_async(:load_data, {:ok, {{:ok, page}, query}}, socket) do
    socket =
      {:ok, page}
      |> handle_result(socket)
      |> maybe_notify_query_change(query)
      |> maybe_start_async_count(query)

    {:noreply, socket}
  end

  @impl true
  def handle_async(:load_data, {:ok, {{:error, error}, _query}}, socket) do
    {:noreply, handle_result({:error, error}, socket)}
  end

  @impl true
  def handle_async(:load_data, {:exit, reason}, socket) do
    {:noreply, handle_result({:exit, reason}, socket)}
  end

  # A result from a superseded count never arrives here: LiveView drops it,
  # because each `start_async(:load_count, ...)` replaces the one before.
  @impl true
  def handle_async(:load_count, {:ok, result}, socket) do
    {:noreply, apply_count_result(socket, result)}
  end

  @impl true
  def handle_async(:load_count, {:exit, reason}, socket) do
    {:noreply, apply_count_result(socket, {{:error, reason}, nil})}
  end

  defp handle_result({:ok, page}, socket) do
    socket
    |> store_page_count(page)
    |> assign(:loading, false)
    |> assign(:silent, false)
    |> assign(:error, false)
    |> assign(:data, page.results)
    |> assign(:page, page)
    # Update keyset cursors for navigation (only read in keyset mode)
    |> update_keyset_cursors(page)
  end

  defp handle_result({:error, error}, socket) do
    Logger.error(
      "Cinder query failed for #{inspect(socket.assigns.query)}: #{inspect(error)}",
      %{
        resource: socket.assigns.query,
        filters: socket.assigns.filters,
        sort_by: socket.assigns.sort_by,
        current_page: socket.assigns.current_page,
        error: inspect(error)
      }
    )

    handle_load_error(socket)
  end

  defp handle_result({:exit, reason}, socket) do
    Logger.error(
      "Cinder query crashed for #{inspect(socket.assigns.query)}: #{inspect(reason)}",
      %{
        resource: socket.assigns.query,
        filters: socket.assigns.filters,
        sort_by: socket.assigns.sort_by,
        current_page: socket.assigns.current_page,
        reason: inspect(reason)
      }
    )

    handle_load_error(socket)
  end

  defp handle_load_error(socket) do
    if socket.assigns.silent do
      socket
      |> assign(:loading, false)
      |> assign(:silent, false)
      |> assign(:error, false)
    else
      socket
      |> assign(:loading, false)
      |> assign(:error, true)
      |> assign(:data, [])
      |> assign(:page, nil)
    end
  end

  # Not just `Ash.Page.Keyset`: keyset mode's first page can arrive as an
  # `Ash.Page.Offset` (Ash falls back to the app's `default_page_type` when there's
  # no cursor), and its records still carry keyset metadata.
  defp update_keyset_cursors(socket, %{results: results}) do
    # Extract keysets from first and last results for navigation
    first_keyset = get_keyset_from_result(List.first(results))
    last_keyset = get_keyset_from_result(List.last(results))

    socket
    |> assign(:first_keyset, first_keyset)
    |> assign(:last_keyset, last_keyset)
  end

  defp get_keyset_from_result(nil), do: nil

  defp get_keyset_from_result(result) do
    case result do
      %{__metadata__: %{keyset: keyset}} -> keyset
      _ -> nil
    end
  end

  defp maybe_put_cursor(state, _key, nil), do: state
  defp maybe_put_cursor(state, key, cursor), do: Map.put(state, key, cursor)

  # ============================================================================
  # PRIVATE FUNCTIONS - State Notification
  # ============================================================================

  defp notify_state_change(socket, filters \\ nil) do
    filters = filters || socket.assigns.filters
    current_page = socket.assigns.current_page
    sort_by = socket.assigns.sort_by
    page_size_config = socket.assigns.page_size_config
    search_term = socket.assigns.search_term
    filter_field_names = socket.assigns.filter_field_names
    pagination_mode = socket.assigns.pagination_mode

    state = %{
      filters: filters,
      current_page: current_page,
      sort_by: sort_by,
      page_size: page_size_config.selected_page_size,
      default_page_size: page_size_config.default_page_size,
      search_term: search_term,
      filter_field_names: filter_field_names
    }

    # For keyset pagination, include after/before cursors for URL persistence
    state =
      if pagination_mode == :keyset do
        state
        |> maybe_put_cursor(:after, socket.assigns.after_keyset)
        |> maybe_put_cursor(:before, socket.assigns.before_keyset)
      else
        state
      end

    Cinder.UrlManager.notify_state_change(socket, state)
  end

  # ============================================================================
  # PRIVATE FUNCTIONS - URL State Decoding
  # ============================================================================

  # A hand-edited URL can carry several sorts, but an exclusive table only ever
  # sorts by one column, so keep just the first.
  defp limit_sorts(sorts, :exclusive), do: Enum.take(sorts, 1)
  defp limit_sorts(sorts, _sort_mode), do: sorts

  defp decode_url_state(socket, assigns) do
    if Map.has_key?(assigns, :url_raw_params) do
      raw_params = assigns.url_raw_params

      decoded_filters =
        Cinder.UrlManager.decode_filters(raw_params, socket.assigns.query_columns)

      decoded_sorts =
        raw_params
        |> Map.get("sort")
        |> Cinder.UrlManager.decode_sort(socket.assigns.columns)
        |> limit_sorts(socket.assigns.sort_mode)

      decoded_state = %{
        filters: decoded_filters,
        current_page: Cinder.UrlManager.decode_page(Map.get(raw_params, "page")),
        sort_by: decoded_sorts,
        page_size: Cinder.UrlManager.decode_page_size(Map.get(raw_params, "page_size")),
        search_term: Map.get(raw_params, "search", ""),
        after: Cinder.UrlManager.decode_cursor(Map.get(raw_params, "after")),
        before: Cinder.UrlManager.decode_cursor(Map.get(raw_params, "before"))
      }

      final_sort_by =
        cond do
          decoded_state.sort_by != [] ->
            decoded_state.sort_by

          Map.get(socket.assigns, :user_has_interacted, false) ->
            []

          true ->
            socket.assigns.sort_by
        end

      updated_socket =
        if Map.has_key?(raw_params, "page_size") do
          validated_page_size =
            Cinder.PageSize.validate(decoded_state.page_size, socket.assigns.page_size_config)

          updated_page_size_config = %{
            socket.assigns.page_size_config
            | selected_page_size: validated_page_size
          }

          socket
          |> assign(:page_size, validated_page_size)
          |> assign(:page_size_config, updated_page_size_config)
        else
          socket
        end

      # Handle keyset cursors from URL (after/before params)
      updated_socket =
        if socket.assigns.pagination_mode == :keyset do
          updated_socket
          |> maybe_assign_cursor(:after_keyset, decoded_state.after)
          |> maybe_assign_cursor(:before_keyset, decoded_state.before)
        else
          updated_socket
        end

      updated_socket
      |> assign(:filters, decoded_state.filters)
      |> assign(:current_page, decoded_state.current_page)
      |> assign(:sort_by, final_sort_by)
      |> assign(:search_term, decoded_state.search_term)
    else
      socket
    end
  end

  defp maybe_assign_cursor(socket, _key, nil), do: socket
  defp maybe_assign_cursor(socket, key, cursor), do: assign(socket, key, cursor)

  # ============================================================================
  # PRIVATE FUNCTIONS - Initialization
  # ============================================================================

  defp assign_defaults(socket) do
    assigns = socket.assigns

    # Use existing page_size_config if already parsed by Collection,
    # otherwise parse the global default
    page_size_config =
      assigns[:page_size_config] || Cinder.PageSize.parse(nil)

    selected_page_size =
      Map.get(socket.assigns, :page_size) || page_size_config.selected_page_size

    updated_page_size_config = %{page_size_config | selected_page_size: selected_page_size}

    # Determine pagination mode (default to :offset for backwards compatibility)
    pagination_mode = assigns[:pagination_mode] || :offset

    socket
    |> assign(:page_size, selected_page_size)
    |> assign(:page_size_config, updated_page_size_config)
    |> assign(:current_page, assigns[:current_page] || 1)
    |> assign(:loading, assigns[:loading] || false)
    |> assign(:error, assigns[:error] || false)
    |> assign(:data, assigns[:data] || [])
    |> assign(:sort_by, assigns[:sort_by] || extract_initial_sorts(assigns))
    |> assign(:filters, assigns[:filters] || %{})
    |> assign_new(:raw_filter_params, fn -> %{} end)
    |> assign(:search_term, assigns[:search_term] || "")
    |> assign(:theme, assigns[:theme] || Cinder.Theme.default())
    |> assign(:query_opts, assigns[:query_opts] || [])
    |> assign(:inferred_loads, assigns[:inferred_loads] || [])
    |> assign(:initial_load, Map.get(assigns, :initial_load, :async))
    |> assign_new(:action, fn -> nil end)
    |> assign_new(:page, fn -> nil end)
    |> assign(:user_has_interacted, Map.get(socket.assigns, :user_has_interacted, false))
    # Keyset pagination state
    |> assign(:pagination_mode, pagination_mode)
    |> assign(:count_mode, Map.get(assigns, :count_mode, true))
    |> assign_new(:total_count, fn -> nil end)
    |> assign_new(:count_failed?, fn -> false end)
    |> assign(:after_keyset, assigns[:after_keyset])
    |> assign(:before_keyset, assigns[:before_keyset])
    |> assign(:first_keyset, assigns[:first_keyset])
    |> assign(:last_keyset, assigns[:last_keyset])
    # Selection state
    |> assign(:selectable, assigns[:selectable] || false)
    |> assign_new(:selected_ids, fn -> MapSet.new() end)
    |> assign(:on_selection_change, assigns[:on_selection_change])
    |> assign(:on_query_change, assigns[:on_query_change])
    |> assign(:id_field, assigns[:id_field] || :id)
    |> assign(:sort_mode, assigns[:sort_mode] || :additive)
    # Bulk actions
    |> assign_new(:bulk_action_slots, fn -> [] end)
  end

  defp assign_column_definitions(socket) do
    # Display columns - already processed by Collection, use directly
    columns = socket.assigns.col

    # Query columns - columns used for filtering and searching
    # Includes filterable columns, searchable columns, and filter-only slots
    query_columns =
      case Map.get(socket.assigns, :query_columns) do
        nil -> columns
        qc -> qc
      end

    # Cell slots capture parent assigns and can change on every URL patch.
    # Keep only the fields used by the controls so sorting skips their render.
    filter_columns =
      query_columns
      |> Enum.filter(& &1.filterable)
      |> Enum.map(&Map.take(&1, [:field, :label, :filterable, :filter_type, :filter_options]))

    socket
    |> assign(:columns, columns)
    |> assign(:query_columns, query_columns)
    |> assign(:filter_columns, filter_columns)
    |> assign(:filter_field_names, Enum.map(filter_columns, & &1.field))
  end

  defp extract_initial_sorts(assigns) do
    query = assigns[:query]
    columns = assigns[:col] || []

    simple_columns =
      Enum.map(columns, fn col ->
        field_name =
          case col.field do
            field when is_atom(field) -> Atom.to_string(field)
            field when is_binary(field) -> field
            field -> inspect(field)
          end

        %{field: field_name}
      end)

    query_sorts =
      case query do
        nil -> []
        query -> Cinder.QueryBuilder.extract_query_sorts(query, simple_columns)
      end

    Cinder.QueryBuilder.default_sorts_from_cycles(columns, query_sorts)
  end

  # ============================================================================
  # PRIVATE FUNCTIONS - Data Loading
  # ============================================================================

  # Keys that affect data queries - changes to these trigger a reload.
  # Note: actor, tenant, and scope are normalized separately to avoid
  # false positives from Ecto struct metadata differences.
  @data_keys ~w(filters sort_by current_page page_size search_term query query_opts after_keyset before_keyset)a

  defp data_state(assigns) do
    base_state = Map.take(assigns, @data_keys)

    Map.merge(base_state, %{
      count_mode: Map.get(assigns, :count_mode, true),
      inferred_loads: Map.get(assigns, :inferred_loads, []),
      actor_id: normalize_auth(assigns[:actor]),
      tenant_id: normalize_auth(assigns[:tenant]),
      scope_id: normalize_scope(assigns[:scope])
    })
  end

  defp normalize_auth(nil), do: nil
  defp normalize_auth(value) when is_binary(value) or is_atom(value), do: value
  defp normalize_auth(%{id: id}), do: id
  defp normalize_auth(value), do: value

  # Normalize scope by extracting IDs from nested structs
  defp normalize_scope(nil), do: nil

  defp normalize_scope(%_{} = scope) do
    scope
    |> Map.from_struct()
    |> normalize_scope()
  end

  defp normalize_scope(scope) when is_map(scope) do
    scope
    |> Enum.map(fn
      {key, %{id: id}} -> {key, id}
      {key, value} when is_map(value) -> {key, normalize_scope(value)}
      {key, value} -> {key, value}
    end)
    |> Enum.sort()
  end

  defp normalize_scope(value), do: value

  defp load_data_if_needed(socket, prev) do
    first_load = socket.assigns[:page] == nil
    curr = data_state(socket.assigns)
    state_changed = curr != prev
    reload_requested = socket.assigns[:__reload_requested__] == true
    socket = assign(socket, :__reload_requested__, false)

    if first_load or state_changed or reload_requested do
      load_data(socket)
    else
      socket
    end
  end

  defp load_data(socket, silent \\ false) do
    # A `:sync` collection spends exactly one blocking query, on its first load,
    # so the data is in the server-rendered HTML. Everything after that — including
    # a retry, if that first query failed — goes back to the async path.
    sync_initial_load? =
      socket.assigns[:initial_load] == :sync and
        socket.assigns[:__initial_sync_done__] != true

    %{
      query: resource,
      query_opts: query_opts,
      actor: actor,
      tenant: tenant,
      page_size: page_size,
      current_page: current_page,
      sort_by: sort_by,
      filters: filters,
      columns: columns,
      search_term: search_term,
      pagination_mode: pagination_mode,
      count_mode: count_mode,
      after_keyset: after_keyset,
      before_keyset: before_keyset
    } = socket.assigns

    scope = Map.get(socket.assigns, :scope)

    resource_var = resource

    # Use query_columns for filtering and searching (includes filter-only slots)
    query_columns = Map.get(socket.assigns, :query_columns, columns)

    action = Map.get(socket.assigns, :action)

    options = [
      id: socket.assigns.id,
      actor: actor,
      tenant: tenant,
      scope: scope,
      action: action,
      query_opts: with_loads(query_opts, socket.assigns.inferred_loads),
      filters: filters,
      sort_by: sort_by,
      tiebreakers: tiebreakers(columns),
      page_size: page_size,
      current_page: current_page,
      columns: without_slots(query_columns),
      search_term: search_term,
      search_fn: socket.assigns.search_fn,
      pagination_configured: socket.assigns.page_size_config.configurable || page_size != 25,
      # Keyset pagination options
      pagination_mode: pagination_mode,
      count_mode: count_mode,
      after_keyset: after_keyset,
      before_keyset: before_keyset
    ]

    socket
    |> assign(:loading, true)
    |> assign(:silent, silent)
    |> assign(:error, false)
    |> then(fn socket ->
      # Build the query once so we can both execute it and hand it to the
      # on_query_change callback (if one is configured). maybe_notify_query_change/2
      # decides whether to actually notify.
      if sync_initial_load? or Application.get_env(:ash, :disable_async?) do
        socket = assign(socket, :__initial_sync_done__, true)

        try do
          case Cinder.QueryBuilder.build_query(resource_var, options) do
            {:ok, prepared_query} ->
              prepared_query
              |> Cinder.QueryBuilder.execute(options)
              |> handle_result(socket)
              |> maybe_notify_query_change(prepared_query)
              |> maybe_start_async_count(prepared_query)

            {:error, _} = error ->
              handle_result(error, socket)
          end
        rescue
          e -> handle_result({:exit, e}, socket)
        end
      else
        start_async(socket, :load_data, fn ->
          case Cinder.QueryBuilder.build_query(resource_var, options) do
            {:ok, prepared_query} ->
              {Cinder.QueryBuilder.execute(prepared_query, options), prepared_query}

            {:error, _} = error ->
              {error, nil}
          end
        end)
      end
    end)
  end

  # With `count: true` the page read counts too; with `false` there is never a total.
  # An async count keeps the last total on screen until the new one arrives.
  defp store_page_count(%{assigns: %{count_mode: true}} = socket, page),
    do: assign(socket, :total_count, page_count(page))

  defp store_page_count(%{assigns: %{count_mode: false}} = socket, _page),
    do: assign(socket, :total_count, nil)

  defp store_page_count(socket, _page), do: socket

  # Counts the loaded query in the background. Every load recounts.
  defp maybe_start_async_count(%{assigns: %{count_mode: :async}} = socket, %Ash.Query{} = query) do
    options = count_query_options(socket)
    count = fn -> {Cinder.QueryBuilder.count(query, options), query} end

    if Application.get_env(:ash, :disable_async?) do
      apply_count_result(socket, count.())
    else
      start_async(socket, :load_count, count)
    end
  end

  defp maybe_start_async_count(socket, _query), do: socket

  defp apply_count_result(socket, {{:ok, count}, query}) do
    socket
    |> assign(total_count: count, count_failed?: false)
    |> notify_query_change(query, count)
  end

  defp apply_count_result(socket, {{:error, reason}, _query}) do
    Logger.warning("Cinder count query failed: #{inspect(reason)}")
    assign(socket, total_count: nil, count_failed?: true)
  end

  # The query is already built: the rest is for the count's telemetry
  defp count_query_options(socket) do
    [
      id: socket.assigns.id,
      actor: socket.assigns.actor,
      tenant: socket.assigns.tenant,
      scope: Map.get(socket.assigns, :scope),
      query_opts: socket.assigns.query_opts,
      filters: socket.assigns.filters,
      search_term: socket.assigns.search_term,
      columns: Map.get(socket.assigns, :query_columns, socket.assigns.columns)
    ]
  end
end
