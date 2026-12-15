# SPDX-FileCopyrightText: 2026 Cinder contributors <https://github.com/sevenseacat/cinder/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule Cinder.Next do
  @moduledoc """
  Cinder 1.0's collection, being built on `main` to replace 0.18's (on the `0.18-stable`
  branch).

  When it's finished, it becomes `<Cinder.collection>`. Until then it's only on `main`,
  not in a release, and its API may change.
  """

  use Phoenix.Component

  attr :id, :string, required: true, doc: "The collection's id, unique on the page"
  attr :resource, :atom, doc: "The Ash resource to read (or give a `query`)"
  attr :query, :any, doc: "The Ash query to read (or give a `resource`)"

  attr :action, :any,
    doc: "The read action, if not the query's or the primary read (atom or string)"

  attr :actor, :any, doc: "The actor to read as"
  attr :tenant, :any, doc: "The tenant to read in"
  attr :scope, :any, doc: "An Ash scope"

  attr :query_opts, :list,
    default: [],
    doc: "More options for the read, as `Ash.read/2` takes them"

  attr :layout, :any,
    doc:
      "How the records show: `:table` (the default), or `:grid` or `:list`, of each `<:item>`. " <>
        "A list of them, such as `[:table, :grid]`, can be switched between, starting on the first."

  attr :item_class, :any,
    doc:
      "A class for each row and item, as HEEx's `class` takes it, or a function given the record that returns one"

  attr :sort, :list,
    default: [],
    doc: "How the collection sorts: `[mode: :additive | :exclusive, label: ...]`"

  attr :search, :list,
    default: [],
    doc: "How the collection searches: `[label: ..., placeholder: ..., fn: ...]`"

  attr :pagination, :list,
    default: [],
    doc: "How the collection pages: `[mode: ..., size: ..., size_options: [...]]`"

  attr :initial_load, :any,
    doc: "When the first page is read: `:async` (after the page renders) or `:sync` (before)"

  attr :url_state, :map,
    doc: "The LiveView's `@url_state` (`use Cinder.UrlSync`), to keep its state in the URL"

  attr :selectable, :any,
    default: false,
    doc:
      "Whether records can be selected: `true`, or a function given each record (a record picked stays picked if it changes)"

  attr :on_selection_change, :atom,
    doc: "A message to send the LiveView when the selection changes"

  attr :on_bulk_action_result, :atom,
    doc: "A message to send the LiveView when a bulk action has run"

  attr :on_query_change, :atom,
    doc: "A message to send the LiveView with each read's query, without paging"

  attr :bulk_action_confirm, :any,
    doc: "A function component asking the user to confirm a bulk action"

  attr :translate_error, :any,
    doc: "A function translating an error message, given `{message, vars}`"

  slot :field,
    required: true,
    doc: "A field, shown as a column with its content for each record" do
    attr :name, :string,
      required: true,
      doc:
        "An attribute, calculation or aggregate, or a path through relationships " <>
          "(`artist.name`) or embedded resources (`details__label`)"

    attr :label, :string, doc: "The column's heading. Defaults to the humanised name."

    attr :column, :boolean,
      doc: "Whether it's a column (default `true`). One that isn't can still be filtered."

    attr :sort, :any, doc: "Sort by the field: `true`, or `[cycle: [...]]`"

    attr :filter, :any,
      doc:
        "Filter by the field: `true`, or `[type: ..., label: ..., ...]` with the type's options"

    attr :search, :boolean, doc: "Search the field from the search box"
  end

  slot :argument,
    doc:
      "A read action argument, with an input for its value. Unlike a filter's, a new " <>
        "value clears the selection, as it changes what the action reads." do
    attr :name, :string, required: true, doc: "The read action's argument"
    attr :param, :string, doc: "What it goes by in the form and the URL, if not its name"

    attr :input, :list,
      doc: "Its input, as a filter's: `[type: ..., label: ..., ...]` with the type's options"
  end

  slot :bulk_action, doc: "An action to run on the selected records, with a button" do
    attr :action, :any,
      required: true,
      doc: "An update or destroy action, or a function given a query for the selected records"

    attr :name, :string, doc: "What it goes by in events. Defaults to the action's name."
    attr :label, :string, doc: "Its button's text. Defaults to the humanised name."
    attr :confirm, :string, doc: "A question to confirm before it runs, with `{count}`"

    attr :action_opts, :list,
      doc: "More options for the action: Ash's bulk update or destroy options, or the function's"
  end

  slot :item, doc: "Each record, in a grid or a list, given the record"

  slot :row_action,
    doc: "Links or buttons for each table row, given the record, all in the row's last cell"

  slot :empty,
    doc:
      "Shown when a read finds no records, given what's applied (see Empty, loading and errors)"

  slot :loading, doc: "Shown while records are read"

  slot :error, doc: "Shown when a read fails, given `retry`, a JS command to read again"

  @doc """
  Shows an Ash resource's records in a table, a grid or a list, for the user to sort,
  filter, search and page through.

  ```heex
  <Cinder.Next.collection id="albums" resource={MyApp.Album} actor={@current_user}>
    <:field :let={album} name="title" sort filter search>{album.title}</:field>
    <:field :let={album} name="artist.name" sort>{album.artist.name}</:field>
    <:field :let={album} name="release_date" label="Released" sort filter>
      {album.release_date}
    </:field>
  </Cinder.Next.collection>
  ```

  It reads with the resource's primary read action, as the `actor`, and loads what each
  `<:field>` names, relationships included. It's a LiveComponent, so it goes in a LiveView.

  [INSERT LVATTRDOCS]

  ## Fields

  ```heex
  <:field :let={album} name="artist.name" label="Band">{album.artist.name}</:field>
  <:field name="genre" filter column={false} />
  ```

  A `<:field>` names an attribute, calculation or aggregate, or a path through
  relationships (`artist.name`) or embedded resources (`details__label`), and Cinder
  loads it. Its column's heading is its `label`, or the humanised name ("Artist > Name"),
  and its cells are its content, given each record with `:let`. A field with
  `column={false}` has no column, so no content, but can still be filtered or searched.
  Each field is declared once. Without a table (see Layouts), no field has content.

  ### Row actions

  ```heex
  <:row_action :let={album}>
    <.link navigate={~p"/albums/\#{album}"}>Show</.link>
  </:row_action>
  <:row_action :let={album}>
    <.link navigate={~p"/albums/\#{album}/edit"}>Edit</.link>
  </:row_action>
  ```

  Each `<:row_action>` is given the record, and they all go in each table row's last
  cell, headed "Actions". They're not a column: they can't be sorted, filtered or
  searched. A grid or a list has none, as its `<:item>` can hold its own.

  ## Layouts

  ```heex
  <Cinder.Next.collection id="albums" resource={MyApp.Album} layout={:grid}>
    <:field name="title" sort filter />
    <:field name="artist.name" />
    <:item :let={album}>
      <h3>{album.title}</h3>
      <p>{album.artist.name}</p>
    </:item>
  </Cinder.Next.collection>
  ```

  `layout` is `:table` by default, or `:grid` or `:list`, which show each record's
  `<:item>`. A grid and a list are the same list of items until they're styled. Their
  fields only declare what can be sorted, filtered and searched, and every field is
  loaded, as the `<:item>` can show any of them. With no headings to click, they sort
  from a select (see Sorting), and with `selectable`, each item has a checkbox, with
  one above the items for the page.

  ```heex
  <Cinder.Next.collection id="albums" resource={MyApp.Album} layout={[:table, :grid]}>
    <:field :let={album} name="title" sort filter>{album.title}</:field>
    <:field :let={album} name="artist.name">{album.artist.name}</:field>
    <:item :let={album}>
      <h3>{album.title}</h3>
      <p>{album.artist.name}</p>
    </:item>
  </Cinder.Next.collection>
  ```

  A list of layouts can be switched between, with a button each, starting on the first.
  The sort, filters, page and selection stay as they are, and nothing is read again.

  `layout` decides what's needed: with a table, each field has content or is
  `column={false}`, and without one, a field with content is an error, as it would
  never show. An `<:item>` needs a grid or a list, and a grid or a list needs one.

  Each row and item carries its record's primary key, as text, in `data-item-id`,
  whether or not anything can be selected. That's in the page's HTML even when no
  field shows it, so mind a primary key that's private, like an email address. A
  resource whose primary key isn't one attribute gets no `data-item-id`. Tests can
  find a record whatever the layout or sort:

  ```elixir
  assert has_element?(view, ~s(#albums [data-item-id="\#{album.id}"]), "Abbey Road")
  ```

  `item_class` gives each row and item a class, as HEEx's `class` takes it, or from
  a function given the record, such as `item_class={&(&1.genre == :jazz && "jazz")}`.

  ## Sorting

  ```heex
  <Cinder.Next.collection id="albums" resource={MyApp.Album} sort={[mode: :exclusive]}>
    <:field :let={album} name="title" sort>{album.title}</:field>
    <:field :let={album} name="release_date" sort={[cycle: [:desc, :asc]]}>
      {album.release_date}
    </:field>
  </Cinder.Next.collection>
  ```

  Clicking a sortable column's heading steps through its `cycle`: ascending, descending,
  then unsorted, by default. A cycle without `nil` is never unsorted, so the collection
  starts sorted by that column. The collection also starts with its query's own sorts.

  By default (`mode: :additive`), the column clicked last is the main sort, and the
  ones clicked before it break ties. With `mode: :exclusive`, it's the only sort.

  A grid or a list has no headings, so it sorts from a "Sort by" select instead, of
  each direction in each sortable field's `cycle`. Choosing one replaces the sort, in
  either mode. `label` names the select.

  `then` puts what a field's sort leaves tied in a set order:

  ```heex
  <:field :let={stop} name="position" sort={[then: ["inserted_at"]]}>{stop.position}</:field>
  ```

  While the field is sorted, its tiebreakers go after the whole sort, in the field's
  direction, so they only order the records that sort leaves tied. A tiebreaker that's
  already in the sort keeps its own place and direction. Tiebreakers needn't be
  declared fields, and they're only in the query, never in the URL or the controls.

  ## Filters

  ```heex
  <:field :let={album} name="title" filter>{album.title}</:field>
  <:field name="genre" filter={[type: :radio_group, label: "Style", prompt: "Any"]} column={false} />
  ```

  Each filtered field gets a control above the table. Its type is inferred from the
  field (text for a string, a select of an enum's values, a date range for a date), or
  given as `type`. Its label is the column's, or `label`, and any other keys are the
  type's own options. Changing a filter goes back to the first page.

  ## Search

  ```heex
  <Cinder.Next.collection id="albums" resource={MyApp.Album} search={[placeholder: "Title or artist"]}>
    <:field :let={album} name="title" search>{album.title}</:field>
    <:field name="artist.name" search column={false} />
  </Cinder.Next.collection>
  ```

  The collection has a search box when any field has `search`. A record matches when
  any searchable field contains the text, ignoring case. To search another way, give
  `search={[fn: &MyApp.Search.albums/3]}`: it's called with the `Ash.Query`, the
  searchable fields (`%{name: "artist.name", expr: ...}`, with an Ash expression for
  each) and the text, and returns the query. Give a named function, as here, rather
  than one written in the template: a new search function could find other records,
  so the collection goes back to the first page and clears the selection, and one
  written in the template is new each time the collection renders.

  ## Pagination

  ```heex
  <Cinder.Next.collection
    id="albums"
    resource={MyApp.Album}
    pagination={[mode: :keyset, size: 10, size_options: [10, 25, 50]]}
  >
  ```

  A collection pages when its read action can: by offset if it can, or else by keyset,
  25 records a page. Offset pages show "Page 2 of 13" when the action can count. An
  action that can't page shows every record, and giving `pagination` for it, or a mode
  it can't page by, is an error.

  With `size_options`, the user can choose how many records a page shows, starting
  at `size`, which must be one of them. Choosing goes back to the first page, and
  keeps the selection.

  `config :cinder, default_pagination: [size: 50, size_options: [25, 50, 100]]` sets
  both for every collection. A collection that gives either one uses neither of the
  app's.

  A page past the last with records, from an old link or after a bulk action deleted
  its records, shows the last page with records instead.

  ## Empty, loading and errors

  ```heex
  <Cinder.Next.collection id="albums" resource={MyApp.Album}>
    <:field :let={album} name="title" filter>{album.title}</:field>
    <:field name="genre" filter column={false} />
    <:empty :let={empty}>
      <%= if empty.filtered? do %>
        No albums match.
        <.link navigate={~p"/albums/new?\#{Map.take(empty.filters, ["title", "genre"])}"}>
          Add one
        </.link>
      <% else %>
        No albums yet.
      <% end %>
    </:empty>
  </Cinder.Next.collection>
  ```

  When a read finds no records, the collection says so, or shows `<:empty>` instead,
  given what's applied:

    * `filtered?` - whether a filter or the search is applied
    * `search` - the search text, `""` when there's none
    * `filters` - each applied filter's value, by field name (`"jazz"`,
      `%{min: "10", max: ""}`)
    * `arguments` - each read action argument's value, by its name, the same way.
      Arguments aren't filtering: the action needs them.

  ```heex
  <Cinder.Next.collection id="albums" resource={MyApp.Album} initial_load={:sync}>
  ```

  Records are read in the background, after the page renders: it says it's loading,
  and the records shown stay until the new ones arrive. With `initial_load={:sync}`,
  the first page is read before the page renders, so it's in the page's HTML;
  `config :cinder, default_initial_load: :sync` does that for every collection. In
  tests with `config :ash, disable_async?: true`, every read is done before the page
  renders.

  If a read fails, the records shown are cleared, and the user is told, with a button
  to try again. The collection stays on the same page.

  To show your own, give `<:loading>`, or `<:error>`, which is given `retry`, a JS
  command that reads again:

  ```heex
  <Cinder.Next.collection id="albums" resource={MyApp.Album}>
    <:field :let={album} name="title">{album.title}</:field>
    <:loading><.spinner /> Fetching albums...</:loading>
    <:error :let={error}>
      Albums couldn't be loaded.
      <button type="button" phx-click={error.retry}>Try again</button>
    </:error>
  </Cinder.Next.collection>
  ```

  ## Keeping it in the URL

  ```elixir
  defmodule MyAppWeb.AlbumsLive do
    use MyAppWeb, :live_view
    use Cinder.UrlSync

    def render(assigns) do
      ~H\"""
      <Cinder.Next.collection id="albums" resource={MyApp.Album} url_state={@url_state}>
        <:field :let={album} name="title" sort filter>{album.title}</:field>
      </Cinder.Next.collection>
      \"""
    end
  end
  ```

  With `use Cinder.UrlSync` and `url_state={@url_state}`, the sort, filters, search,
  argument values, page, page size and layout are kept in the URL, so they can be bookmarked and shared,
  and back and forward work. The app's own params are kept. For now, only one
  collection on a page can be kept in the URL.

  ## Read action arguments

  ```heex
  <Cinder.Next.collection id="albums" resource={MyApp.Album} action={:by_genre}>
    <:field :let={album} name="title">{album.title}</:field>
    <:argument name="genre" input={[prompt: "Choose a genre"]} />
  </Cinder.Next.collection>
  ```

  Each `<:argument>` gets an input above the filters for the read action's argument,
  its type inferred as a filter's is. Name the action with `action`, rather than in a
  prepared `query`, for its arguments to be given. While a required argument has no
  value, nothing is read. A value the action can't use shows Ash's message under the
  input. `param` gives the argument another name in the form and the URL, for one
  that's taken (by a field, or one of the collection's own params, such as `search`).

  Ash's messages are in English, with their values filled in. To translate them as
  your forms' are, give `translate_error` a function taking `{message, vars}`, such as
  the one Phoenix generates, or set it for every collection:

  ```elixir
  config :cinder, translate_error: &MyAppWeb.CoreComponents.translate_error/1
  ```

  In `config.exs`, it must be a named function (`&Module.function/1`), as a release
  can't store any other.

  ## The query

  ```heex
  <Cinder.Next.collection
    id="albums"
    resource={MyApp.Album}
    actor={@current_user}
    on_query_change={:albums_query}
  >
    <:field :let={album} name="title" filter search>{album.title}</:field>
  </Cinder.Next.collection>
  ```

  `on_query_change` sends the LiveView `{name, %{query:, count:, component_id:}}` after
  each read. `query` is the `Ash.Query` read, with its filters, search, sort, action
  and arguments but not its paging, for reading every matching record: for an export,
  say. `count` is how many matched, when the collection counts them, or `nil`.
  Nothing is sent when a read fails.

  ```elixir
  def handle_info({:albums_query, %{query: query}}, socket) do
    {:noreply, assign(socket, albums_query: query)}
  end

  def handle_event("export", _params, socket) do
    albums =
      socket.assigns.albums_query
      |> Ash.stream!(actor: socket.assigns.current_user, allow_stream_with: :full_read)
      |> Enum.to_list()

    # ...turn them into a CSV and send it to the user
    {:noreply, socket}
  end
  ```

  Stream it, as a paginated action's query reads one page at a time (or, with paging
  required, as Ash's is by default, raises without one). Read it with the same
  `actor`, `tenant` or `scope` you gave the collection.

  ## Selection

  ```heex
  <Cinder.Next.collection
    id="albums"
    resource={MyApp.Album}
    selectable={&(&1.genre != :classical)}
    on_selection_change={:albums_selected}
  >
  ```

  With `selectable`, each row gets a checkbox, and the heading's selects the page (in a
  grid or a list, each item's, and one above the items). A function says which records
  can be. Records are told apart by their primary key,
  which must be a single attribute. The selection stays through paging, sorting,
  filtering and search, so it can include records that aren't shown. A new argument
  value clears it, as it changes what's read.

  `on_selection_change` sends the LiveView
  `{name, %{selected_ids: MapSet, selected_count:, all_matching?:, excluded_ids: MapSet, component_id:}}`,
  with the ids as strings, each time the selection changes. With all matching selected
  (below), `selected_ids` is empty and `excluded_ids` holds the records unticked since.

  ### Selecting everything matching

  Once every record on the page is selected and more match, the bar offers "Select
  all 120 matching": every record the filters and search match, on every page.
  Unticking a record then leaves it out. It's offered only when the collection counts
  its records (offset pages, with an action that can count) and every record can be
  selected (`selectable={true}`, as a function can't be asked about records not read).

  It replaces what was selected before, so a record selected and then filtered out
  isn't included. A change to the filters, search or an argument ends it; sorting and
  paging don't. A bulk action runs on what matches when it runs, so a record that
  starts or stops matching in between is in or out.

  ## Bulk actions

  ```heex
  <Cinder.Next.collection
    id="albums"
    resource={MyApp.Album}
    selectable
    on_bulk_action_result={:bulk_action_done}
  >
    <:field :let={album} name="title">{album.title}</:field>
    <:bulk_action action={:remaster} />
    <:bulk_action action={:destroy} label="Delete" confirm="Delete {count} albums?" />
    <:bulk_action name="export" action={&MyApp.Exports.albums/2} />
  </Cinder.Next.collection>
  ```

  Each bulk action gets a button in a bar above the table, for the selected records.
  `action` is an update or destroy action, or a function given an `Ash.Query` for the
  selected records and the options a code interface takes (`actor`, `tenant`, `scope`,
  and `action_opts` as `bulk_options`). It runs within what the collection reads (its
  query, action, argument values, actor, tenant and scope), but not its filters or
  search, which only hide records: a selected record they hide is still acted on.
  With all matching selected, it runs on what the filters and search match.

  After a success, or a partial success, the selection is cleared and the records are
  read again. After an error the selection is kept, to try again.

  ### The result

  `on_bulk_action_result` sends the LiveView
  `{name, %{bulk_action:, status:, selected_count:, result:, errors:, component_id:}}`.
  `status` is `:success`, `:partial_success` (some records failed, and the rest
  changed) or `:error`. Cinder doesn't show the user anything after a failure, so show
  it from here:

  ```elixir
  def handle_info({:bulk_action_done, %{status: :success}}, socket) do
    {:noreply, put_flash(socket, :info, "Done")}
  end

  def handle_info({:bulk_action_done, %{bulk_action: name}}, socket) do
    {:noreply, put_flash(socket, :error, "\#{name} didn't work for every album")}
  end
  ```

  `selected_count` is how many records were selected, not how many changed: a selected
  record the read no longer reaches is skipped. For how many changed, give the action
  `action_opts={[return_records?: true]}` and count `result.records`.

  ### Confirming

  An action with a `confirm` asks first, in a modal `<dialog>`, with `{count}` filled
  in. The modal needs [Cinder's hooks](getting-started.md#by-hand) registered: without
  them, the question shows in place. A confirm less than 500ms after the question shows
  is ignored, as a slow double click on the action. To change that:

  ```elixir
  config :cinder, bulk_action_confirm_delay: 300
  ```

  To ask with your own component, give it as `bulk_action_confirm`, or for every
  collection:

  ```elixir
  config :cinder, bulk_action_confirm: &MyAppWeb.Confirm.bulk_action/1
  ```

  It's given `id`, `name`, `label`, `message` (the `confirm`, with `{count}` filled
  in), `count`, and `confirm` and `cancel` (commands for `phx-click`):

  ```elixir
  def bulk_action(assigns) do
    ~H\"""
    <div id={@id} role="alertdialog" aria-label={@label}>
      <p>{@message}</p>
      <button type="button" phx-click={@cancel}>Cancel</button>
      <button type="button" phx-click={@confirm}>{@label}</button>
    </div>
    \"""
  end
  ```
  """
  # Runs on every parent render, so it only hands everything on: the collection
  # works out what's changed. The id is checked here, as the LiveComponent can't
  # exist without one.
  def collection(assigns) do
    if !assigns[:id] do
      raise ArgumentError, "<Cinder.Next.collection> needs an `id`, unique on the page"
    end

    ~H"""
    <.live_component
      module={Cinder.Next.Collection}
      id={@id}
      options={
        assigns_to_attributes(assigns, [
          :field,
          :argument,
          :bulk_action,
          :item,
          :row_action,
          :empty,
          :loading,
          :error
        ])
      }
      fields={@field}
      arguments={@argument}
      bulk_actions={@bulk_action}
      item_slot={@item}
      row_action_slot={@row_action}
      empty_slot={@empty}
      loading_slot={@loading}
      error_slot={@error}
    />
    """
  end
end
