defmodule Cinder.QueryBuilderPoliciesTest do
  # What the user filters, searches and sorts by must not tell them anything their
  # policies hide: which records come back, or their order, would give it away.
  use ExUnit.Case, async: true

  require Ash.Query

  alias Cinder.QueryBuilder

  @staff %{admin: false, reads_teams: false}
  @team_reader %{admin: false, reads_teams: true}
  @admin %{admin: true, reads_teams: true}

  # Every hidden value is in a different order from the names, so an order can't be
  # right by luck
  setup do
    for {name, value} <- [{"Ann", "v2"}, {"Bob", "v3"}, {"Cat", "v1"}] do
      team = Ash.create!(TestPolicyTeam, %{code: value, nickname: value}, authorize?: false)

      Ash.create!(
        TestPolicyEmployee,
        %{
          name: name,
          grade: "same",
          salary: value,
          address: %{city: value},
          badge: value,
          notes: value,
          team_id: team.id
        },
        authorize?: false
      )
    end

    :ok
  end

  defp column(field, opts \\ []) do
    Map.merge(
      %{
        field: field,
        filterable: true,
        filter_type: :text,
        filter_options: [],
        filter_fn: nil,
        searchable: true,
        sortable: true
      },
      Map.new(opts)
    )
  end

  defp build(source, actor, options) do
    {:ok, query} = QueryBuilder.build_query(source, [actor: actor] ++ options)
    query
  end

  defp names(query, actor), do: query |> Ash.read!(actor: actor) |> Enum.map(& &1.name)

  defp filtered(field, actor, opts \\ []) do
    {source, opts} = Keyword.pop(opts, :source, TestPolicyEmployee)
    filter = %{type: :text, value: "v3", operator: :contains, case_sensitive: false}

    source
    |> build(actor, columns: [column(field, opts)], filters: %{field => filter})
    |> names(actor)
  end

  defp searched(field, actor, opts \\ []) do
    TestPolicyEmployee
    |> build(actor, [columns: [column(field)], search_term: "v3"] ++ opts)
    |> names(actor)
  end

  # By name last, so that a sort which tells the user nothing leaves them in name order
  defp sorted(field, direction, actor, source \\ TestPolicyEmployee) do
    source
    |> build(actor, sort_by: [{field, direction}, {"name", :asc}])
    |> names(actor)
  end

  describe "the collection's declared capabilities" do
    test "form and URL input can only use enabled columns" do
      columns = [column("name"), column("grade", filterable: false, sortable: false)]
      params = %{"name" => "Bob", "grade" => "same", "salary" => "v3"}

      filters = Cinder.FilterManager.params_to_filters(params, columns)
      assert Map.keys(filters) == ["name"]
      assert Cinder.UrlManager.decode_filters(params, columns) == filters
      assert Cinder.UrlManager.decode_sort("salary,grade,-name", columns) == [{"name", :desc}]
    end

    test "streaming the prepared query keeps the actor's restrictions" do
      opts = [columns: [column("salary")], search_term: "v3"]

      for {actor, expected} <- [{@staff, []}, {@admin, ["Bob"]}] do
        query = build(TestPolicyEmployee, actor, opts)
        records = Ash.stream!(query, actor: actor, allow_stream_with: :full_read)
        assert Enum.map(records, & &1.name) == expected
      end
    end
  end

  describe "a field the user's field policies hide" do
    test "filtering and sorting by a hidden calculation respect its own policy" do
      assert filtered("bonus", @admin) == ["Bob"]
      assert filtered("bonus", @staff) == []
      assert sorted("bonus", :asc, @admin) == ["Cat", "Ann", "Bob"]
      assert sorted("bonus", :asc, @staff) == ["Ann", "Bob", "Cat"]
    end

    test "filtering finds nothing" do
      assert filtered("salary", @admin) == ["Bob"]
      assert filtered("salary", @staff) == []
    end

    test "nor does counting what a filter matches" do
      filter = %{type: :text, value: "v3", operator: :contains, case_sensitive: false}
      options = [columns: [column("salary")], filters: %{"salary" => filter}]

      assert TestPolicyEmployee |> build(@admin, options) |> Ash.count!(actor: @admin) == 1
      assert TestPolicyEmployee |> build(@staff, options) |> Ash.count!(actor: @staff) == 0
    end

    test "searching finds nothing" do
      assert searched("salary", @admin) == ["Bob"]
      assert searched("salary", @staff) == []
    end

    test "sorting by it changes nothing" do
      assert sorted("salary", :asc, @admin) == ["Cat", "Ann", "Bob"]
      assert sorted("salary", :asc, @staff) == ["Ann", "Bob", "Cat"]
    end

    test "breaking ties with it changes nothing" do
      options = [sort_by: [{"grade", :asc}], tiebreakers: %{"grade" => ["salary", "name"]}]

      assert TestPolicyEmployee |> build(@admin, options) |> names(@admin) == ~w(Cat Ann Bob)
      assert TestPolicyEmployee |> build(@staff, options) |> names(@staff) == ~w(Ann Bob Cat)
    end

    test "filtering by an embedded field respects its parent policy" do
      assert filtered("address__city", @admin) == ["Bob"]
      assert filtered("address__city", @staff) == []
    end

    test "sorting by an embedded field respects its parent policy" do
      assert sorted("address__city", :asc, @admin) == ["Cat", "Ann", "Bob"]
      assert sorted("address__city", :asc, @staff) == ["Ann", "Bob", "Cat"]
    end

    test "filtering and sorting by a private one are the same" do
      assert filtered("notes", @admin) == ["Bob"]
      assert filtered("notes", @staff) == []

      assert sorted("notes", :asc, @admin) == ["Cat", "Ann", "Bob"]
      assert sorted("notes", :asc, @staff) == ["Ann", "Bob", "Cat"]
    end

    test "the app's own filter and search functions find nothing by it" do
      filter_fn = fn query, %{value: value} -> Ash.Query.filter(query, salary == ^value) end
      search_fn = fn query, _columns, term -> Ash.Query.filter(query, salary == ^term) end

      assert filtered("name", @admin, filter_fn: filter_fn) == ["Bob"]
      assert filtered("name", @staff, filter_fn: filter_fn) == []

      assert searched("name", @admin, search_fn: search_fn) == ["Bob"]
      assert searched("name", @staff, search_fn: search_fn) == []
    end

    test "nor does a filter function using it from inside a relationship" do
      filter_fn = fn query, %{value: value} ->
        Ash.Query.filter(query, exists(team, parent(salary) == ^value))
      end

      assert filtered("name", @admin, filter_fn: filter_fn) == ["Bob"]
      assert filtered("name", @team_reader, filter_fn: filter_fn) == []
    end
  end

  describe "a related record the user's read policies hide" do
    test "filtering by its fields finds nothing" do
      assert filtered("team.code", @team_reader) == ["Bob"]
      assert filtered("team.code", @staff) == []
    end

    test "searching its fields finds nothing" do
      assert searched("team.code", @team_reader) == ["Bob"]
      assert searched("team.code", @staff) == []
    end

    test "sorting by its fields changes nothing" do
      assert sorted("team.code", :asc, @team_reader) == ["Cat", "Ann", "Bob"]
      assert sorted("team.code", :asc, @staff) == ["Ann", "Bob", "Cat"]
    end

    test "filtering and sorting by an aggregate of it tell the user nothing" do
      assert filtered("team_code", @team_reader) == ["Bob"]
      assert filtered("team_code", @staff) == []

      assert sorted("team_code", :asc, @team_reader) == ["Cat", "Ann", "Bob"]
      assert sorted("team_code", :asc, @staff) == ["Ann", "Bob", "Cat"]
    end

    test "a filter function finds nothing by it, however it's written" do
      dotted = fn query, %{value: value} -> Ash.Query.filter(query, team.code == ^value) end

      exists = fn query, %{value: value} ->
        Ash.Query.filter(query, exists(team, code == ^value))
      end

      for filter_fn <- [dotted, exists] do
        assert filtered("name", @team_reader, filter_fn: filter_fn) == ["Bob"]
        assert filtered("name", @staff, filter_fn: filter_fn) == []
      end
    end
  end

  describe "what the user is allowed to use" do
    test "a private field" do
      assert filtered("badge", @staff) == ["Bob"]
      assert sorted("badge", :asc, @staff) == ["Cat", "Ann", "Bob"]
    end

    test "a related private field, on a resource without field policies" do
      assert filtered("team.nickname", @team_reader) == ["Bob"]
      assert sorted("team.nickname", :asc, @team_reader) == ["Cat", "Ann", "Bob"]
    end

    # How an app lets users filter by a field they can't see
    test "a calculation they can see, over a field they can't" do
      assert filtered("pay_band", @staff) == ["Bob"]
      assert sorted("pay_band", :asc, @staff) == ["Cat", "Ann", "Bob"]
    end
  end

  # The app's query is the developer's, so it's trusted with fields the user can't see
  describe "the app's own query" do
    test "its filter on a hidden field still applies, with the user's filter or without" do
      source = Ash.Query.filter(TestPolicyEmployee, salary in ["v1", "v3"])

      assert source |> build(@staff, sort_by: [{"name", :asc}]) |> names(@staff) == ~w(Bob Cat)
      assert filtered("badge", @staff, source: source) == ["Bob"]
      assert filtered("salary", @staff, source: source) == []
    end

    test "a filter it marked as the user's stays marked" do
      source = Ash.Query.filter_input(TestPolicyEmployee, %{salary: %{eq: "v3"}})

      assert filtered("badge", @admin, source: source) == ["Bob"]
      assert filtered("badge", @staff, source: source) == []
    end

    # The collection reads the query's sort to show it, then sorts by it again
    test "its sort by a hidden field still applies, until the user changes it" do
      for field <- [:salary, :bonus] do
        source = Ash.Query.sort(TestPolicyEmployee, [{field, :asc}])

        assert sorted("#{field}", :asc, @staff, source) == ["Cat", "Ann", "Bob"]
        assert sorted("#{field}", :desc, @staff, source) == ["Ann", "Bob", "Cat"]
      end
    end

    # It orders each grade's employees, not everyone
    test "sorting first by a hidden field it only sorts by later is the user's choice" do
      source = Ash.Query.sort(TestPolicyEmployee, grade: :asc, salary: :asc)
      options = [sort_by: [{"grade", :asc}, {"salary", :asc}, {"name", :asc}]]

      assert source |> build(@staff, options) |> names(@staff) == ["Cat", "Ann", "Bob"]
      assert sorted("salary", :asc, @staff, source) == ["Ann", "Bob", "Cat"]
    end

    test "its sort by a hidden embedded field still applies" do
      source = QueryBuilder.apply_sorting(TestPolicyEmployee, [{"address__city", :asc}])

      assert source |> build(@staff, []) |> names(@staff) == ["Cat", "Ann", "Bob"]
    end

    test "a sort it marked as the user's stays marked" do
      source = Ash.Query.sort_input(TestPolicyEmployee, salary: :asc)

      assert sorted("salary", :asc, @admin, source) == ["Cat", "Ann", "Bob"]
      assert sorted("salary", :asc, @staff, source) == ["Ann", "Bob", "Cat"]
    end
  end

  # `Ash.Query.unset(query, :filter)` puts the base filter back, rather than clearing it
  describe "a resource's base filter on a hidden field" do
    setup do
      for {name, status} <- [{"Plan", "published"}, {"Map", "published"}, {"Plan B", "draft"}] do
        Ash.create!(TestPolicyDocument, %{name: name, status: status}, authorize?: false)
      end

      :ok
    end

    defp documents(source, options) do
      source |> build(@staff, options) |> names(@staff) |> Enum.sort()
    end

    defp filtered_by_name(value) do
      filter = %{type: :text, value: value, operator: :contains, case_sensitive: false}
      [columns: [column("name")], filters: %{"name" => filter}]
    end

    test "still applies, with the user's filter or search or without" do
      assert documents(TestPolicyDocument, []) == ["Map", "Plan"]
      assert documents(TestPolicyDocument, filtered_by_name("plan")) == ["Plan"]

      search = [columns: [column("name")], search_term: "plan"]
      assert documents(TestPolicyDocument, search) == ["Plan"]
    end

    test "isn't put back when the app's query leaves it out" do
      source = Ash.Query.new(TestPolicyDocument, base_filter?: false)

      assert documents(source, []) == ["Map", "Plan", "Plan B"]
      assert documents(source, filtered_by_name("plan")) == ["Plan", "Plan B"]

      search = [columns: [column("name")], search_term: "plan"]
      assert documents(source, search) == ["Plan", "Plan B"]
    end

    test "doesn't stand in for a searchable field that can't be searched" do
      search = [columns: [column("name"), column("invalid field")], search_term: "plan"]

      assert documents(TestPolicyDocument, search) == ["Plan"]
    end
  end

  # A cursor holds the values it was sorted by, and the collection puts it in the URL
  describe "keyset pages sorted by a hidden field" do
    # Let Ash encode the expected cursor. Its format changed in 3.38.
    defp assert_cursors(query, actor, salaries) do
      employees = Ash.read!(query, actor: actor, page: [limit: 3]).results
      assert length(employees) == length(salaries)

      for {employee, salary} <- Enum.zip(employees, salaries) do
        [expected] =
          Ash.Page.Keyset.data_with_keyset(
            [%{employee | salary: salary}],
            TestPolicyEmployee,
            salary: :asc,
            name: :asc,
            id: :asc
          )

        assert employee.__metadata__.keyset == expected.__metadata__.keyset
      end
    end

    test "don't tell the user its values, or reveal its order from page to page" do
      options = [action: :by_keyset, sort_by: [{"salary", :asc}, {"name", :asc}]]

      assert_cursors(build(TestPolicyEmployee, @admin, options), @admin, ~w(v1 v2 v3))

      query = build(TestPolicyEmployee, @staff, options)
      assert_cursors(query, @staff, [nil, nil, nil])

      [first] = Ash.read!(query, actor: @staff, page: [limit: 1]).results
      after_first = [limit: 3, after: first.__metadata__.keyset]
      rest = Ash.read!(query, actor: @staff, page: after_first).results
      assert Enum.map([first | rest], & &1.name) == ["Ann", "Bob", "Cat"]
    end
  end
end
