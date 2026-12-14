defmodule Cinder.Next.StateTest do
  use ExUnit.Case, async: true

  alias Cinder.Engine.{Page, Query}
  alias Cinder.Next.{Config, State}

  @cycle [nil, :asc, :desc]

  describe "toggle_sort/4" do
    test "a column's clicks step through its cycle, back to unsorted" do
      assert State.toggle_sort([], "title", @cycle, :additive) == [{"title", :asc}]

      assert State.toggle_sort([{"title", :asc}], "title", @cycle, :additive) == [
               {"title", :desc}
             ]

      assert State.toggle_sort([{"title", :desc}], "title", @cycle, :additive) == []
    end

    test "additive: the column clicked becomes the main sort, the others break its ties" do
      assert State.toggle_sort([{"price", :asc}], "title", @cycle, :additive) ==
               [{"title", :asc}, {"price", :asc}]

      # Already in the sort, it changes direction and moves to the front
      assert State.toggle_sort([{"price", :asc}, {"title", :asc}], "title", @cycle, :additive) ==
               [{"title", :desc}, {"price", :asc}]

      assert State.toggle_sort([{"price", :asc}, {"title", :desc}], "title", @cycle, :additive) ==
               [{"price", :asc}]
    end

    test "exclusive: the column clicked is the only sort" do
      assert State.toggle_sort([{"price", :asc}], "title", @cycle, :exclusive) ==
               [{"title", :asc}]

      assert State.toggle_sort([{"price", :asc}, {"title", :desc}], "title", @cycle, :exclusive) ==
               []
    end

    test "a column's own cycle" do
      cycle = [:desc, :asc, nil]
      assert State.toggle_sort([], "added", cycle, :additive) == [{"added", :desc}]
      assert State.toggle_sort([{"added", :desc}], "added", cycle, :additive) == [{"added", :asc}]
      assert State.toggle_sort([{"added", :asc}], "added", cycle, :additive) == []
    end

    test "a cycle without nil never goes back to unsorted" do
      cycle = [:asc, :desc]
      assert State.toggle_sort([{"title", :desc}], "title", cycle, :additive) == [{"title", :asc}]
      # Unsorted (another column took over in exclusive mode): the cycle starts again
      assert State.toggle_sort([], "title", cycle, :exclusive) == [{"title", :asc}]
    end

    test "a direction that isn't in the cycle (from the query or the URL) starts the cycle" do
      for cycle <- [@cycle, [:asc, :desc], [:desc, :asc]] do
        first = Enum.find(cycle, & &1)

        assert State.toggle_sort([{"title", :desc_nils_last}], "title", cycle, :additive) ==
                 [{"title", first}]
      end
    end
  end

  describe "carry_over/4, when the declarations change" do
    defp field(name, attrs \\ []) do
      Map.merge(%{__slot__: :field, name: name, inner_block: fn _, _ -> "" end}, Map.new(attrs))
    end

    # Of the albums resource, unless a `query` is given
    defp config(fields, options \\ [], arguments \\ []) do
      source = if options[:query], do: [], else: [resource: Music.Album]
      options = [id: "albums"] ++ source ++ options

      arguments =
        for {name, param} <- arguments, do: %{__slot__: :argument, name: name, param: param}

      Config.build(options, fields, arguments, [], false)
    end

    defp fields,
      do: [field("title", sort: true, filter: true, search: true), field("genre", filter: true)]

    @ab %{type: :text, value: "ab", operator: :contains, case_sensitive: false}
    @rock %{type: :select, value: "rock", operator: :equals}

    # On page 3 of a sorted, filtered and searched query
    @query %Query{
      sort: [{"title", :desc}],
      filters: %{"title" => @ab, "genre" => @rock},
      search: "ab",
      page: 3,
      page_size: 25
    }

    # The query part of the carry-over, which is all of it, for now
    defp carry_over(query, old, new, same_records?) do
      State.carry_over(%State{query: query}, old, new, same_records?).query
    end

    test "carries over the state" do
      old = config(fields())
      assert State.carry_over(%State{query: @query}, old, old, true) == %State{query: @query}
    end

    test "the user's choices stay, and the page too while the records are the same" do
      old = config(fields())
      new = config(fields() ++ [field("price", sort: true)])
      assert carry_over(@query, old, new, true) == @query
    end

    test "back to the first page when the records aren't the same, or the page size changes" do
      old = config(fields())
      assert carry_over(@query, old, old, false) == %{@query | page: 1}

      assert carry_over(@query, old, config(fields(), pagination: [size: 10]), true) ==
               %{@query | page: 1, page_size: 10}
    end

    test "what's no longer sortable, filterable or searchable is dropped" do
      new = config([field("title"), field("genre", filter: true)])

      assert carry_over(@query, config(fields()), new, true) ==
               %{@query | sort: [], filters: %{"genre" => @rock}, search: "", page: 1}
    end

    test "a sort still at the old default becomes the new one" do
      old = config(fields(), query: Ash.Query.sort(Music.Album, title: :desc))
      new = config(fields(), query: Ash.Query.sort(Music.Album, title: :asc))
      assert carry_over(@query, old, new, true).sort == [{"title", :asc}]
    end

    test "the user's page size stays while it's offered, and the page with it" do
      sizes = [size: 25, size_options: [10, 25]]
      query = %{@query | page_size: 10}
      old = config(fields(), pagination: sizes)
      new = config(fields() ++ [field("price")], pagination: sizes)
      assert carry_over(query, old, new, true) == query
    end

    test "a page size still at the old default becomes the new one" do
      old = config(fields(), pagination: [size: 25, size_options: [25, 50]])
      new = config(fields(), pagination: [size: 50, size_options: [25, 50]])
      assert carry_over(@query, old, new, true) == %{@query | page_size: 50, page: 1}
    end

    test "a page size no longer offered becomes the default" do
      query = %{@query | page_size: 10}
      old = config(fields(), pagination: [size: 25, size_options: [10, 25]])
      new = config(fields(), pagination: [size: 25, size_options: [25, 50]])
      assert carry_over(query, old, new, true) == %{@query | page_size: 25, page: 1}
    end

    # Under its `param`, as the form and the URL give it
    test "an argument's value stays while it's declared" do
      query = %{@query | arguments: %{"style" => @rock}}
      old = config(fields(), [action: :by_genre], [{"genre", "style"}])
      assert carry_over(query, old, old, true).arguments == %{"style" => @rock}

      assert carry_over(query, old, config(fields(), action: :by_genre), false).arguments ==
               %{}
    end
  end

  # What each param means is `Cinder.Params`'; these check the collection's config
  # reaches it
  describe "from_url/2" do
    defp from_url(params, config), do: State.from_url(params, config).query

    test "an empty URL is the state the collection starts with" do
      config = config(fields())
      assert State.from_url(%{}, config) == State.start(config)
      assert State.start(config) == %State{query: %Query{sort: [], page_size: 25}}
    end

    test "is undone by to_url/2" do
      config = config(fields())
      params = %{"search" => "ab", "sort" => "-title"}
      assert State.to_url(State.from_url(params, config), config) == params
    end

    test "a search, only when the collection has a search box" do
      assert from_url(%{"search" => "ab"}, config(fields())).search == "ab"
      assert from_url(%{"search" => "ab"}, config([field("title")])).search == ""
    end

    test "a page number on offset pages, and a cursor on keyset pages" do
      params = %{"page" => "3", "after" => "abc"}
      offset = config(fields(), action: :paginated, pagination: [mode: :offset])
      keyset = config(fields(), action: :paginated, pagination: [mode: :keyset])

      assert {from_url(params, offset).page, from_url(params, offset).cursor} ==
               {3, nil}

      assert {from_url(params, keyset).page, from_url(params, keyset).cursor} ==
               {1, {:after, "abc"}}
    end

    test "only the first sort, when the collection sorts by one field at a time" do
      params = %{"sort" => "-title,genre"}
      fields = [field("title", sort: true), field("genre", sort: true)]
      assert from_url(params, config(fields)).sort == [{"title", :desc}, {"genre", :asc}]

      assert from_url(params, config(fields, sort: [mode: :exclusive])).sort ==
               [{"title", :desc}]
    end

    test "a page size, only when it's offered" do
      config = config(fields(), pagination: [size: 25, size_options: [10, 25]])
      assert from_url(%{"page_size" => "10"}, config).page_size == 10
      assert from_url(%{"page_size" => "50"}, config).page_size == 25
    end
  end

  # As the `<:empty>` slot gets it: values as each filter type gives them
  describe "applied/2, what the user has applied" do
    test "nothing" do
      assert State.applied(%Query{}, config(fields())) ==
               %{filtered?: false, search: "", filters: %{}, arguments: %{}}
    end

    test "the filters' values by field, and the search" do
      query = %Query{filters: %{"title" => @ab, "genre" => @rock}, search: "ab"}

      assert State.applied(query, config(fields())) == %{
               filtered?: true,
               search: "ab",
               filters: %{"title" => "ab", "genre" => "rock"},
               arguments: %{}
             }
    end

    test "the search alone is filtering" do
      assert State.applied(%Query{search: "ab"}, config(fields())) ==
               %{filtered?: true, search: "ab", filters: %{}, arguments: %{}}
    end

    # By name, not the `param` the form and the URL use
    test "an argument's value by its name, which isn't filtering" do
      query = %Query{arguments: %{"style" => @rock}}
      config = config(fields(), [action: :by_genre], [{"genre", "style"}])

      assert State.applied(query, config) ==
               %{filtered?: false, search: "", filters: %{}, arguments: %{"genre" => "rock"}}
    end
  end

  test "first_page/1, by page number or by keyset" do
    assert State.first_page(%Query{page: 3}) == %Query{page: 1}
    assert State.first_page(%Query{cursor: {:after, "abc"}}) == %Query{page: 1}
  end

  # After a bulk action, which can empty the page shown
  describe "leave_emptied_page/3" do
    defp emptied(count), do: %Page{records: [], count: count, page_size: 2}

    test "a page with records, or the first page, stays" do
      offset = config(fields())
      page = %Page{records: [%{}], count: 5, page_size: 2}
      assert State.leave_emptied_page(%Query{page: 3}, page, offset) == :stay
      assert State.leave_emptied_page(%Query{page: 1}, emptied(0), offset) == :stay
    end

    test "offset, to the last page with records, or the first without a count" do
      offset = config(fields())

      assert State.leave_emptied_page(%Query{page: 4}, emptied(3), offset) ==
               {:move, %Query{page: 2}}

      assert State.leave_emptied_page(%Query{page: 4}, emptied(0), offset) ==
               {:move, %Query{page: 1}}

      assert State.leave_emptied_page(%Query{page: 4}, emptied(nil), offset) ==
               {:move, %Query{page: 1}}
    end

    # A cursor can't say where the last page is
    test "keyset, to the first page" do
      keyset = config(fields(), action: :paginated, pagination: [mode: :keyset])
      query = %Query{cursor: {:after, "abc"}}
      assert State.leave_emptied_page(query, emptied(nil), keyset) == {:move, %Query{}}
    end
  end

  describe "change_page_size/3" do
    test "an offered size, on the first page" do
      config = config(fields(), pagination: [size: 25, size_options: [10, 25]])

      assert State.change_page_size(@query, "10", config) ==
               {:ok, %{@query | page_size: 10, page: 1}}

      keyset = %{@query | page: 1, cursor: {:after, "abc"}}

      assert State.change_page_size(keyset, "10", config) ==
               {:ok, %{keyset | page_size: 10, cursor: nil}}
    end

    # From a tampered event, or the same size again
    test "a size that isn't offered, or isn't new, changes nothing" do
      config = config(fields(), pagination: [size: 25, size_options: [10, 25]])

      for size <- ["50", "ten", "", "25"] do
        assert State.change_page_size(@query, size, config) == :ignore
      end
    end
  end

  describe "choose_sort/3" do
    defp sort_config do
      config([
        field("title", sort: true),
        field("genre"),
        field("release_date", sort: [cycle: [:desc, :asc]])
      ])
    end

    test "a choice replaces the whole sort, on the first page" do
      query = %{@query | sort: [{"title", :asc}, {"release_date", :desc}]}

      assert State.choose_sort(query, "release_date", sort_config()) ==
               {:ok, %{query | sort: [{"release_date", :asc}], page: 1}}

      keyset = %{query | page: 1, cursor: {:after, "abc"}}

      assert State.choose_sort(keyset, "-title", sort_config()) ==
               {:ok, %{keyset | sort: [{"title", :desc}], cursor: nil}}
    end

    # From a tampered event (a field that isn't sortable, a direction its cycle
    # doesn't have), or the sort already chosen
    test "a choice that isn't offered, or is the sort already, changes nothing" do
      query = %{@query | sort: [{"title", :desc}]}

      for value <- ["genre", "++release_date", "title:asc", "", "-title"] do
        assert State.choose_sort(query, value, sort_config()) == :ignore
      end
    end
  end

  describe "layouts" do
    # With an `<:item>`, so any layouts can be listed, and content only for a table
    defp layouts(layout) do
      options = [id: "albums", resource: Music.Album, layout: layout]
      content = if :table in layout, do: [], else: [inner_block: nil]
      Config.build(options, [field("title", [sort: true] ++ content)], [], [], true)
    end

    test "a collection starts on its first layout" do
      assert State.start(layouts([:grid, :table])).layout == :grid
      assert State.start(config(fields())).layout == :table
    end

    test "switching to a layout it has" do
      config = layouts([:table, :grid])
      state = State.start(config)
      assert State.switch_layout(state, "grid", config) == {:ok, %{state | layout: :grid}}
    end

    # From a tampered event, or the layout already shown
    test "a layout it doesn't have, or the one shown, changes nothing" do
      config = layouts([:table, :grid])
      state = State.start(config)

      for value <- ["list", "cards", "", "table"] do
        assert State.switch_layout(state, value, config) == :ignore
      end
    end

    test "the URL has the layout only when it isn't the first, and the URL's is ignored if it isn't one" do
      config = layouts([:table, :grid])
      grid = %{State.start(config) | layout: :grid}

      assert State.to_url(State.start(config), config) == %{}
      assert State.to_url(grid, config) == %{"layout" => "grid"}
      assert State.from_url(%{"layout" => "grid"}, config) == grid

      for value <- ["list", "cards", ["grid"]] do
        assert State.from_url(%{"layout" => value}, config) == State.start(config)
      end
    end

    test "the layout is one of the URL's params only when there's a choice" do
      assert "layout" in State.url_keys(layouts([:table, :grid]))
      refute "layout" in State.url_keys(layouts([:grid]))
    end

    test "on a rebuild, a layout still listed stays, and the first one shown follows the new first" do
      old = layouts([:table, :grid, :list])
      grid = %{State.start(old) | layout: :grid}
      list = %{State.start(old) | layout: :list}

      assert State.carry_over(grid, old, layouts([:list, :grid]), true).layout == :grid
      assert State.carry_over(list, old, layouts([:table, :grid]), true).layout == :table

      assert State.carry_over(State.start(old), old, layouts([:grid, :table]), true).layout ==
               :grid
    end
  end
end
