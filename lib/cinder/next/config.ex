# SPDX-FileCopyrightText: 2026 Cinder contributors <https://github.com/sevenseacat/cinder/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule Cinder.Next.Config do
  @moduledoc false
  # What a collection's template declares, built into what it runs from: where its
  # records come from, its columns, and its fields for the engine. Each option is
  # checked by `Cinder.Next.Schema` first; this checks the rules about several
  # together. Any mistake is the developer's, so it raises.

  alias Cinder.Engine
  alias Cinder.Next.Schema
  alias Cinder.Params
  alias Cinder.UrlManager

  # `layouts` are how the records can show (`:table`, `:grid` or `:list`), to switch
  # between when there are several, and `layout` the first, the one shown to start.
  # The actor, tenant and scope are kept as given: Ash applies its own precedence.
  # `sort` is the mode, the label of a layout without headings, the default (the
  # sort the collection starts with), and the choices such a layout offers.
  # `filters` are the filter controls: the column map their type renders from (with
  # the column's label), and the type's module.
  # `search` is the search box's options, or `nil` when no field is searchable.
  # `pagination` is the mode, the page size, the sizes the user can choose from (only
  # it, if none were given) and whether to count, or `nil` when the action doesn't
  # page.
  # `action` is the read action's name, and `arguments` the ones the user gives
  # values for. `argument_inputs` are their controls, as `filters` are.
  # `selectable` is as given (`false`, `true` or a function), and `primary_key` the
  # attribute records are told apart by, or `nil` when no one attribute is.
  # `item_class` is as given: a class, or a function given each record.
  # `bulk_actions` are what can run on the selected records, each with its name (in
  # events), label and confirmation, and the engine's `Cinder.Engine.BulkAction`.
  defstruct [
    :source,
    :action,
    :actor,
    :tenant,
    :scope,
    :primary_key,
    :on_selection_change,
    :on_bulk_action_result,
    :on_query_change,
    :bulk_action_confirm,
    :translate_error,
    :initial_load,
    :item_class,
    selectable: false,
    layout: :table,
    layouts: [:table],
    columns: [],
    fields: [],
    filters: [],
    arguments: [],
    argument_inputs: [],
    bulk_actions: [],
    query_opts: [],
    search: nil,
    pagination: nil,
    sort: %{mode: :additive, label: nil, default: [], choices: []}
  ]

  @doc """
  The parts of the declarations that decide the config. A `<:field>`'s inner block
  closes over the parent's assigns, so it's new on every render, and is left out
  (only whether there is one counts), as is the `<:item>`, and `url_state`, which is
  the user's state rather than the config.
  """
  def declarations(options, field_slots, argument_slots, bulk_action_slots, item?) do
    fields =
      Enum.map(field_slots, &Map.update(&1, :inner_block, nil, fn block -> block != nil end))

    {Keyword.delete(options, :url_state), fields, argument_slots, bulk_action_slots, item?}
  end

  @doc """
  Whether two configs read the same records, given the same query, so a rebuild can
  keep the page and the selection. A new search function could find others, so it
  counts. A bulk action's function or `selectable` doesn't: one written in the
  template closes over the parent's assigns, so it's new on every render. The docs
  ask for a named search function for the same reason.
  """
  def same_records?(%__MODULE__{} = old, %__MODULE__{} = new) do
    keys = [:source, :action, :actor, :tenant, :scope, :query_opts]

    Map.take(old, keys) == Map.take(new, keys) and old.search[:fn] == new.search[:fn] and
      old.pagination[:mode] == new.pagination[:mode]
  end

  @doc """
  Whether the same search and filter values match the same records under both: the
  same fields searched, each filtered the same way.
  """
  def same_matching?(%__MODULE__{} = old, %__MODULE__{} = new), do: matching(old) == matching(new)

  defp matching(config) do
    for field <- config.fields, field.searchable? or field.filter != nil, into: %{} do
      {field.name, {field.searchable?, field.filter}}
    end
  end

  @doc """
  The collection's URL params for its layout, besides the engine's: `layout`, when
  there are layouts to switch between.
  """
  def layout_params([_, _ | _]), do: ["layout"]
  def layout_params(_layouts), do: []

  @doc """
  The key a row or item is told apart by: its primary key, as a string, or without a
  primary key of one attribute, its `index` on the page (LiveView's own default, as
  a repeated key raises).
  """
  def item_key(config, record, index), do: item_id(config, record) || index

  @doc """
  A record's primary key, as a string, or `nil` without a primary key of one
  attribute. Only from the record, so a row that moves isn't sent again.
  """
  def item_id(%__MODULE__{primary_key: nil}, _record), do: nil
  def item_id(%__MODULE__{primary_key: key}, record), do: to_string(Map.fetch!(record, key))

  @doc "A row or item's class, from `item_class`: as given, or the function's for `record`."
  def item_class(%__MODULE__{item_class: class}, record) when is_function(class, 1) do
    class.(record)
  end

  def item_class(%__MODULE__{item_class: class}, _record), do: class

  def build(options, field_slots, argument_slots, bulk_action_slots, item?) do
    # The schema fills in the page size, so whether `pagination` was given is asked first
    paginate? = options[:pagination] not in [nil, []]
    options = options |> with_app_defaults() |> Schema.validate_collection!()
    source = source!(options[:resource], options[:query])
    action = action!(source, options)

    declared =
      field_slots
      |> Enum.with_index(1)
      |> Enum.map(&declare!/1)
      |> once_each!()
      |> shown!(options, item?)

    fields = Enum.map(declared, &field!(source, &1))
    declared = Enum.zip_with(declared, fields, &labelled/2)
    columns = Enum.filter(declared, & &1.column?)
    arguments = arguments!(source, action, argument_slots, declared, options[:layout])

    %__MODULE__{
      source: source,
      action: action,
      arguments: Enum.map(arguments, &elem(&1, 0)),
      argument_inputs: Enum.map(arguments, &argument_input/1),
      columns: columns,
      fields: fields,
      filters: filters(fields, declared),
      search: search(options[:search], declared),
      pagination: pagination!(source, action, options, paginate?),
      actor: options[:actor],
      tenant: options[:tenant],
      scope: options[:scope],
      query_opts: options[:query_opts] || [],
      selectable: options[:selectable],
      layout: hd(options[:layout]),
      layouts: options[:layout],
      item_class: options[:item_class],
      initial_load: options[:initial_load],
      primary_key: primary_key!(source, options),
      on_selection_change: options[:on_selection_change],
      on_bulk_action_result: options[:on_bulk_action_result],
      on_query_change: options[:on_query_change],
      bulk_action_confirm: options[:bulk_action_confirm],
      translate_error: options[:translate_error],
      bulk_actions: bulk_actions!(source, bulk_action_slots, options),
      sort: %{
        mode: options[:sort][:mode] || :additive,
        label: options[:sort][:label],
        default: default_sort(source, fields, columns),
        choices: sort_choices(declared)
      }
    }
  rescue
    # Raised at mount, after the parent rendered, so no line of the app's template is
    # in the stacktrace: every message names the collection, as nothing else would
    error in ArgumentError ->
      collection = ~s(<Cinder.Next.collection id="#{options[:id]}">)
      separator = if String.starts_with?(error.message, "<:"), do: " ", else: ": "
      reraise ArgumentError, collection <> separator <> error.message, __STACKTRACE__
  end

  # The app's defaults (its confirm component, how errors are translated, when the
  # first page is read), unless the collection gives its own, checked as the
  # collection's would be. With neither (`nil`, which the schema drops as not given),
  # Cinder's own is used.
  defp with_app_defaults(options) do
    if Application.get_env(:cinder, :default_page_size) do
      raise ArgumentError,
            "`config :cinder, default_page_size:` is now `default_pagination:`, " <>
              "as `[size: 25, size_options: [10, 25, 50]]`"
    end

    defaults = [
      bulk_action_confirm: Application.get_env(:cinder, :bulk_action_confirm),
      translate_error: Application.get_env(:cinder, :translate_error),
      initial_load: Application.get_env(:cinder, :default_initial_load)
    ]

    defaults
    |> Keyword.merge(options, fn _key, default, given -> given || default end)
    |> with_default_page_size()
  end

  # The app's `size` and `size_options` go together, so a collection that gives
  # either is never checked against options it didn't write
  # (anything but a keyword list is left for the schema to reject)
  defp with_default_page_size(options) do
    # Only `nil` is not given: `false` must reach the schema as given, to be rejected
    pagination = if is_nil(options[:pagination]), do: [], else: options[:pagination]

    if Keyword.keyword?(pagination) and Keyword.take(pagination, [:size, :size_options]) == [] do
      app =
        Keyword.take(Application.get_env(:cinder, :default_pagination, []), [:size, :size_options])

      Keyword.put(options, :pagination, Keyword.merge(app, pagination))
    else
      options
    end
  end

  # A `<:field>` declares its field, so a second one for a name would contradict it
  defp once_each!(declared) do
    names = Enum.map(declared, & &1.field)

    case names -- Enum.uniq(names) do
      [] ->
        declared

      [name | _] ->
        raise ArgumentError,
              ~s(<:field name="#{name}"> is declared twice: each field is declared once)
    end
  end

  # Only selection needs a primary key of one attribute: rows and items do without
  defp primary_key!(source, options) do
    case {options[:selectable], Engine.primary_key(source)} do
      {_selectable, {:ok, key}} ->
        key

      {false, {:error, _message}} ->
        nil

      {_selectable, {:error, message}} ->
        raise ArgumentError, "`selectable` can't be used: " <> message
    end
  end

  # Events name the action, rather than giving its place, so one behind an `:if`
  # can't change which runs
  defp bulk_actions!(source, slots, options) do
    bulk_actions = Enum.map(slots, &bulk_action!(source, &1))

    if bulk_actions != [] and options[:selectable] == false do
      raise ArgumentError,
            "bulk actions run on the " <>
              "selected records, so need `selectable`"
    end

    names = Enum.map(bulk_actions, & &1.name)

    case names -- Enum.uniq(names) do
      [] ->
        bulk_actions

      [name | _] ->
        raise ArgumentError,
              ~s(<:bulk_action name="#{name}"> is declared twice: ) <>
                "give each bulk action its own `name`"
    end
  end

  defp bulk_action!(source, slot) do
    attributes = Schema.validate_bulk_action!(slot)
    action = attributes[:action]
    declaration = Schema.bulk_action_declaration(slot)

    if slot[:inner_block] do
      raise ArgumentError,
            "#{declaration} takes no content: give its button's text as `label`, " <>
              ~s(as in <:bulk_action label="Delete" />)
    end

    name =
      cond do
        attributes[:name] ->
          attributes[:name]

        is_function(action) ->
          raise ArgumentError, "#{declaration} runs a function, so needs a `name` to go by"

        true ->
          to_string(action)
      end

    case Engine.bulk_action(source, action) do
      {:ok, bulk_action} ->
        action_opts = attributes[:action_opts] || []
        check_action_opts!(action_opts, Engine.bulk_action_opts(bulk_action), declaration)

        %{
          name: name,
          label: attributes[:label] || humanize(name),
          confirm: attributes[:confirm],
          action: bulk_action,
          action_opts: action_opts
        }

      {:error, message} ->
        raise ArgumentError, "#{declaration}: #{message}"
    end
  end

  # Checking fills in Ash's defaults, which are Ash's to apply, so the options are
  # only checked, and kept as given
  defp check_action_opts!(_action_opts, nil, _declaration), do: :ok

  defp check_action_opts!(action_opts, schema, declaration) do
    # The schema would only call these unknown
    case Enum.find(Keyword.keys(action_opts), &(&1 in [:actor, :tenant, :scope])) do
      nil ->
        :ok

      key ->
        raise ArgumentError,
              "#{declaration}: give `#{key}` as the collection's own attribute, not in `action_opts`"
    end

    case Spark.Options.validate(action_opts, schema) do
      {:ok, _validated} -> :ok
      {:error, error} -> raise ArgumentError, "#{declaration}: #{Exception.message(error)}"
    end
  end

  defp action!(source, options) do
    case Engine.read_action(source, options[:action]) do
      {:ok, action} ->
        action

      {:error, message} ->
        raise ArgumentError, message
    end
  end

  # Each argument with its input's label
  defp arguments!(source, action, argument_slots, declared, layouts) do
    Enum.each(argument_slots, &argument_without_content!/1)

    argument_slots
    |> Enum.map(&Schema.validate_argument!/1)
    |> tap(&arguments_once!/1)
    |> tap(&params_unclashed!(&1, declared, layouts))
    |> Enum.map(fn attributes ->
      input = attributes[:input]

      declared = %Engine.Argument{
        name: attributes[:name],
        param: attributes[:param],
        input: Map.new(Keyword.take(input, [:type, :options]))
      }

      {argument!(source, action, declared), input[:label] || humanize(attributes[:name])}
    end)
  end

  # An argument's input shares the form and the URL with the fields' filters, the
  # collection's own params and the other arguments, so its param can't be one of
  # theirs. An argument's name can't be changed, so its param can be.
  defp params_unclashed!(arguments, declared, layouts) do
    shared = " in the form and the URL"
    own = Params.own_keys() ++ layout_params(layouts)

    taken =
      Map.new(own, &{&1, ~s(the collection's own URL param "#{&1}")})
      |> Map.merge(Map.new(declared, &{&1.field, ~s(<:field name="#{&1.field}">) <> shared}))

    Enum.reduce(arguments, taken, fn attributes, taken ->
      name = attributes[:name]
      param = attributes[:param] || name

      if clash = taken[param] do
        raise ArgumentError,
              ~s(<:argument name="#{name}"> clashes with #{clash}: ) <>
                "give it another name there with `param`"
      end

      Map.put(taken, param, ~s(<:argument name="#{name}">) <> shared)
    end)
  end

  # Content would be ignored, and as a new closure on every render, would rebuild
  # the config
  defp argument_without_content!(slot) do
    if slot[:inner_block] do
      raise ArgumentError,
            ~s(<:argument name="#{slot[:name]}"> takes no content: give its input with ) <>
              ~s(`input`, as in <:argument name="#{slot[:name]}" ) <>
              ~s(input={[label: "#{humanize(slot[:name])}"]} />)
    end
  end

  defp arguments_once!(arguments) do
    names = Enum.map(arguments, & &1[:name])

    case names -- Enum.uniq(names) do
      [] ->
        :ok

      [name | _] ->
        raise ArgumentError,
              ~s(<:argument name="#{name}"> is declared twice: each argument is declared once)
    end
  end

  defp argument!(source, action, argument) do
    case Engine.argument(source, action, argument) do
      {:ok, argument} -> argument
      {:error, message} -> raise ArgumentError, message
    end
  end

  defp argument_input({argument, label}) do
    column = %{Engine.Argument.to_column_map(argument) | label: label}
    %{column: column, module: argument.input.module}
  end

  # A label or placeholder not given stays `nil`: its default is translated when
  # rendered, in the user's locale
  defp search(options, declared) do
    if Enum.any?(declared, & &1.search?) do
      %{label: options[:label], placeholder: options[:placeholder], fn: options[:fn]}
    end
  end

  # Paged if the action can be, by offset if it can. Asking for pagination it can't
  # do is a mistake, as it is in Ash; by default, it just reads every record.
  # Keyset pages have no number to show a total against, so aren't counted (yet).
  defp pagination!(source, action, options, paginate?) do
    modes = if mode = options[:pagination][:mode], do: [mode], else: [:offset, :keyset]

    case first_mode(source, action, modes) do
      {:ok, mode, %{count?: count?}} ->
        %{
          mode: mode,
          size: options[:pagination][:size],
          size_options: size_options!(options),
          count?: mode == :offset and count?
        }

      {:error, message} when paginate? ->
        raise ArgumentError, "`pagination` can't be used: " <> message

      {:error, _message} ->
        nil
    end
  end

  # Only `size` when there's nothing to choose from
  defp size_options!(options) do
    size = options[:pagination][:size]
    size_options = options[:pagination][:size_options] || [size]

    if size not in size_options do
      raise ArgumentError,
            "`pagination`'s `size` (#{size}) " <>
              "must be one of its `size_options` (#{inspect(size_options, charlists: :as_lists)})"
    end

    size_options
  end

  # The first mode the action can page by, or the last one's error
  defp first_mode(source, action, [mode | rest]) do
    case {Engine.pagination(source, action, mode), rest} do
      {{:ok, can}, _rest} -> {:ok, mode, can}
      {error, []} -> error
      {_error, rest} -> first_mode(source, action, rest)
    end
  end

  # The fields are built from the declared ones one for one, so they pair up in order
  defp filters(fields, declared) do
    for {%Engine.Field{filter: %{module: module}} = field, %{filter: filter}} <-
          Enum.zip(fields, declared) do
      %{column: %{Engine.Field.to_column_map(field) | label: filter.label}, module: module}
    end
  end

  # The source query's sorts the collection can show, then each column that's always
  # sorted (its cycle has no `nil`) and isn't yet, in its first direction. Only
  # columns: a field that isn't one has no heading to show its sort.
  defp default_sort(source, fields, columns) do
    from_query = Engine.query_sorts(source, fields)

    always_sorted =
      for %{sort: %{cycle: cycle}, field: field} <- columns,
          nil not in cycle,
          !List.keymember?(from_query, field, 0),
          do: {field, hd(cycle)}

    Enum.uniq_by(from_query ++ always_sorted, &elem(&1, 0))
  end

  # What a layout without headings offers to sort by: each direction in each sortable
  # field's cycle, `column={false}` ones included. Choosing another is how to stop
  # sorting by one, so `nil` isn't offered. Each value is written as in the URL.
  defp sort_choices(declared) do
    for %{sort: %{cycle: cycle}, field: field, label: label} <- declared,
        direction <- cycle,
        direction != nil do
      value = UrlManager.encode_sort([{field, direction}])
      %{value: value, field: field, direction: direction, label: label}
    end
  end

  defp source!(nil, nil), do: raise(ArgumentError, "a collection needs a `resource` or a `query`")
  defp source!(resource, nil), do: resource
  defp source!(nil, query), do: query

  defp source!(_resource, _query) do
    raise ArgumentError, "give a collection a `resource` or a `query`, not both"
  end

  # 0.18's action column was a `<:col>` with no field. With no name to go by, it's
  # found by its number among the fields, and its label if it has one.
  defp declare!({slot, number}) do
    if !slot[:name] do
      label = if is_binary(slot[:label]) and slot[:label] != "", do: slot[:label]

      raise ArgumentError,
            "<:field> ##{number}#{label && ~s| (label="#{label}")|} " <>
              "is missing its required `name` attribute. " <>
              "For links or buttons on each row, use <:row_action :let={record}> instead."
    end

    attributes = Schema.validate_field!(slot)

    %{
      field: attributes[:name],
      content?: slot[:inner_block] != nil,
      label: attributes[:label],
      column?: attributes[:column],
      sort: declared_sort(attributes[:sort], attributes[:name]),
      search?: attributes[:search],
      filter: declared_filter(attributes[:filter])
    }
  end

  # Which fields are columns, and which are loaded to be shown, from the layouts. A
  # table's fields are columns: one without content must say it isn't, so a
  # forgotten inner block is an error rather than a missing column. Content outside a
  # column (without a table, or `column={false}`) would never show, so it's an error
  # too. A grid or a list shows the `<:item>`, which may show any field, so every one
  # is loaded; an `<:item>` with neither would never show.
  defp shown!(declared, options, item?) do
    layouts = options[:layout]
    attr = layout_attr(layouts)
    table? = :table in layouts
    cards? = Enum.any?(layouts, &(&1 != :table))

    cond do
      cards? and !item? ->
        raise ArgumentError, "#{attr} shows each record's <:item>, so needs one"

      item? and !cards? ->
        raise ArgumentError,
              "#{attr} has no grid or list to show each record's <:item> in: " <>
                "list one too, as in layout={[:table, :grid]}"

      table? ->
        Enum.each(declared, &content!/1)

        if !Enum.any?(declared, &(&1.column? and &1.content?)) do
          raise ArgumentError,
                "a table needs a column: give a <:field> content, " <>
                  "or show each record's <:item> with layout={:grid}"
        end

      true ->
        Enum.each(declared, &no_content!(&1, attr))
    end

    Enum.map(declared, fn declared ->
      column? = table? and declared.column?
      Map.merge(declared, %{column?: column?, load?: column? or item?})
    end)
  end

  # As the developer wrote it, unless as strings
  defp layout_attr([layout]), do: "layout={#{inspect(layout)}}"
  defp layout_attr(layouts), do: "layout={#{inspect(layouts)}}"

  defp no_content!(%{content?: true, field: name}, attr) do
    raise ArgumentError,
          ~s(<:field name="#{name}"> has content, but only a table shows it, and #{attr} has none)
  end

  defp no_content!(_declared, _attr), do: :ok

  defp content!(%{column?: true, content?: false, field: name}) do
    raise ArgumentError,
          ~s(<:field name="#{name}"> needs content, such as ) <>
            ~s(<:field :let={record} name="#{name}">{record.#{name}}</:field>)
  end

  defp content!(%{column?: false, content?: true, field: name}) do
    raise ArgumentError,
          ~s(<:field name="#{name}" column={false}> has content, but no column to show it in)
  end

  defp content!(_declared), do: :ok

  defp declared_sort(nil, _name), do: nil

  # Without a direction it would never sort
  defp declared_sort(sort, name) do
    if Enum.all?(sort[:cycle], &is_nil/1) do
      raise ArgumentError,
            ~s(<:field name="#{name}">: a sort cycle needs a direction, got: #{inspect(sort[:cycle])})
    end

    %{cycle: sort[:cycle], then: sort[:then]}
  end

  # The type is left out when it isn't given, for `Engine.field/2` to infer
  defp declared_filter(nil), do: nil

  defp declared_filter(filter) do
    filter
    |> Keyword.take([:type, :options])
    |> Map.new()
    |> Map.put(:label, filter[:label])
  end

  # A label not given is the field's path, humanised ("Artist > Name"), and a
  # filter's is its field's
  defp labelled(declared, %Engine.Field{path: path}) do
    label = declared.label || Enum.map_join(path, " > ", &humanize/1)
    filter = declared.filter && Map.update!(declared.filter, :label, &(&1 || label))
    %{declared | label: label, filter: filter}
  end

  defp humanize(name) do
    name |> String.split("_") |> Enum.map_join(" ", &String.capitalize/1)
  end

  defp field!(source, declared) do
    field = %Engine.Field{
      name: declared.field,
      load?: declared.load?,
      sortable?: declared.sort != nil,
      then: (declared.sort && declared.sort.then) || [],
      searchable?: declared.search?,
      filter: declared.filter && Map.delete(declared.filter, :label)
    }

    case Engine.field(source, field) do
      {:ok, field} -> field
      {:error, message} -> raise ArgumentError, message
    end
  end
end
