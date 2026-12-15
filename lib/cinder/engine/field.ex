# SPDX-FileCopyrightText: 2026 Cinder contributors <https://github.com/sevenseacat/cinder/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule Cinder.Engine.Field do
  @moduledoc false
  # A field of a collection. The shell fills in what the template declares, and
  # `Cinder.Engine.field/2` checks it against the resource and fills in the rest.
  # `run/4` and `Cinder.Params` take fields that have been through it.
  #
  #   * `filter` - `nil` if it isn't filtered. As declared, `%{}` with an optional
  #     `type` (inferred if missing) and `options`; once filled in, the type, its
  #     module (for the shell to render the control and check options with) and the
  #     options
  #   * `sortable?` and `searchable?` - what the developer allowed, so what input
  #     from outside the template (the URL, a search term) is checked against
  #   * `then` - field names that order what this field's sort leaves tied, while
  #     it's in the sort
  #   * `load?` - whether to load it, for the shell to show (as a column, hidden
  #     or not, or in an item)
  #   * `load` - filled in, when `load?`: what it needs loaded, for
  #     `Ash.Query.load/2`, or `nil`
  #   * `path` - filled in: the names leading to it, its own last (`["artist",
  #     "name"]`), however the name is written, for the shell to label it from

  @type filter :: %{type: atom(), module: module(), options: keyword()}

  @type t :: %__MODULE__{
          name: String.t(),
          filter: filter() | %{optional(:type) => atom(), optional(:options) => keyword()} | nil,
          sortable?: boolean(),
          searchable?: boolean(),
          then: [String.t()],
          load?: boolean(),
          load: term(),
          path: [String.t()] | nil
        }

  @enforce_keys [:name]
  defstruct [
    :name,
    :filter,
    :load,
    :path,
    sortable?: false,
    searchable?: false,
    then: [],
    load?: false
  ]

  # The column map the engine's internals (`QueryBuilder`, `FilterManager`,
  # `UrlManager`), filter types and a custom `search_fn` read, with every key set.
  # Remove when the internals stop needing column maps.
  @doc false
  def to_column_map(%__MODULE__{} = field) do
    %{
      field: field.name,
      label: field.name,
      filterable: field.filter != nil,
      filter_type: field.filter && field.filter.type,
      filter_options: (field.filter && field.filter.options) || [],
      filter_fn: nil,
      searchable: field.searchable?,
      sortable: field.sortable?
    }
  end
end
