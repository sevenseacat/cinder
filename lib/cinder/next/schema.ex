# SPDX-FileCopyrightText: 2026 Cinder contributors <https://github.com/sevenseacat/cinder/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule Cinder.Next.Schema do
  @moduledoc false
  # What each of a collection's options is: its type, whether it's required, and a
  # line on it, as `Spark.Options` schemas. The public docs are `Cinder.Next`'s. Only each option on its own: rules about
  # several options together are `Cinder.Next.Config`'s. Errors name the declaration
  # they're about.

  @collection [
    id: [type: :string, required: true, doc: "The collection's id, unique on the page."],
    resource: [type: {:spark, Ash.Resource}, doc: "The Ash resource to read (or give a `query`)."],
    query: [type: {:struct, Ash.Query}, doc: "The Ash query to read (or give a `resource`)."],
    action: [
      type: {:or, [:atom, :string]},
      doc:
        "The read action, if not the query's or the primary read. " <>
          "Give it here, not in the query, for its arguments to be given."
    ],
    actor: [type: :any, doc: "The actor to read as."],
    tenant: [type: :any, doc: "The tenant to read in."],
    scope: [
      type: {:protocol, Ash.Scope.ToOpts},
      doc: "An Ash scope. An `actor` or `tenant` given as well wins over the scope's, as in Ash."
    ],
    query_opts: [
      type: {:keyword_list, Cinder.Engine.read_opts()},
      doc: "More options for the read, as `Ash.read/2` takes them."
    ],
    layout: [
      type: {:custom, __MODULE__, :layouts, []},
      default: [:table],
      doc:
        "How the records show: a `:table` of the fields' columns, " <>
          "or a `:grid` or `:list` of each record's `<:item>`. " <>
          "A list of them can be switched between, starting on the first."
    ],
    item_class: [
      # `false` and `nil` are no class, as in HEEx, so `@flag && "class"` works
      type: {:or, [nil, {:literal, false}, :string, {:list, :any}, {:fun, 1}]},
      doc:
        "A class for each row and item: as HEEx's `class` takes it, " <>
          "or a function given the record that returns one."
    ],
    sort: [
      type:
        {:keyword_list,
         [
           mode: [
             type: {:in, [:additive, :exclusive]},
             default: :additive,
             doc: "Whether a column clicked adds to the sort (`:additive`) or replaces it."
           ],
           label: [
             type: :string,
             doc: "The sort's label in a grid or list (default: \"Sort by\")."
           ]
         ]},
      default: [],
      doc: "How the collection sorts."
    ],
    search: [
      type:
        {:keyword_list,
         [
           label: [type: :string, doc: "The search box's label. Defaults to \"Search\"."],
           placeholder: [
             type: :string,
             doc: "The search box's placeholder. Defaults to \"Search...\"."
           ],
           fn: [type: {:fun, 3}, doc: "Searches instead of a `contains` on each field."]
         ]},
      default: [],
      doc: "How the collection searches. It has a search box if any field is searchable."
    ],
    pagination: [
      type:
        {:keyword_list,
         [
           mode: [
             type: {:in, [:offset, :keyset]},
             doc: "`:offset` or `:keyset`. By default, offset if the read action can, or keyset."
           ],
           size: [type: :pos_integer, default: 25, doc: "How many records a page shows."],
           size_options: [
             type: {:list, :pos_integer},
             doc: "The sizes the user can choose from, `size` among them."
           ]
         ]},
      default: [],
      doc:
        "How the collection pages, if the read action can. " <>
          "Giving this for an action that can't page that way is an error."
    ],
    initial_load: [
      type: {:custom, __MODULE__, :one_of, [[:async, :sync]]},
      default: :async,
      doc:
        "When the first page is read: `:async`, after the page renders, or `:sync`, " <>
          "before, so it's in the page's HTML. Defaults to " <>
          "`config :cinder, default_initial_load:`, or `:async`."
    ],
    url_state: [
      type: {:or, [nil, :map]},
      doc:
        "The LiveView's `@url_state`, from `use Cinder.UrlSync`, " <>
          "to keep the sort, filters, search and page in the URL."
    ],
    selectable: [
      type: {:or, [:boolean, {:fun, 1}]},
      default: false,
      doc:
        "Whether records can be selected, with a box each: `true`, or a function " <>
          "given each record, for only some. Records are told apart by their primary key."
    ],
    on_selection_change: [
      type: :atom,
      doc: "A message to send the LiveView when the selection changes."
    ],
    on_bulk_action_result: [
      type: :atom,
      doc: "A message to send the LiveView when a bulk action has run."
    ],
    on_query_change: [
      type: :atom,
      doc: "A message to send the LiveView with each read's query, without paging."
    ],
    bulk_action_confirm: [
      type: {:fun, 1},
      doc: "A function component asking the user to confirm a bulk action."
    ],
    translate_error: [
      type: {:fun, 1},
      doc: "A function translating an error message, given `{message, vars}`."
    ]
  ]

  @directions [:asc, :desc, :asc_nils_first, :asc_nils_last, :desc_nils_first, :desc_nils_last]

  # Cinder's own keys in a `<:field>`'s `filter`. Any others are the filter type's
  # options, split off before Spark sees them.
  @filter [
    type: [type: :atom, doc: "The filter type. Inferred from the field if not given."],
    label: [type: :string, doc: "The control's label. Defaults to the column's."]
  ]

  # The same for an `<:argument>`'s `input`
  @input [
    type: [type: :atom, doc: "The input type. Inferred from the argument if not given."],
    label: [type: :string, doc: "The input's label. Defaults to the humanised name."]
  ]

  @field [
    name: [type: :string, required: true, doc: "The field's name, or path (`artist.name`)."],
    label: [type: :string, doc: "The column's heading. Defaults to the humanised name."],
    column: [
      type: :boolean,
      default: true,
      doc: "Whether it's a column. If not, it has no heading or cells, and needs no content."
    ],
    search: [type: :boolean, default: false, doc: "Search the field from the search box."],
    # `sort` and `filter` alone (`true`) mean `[]`, and `false` is left out, before this
    sort: [
      type:
        {:keyword_list,
         [
           cycle: [
             type: {:list, {:in, [nil | @directions]}},
             default: [nil, :asc, :desc],
             doc:
               "The directions clicking the heading steps through, at least one. Without `nil`, it's always sorted."
           ],
           then: [
             type: {:list, :string},
             default: [],
             doc:
               "Fields that order what this one's sort leaves tied, in its direction, after the whole sort."
           ]
         ]},
      doc: "Sort by the field, by clicking its heading: `sort`, or `sort={[cycle: [...]]}`."
    ],
    filter: [
      type: {:keyword_list, @filter},
      doc:
        "Filter by the field: `filter`, or `filter={[type: ..., label: ..., ...]}` " <>
          "with the type's own options."
    ]
  ]

  @argument [
    name: [type: :string, required: true, doc: "The read action argument's name."],
    param: [
      type: :string,
      doc:
        "What it goes by in the form and the URL, if not its name: " <>
          "for a name that's a field's, or one of the collection's own URL params."
    ],
    input: [
      type: {:keyword_list, @input},
      default: [],
      doc:
        "Its input, as a filter's: `input={[type: ..., label: ..., ...]}` " <>
          "with the type's own options."
    ]
  ]

  @bulk_action [
    action: [
      type: {:or, [:atom, :string, {:fun, 2}]},
      required: true,
      doc:
        "What runs on the selected records: an update or destroy action, or a function " <>
          "given a query for them and the options to run it with (`actor`, `tenant`, `scope`)."
    ],
    name: [
      type: :string,
      doc: "What it goes by in events, unique to the collection. Defaults to the action's name."
    ],
    label: [type: :string, doc: "Its button's text. Defaults to the humanised name."],
    confirm: [
      type: :string,
      doc: "A question to confirm before it runs. `{count}` is how many records are selected."
    ],
    action_opts: [
      type: :keyword_list,
      doc:
        "More options to run it with: `Ash.bulk_update/4`'s or `Ash.bulk_destroy/4`'s for " <>
          "an update or destroy action, and a function gets them as `bulk_options`, as a " <>
          "code interface takes them."
    ]
  ]

  def collection, do: @collection
  def field, do: @field
  def argument, do: @argument
  def bulk_action, do: @bulk_action

  @doc "The collection's options, checked."
  def validate_collection!(options) do
    declaration = ~s(<Cinder.Next.collection id="#{options[:id]}">)
    check_query_opts!(options[:query_opts] || [], declaration)

    # Checking `query_opts` against the read options' schema fills in Ash's
    # defaults, which are Ash's to apply: only the options given are kept
    options
    |> validate!(@collection, declaration)
    |> Keyword.replace(:query_opts, options[:query_opts])
  end

  @doc """
  A Spark custom type, like `{:in, choices}` for a list of atoms, that also takes
  each atom's string: `initial_load="sync"` as well as `initial_load={:sync}`.
  """
  def one_of(value, choices) do
    case Enum.find(choices, &(&1 == value or Atom.to_string(&1) == value)) do
      nil -> {:error, "expected one of #{inspect(choices)}, got: #{inspect(value)}"}
      choice -> {:ok, choice}
    end
  end

  @layouts [:table, :grid, :list]

  @doc """
  A Spark custom type for `layout`: one layout or a list, each as an atom or its
  string, always given back as a list.
  """
  def layouts(value) do
    layouts = Enum.map(List.wrap(value), &one_of(&1, @layouts))

    cond do
      layouts == [] or Enum.any?(layouts, &match?({:error, _}, &1)) ->
        {:error,
         "expected one of #{inspect(@layouts)}, or a list of them, got: #{inspect(value)}"}

      Enum.uniq(layouts) != layouts ->
        {:error, "expected each layout once, got: #{inspect(value)}"}

      true ->
        {:ok, Enum.map(layouts, fn {:ok, layout} -> layout end)}
    end
  end

  # Before the schema, which would only call these unknown: `select`, and the
  # collection's own attributes (such as `actor` and `tenant`)
  defp check_query_opts!(query_opts, declaration) do
    explained = [:select | Keyword.keys(@collection) -- Keyword.keys(Cinder.Engine.read_opts())]

    if Keyword.keyword?(query_opts) do
      case Enum.find(Keyword.keys(query_opts), &(&1 in explained)) do
        nil ->
          :ok

        :select ->
          raise ArgumentError,
                "#{declaration}: `select` isn't a read option: " <>
                  "select on the query instead, as in query={Ash.Query.select(Resource, [...])}"

        key ->
          raise ArgumentError,
                "#{declaration}: give `#{key}` as the collection's own attribute, not in `query_opts`"
      end
    end
  end

  @doc """
  A `<:field>` slot entry's attributes, checked. A filter's type options come back
  under its `options` key, unchecked: they're the type's to check.
  """
  def validate_field!(slot) do
    # 0.18's action column was a `<:col>` with no field
    if !slot[:name] do
      raise ArgumentError,
            ~s(<:field label="#{slot[:label]}"> needs a name. ) <>
              "For links or buttons on each row, use <:row_action :let={record}>"
    end

    attributes =
      slot
      |> Map.drop([:__slot__, :inner_block])
      |> Enum.flat_map(&shorthand/1)

    {attributes, filter_options} = split_type_options(attributes, :filter, @filter)

    attributes
    |> validate!(@field, ~s(<:field name="#{slot[:name]}">))
    |> Keyword.replace_lazy(:filter, &Keyword.put(&1, :options, filter_options))
  end

  @doc """
  An `<:argument>` slot entry's attributes, checked. Its input's type options come
  back under its `options` key, unchecked, as a filter's do.
  """
  def validate_argument!(slot) do
    {attributes, input_options} =
      slot
      |> Map.drop([:__slot__, :inner_block])
      |> Enum.to_list()
      |> split_type_options(:input, @input)

    attributes
    |> validate!(@argument, ~s(<:argument name="#{slot[:name]}">))
    |> Keyword.update!(:input, &Keyword.put(&1, :options, input_options))
  end

  @doc "A `<:bulk_action>` slot entry's attributes, checked."
  def validate_bulk_action!(slot) do
    slot
    |> Map.drop([:__slot__, :inner_block])
    |> validate!(@bulk_action, bulk_action_declaration(slot))
  end

  @doc "How errors name a `<:bulk_action>`: by its name, or its action's."
  def bulk_action_declaration(slot) do
    case slot[:name] || slot[:action] do
      unnamed when is_function(unnamed) or is_nil(unnamed) -> "<:bulk_action>"
      name -> ~s(<:bulk_action name="#{name}">)
    end
  end

  # Spark rejects keys its schema doesn't have, and a type's options can be anything
  defp split_type_options(attributes, key, schema) do
    with given when is_list(given) <- attributes[key],
         true <- Keyword.keyword?(given) do
      {own, options} = Keyword.split(given, Keyword.keys(schema))
      {Keyword.put(attributes, key, own), options}
    else
      _not_a_keyword_list -> {attributes, []}
    end
  end

  # One shape for each option, so an error is about that shape alone
  defp shorthand({key, true}) when key in [:sort, :filter], do: [{key, []}]
  defp shorthand({key, false}) when key in [:sort, :filter], do: []
  defp shorthand(attribute), do: [attribute]

  # An attr given as `nil` means "not given"
  defp validate!(options, schema, declaration) do
    options = Enum.reject(options, fn {_key, value} -> is_nil(value) end)

    case Spark.Options.validate(options, schema) do
      {:ok, options} -> options
      {:error, error} -> raise ArgumentError, "#{declaration}: #{message(error)}"
    end
  end

  # Spark's message for a protocol type doesn't say which option it's about
  defp message(%{key: key} = error) when is_atom(key) do
    message = Exception.message(error)

    if String.contains?(message, inspect(key)) do
      message
    else
      "invalid value for #{inspect(key)} option: #{message}"
    end
  end

  defp message(error), do: Exception.message(error)
end
