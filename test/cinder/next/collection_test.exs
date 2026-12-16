defmodule Cinder.Next.CollectionTest do
  # The Music records are shared ETS data
  use Cinder.ConnCase, async: false
  use Mimic

  require Ash.Query

  import Phoenix.ConnTest, only: [get: 2, html_response: 2]

  import Phoenix.LiveViewTest,
    only: [
      element: 2,
      element: 3,
      has_element?: 2,
      has_element?: 3,
      assert_patch: 3,
      live: 2,
      render: 1,
      render_async: 1,
      render_change: 2,
      render_change: 3,
      render_click: 1,
      render_click: 2,
      render_click: 3,
      render_component: 2,
      render_patch: 2,
      render_submit: 2,
      refute_patched: 1,
      with_target: 2
    ]

  alias Cinder.TestLive.Fixture

  setup do
    artist = generate(artist(name: "Next Artist"))

    for {title, genre} <- [{"Blue", :jazz}, {"Abbey", :rock}] do
      generate(album(title: title, genre: genre, artist_id: artist.id))
    end

    on_exit(fn ->
      Ash.bulk_destroy!(Music.Album, :destroy, %{})
      Ash.bulk_destroy!(Music.Artist, :destroy, %{})
    end)
  end

  # `required: true` only warns at compile time, so without this the error is a
  # `KeyError` on `:id`
  test "a collection without an id is an error that says so" do
    field = %{__slot__: :field, name: "title", inner_block: fn _changed, album -> album.title end}

    assert_raise ArgumentError,
                 "<Cinder.Next.collection> needs an `id`, unique on the page",
                 fn ->
                   render_component(&Cinder.Next.collection/1,
                     resource: Music.Album,
                     field: [field]
                   )
                 end
  end

  test "shows the records in a table, a column per <:field>", %{conn: conn} do
    path =
      Fixture.register(fn assigns ->
        ~H"""
        <Cinder.Next.collection id="albums" resource={Music.Album}>
          <:field :let={album} name="title">{album.title}</:field>
          <:field :let={album} name="artist.name" label="Band">{album.artist.name}</:field>
        </Cinder.Next.collection>
        """
      end)

    conn
    |> visit(path)
    |> assert_has("#albums th", text: "Title")
    |> assert_has("#albums th", text: "Band")
    |> assert_has("#albums tbody tr", count: 2)
    |> assert_has("#albums td", text: "Blue")
    |> assert_has("#albums td", text: "Abbey")
    |> assert_has("#albums td", text: "Next Artist")
  end

  describe "sorting" do
    defp sortable do
      Fixture.register(fn assigns ->
        ~H"""
        <Cinder.Next.collection id="albums" resource={Music.Album}>
          <:field :let={album} name="title" sort>{album.title}</:field>
          <:field :let={album} name="artist.name">{album.artist.name}</:field>
        </Cinder.Next.collection>
        """
      end)
    end

    test "a sort that says where nils go shows its direction", %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="albums" resource={Music.Album}>
            <:field
              :let={album}
              name="title"
              sort={[cycle: [:asc_nils_last, :desc_nils_first, nil]]}
            >
              {album.title}
            </:field>
          </Cinder.Next.collection>
          """
        end)

      conn
      |> visit(path)
      |> click_button("#albums th button", "Title")
      |> assert_has("#albums th[aria-sort=ascending]", text: "Title ▲")
      |> click_button("#albums th button", "Title")
      |> assert_has("#albums th[aria-sort=descending]", text: "Title ▼")
    end

    test "a sort event for a field that isn't sortable (a tampered one) changes nothing",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, sortable())
      before = view |> element("#albums") |> render()
      unknown = "cinder_unknown_#{System.unique_integer([:positive])}"

      for field <- [unknown, "artist.name"] do
        assert render_click(with_target(view, "#albums"), "sort", %{"field" => field}) == before
      end

      assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
    end

    test "clicking a sortable heading sorts by it, then the other way, then not at all",
         %{conn: conn} do
      session = visit(conn, sortable())

      session
      |> refute_has("#albums th button", text: "Artist > Name")
      |> assert_has("#albums th[aria-sort=none]", text: "Title")
      |> click_button("#albums th button", "Title")
      |> assert_has("#albums th[aria-sort=ascending]", text: "Title ▲")
      |> assert_has("#albums tbody tr:first-child td", text: "Abbey")
      |> click_button("#albums th button", "Title")
      |> assert_has("#albums th[aria-sort=descending]", text: "Title ▼")
      |> assert_has("#albums tbody tr:first-child td", text: "Blue")
      |> click_button("#albums th button", "Title")
      |> assert_has("#albums th[aria-sort=none]", text: "Title")
    end
  end

  describe "filtering" do
    defp filterable do
      Fixture.register(fn assigns ->
        ~H"""
        <Cinder.Next.collection id="albums" resource={Music.Album}>
          <:field :let={album} name="title" filter>{album.title}</:field>
          <:field :let={album} name="genre" filter>{album.genre}</:field>
          <:field :let={album} name="artist.name">{album.artist.name}</:field>
        </Cinder.Next.collection>
        """
      end)
    end

    test "typing in a text filter shows only the records that match", %{conn: conn} do
      conn
      |> visit(filterable())
      |> fill_in("Title", with: "ab")
      |> assert_has("#albums tbody tr", count: 1)
      |> assert_has("#albums td", text: "Abbey")
      |> fill_in("Title", with: "")
      |> assert_has("#albums tbody tr", count: 2)
    end

    # Enter in a text box submits the form, which without `phx-submit` the browser
    # does itself, loading the page again
    test "submitting the filters, as Enter does, filters in place", %{conn: conn} do
      conn
      |> visit(filterable())
      |> fill_in("Title", with: "ab")
      |> submit()
      |> assert_has("#albums tbody tr", count: 1)
      |> assert_has("#albums td", text: "Abbey")
    end

    test "choosing in a select filter shows only the records that match", %{conn: conn} do
      conn
      |> visit(filterable())
      |> choose("Jazz")
      |> assert_has("#albums tbody tr", count: 1)
      |> assert_has("#albums td", text: "Blue")
    end

    test "a filter's label and options show in its control", %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="albums" resource={Music.Album}>
            <:field :let={album} name="genre" filter={[label: "Style", prompt: "Any"]}>
              {album.genre}
            </:field>
            <:field :let={album} name="title" filter={[placeholder: "Part of a title"]}>
              {album.title}
            </:field>
          </Cinder.Next.collection>
          """
        end)

      conn
      |> visit(path)
      |> assert_has("#albums th", text: "Genre")
      |> assert_has("#albums-filters label", text: "Style")
      |> assert_has("#albums-filters button", text: "Any")
      |> assert_has("#albums-filters input[placeholder='Part of a title']")
    end

    test "a field that isn't a column filters, with no heading or cells", %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="albums" resource={Music.Album}>
            <:field :let={album} name="title">{album.title}</:field>
            <:field name="genre" filter column={false} />
          </Cinder.Next.collection>
          """
        end)

      conn
      |> visit(path)
      |> assert_has("#albums th", count: 1)
      |> assert_has("#albums tbody tr:first-child td", count: 1)
      |> assert_has("#albums-filters label", text: "Genre")
      |> choose("Jazz")
      |> assert_has("#albums tbody tr", count: 1)
      |> assert_has("#albums td", text: "Blue")
    end
  end

  describe "searching" do
    setup do
      miles = generate(artist(name: "Miles Davis"))
      generate(album(title: "Kind of Blue", genre: :jazz, artist_id: miles.id))
      :ok
    end

    defp searchable(search \\ []) do
      Fixture.register(fn assigns ->
        assigns = assign(assigns, :search, search)

        ~H"""
        <Cinder.Next.collection id="albums" resource={Music.Album} search={@search}>
          <:field :let={album} name="title" search>{album.title}</:field>
          <:field name="artist.name" search column={false} />
        </Cinder.Next.collection>
        """
      end)
    end

    test "typing in the search box shows the records matching any searchable field, in any case",
         %{conn: conn} do
      conn
      |> visit(searchable())
      |> assert_has("#albums-filters label", text: "Search")
      |> assert_has("#albums-filters input[type=search][placeholder='Search...']")
      |> fill_in("Search", with: "BLUE")
      |> assert_has("#albums tbody tr", count: 2)
      |> fill_in("Search", with: "miles")
      |> assert_has("#albums tbody tr", count: 1)
      |> assert_has("#albums td", text: "Kind of Blue")
      |> fill_in("Search", with: "")
      |> assert_has("#albums tbody tr", count: 3)
    end

    test "without a searchable field there's no search box", %{conn: conn} do
      conn
      |> visit(filterable())
      |> refute_has("#albums-filters input[type=search]")
    end

    test "the search box's label and placeholder", %{conn: conn} do
      conn
      |> visit(searchable(label: "Find", placeholder: "Title or artist"))
      |> assert_has("#albums-filters label", text: "Find")
      |> assert_has("#albums-filters input[type=search][placeholder='Title or artist']")
    end

    test "a custom search function's query is the one read", %{conn: conn} do
      # Only an exact artist name, which the default search wouldn't do
      search_fn = fn query, fields, text ->
        %{expr: artist} = Enum.find(fields, &(&1.name == "artist.name"))
        Ash.Query.filter(query, ^artist == ^text)
      end

      conn
      |> visit(searchable(fn: search_fn))
      |> fill_in("Search", with: "miles")
      |> refute_has("#albums tbody tr")
      |> fill_in("Search", with: "Miles Davis")
      |> assert_has("#albums tbody tr", count: 1)
      |> assert_has("#albums td", text: "Kind of Blue")
    end
  end

  # A translation of "Show {selector} per page" decides where the size's select goes
  describe "page_size_label/1" do
    alias Cinder.Next.Collection

    test "splits the text around the select" do
      assert Collection.page_size_label("Show {selector} per page") == {"Show ", " per page"}
      assert Collection.page_size_label("{selector} pro Seite") == {"", " pro Seite"}
    end

    test "a translation without the select's place puts the select after the text" do
      assert Collection.page_size_label("Per page:") == {"Per page:", ""}
    end

    test "a translation placing it twice puts it at the first" do
      assert Collection.page_size_label("Show {selector} of {selector}") ==
               {"Show ", " of {selector}"}
    end
  end

  describe "paging" do
    # With the two albums from the main setup, five, in pages of two
    setup do
      for title <- ["Cold", "Dark", "Echo"], do: generate(album(title: title))
      :ok
    end

    defp paged(query \\ Ash.Query.sort(Music.Album, :title), pagination \\ [size: 2]) do
      Fixture.register(fn assigns ->
        assigns = assign(assigns, query: query, pagination: pagination)

        ~H"""
        <Cinder.Next.collection id="albums" query={@query} pagination={@pagination}>
          <:field :let={album} name="title" sort filter search>{album.title}</:field>
        </Cinder.Next.collection>
        """
      end)
    end

    # Synced to the URL, the rows change when the URL patch comes back, so `timeout`
    # waits for it
    defp titles(session, titles, opts \\ []) do
      titles
      |> Enum.reduce(session, &assert_has(&2, "#albums td", [text: &1] ++ opts))
      |> assert_has("#albums tbody tr", count: length(titles))
    end

    test "the previous and next pages, and where you are", %{conn: conn} do
      conn
      |> visit(paged())
      |> assert_has("#albums nav[aria-label=Pagination]", text: "Page 1 of 3")
      |> titles(["Abbey", "Blue"])
      |> assert_has("#albums nav button[disabled]", text: "Previous page")
      |> click_button("#albums nav button", "Next page")
      |> assert_has("#albums nav", text: "Page 2 of 3")
      |> titles(["Cold", "Dark"])
      |> click_button("#albums nav button", "Next page")
      |> assert_has("#albums nav", text: "Page 3 of 3")
      |> titles(["Echo"])
      |> assert_has("#albums nav button[disabled]", text: "Next page")
      |> click_button("#albums nav button", "Previous page")
      |> titles(["Cold", "Dark"])
    end

    test "the navigation is named in the user's language", %{conn: conn} do
      Gettext.put_locale("de")

      # The static render, as it runs in this process, whose locale that is
      html = conn |> get(paged()) |> html_response(200)
      assert html =~ ~s(<nav aria-label="Seitennavigation">)
    end

    test "on_query_change sends each read's query, without paging, and its count",
         %{conn: conn} do
      path =
        Fixture.register(
          fn assigns ->
            ~H"""
            <Cinder.Next.collection
              id="albums"
              query={Ash.Query.sort(Music.Album, :title)}
              pagination={[size: 2]}
              on_query_change={:albums_query}
            >
              <:field :let={album} name="title" filter>{album.title}</:field>
            </Cinder.Next.collection>
            """
          end,
          forward_to: self()
        )

      conn |> visit(path) |> fill_in("Title", with: "e")
      read = &(&1 |> Ash.read!() |> Enum.map(fn album -> album.title end))

      # The static render's mount sends one too, in this process, so by count
      assert_receive {:albums_query, %{query: query, count: 5} = sent}
      assert %{sent | query: nil} == %{query: nil, count: 5, component_id: "albums"}
      assert read.(query) == ["Abbey", "Blue", "Cold", "Dark", "Echo"]

      assert_receive {:albums_query, %{query: query, count: 3} = sent}
      assert %{sent | query: nil} == %{query: nil, count: 3, component_id: "albums"}
      assert read.(query) == ["Abbey", "Blue", "Echo"]
    end

    # Enter sends the form again, unchanged
    test "filters that don't change stay on the page, and read nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, paged())
      view |> element("#albums-filters") |> render_change(%{"search" => "e"})
      view |> element("#albums nav button", "Next page") |> render_click()
      reject(Ash, :read, 2)

      html = view |> element("#albums-filters") |> render_submit(%{"search" => "e"})
      assert html =~ "Page 2 of 2"
      assert html =~ "Echo"
    end

    test "back to the first page when the sort, the filters or the search change",
         %{conn: conn} do
      conn
      |> visit(paged())
      |> click_button("#albums nav button", "Next page")
      # Already sorted by title, so now the other way
      |> click_button("#albums th button", "Title")
      |> assert_has("#albums nav", text: "Page 1 of 3")
      |> titles(["Echo", "Dark"])
      |> click_button("#albums nav button", "Next page")
      # Abbey, Blue and Echo
      |> fill_in("Search", with: "e")
      |> assert_has("#albums nav", text: "Page 1 of 2")
      |> titles(["Echo", "Blue"])
      |> click_button("#albums nav button", "Next page")
      |> fill_in("Title", with: "e")
      |> assert_has("#albums nav", text: "Page 1 of 2")
    end

    test "when the parent changes the declarations, the page stays if the records would be the same",
         %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection
            id="albums"
            query={assigns[:query] || Ash.Query.sort(Music.Album, :title)}
            pagination={[size: 2]}
          >
            <:field :let={album} name="title" label={assigns[:label]}>{album.title}</:field>
          </Cinder.Next.collection>
          """
        end)

      session = conn |> visit(path) |> click_button("#albums nav button", "Next page")

      parent = fn change ->
        unwrap(session, fn view ->
          Fixture.run(view, change)
          render(view)
        end)
      end

      parent.(&assign(&1, :label, "Name"))
      |> assert_has("#albums th", text: "Name")
      |> assert_has("#albums nav", text: "Page 2 of 3")

      parent.(&assign(&1, :query, Ash.Query.sort(Music.Album, title: :desc)))
      |> assert_has("#albums nav", text: "Page 1 of 3")
      |> titles(["Echo", "Dark"])
    end

    # The user's state is the same, so only the new config says to read again
    test "when the parent changes what's read, on the page the user is on, it's read again",
         %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="albums" query={assigns[:query] || Ash.Query.new(Music.Album)}>
            <:field :let={album} name="title">{album.title}</:field>
          </Cinder.Next.collection>
          """
        end)

      {:ok, view, _html} = live(conn, path)
      Fixture.run(view, &assign(&1, :query, Ash.Query.filter(Music.Album, title == "Abbey")))

      html = render(view)
      assert html =~ "Abbey"
      refute html =~ "Blue"
    end

    test "no controls when everything fits on one page", %{conn: conn} do
      conn
      |> visit(paged(Ash.Query.sort(Music.Album, :title), size: 5))
      |> titles(["Abbey", "Blue", "Cold", "Dark", "Echo"])
      |> refute_has("#albums nav")
    end

    # Which sizes, and what a new one does to the page, are `State`'s
    defp page_size(session, size), do: select(session, "Show", option: size, exact: false)

    test "the page size can be chosen when there are size options, even on one page",
         %{conn: conn} do
      conn
      |> visit(paged())
      |> refute_has("#albums select")

      conn
      |> visit(paged(Ash.Query.sort(Music.Album, :title), size: 5, size_options: [2, 5]))
      |> titles(["Abbey", "Blue", "Cold", "Dark", "Echo"])
      |> refute_has("#albums nav button")
      |> page_size("2")
      |> titles(["Abbey", "Blue"])
    end

    test "the app's default size and options, unless the collection gives a size",
         %{conn: conn} do
      Cinder.TestHelpers.put_app_env(:default_pagination, size: 2, size_options: [2, 3])

      conn
      |> visit(paged(Ash.Query.sort(Music.Album, :title), []))
      |> titles(["Abbey", "Blue"])
      |> page_size("3")
      |> titles(["Abbey", "Blue", "Cold"])

      conn
      |> visit(paged(Ash.Query.sort(Music.Album, :title), size: 5))
      |> titles(["Abbey", "Blue", "Cold", "Dark", "Echo"])
      |> refute_has("#albums select")
    end

    test "with the app's default, a `pagination` that isn't a keyword list is still an error" do
      Cinder.TestHelpers.put_app_env(:default_pagination, size: 2)

      field = %{
        __slot__: :field,
        name: "title",
        inner_block: fn _changed, album -> album.title end
      }

      assert_raise ArgumentError,
                   ~s(<Cinder.Next.collection id="albums">: invalid value for :pagination option: ) <>
                     "expected keyword list, got: false",
                   fn ->
                     render_component(&Cinder.Next.collection/1,
                       id: "albums",
                       resource: Music.Album,
                       field: [field],
                       pagination: false
                     )
                   end
    end

    test "0.18's default_page_size is an error saying what to write instead" do
      Cinder.TestHelpers.put_app_env(:default_page_size, 50)

      field = %{
        __slot__: :field,
        name: "title",
        inner_block: fn _changed, album -> album.title end
      }

      assert_raise ArgumentError,
                   ~s(<Cinder.Next.collection id="albums">: ) <>
                     "`config :cinder, default_page_size:` is now `default_pagination:`, " <>
                     "as `[size: 25, size_options: [10, 25, 50]]`",
                   fn ->
                     render_component(&Cinder.Next.collection/1,
                       id: "albums",
                       resource: Music.Album,
                       field: [field]
                     )
                   end
    end

    test "choosing a page size shows the first page of that many", %{conn: conn} do
      conn
      |> visit(paged(Ash.Query.sort(Music.Album, :title), size: 2, size_options: [2, 3]))
      |> click_button("#albums nav button", "Next page")
      |> page_size("3")
      |> assert_has("#albums nav", text: "Page 1 of 2")
      |> titles(["Abbey", "Blue", "Cold"])
    end

    test "an action that doesn't paginate shows every record", %{conn: conn} do
      conn
      |> visit(paged(Ash.Query.for_read(Music.Album, :by_context), []))
      |> titles(["Abbey", "Blue", "Cold", "Dark", "Echo"])
      |> refute_has("#albums nav")
    end

    test "an action that can't count shows the page without a total", %{conn: conn} do
      query = Music.Album |> Ash.Query.for_read(:uncountable) |> Ash.Query.sort(:title)

      conn
      |> visit(paged(query))
      |> assert_has("#albums nav", text: "Page 1")
      |> refute_has("#albums nav", text: "of")
      |> click_button("#albums nav button", "Next page")
      |> titles(["Cold", "Dark"])
    end

    test "a page that isn't a positive number (a tampered event) is ignored", %{conn: conn} do
      conn
      |> visit(paged())
      |> unwrap(fn view ->
        next = element(view, "#albums nav button", "Next page")
        ["0", "-1", "two"] |> Enum.map(&render_click(next, %{"page" => &1})) |> List.last()
      end)
      |> assert_has("#albums nav", text: "Page 1 of 3")
    end

    test "by keyset, the previous and next pages, with no page number", %{conn: conn} do
      conn
      |> visit(paged(Ash.Query.sort(Music.Album, :title), mode: :keyset, size: 2))
      |> titles(["Abbey", "Blue"])
      |> refute_has("#albums nav span")
      |> assert_has("#albums nav button[disabled]", text: "Previous page")
      |> click_button("#albums nav button", "Next page")
      |> titles(["Cold", "Dark"])
      |> click_button("#albums nav button", "Next page")
      |> titles(["Echo"])
      |> assert_has("#albums nav button[disabled]", text: "Next page")
      |> click_button("#albums nav button", "Previous page")
      |> titles(["Cold", "Dark"])
      |> click_button("#albums nav button", "Previous page")
      |> titles(["Abbey", "Blue"])
      |> assert_has("#albums nav button[disabled]", text: "Previous page")
    end

    # The offset test can't tell `State.first_page/1` from setting the page number alone
    test "by keyset, back to the first page when the sort or the filters change",
         %{conn: conn} do
      conn
      |> visit(paged(Ash.Query.sort(Music.Album, :title), mode: :keyset, size: 2))
      |> click_button("#albums nav button", "Next page")
      |> click_button("#albums th button", "Title")
      |> titles(["Echo", "Dark"])
      |> assert_has("#albums nav button[disabled]", text: "Previous page")
      |> click_button("#albums nav button", "Next page")
      # Abbey, Blue and Echo
      |> fill_in("Title", with: "e")
      |> titles(["Echo", "Blue"])
      |> assert_has("#albums nav button[disabled]", text: "Previous page")
    end

    test "each mode ignores the other's events (tampered ones)", %{conn: conn} do
      conn
      |> visit(paged(Ash.Query.sort(Music.Album, :title), mode: :keyset, size: 2))
      |> unwrap(&(&1 |> with_target("#albums") |> render_click("page", %{"page" => "2"})))
      |> titles(["Abbey", "Blue"])

      conn
      |> visit(paged())
      |> unwrap(&(&1 |> with_target("#albums") |> render_click("next_page", %{})))
      |> assert_has("#albums nav", text: "Page 1 of 3")
    end
  end

  describe "loading" do
    # Every other test here reads as it renders (see `Cinder.ConnCase`)
    setup {Cinder.TestHelpers, :enable_async_loading}

    defp loading(initial_load \\ nil) do
      Fixture.register(fn assigns ->
        assigns = assign(assigns, initial_load: initial_load)

        ~H"""
        <Cinder.Next.collection
          id="albums"
          query={Ash.Query.sort(Music.Album, :title)}
          initial_load={@initial_load}
        >
          <:field :let={album} name="title" sort>{album.title}</:field>
        </Cinder.Next.collection>
        """
      end)
    end

    defp page_html(conn, path), do: conn |> get(path) |> html_response(200)

    # The view's next read waits once it reaches Ash, so what's shown meanwhile can't
    # race its result. It sends `{:reading, pid}`; send the pid `:continue` to finish.
    defp pause_read(view) do
      test_pid = self()
      allow(Ash, test_pid, view.pid)

      expect(Ash, :read, fn query, opts ->
        send(test_pid, {:reading, self()})

        receive do
          :continue -> call_original(Ash, :read, [query, opts])
        after
          5_000 -> raise "the test didn't let the read finish"
        end
      end)
    end

    test "the page's HTML says it's loading, with no rows, and they arrive once it's connected",
         %{conn: conn} do
      path = loading()
      html = page_html(conn, path)
      assert html =~ ~s(aria-busy="true")
      assert html =~ "Loading..."
      refute html =~ "Abbey"
      refute html =~ "No results found"

      conn
      |> visit(path)
      |> assert_has("#albums td", text: "Abbey", timeout: 1000)
      |> refute_has("#albums table[aria-busy]")
      |> refute_has("#albums", text: "Loading...")
    end

    test "the <:loading> slot instead", %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="albums" resource={Music.Album}>
            <:field :let={album} name="title">{album.title}</:field>
            <:loading><p>Fetching albums</p></:loading>
          </Cinder.Next.collection>
          """
        end)

      html = page_html(conn, path)
      assert html =~ "<p>Fetching albums</p>"
      refute html =~ "Loading..."

      conn
      |> visit(path)
      |> assert_has("#albums td", text: "Abbey", timeout: 1000)
      |> refute_has("#albums", text: "Fetching albums")
    end

    test "read first, by the collection or the app's default, the page's HTML has the rows",
         %{conn: conn} do
      assert page_html(conn, loading(:sync)) =~ "Abbey"

      Cinder.TestHelpers.put_app_env(:default_initial_load, :sync)
      assert page_html(conn, loading()) =~ "Abbey"
      refute page_html(conn, loading(:async)) =~ "Abbey"
    end

    test "read first and synced, the page's HTML follows the URL", %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection
            id="albums"
            query={Ash.Query.sort(Music.Album, :title)}
            initial_load={:sync}
            url_state={@url_state}
          >
            <:field :let={album} name="title" sort filter>{album.title}</:field>
          </Cinder.Next.collection>
          """
        end)

      filtered = page_html(conn, path <> "?title=Blue")
      assert filtered =~ ~r/<td>\s*Blue/
      refute filtered =~ "Abbey"
      assert page_html(conn, path <> "?sort=-title") =~ ~r/Blue.*Abbey/s
    end

    # The read is paused, so what's shown while it's in flight can't race its result
    test "while a read is in flight, the rows shown stay, marked busy", %{conn: conn} do
      {:ok, view, _html} = live(conn, loading())
      render_async(view)
      pause_read(view)

      view |> element("#albums th button", "Title") |> render_click()
      assert_receive {:reading, read}

      html = render(view)
      assert html =~ ~s(aria-busy="true")
      assert html =~ "Loading..."
      assert html =~ ~r/Abbey.*Blue/s

      send(read, :continue)
      html = render_async(view)
      refute html =~ "aria-busy"
      assert html =~ ~r/Blue.*Abbey/s
    end

    # Synced, the URL patch renders the collection again during the read, and so can
    # the parent
    test "a synced page change stays busy through the URL patch and a parent render",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, synced(size: 1))
      render_async(view)
      pause_read(view)

      view |> element("#albums nav button", "Next page") |> render_click()
      assert_receive {:reading, read}
      Fixture.run(view, &assign(&1, :unrelated, true))

      html = render(view)
      assert html =~ ~s(aria-busy="true")
      assert html =~ "Loading..."

      send(read, :continue)
      html = render_async(view)
      refute html =~ "aria-busy"
      assert html =~ "Page 2 of 2"
    end

    # How many match is the old search's until the new one's read lands, so offering
    # "all N matching" meanwhile would select a different N
    test "while a new search is read, all matching isn't offered, nor selectable",
         %{conn: conn} do
      more_albums()
      {:ok, view, _html} = live(conn, all_matching())
      render_async(view)
      search = &render_change(with_target(view, "#albums"), "filter", %{"search" => &1})

      search.("e")
      render_async(view)
      render_click(with_target(view, "#albums"), "select_page", %{})
      assert render(view) =~ "Select all 3 matching"
      assert_receive {:picked, %{selected_count: 2}}

      pause_read(view)
      search.("")
      assert_receive {:reading, read}
      refute render(view) =~ "matching"

      select_all_matching(view)
      assert has_element?(view, "#albums-bulk-count", "2 selected")
      refute_receive {:picked, _payload}

      send(read, :continue)
      assert render_async(view) =~ "Select all 5 matching"
      assert has_element?(view, "#albums-bulk-count", "2 selected")
    end

    # Whatever happens meanwhile: here a parent render that needs no read of its own
    test "while a read runs, a parent render doesn't bring the offer back", %{conn: conn} do
      more_albums()
      {:ok, view, _html} = live(conn, all_matching())
      render_async(view)
      search = &render_change(with_target(view, "#albums"), "filter", %{"search" => &1})

      search.("e")
      render_async(view)
      render_click(with_target(view, "#albums"), "select_page", %{})
      assert_receive {:picked, %{selected_count: 2}}

      pause_read(view)
      search.("")
      assert_receive {:reading, read}

      Fixture.run(view, &assign(&1, :title_label, "Name"))
      assert has_element?(view, "#albums th", "Name")
      refute render(view) =~ "matching"

      select_all_matching(view)
      assert has_element?(view, "#albums-bulk-count", "2 selected")
      refute_receive {:picked, _payload}

      send(read, :continue)
      assert render_async(view) =~ "Select all 5 matching"
    end

    # A new actor, tenant, source... may read different records, so the old ones
    # aren't shown under it, as they are while a sort is read
    test "while a read for a new actor runs, the old rows aren't shown", %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection
            id="albums"
            query={Ash.Query.sort(Music.Album, :title)}
            actor={assigns[:actor]}
          >
            <:field :let={album} name="title">{album.title}</:field>
          </Cinder.Next.collection>
          """
        end)

      {:ok, view, _html} = live(conn, path)
      assert render_async(view) =~ "Abbey"

      pause_read(view)
      Fixture.run(view, &assign(&1, :actor, %{id: "someone else"}))
      assert_receive {:reading, read}
      html = render(view)
      refute html =~ "Abbey"
      assert html =~ "Loading..."

      send(read, :continue)
      assert render_async(view) =~ "Abbey"
    end

    # The old records would reach slots written for the new source
    test "while a read for a new source runs, its slots aren't given the old records",
         %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          assigns = assign(assigns, resource: assigns[:resource] || Music.Album)

          ~H"""
          <Cinder.Next.collection id="albums" resource={@resource}>
            <:field :if={@resource == Music.Album} :let={album} name="title">
              {album.title}
            </:field>
            <:field :if={@resource == Music.Artist} :let={artist} name="name">
              {artist.name}
            </:field>
          </Cinder.Next.collection>
          """
        end)

      {:ok, view, _html} = live(conn, path)
      assert render_async(view) =~ "Abbey"

      pause_read(view)
      Fixture.run(view, &assign(&1, :resource, Music.Artist))
      assert_receive {:reading, read}
      refute render(view) =~ "Abbey"

      send(read, :continue)
      assert render_async(view) =~ "Next Artist"
    end

    # Switching reads nothing, so it neither starts a read nor stops the one running
    test "switching layout while a read runs keeps it, and its records arrive in the new one",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, switching())
      render_async(view)

      pause_read(view)
      view |> element("#albums th button", "Title") |> render_click()
      assert_receive {:reading, read}
      view |> element("#albums-layout button", "Grid") |> render_click()
      html = render(view)
      assert html =~ ~s(aria-busy="true")
      assert html =~ ~r/Abbey card.*Blue card/s

      send(read, :continue)
      html = render_async(view)
      refute html =~ "aria-busy"
      assert html =~ ~r/Blue card.*Abbey card/s
    end

    # A read still running when it's no longer wanted is superseded, whatever replaces it
    test "a required argument cleared while its read runs shows nothing from that read",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, by_genre(type: :text))
      render_async(view)
      pause_read(view)

      filter = fn genre ->
        view
        |> with_target("#albums")
        |> render_change("filter", %{"filters" => %{"genre" => genre}})
      end

      filter.("rock")
      assert_receive {:reading, read}
      filter.("")

      send(read, :continue)
      refute render_async(view) =~ "Abbey"
    end

    # The engine catches what raises, so only an exit is left to crash the read
    @tag :capture_log
    test "a read that crashes is a failure", %{conn: conn} do
      {:ok, view, _html} = live(conn, loading())
      render_async(view)

      allow(Ash, self(), view.pid)
      expect(Ash, :read, fn _query, _opts -> exit(:boom) end)

      view |> element("#albums th button", "Title") |> render_click()
      assert render_async(view) =~ "An error occurred while loading data"
    end
  end

  describe "failed reads" do
    defp fail_next_read(view) do
      allow(Ash, self(), view.pid)
      stub(Ash, :read, &call_original(Ash, :read, [&1, &2]))
      expect(Ash, :read, fn _query, _opts -> {:error, Ash.Error.to_error_class("Simulated")} end)
    end

    @tag :capture_log
    test "send no query", %{conn: conn} do
      path =
        Fixture.register(
          fn assigns ->
            ~H"""
            <Cinder.Next.collection
              id="albums"
              resource={Music.Album}
              action={:failing}
              on_query_change={:albums_query}
            >
              <:field :let={album} name="title">{album.title}</:field>
            </Cinder.Next.collection>
            """
          end,
          forward_to: self()
        )

      conn
      |> visit(path)
      |> assert_has("#albums [role=alert]", text: "An error occurred while loading data")

      refute_received {:albums_query, _sent}
    end

    # The engine logs the failed read
    @tag :capture_log
    test "show an error and a way to try again, with no rows, through a parent's re-render",
         %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="albums" resource={Music.Album} action={:failing}>
            <:field :let={album} name="title" label={assigns[:label]}>{album.title}</:field>
          </Cinder.Next.collection>
          """
        end)

      conn
      |> visit(path)
      |> assert_has("#albums [role=alert]", text: "An error occurred while loading data")
      |> assert_has("#albums button", text: "Try again")
      |> refute_has("#albums tbody tr")
      |> unwrap(fn view ->
        Fixture.run(view, &assign(&1, :label, "Name"))
        render(view)
      end)
      |> assert_has("#albums th", text: "Name")
      |> assert_has("#albums [role=alert]", text: "An error occurred while loading data")
    end

    @tag :capture_log
    test "the <:error> slot instead, which can try again", %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="albums" query={Ash.Query.sort(Music.Album, :title)}>
            <:field :let={album} name="title" sort>{album.title}</:field>
            <:error :let={error}>
              <p>Albums failed to load</p>
              <button type="button" phx-click={error.retry}>Again</button>
            </:error>
          </Cinder.Next.collection>
          """
        end)

      {:ok, view, _html} = live(conn, path)
      fail_next_read(view)

      html = view |> element("#albums th button", "Title") |> render_click()
      assert html =~ "Albums failed to load"
      refute html =~ "An error occurred while loading data"

      html = view |> element("#albums button", "Again") |> render_click()
      refute html =~ "Albums failed to load"
      assert html =~ ~r/Blue.*Abbey/s
    end

    test "a retry when nothing failed reads nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, loading())
      reject(Ash, :read, 2)

      assert view |> with_target("#albums") |> render_click("retry", %{}) =~ "Abbey"
    end
  end

  # What's applied is `State.applied/2`'s
  describe "no records" do
    test "says so", %{conn: conn} do
      conn
      |> visit(filterable())
      |> refute_has("#albums", text: "No results found")
      |> fill_in("Title", with: "zz")
      |> refute_has("#albums tbody tr")
      |> assert_has("#albums", text: "No results found")
    end

    test "the <:empty> slot instead, with what's applied", %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="albums" resource={Music.Album}>
            <:field :let={album} name="title" filter>{album.title}</:field>
            <:empty :let={empty}>
              <p>Filtered: {to_string(empty.filtered?)}, title: {empty.filters["title"]}</p>
            </:empty>
          </Cinder.Next.collection>
          """
        end)

      conn
      |> visit(path)
      |> refute_has("#albums p", text: "Filtered")
      |> fill_in("Title", with: "zz")
      |> assert_has("#albums p", text: "Filtered: true, title: zz")
      |> refute_has("#albums", text: "No results found")
    end
  end

  describe "URL sync" do
    # With the two albums from the main setup, five, in pages of two
    setup do
      for {title, genre} <- [{"Cold", :rock}, {"Dark", :jazz}, {"Echo", :rock}] do
        generate(album(title: title, genre: genre))
      end

      :ok
    end

    defp synced(pagination \\ [size: 2]) do
      Fixture.register(fn assigns ->
        assigns = assign(assigns, pagination: pagination)

        ~H"""
        <Cinder.Next.collection
          id="albums"
          query={Ash.Query.sort(Music.Album, :title)}
          pagination={@pagination}
          url_state={@url_state}
        >
          <:field :let={album} name="title" sort filter search>{album.title}</:field>
          <:field name="genre" filter column={false} />
        </Cinder.Next.collection>
        """
      end)
    end

    test "what the user does goes in the URL", %{conn: conn} do
      path = synced()

      conn
      |> visit(path)
      |> click_button("#albums th button", "Title")
      |> assert_path(path, query_params: %{sort: "-title"}, timeout: 500)
      |> click_button("#albums nav button", "Next page")
      |> assert_path(path, query_params: %{sort: "-title", page: "2"}, timeout: 500)
      |> fill_in("Search", with: "e")
      |> assert_path(path, query_params: %{sort: "-title", search: "e"}, timeout: 500)
      # Of Echo, Blue and Abbey
      |> fill_in("Title", with: "b")
      |> assert_path(path, query_params: %{sort: "-title", search: "e", title: "b"}, timeout: 500)
      |> titles(["Blue", "Abbey"], timeout: 500)
    end

    test "visiting a URL shows what it says", %{conn: conn} do
      conn
      |> visit(synced() <> "?sort=-title&page=2&genre=rock")
      |> assert_has("#albums nav", text: "Page 2 of 2")
      |> titles(["Abbey"], timeout: 500)
      |> assert_has("#albums th[aria-sort=descending]", text: "Title")
    end

    test "going back to the default takes it out of the URL", %{conn: conn} do
      path = synced()

      conn
      |> visit(path)
      |> fill_in("Search", with: "e")
      |> click_button("#albums nav button", "Next page")
      |> assert_path(path, query_params: %{search: "e", page: "2"}, timeout: 500)
      |> click_button("#albums nav button", "Previous page")
      |> assert_path(path, query_params: %{search: "e"}, timeout: 500)
      |> fill_in("Title", with: "b")
      |> assert_path(path, query_params: %{search: "e", title: "b"}, timeout: 500)
      |> fill_in("Title", with: "")
      |> assert_path(path, query_params: %{search: "e"}, timeout: 500)
      |> fill_in("Search", with: "")
      |> assert_path(path, query_params: %{}, timeout: 500)
    end

    test "a page size goes in the URL, and back at the default leaves it", %{conn: conn} do
      path = synced(size: 2, size_options: [2, 3])

      conn
      |> visit(path)
      |> page_size("3")
      |> assert_path(path, query_params: %{page_size: "3"}, timeout: 500)
      |> titles(["Abbey", "Blue", "Cold"], timeout: 500)
      |> page_size("2")
      |> assert_path(path, query_params: %{}, timeout: 500)
    end

    # Without `sort`, the URL has the default sort, so unsorted has to be in it
    test "sorting to unsorted, when the default sorts, stays unsorted on a reload", %{conn: conn} do
      path = synced()

      conn
      |> visit(path)
      |> click_button("#albums th button", "Title")
      |> assert_path(path, query_params: %{sort: "-title"}, timeout: 500)
      |> click_button("#albums th button", "Title")
      |> assert_path(path, query_params: %{sort: ""}, timeout: 500)
      |> reload_page()
      |> assert_has("#albums th[aria-sort=none]", text: "Title")
    end

    test "the app's own params stay", %{conn: conn} do
      path = synced()

      conn
      |> visit(path <> "?tab=albums")
      |> click_button("#albums nav button", "Next page")
      |> assert_path(path, query_params: %{tab: "albums", page: "2"}, timeout: 500)
    end

    test "a URL change from elsewhere (the back button) is shown", %{conn: conn} do
      path = synced()

      conn
      |> visit(path)
      |> click_button("#albums nav button", "Next page")
      |> unwrap(&render_patch(&1, path <> "?sort=-title"))
      |> assert_has("#albums nav", text: "Page 1 of 3")
      |> titles(["Echo", "Dark"], timeout: 500)
    end

    # So a quick second change starts from this one, not from before it
    test "a change, its URL and its records are done within its event", %{conn: conn} do
      path = synced()
      {:ok, view, _html} = live(conn, path)

      html = view |> element("#albums th button", "Title") |> render_click()
      assert html =~ ~r/Echo.*Dark/s
      assert_patch(view, path <> "?sort=-title", 0)
    end

    test "filters that don't change stay on the page, with no patch or read", %{conn: conn} do
      {:ok, view, _html} = live(conn, synced() <> "?search=e&page=2")
      reject(Ash, :read, 2)

      html = view |> element("#albums-filters") |> render_change(%{"search" => "e"})
      assert html =~ "Page 2 of 2"
      refute_patched(view)
    end

    test "a page past the last shows the last, and the URL follows", %{conn: conn} do
      path = synced()

      conn
      |> visit(path <> "?page=9")
      |> assert_has("#albums nav", text: "Page 3 of 3")
      |> titles(["Echo"])
      |> assert_path(path, query_params: %{page: "3"}, timeout: 500)
    end

    # The cursor's value is Ash's, so the URL is only checked for having it
    test "by keyset, the page goes in the URL, and a reload shows it", %{conn: conn} do
      path = synced(mode: :keyset, size: 2)

      conn
      |> visit(path)
      |> click_button("#albums nav button", "Next page")
      |> refute_path(path, query_params: %{}, timeout: 500)
      |> reload_page()
      |> titles(["Cold", "Dark"])
      |> click_button("#albums nav button", "Previous page")
      |> refute_path(path, query_params: %{}, timeout: 500)
      |> reload_page()
      |> titles(["Abbey", "Blue"])
    end

    test "a cursor that isn't one shows the first page, and leaves the URL", %{conn: conn} do
      path = synced(mode: :keyset, size: 2)

      conn
      |> visit(path <> "?after=not-a-cursor")
      |> titles(["Abbey", "Blue"], timeout: 500)
      |> assert_path(path, query_params: %{}, timeout: 500)
    end

    # A failed page isn't left as an emptied one is: its records are unknown. Only a
    # cursor that isn't one goes back to the first page.
    @tag :capture_log
    test "by keyset, a failed read keeps its page in the URL, to try again", %{conn: conn} do
      path = synced(mode: :keyset, size: 2)

      conn
      |> visit(path)
      |> unwrap(fn view ->
        fail_next_read(view)
        render(view)
      end)
      |> click_button("#albums nav button", "Next page")
      |> assert_has("#albums [role=alert]", text: "An error occurred while loading data")
      |> refute_path(path, query_params: %{}, timeout: 500)
      |> click_button("#albums button", "Try again")
      |> titles(["Cold", "Dark"])
    end

    test "when the parent changes the declarations and the page resets, so does the URL",
         %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection
            id="albums"
            query={assigns[:query] || Ash.Query.sort(Music.Album, :title)}
            pagination={[size: 2]}
            url_state={@url_state}
          >
            <:field :let={album} name="title">{album.title}</:field>
          </Cinder.Next.collection>
          """
        end)

      conn
      |> visit(path)
      |> click_button("#albums nav button", "Next page")
      |> assert_path(path, query_params: %{page: "2"}, timeout: 500)
      |> unwrap(fn view ->
        Fixture.run(view, &assign(&1, :query, Ash.Query.sort(Music.Album, title: :desc)))
        render(view)
      end)
      |> assert_path(path, query_params: %{}, timeout: 500)
      |> titles(["Echo", "Dark"], timeout: 500)
    end
  end

  test "reads as the actor given", %{conn: conn} do
    path =
      Fixture.register(fn assigns ->
        ~H"""
        <Cinder.Next.collection id="albums" resource={Music.Album} actor={%{name: "Rebecca"}}>
          <:field :let={album} name="viewer">{album.viewer}</:field>
        </Cinder.Next.collection>
        """
      end)

    conn
    |> visit(path)
    |> assert_has("#albums td", text: "Rebecca", count: 2)
  end

  describe "read action arguments" do
    defp by_genre(input \\ []) do
      Fixture.register(fn assigns ->
        assigns = assign(assigns, input: input)

        ~H"""
        <Cinder.Next.collection id="albums" resource={Music.Album} action={:by_genre} url_state={@url_state}>
          <:field :let={album} name="title">{album.title}</:field>
          <:argument name="genre" input={@input} />
        </Cinder.Next.collection>
        """
      end)
    end

    # A form doesn't say a field is required before it's used
    test "nothing is read until a required argument has a value, and no error shows",
         %{conn: conn} do
      conn
      |> visit(by_genre())
      |> assert_has("#albums-filters label", text: "Genre")
      |> refute_has("#albums tbody tr")
      |> refute_has("#albums", text: "required")
      |> choose("Jazz")
      |> assert_has("#albums tbody tr", count: 1)
      |> assert_has("#albums td", text: "Blue")
    end

    test "a value the action can't use shows its message under the input, and no records",
         %{conn: conn} do
      conn
      |> visit(by_genre(type: :text))
      |> fill_in("Genre", with: "polka")
      |> assert_has("#albums-filters", text: "is invalid")
      |> refute_has("#albums tbody tr")
      |> refute_has("#albums", text: "No results found")
      |> fill_in("Genre", with: "rock")
      |> refute_has("#albums-filters", text: "is invalid")
      |> assert_has("#albums td", text: "Abbey")
    end

    # The app's default, which an attr overrides as any app default does
    test "a message goes through translate_error, as an app's forms' do", %{conn: conn} do
      Cinder.TestHelpers.put_app_env(:translate_error, fn {message, _vars} ->
        "Translated: #{message}"
      end)

      conn
      |> visit(by_genre(type: :text))
      |> fill_in("Genre", with: "polka")
      |> assert_has("#albums-filters", text: "Translated: is invalid")
    end

    # There's nothing to show past the first page, as there would be no records
    test "a value the action can't use, from the URL past the first page, shows the first",
         %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection
            id="albums"
            resource={Music.Album}
            action={:by_genre}
            pagination={[size: 1]}
            url_state={@url_state}
          >
            <:field :let={album} name="title">{album.title}</:field>
            <:argument name="genre" input={[type: :text]} />
          </Cinder.Next.collection>
          """
        end)

      conn
      |> visit(path <> "?genre=polka&page=2")
      |> assert_has("#albums-filters", text: "is invalid")
      |> assert_path(path, query_params: %{genre: "polka"}, timeout: 500)
    end

    test "an argument's value goes in the URL, and comes back from it", %{conn: conn} do
      path = by_genre()

      conn
      |> visit(path)
      |> choose("Jazz")
      |> assert_path(path, query_params: %{genre: "jazz"}, timeout: 500)

      conn
      |> visit(path <> "?genre=rock")
      |> assert_has("#albums tbody tr", count: 1)
      |> assert_has("#albums td", text: "Abbey")
    end

    test "an argument's value cleared leaves the URL", %{conn: conn} do
      path = by_genre(type: :text)

      conn
      |> visit(path)
      |> fill_in("Genre", with: "rock")
      |> assert_path(path, query_params: %{genre: "rock"}, timeout: 500)
      |> fill_in("Genre", with: "")
      |> assert_path(path, query_params: %{}, timeout: 500)
    end

    test "an argument with a `param` goes by it in the URL", %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="albums" resource={Music.Album} action={:by_genre} url_state={@url_state}>
            <:field :let={album} name="title">{album.title}</:field>
            <:argument name="genre" param="style" />
          </Cinder.Next.collection>
          """
        end)

      conn
      |> visit(path)
      |> choose("Jazz")
      |> assert_path(path, query_params: %{style: "jazz"}, timeout: 500)
      |> assert_has("#albums td", text: "Blue")

      conn
      |> visit(path <> "?style=rock")
      |> assert_has("#albums td", text: "Abbey")
    end
  end

  describe "selection" do
    defp album_id(title) do
      Music.Album |> Ash.Query.filter(title == ^title) |> Ash.read_one!() |> Map.fetch!(:id)
    end

    # Phoenix renders a `true` boolean attribute bare, so this finds the checked boxes
    @checked "#albums tbody input[type=checkbox][checked]"

    defp checked(session, 0), do: refute_has(session, @checked)
    defp checked(session, count), do: assert_has(session, @checked, count: count)

    defp click_box(session, selector) do
      unwrap(session, fn view -> view |> element(selector) |> render_click() end)
    end

    # `selectable` decides what can be picked; a pick it later excludes stays (as in
    # 0.18), so its box stays enabled for unticking
    test "a record picked before the parent's `selectable` excludes it stays, and can be unticked",
         %{conn: conn} do
      path =
        Fixture.register(
          fn assigns ->
            ~H"""
            <Cinder.Next.collection
              id="albums"
              query={Ash.Query.sort(Music.Album, :title)}
              selectable={assigns[:selectable] || true}
              on_selection_change={:picked}
            >
              <:field :let={album} name="title">{album.title}</:field>
            </Cinder.Next.collection>
            """
          end,
          forward_to: self()
        )

      abbey = "#albums-select-#{album_id("Abbey")}"

      conn
      |> visit(path)
      |> click_box(abbey)
      |> unwrap(fn view ->
        Fixture.run(view, &assign(&1, :selectable, fn album -> album.title != "Abbey" end))
        render(view)
      end)
      |> assert_has("#{abbey}[checked]")
      |> refute_has("#{abbey}[disabled]")
      |> click_box(abbey)
      |> refute_has("#{abbey}[checked]")
      |> assert_has("#{abbey}[disabled]")

      assert_receive {:picked, %{selected_count: 1}}
      assert_receive {:picked, %{selected_count: 0}}
    end

    # The parent hears of changes only when the test does: without a `handle_info`
    # clause for the message, the fixture crashes, as a real parent would
    defp selectable(selectable, opts \\ []) do
      on_change = if opts[:forward_to], do: :picked

      Fixture.register(
        fn assigns ->
          assigns = assign(assigns, selectable: selectable, on_change: on_change)

          ~H"""
          <Cinder.Next.collection
            id="albums"
            query={Ash.Query.sort(Music.Album, :title)}
            actor={assigns[:actor]}
            selectable={@selectable}
            on_selection_change={@on_change}
          >
            <:field :let={album} name="title">{album.title}</:field>
            <:field name="genre" filter column={false} />
          </Cinder.Next.collection>
          """
        end,
        opts
      )
    end

    test "a record's box selects it, and the heading's selects or clears the page",
         %{conn: conn} do
      conn
      |> visit(selectable(true))
      |> assert_has("#albums th input[type=checkbox][aria-label='Select all on this page']")
      |> assert_has("#albums tbody input[type=checkbox][aria-label='Select row']", count: 2)
      |> click_box("#albums-select-#{album_id("Blue")}")
      |> checked(1)
      |> assert_has("#albums-select-#{album_id("Blue")}[checked]")
      |> refute_has("#albums th input[checked]")
      |> click_box("#albums th input")
      |> checked(2)
      |> assert_has("#albums th input[checked]")
      |> click_box("#albums th input")
      |> checked(0)
    end

    test "a record that can't be selected has a disabled box", %{conn: conn} do
      abbey = album_id("Abbey")
      blue = album_id("Blue")

      conn
      |> visit(selectable(&(&1.genre == :jazz)))
      |> assert_has("#albums-select-#{abbey}[disabled]")
      |> click_box("#albums th input")
      |> checked(1)
      |> assert_has("#albums-select-#{blue}[checked]")
    end

    # As TanStack Table does: a filter hides selected records, it doesn't unselect them
    test "the selection stays when filtering, and is cleared when the actor changes",
         %{conn: conn} do
      blue = album_id("Blue")

      conn
      |> visit(selectable(true))
      |> click_box("#albums-select-#{blue}")
      |> choose("Rock")
      |> checked(0)
      |> choose("Jazz")
      |> assert_has("#albums-select-#{blue}[checked]")
      |> unwrap(fn view ->
        Fixture.run(view, &assign(&1, :actor, %{name: "Someone"}))
        render(view)
      end)
      |> checked(0)
    end

    # Arguments decide what the read action reads, as the action does, so a bulk
    # action only reaches records selected under the arguments it runs with
    # Synced, as that's the longer way round: the new argument comes back from the URL
    test "changing an argument clears the selection", %{conn: conn} do
      blue = album_id("Blue")

      cleared = %{
        selected_ids: MapSet.new(),
        selected_count: 0,
        all_matching?: false,
        excluded_ids: MapSet.new(),
        component_id: "albums"
      }

      path =
        Fixture.register(
          fn assigns ->
            ~H"""
            <Cinder.Next.collection
              id="albums"
              resource={Music.Album}
              action={:by_genre}
              selectable
              url_state={@url_state}
              on_selection_change={:picked}
            >
              <:field :let={album} name="title" filter>{album.title}</:field>
              <:argument name="genre" />
            </Cinder.Next.collection>
            """
          end,
          forward_to: self()
        )

      conn
      |> visit(path)
      |> choose("Jazz")
      |> click_box("#albums-select-#{blue}")
      |> fill_in("Title", with: "B")
      |> checked(1)
      |> choose("Rock")
      |> choose("Jazz")
      |> checked(0)

      assert_receive {:picked, %{selected_count: 1}}
      assert_receive {:picked, ^cleared}
    end

    test "the parent hears of each change, and only of changes", %{conn: conn} do
      blue = album_id("Blue")
      session = visit(conn, selectable(true, forward_to: self()))

      # Mounting changes nothing
      refute_received {:picked, _payload}
      click_box(session, "#albums-select-#{blue}")

      expected = %{
        selected_ids: MapSet.new([blue]),
        selected_count: 1,
        all_matching?: false,
        excluded_ids: MapSet.new(),
        component_id: "albums"
      }

      assert_receive {:picked, ^expected}
    end
  end

  describe "grid and list layouts" do
    test "row actions share each table row's last cell, under one heading, and items have none",
         %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection
            id="albums"
            query={Ash.Query.sort(Music.Album, :title)}
            layout={[:table, :grid]}
          >
            <:field :let={album} name="title">{album.title}</:field>
            <:item :let={album}>{album.title}</:item>
            <:row_action :let={album}><a href={"/albums/#{album.id}"}>Show {album.title}</a></:row_action>
            <:row_action :let={album}><button type="button">Edit {album.title}</button></:row_action>
          </Cinder.Next.collection>
          """
        end)

      conn
      |> visit(path)
      |> assert_has("#albums thead th", count: 2)
      |> assert_has("#albums thead th:last-child", text: "Actions", exact: true)
      |> assert_has("#albums tbody tr:first-child td", count: 2)
      |> assert_has("#albums tbody tr:first-child td:last-child a", text: "Show Abbey")
      |> assert_has("#albums tbody tr:first-child td:last-child button", text: "Edit Abbey")
      |> assert_has("#albums tbody tr:last-child td:last-child a", text: "Show Blue")
      |> click_button("#albums-layout button", "Grid")
      |> assert_has("#albums li", text: "Abbey")
      |> refute_has("#albums li a")
      |> refute_has("#albums li button")
    end

    defp with_layout(layout, opts \\ []) do
      Fixture.register(
        fn assigns ->
          assigns = assign(assigns, :layout, layout)

          ~H"""
          <Cinder.Next.collection
            id="albums"
            query={Ash.Query.sort(Music.Album, :title)}
            layout={@layout}
            selectable
            on_selection_change={:picked}
          >
            <:field name="title" filter />
            <:field name="artist.name" />
            <:item :let={album}>{album.title} by {album.artist.name}</:item>
          </Cinder.Next.collection>
          """
        end,
        Keyword.put_new(opts, :forward_to, self())
      )
    end

    test "a grid shows each record's <:item>, with no table", %{conn: conn} do
      conn
      |> visit(with_layout(:grid))
      |> refute_has("#albums table")
      |> assert_has("#albums ul li", count: 2)
      |> assert_has("#albums li", text: "Abbey by Next Artist")
      |> assert_has("#albums li", text: "Blue by Next Artist")
    end

    test "each item's box selects it, and the labelled box above selects the page",
         %{conn: conn} do
      blue = album_id("Blue")

      session =
        conn
        |> visit(with_layout(:grid))
        |> assert_has("#albums li input[type=checkbox][aria-label='Select item']", count: 2)
        |> click_box("#albums-select-#{blue}")
        |> assert_has("#albums-select-#{blue}[checked]")

      picked = %{
        selected_ids: MapSet.new([blue]),
        selected_count: 1,
        all_matching?: false,
        excluded_ids: MapSet.new(),
        component_id: "albums"
      }

      assert_receive {:picked, ^picked}

      session
      |> check("Select all on this page")
      |> assert_has("#albums li input[checked]", count: 2)

      page = %{picked | selected_ids: MapSet.new([blue, album_id("Abbey")]), selected_count: 2}
      assert_receive {:picked, ^page}
    end

    defp sorted_grid(query) do
      Fixture.register(fn assigns ->
        assigns = assign(assigns, :query, query)

        ~H"""
        <Cinder.Next.collection id="albums" query={@query} layout={:grid}>
          <:field name="title" sort />
          <:field name="genre" />
          <:item :let={album}>{album.title}</:item>
        </Cinder.Next.collection>
        """
      end)
    end

    test "sorts by a choice from its sortable fields, with nothing chosen until it's sorted",
         %{conn: conn} do
      conn
      |> visit(sorted_grid(Ash.Query.new(Music.Album)))
      |> assert_has("#albums-sort option", count: 3)
      |> assert_has("#albums-sort option[selected][disabled]", text: "")
      |> select("Sort by", option: "Title, descending")
      |> assert_has("#albums li:first-child", text: "Blue")
      |> assert_has("#albums-sort option[selected]", text: "Title, descending")
      |> refute_has("#albums-sort option[disabled]")
      |> select("Sort by", option: "Title, ascending")
      |> assert_has("#albums li:first-child", text: "Abbey")
    end

    test "shows the sort it starts with as chosen", %{conn: conn} do
      conn
      |> visit(sorted_grid(Ash.Query.sort(Music.Album, title: :desc)))
      |> assert_has("#albums li:first-child", text: "Blue")
      |> assert_has("#albums-sort option[selected]", text: "Title, descending")
    end

    # The parent can change the layouts with `assign(socket, :layouts, ...)`
    defp switching(opts \\ []) do
      Fixture.register(fn assigns ->
        assigns =
          assign(assigns, synced?: opts[:synced?], layouts: assigns[:layouts] || [:table, :grid])

        ~H"""
        <Cinder.Next.collection
          id="albums"
          query={Ash.Query.sort(Music.Album, :title)}
          layout={@layouts}
          url_state={if(@synced?, do: @url_state)}
        >
          <:field :let={album} name="title" sort>{album.title}</:field>
          <:item :let={album}>{album.title} card</:item>
        </Cinder.Next.collection>
        """
      end)
    end

    test "switches between its layouts, in their order, without reading again", %{conn: conn} do
      {:ok, view, _html} = live(conn, switching())
      assert has_element?(view, "#albums table")
      assert view |> element("#albums-layout") |> render() =~ ~r/Table.*Grid/s
      assert has_element?(view, ~s(#albums-layout button[aria-pressed="true"]), "Table")
      reject(Ash, :read, 2)

      view |> element("#albums-layout button", "Grid") |> render_click()
      assert has_element?(view, "#albums li", "Abbey card")
      refute has_element?(view, "#albums table")
      assert has_element?(view, ~s(#albums-layout button[aria-pressed="true"]), "Grid")

      view |> element("#albums-layout button", "Table") |> render_click()
      assert has_element?(view, "#albums td", "Abbey")
    end

    test "synced, the layout goes in the URL until it's back to the first", %{conn: conn} do
      path = switching(synced?: true)

      conn
      |> visit(path <> "?layout=grid")
      |> assert_has("#albums li", text: "Abbey card")

      conn
      |> visit(path)
      |> tap(fn _session -> reject(Ash, :read, 2) end)
      |> click_button("#albums-layout button", "Grid")
      |> assert_path(path, query_params: %{layout: "grid"}, timeout: 500)
      |> assert_has("#albums li", text: "Abbey card")
      |> click_button("#albums-layout button", "Table")
      |> assert_path(path, query_params: %{}, timeout: 500)
      |> assert_has("#albums td", text: "Abbey")
    end

    test "each row and item carries its record's primary key", %{conn: conn} do
      [abbey, blue] = Music.Album |> Ash.Query.sort(:title) |> Ash.read!()
      {:ok, view, _html} = live(conn, switching())
      assert has_element?(view, ~s(#albums tr[data-item-id="#{abbey.id}"]), "Abbey")
      assert has_element?(view, ~s(#albums tr[data-item-id="#{blue.id}"]), "Blue")

      view |> element("#albums-layout button", "Grid") |> render_click()
      assert has_element?(view, ~s(#albums li[data-item-id="#{abbey.id}"]), "Abbey card")
      assert has_element?(view, ~s(#albums li[data-item-id="#{blue.id}"]), "Blue card")
    end

    test "item_class gives each row and item a class from its record", %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection
            id="albums"
            resource={Music.Album}
            layout={[:table, :grid]}
            item_class={&["album", &1.genre == :jazz && "jazz"]}
          >
            <:field :let={album} name="title">{album.title}</:field>
            <:item :let={album}>{album.title} card</:item>
          </Cinder.Next.collection>
          """
        end)

      {:ok, view, _html} = live(conn, path)
      assert has_element?(view, ~s(#albums tr[class="album jazz"]), "Blue")
      assert has_element?(view, ~s(#albums tr[class="album"]), "Abbey")

      view |> element("#albums-layout button", "Grid") |> render_click()
      assert has_element?(view, ~s(#albums li[class="album jazz"]), "Blue card")
      assert has_element?(view, ~s(#albums li[class="album"]), "Abbey card")
    end

    # As HEEx's `class` does, `false` and `nil` are no class
    test "an item_class that's false or nil gives no class", %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          assigns = assign(assigns, :highlight, assigns[:highlight] || false)

          ~H"""
          <Cinder.Next.collection
            id="albums"
            resource={Music.Album}
            item_class={@highlight && "highlight"}
          >
            <:field :let={album} name="title">{album.title}</:field>
          </Cinder.Next.collection>
          """
        end)

      {:ok, view, _html} = live(conn, path)
      assert has_element?(view, ~s(#albums tr[class=""]), "Blue")

      Fixture.run(view, &assign(&1, :highlight, true))
      assert has_element?(view, ~s(#albums tr[class="highlight"]), "Blue")

      Fixture.run(view, &assign(&1, :highlight, nil))
      assert has_element?(view, ~s(#albums tr[class=""]), "Blue")
    end

    # Its rows are keyed by their place, which mustn't show as an id. The resource
    # stores nothing, so the read is stubbed.
    test "a record without a primary key of one attribute carries no id", %{conn: conn} do
      codes = [
        %TestCompositeKey{position: 1, code: "A1"},
        %TestCompositeKey{position: 2, code: "B2"}
      ]

      page = %Ash.Page.Offset{results: codes, limit: 25, offset: 0, more?: false}
      stub(Ash, :read, fn _query, _opts -> {:ok, page} end)

      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="codes" resource={TestCompositeKey} layout={[:table, :grid]}>
            <:field :let={code} name="code">{code.code}</:field>
            <:item :let={code}>{code.code} card</:item>
          </Cinder.Next.collection>
          """
        end)

      {:ok, view, _html} = live(conn, path)
      assert has_element?(view, "#codes tr", "A1")
      assert has_element?(view, "#codes tr", "B2")
      refute has_element?(view, "#codes [data-item-id]")

      view |> element("#codes-layout button", "Grid") |> render_click()
      assert has_element?(view, "#codes li", "A1 card")
      assert has_element?(view, "#codes li", "B2 card")
      refute has_element?(view, "#codes [data-item-id]")
    end

    # The rule is `State.carry_over/4`'s; this checks a rebuild that reads the same
    # records still shows the carried-over layout
    test "a new first layout from the parent is shown, if the user hadn't switched",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, switching())
      reject(Ash, :read, 2)

      Fixture.run(view, &assign(&1, :layouts, [:grid, :table]))
      assert has_element?(view, "#albums li", "Abbey card")
    end
  end

  describe "bulk actions" do
    # A page each, to select records on more than one
    defp with_bulk_actions(opts \\ []) do
      {on_change, on_result} = if opts[:forward_to], do: {:picked, :done}, else: {nil, nil}
      pagination = [size: 1]
      test = self()

      # Runs until the test lets it finish
      wait = fn _query, _opts ->
        send(test, {:waiting, self()})

        receive do
          :finish -> :done
        end
      end

      Fixture.register(
        fn assigns ->
          assigns =
            assign(assigns,
              on_change: on_change,
              on_result: on_result,
              confirm: opts[:confirm],
              pagination: pagination,
              synced: if(opts[:url?], do: assigns.url_state),
              wait: wait
            )

          ~H"""
          <Cinder.Next.collection
            id="albums"
            query={Ash.Query.sort(Music.Album, :title)}
            action="paginated"
            pagination={@pagination}
            selectable
            url_state={@synced}
            on_selection_change={@on_change}
            on_bulk_action_result={@on_result}
            bulk_action_confirm={@confirm}
          >
            <:field :let={album} name="title" filter>{album.title}</:field>
            <:bulk_action action={:remaster} />
            <:bulk_action action={:destroy} label="Delete" confirm="Delete {count} albums?" />
            <:bulk_action name="remove" action={:destroy} />
            <:bulk_action name="fail" action={&fail/2} />
            <:bulk_action name="wait" action={@wait} />
          </Cinder.Next.collection>
          """
        end,
        opts
      )
    end

    test "the bar's actions are disabled until records are selected, and it counts every page's",
         %{conn: conn} do
      conn
      |> visit(with_bulk_actions())
      |> assert_has("#albums-bulk[aria-label='Bulk actions'] button[disabled]", text: "Remaster")
      |> assert_has("#albums-bulk button[disabled]", text: "Delete")
      |> refute_has("#albums-bulk-count")
      |> refute_has("#albums-bulk button", text: "Clear selection")
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> assert_has("#albums-bulk-count[aria-live=polite]", text: "1 selected")
      |> refute_has("#albums-bulk button[disabled]")
      |> click_button("Next page")
      |> click_box("#albums-select-#{album_id("Blue")}")
      |> assert_has("#albums-bulk-count", text: "2 selected")
    end

    test "Clear selection clears every page's, and tells the parent", %{conn: conn} do
      conn
      |> visit(with_bulk_actions(forward_to: self()))
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> click_button("Next page")
      |> click_box("#albums-select-#{album_id("Blue")}")
      |> click_button("Clear selection")
      |> checked(0)
      |> refute_has("#albums-bulk-count")
      |> assert_has("#albums-bulk button[disabled]", text: "Remaster")
      |> click_button("Previous page")
      |> checked(0)

      assert_receive {:picked, %{selected_count: 2}}
      assert_receive {:picked, %{selected_ids: none, selected_count: 0, component_id: "albums"}}
      assert none == MapSet.new()
    end

    defp fail(_query, _opts), do: {:error, :nope}

    defp remastered do
      for %{is_remastered: true, title: title} <- Ash.read!(Music.Album), do: title
    end

    # Filters hide selected records, they don't unselect them, so it runs on them too
    test "running an action changes every selected record, clears the selection, and tells the parent",
         %{conn: conn} do
      conn
      |> visit(with_bulk_actions(forward_to: self()))
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> click_button("Next page")
      |> click_box("#albums-select-#{album_id("Blue")}")
      |> fill_in("Title", with: "Blue")
      |> click_button("Remaster")
      |> tap(fn _session ->
        assert_receive {:done, payload}
        assert %{result: %Ash.BulkResult{status: :success}} = payload

        assert Map.delete(payload, :result) == %{
                 bulk_action: "remaster",
                 status: :success,
                 selected_count: 2,
                 errors: [],
                 component_id: "albums"
               }
      end)
      |> checked(0)
      |> refute_has("#albums-bulk-count")

      assert Enum.sort(remastered()) == ["Abbey", "Blue"]
      assert_receive {:picked, %{selected_count: 0}}
    end

    # Nothing changed, so the user can try again
    test "a failed action keeps the selection, and tells the parent", %{conn: conn} do
      conn
      |> visit(with_bulk_actions(forward_to: self()))
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> click_button("Fail")
      |> tap(fn _session ->
        assert_receive {:done, payload}

        assert payload == %{
                 bulk_action: "fail",
                 status: :error,
                 selected_count: 1,
                 result: nil,
                 errors: [:nope],
                 component_id: "albums"
               }
      end)
      |> assert_has("#albums-bulk-count", text: "1 selected")
    end

    # Its error is an unknown one, which is logged
    @tag :capture_log
    test "an action that partly fails tells the parent, with the errors", %{conn: conn} do
      error = Ash.Error.Unknown.UnknownError.exception(error: "one record failed")
      partial = %Ash.BulkResult{status: :partial_success, errors: [error], error_count: 1}

      conn
      |> visit(with_bulk_actions(forward_to: self()))
      |> unwrap(fn view ->
        allow(Ash, self(), view.pid)
        stub(Ash, :bulk_update, fn _query, _action, _input, _opts -> partial end)
        render(view)
      end)
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> click_button("Remaster")

      assert_receive {:done, payload}

      assert payload == %{
               bulk_action: "remaster",
               status: :partial_success,
               selected_count: 1,
               result: partial,
               errors: [error],
               component_id: "albums"
             }
    end

    # From tampering: the buttons only send declared names, and are disabled until
    # something's selected. The rule is `BulkActionState`'s; this checks the selected
    # count reaches it.
    test "an action that isn't declared, or with nothing selected, is ignored", %{conn: conn} do
      conn
      |> visit(with_bulk_actions(forward_to: self()))
      |> unwrap(fn view ->
        render_click(with_target(view, "#albums"), "bulk_action", %{"name" => "remaster"})
      end)
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> unwrap(fn view ->
        render_click(with_target(view, "#albums"), "bulk_action", %{"name" => "nope"})
      end)

      refute_receive {:done, _payload}
      assert remastered() == []
    end

    # One at a time: the bar's actions are disabled while one runs, so these are from
    # tampering. The rule is `BulkActionState`'s; this checks the state reaches it.
    test "while an action runs, cancelling it or starting another changes nothing",
         %{conn: conn} do
      session =
        conn
        |> visit(with_bulk_actions(forward_to: self()))
        |> click_box("#albums-select-#{album_id("Abbey")}")
        |> click_button("Wait")

      assert_receive {:waiting, action}

      session
      |> unwrap(fn view ->
        target = with_target(view, "#albums")
        render_click(target, "cancel_bulk_action", %{})
        render_click(target, "bulk_action", %{"name" => "remaster"})
      end)
      |> assert_has("#albums-bulk button[disabled]", text: "Remaster")

      send(action, :finish)
      assert_receive {:done, %{bulk_action: "wait", status: :success, result: :done}}
      assert remastered() == []
    end

    # Rather than an empty page with records before it. Where to is
    # `State.leave_emptied_page/3`'s; this checks it's asked after an action, and the
    # URL follows.
    test "an action that empties the last pages shows the last page with records",
         %{conn: conn} do
      generate(album(title: "Cold"))
      path = with_bulk_actions(forward_to: self(), url?: true)

      conn
      |> visit(path)
      |> click_button("Next page")
      |> click_box("#albums-select-#{album_id("Blue")}")
      |> click_button("Next page")
      |> click_box("#albums-select-#{album_id("Cold")}")
      |> assert_path(path, query_params: %{page: "3"}, timeout: 500)
      |> click_button("Remove")
      |> tap(fn _session -> assert_receive {:done, %{status: :success}} end)
      |> assert_has("#albums td", text: "Abbey")
      |> assert_has("#albums tbody tr", count: 1)
      |> refute_has("#albums nav")
      |> assert_path(path, query_params: %{}, timeout: 500)
    end

    # Rendered open, so it works without the hook, which makes it a modal
    # (LiveViewTest doesn't run hooks)
    test "an action with a confirm asks first in a dialog, with the bar's actions disabled, and Cancel closes it",
         %{conn: conn} do
      conn
      |> visit(with_bulk_actions(forward_to: self()))
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> click_button("Next page")
      |> click_box("#albums-select-#{album_id("Blue")}")
      |> click_button("#albums-bulk button", "Delete")
      |> assert_has("dialog#albums-bulk-confirm[open] p", text: "Delete 2 albums?")
      |> assert_has("#albums-bulk-confirm button:first-of-type[autofocus]", text: "Cancel")
      |> assert_has("#albums-bulk-confirm button:last-of-type", text: "Delete")
      |> assert_has("#albums-bulk button[disabled]", text: "Remaster")
      |> click_button("Cancel")
      |> refute_has("#albums-bulk-confirm")
      |> refute_has("#albums-bulk button[disabled]")
      |> assert_has("#albums-bulk-count", text: "2 selected")

      refute_receive {:done, _payload}
      assert Enum.count(Ash.read!(Music.Album)) == 2
    end

    # A slow double click on an action would land its second click on confirming. How
    # soon is too soon is `BulkActionState`'s; this checks the delay reaches it.
    test "confirming at once is ignored", %{conn: conn} do
      conn
      |> visit(with_bulk_actions())
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> click_button("#albums-bulk button", "Delete")
      |> click_button("#albums-bulk-confirm button", "Delete")
      |> assert_has("#albums-bulk-confirm")
    end

    # A developer's own confirm, as an app's would be
    defp ask(assigns) do
      ~H"""
      <div id={@id} data-name={@name} data-count={@count}>
        <p>{@message}</p>
        <button phx-click={@cancel}>No</button>
        <button phx-click={@confirm}>Yes, {@label}</button>
      </div>
      """
    end

    defp ask_differently(assigns) do
      ~H"""
      <div id={@id}>Sure?</div>
      """
    end

    test "a collection's own confirm component asks instead, and its buttons answer",
         %{conn: conn} do
      conn
      |> visit(with_bulk_actions(forward_to: self(), confirm: &ask/1))
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> click_button("#albums-bulk button", "Delete")
      |> assert_has("#albums-bulk-confirm[data-name=destroy][data-count='1'] p",
        text: "Delete 1 albums?"
      )
      |> refute_has("dialog")
      |> click_button("No")
      |> refute_has("#albums-bulk-confirm")
      |> click_button("#albums-bulk button", "Delete")
      |> tap(fn _session ->
        Process.sleep(Application.fetch_env!(:cinder, :bulk_action_confirm_delay))
      end)
      |> click_button("Yes, Delete")
      |> tap(fn _session ->
        assert_receive {:done, %{bulk_action: "destroy", status: :success}}
      end)

      assert Enum.map(Ash.read!(Music.Album), & &1.title) == ["Blue"]
    end

    # A component that isn't modal leaves the bar usable, and there's nothing left to
    # confirm. The rule is `BulkActionState`'s; this checks a selection change reaches it.
    test "clearing the selection while a confirm waits dismisses it", %{conn: conn} do
      conn
      |> visit(with_bulk_actions(confirm: &ask/1))
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> click_button("#albums-bulk button", "Delete")
      |> click_button("Clear selection")
      |> refute_has("#albums-bulk-confirm")
    end

    # The rule is `BulkActionState.carry_over/2`'s; this checks the rebuild hands it the
    # new bulk actions
    # A Delete waiting for its confirm, and a function the parent changes it with
    defp waiting_delete(conn) do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="albums" query={Ash.Query.sort(Music.Album, :title)} selectable>
            <:field :let={album} name="title">{album.title}</:field>
            <:bulk_action action={:remaster} />
            <:bulk_action
              :if={assigns[:delete] != :removed}
              action={:destroy}
              label="Delete"
              confirm={Map.get(assigns, :delete, "Delete {count} albums?")}
            />
          </Cinder.Next.collection>
          """
        end)

      session =
        conn
        |> visit(path)
        |> click_box("#albums-select-#{album_id("Abbey")}")
        |> click_button("#albums-bulk button", "Delete")

      parent = fn change ->
        unwrap(session, fn view ->
          Fixture.run(view, change)
          render(view)
        end)
      end

      {session, parent}
    end

    test "a confirm waiting when the parent changes its action asks the new question, and goes with the action",
         %{conn: conn} do
      {_session, parent} = waiting_delete(conn)

      parent.(&assign(&1, :delete, "Really delete {count}?"))
      |> assert_has("#albums-bulk-confirm p", text: "Really delete 1?")

      parent.(&assign(&1, :delete, :removed))
      |> refute_has("#albums-bulk-confirm")
      |> refute_has("#albums-bulk button[disabled]", text: "Remaster")
    end

    # Removing the question mustn't answer it: the action needs a fresh click
    test "a confirm waiting when the parent drops its question goes, without running",
         %{conn: conn} do
      {session, parent} = waiting_delete(conn)

      parent.(&assign(&1, :delete, nil))
      |> refute_has("#albums-bulk-confirm")
      |> refute_has("#albums-bulk button[disabled]", text: "Delete")

      Process.sleep(Application.fetch_env!(:cinder, :bulk_action_confirm_delay))

      session
      |> unwrap(fn view ->
        render_click(with_target(view, "#albums"), "confirm_bulk_action", %{"name" => "destroy"})
      end)
      |> assert_has("#albums tbody tr", text: "Abbey")

      assert Enum.count(Ash.read!(Music.Album)) == 2
    end

    test "the app's confirm component is used everywhere, unless a collection gives its own",
         %{conn: conn} do
      Application.put_env(:cinder, :bulk_action_confirm, &ask_differently/1)
      on_exit(fn -> Application.delete_env(:cinder, :bulk_action_confirm) end)

      conn
      |> visit(with_bulk_actions())
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> click_button("#albums-bulk button", "Delete")
      |> assert_has("#albums-bulk-confirm", text: "Sure?")

      conn
      |> visit(with_bulk_actions(confirm: &ask/1))
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> click_button("#albums-bulk button", "Delete")
      |> assert_has("#albums-bulk-confirm p", text: "Delete 1 albums?")
    end

    # From tampering. When a confirm is ignored is `BulkActionState`'s; this checks the
    # name confirmed reaches it.
    test "confirming another action than the one waiting is ignored", %{conn: conn} do
      conn
      |> visit(with_bulk_actions(forward_to: self()))
      |> click_box("#albums-select-#{album_id("Abbey")}")
      |> click_button("#albums-bulk button", "Delete")
      |> tap(fn _session ->
        Process.sleep(Application.fetch_env!(:cinder, :bulk_action_confirm_delay))
      end)
      |> unwrap(fn view ->
        render_click(with_target(view, "#albums"), "confirm_bulk_action", %{"name" => "remaster"})
      end)
      |> assert_has("#albums-bulk-confirm")

      refute_receive {:done, _payload}
      assert Enum.count(Ash.read!(Music.Album)) == 2
      assert remastered() == []
    end

    # An inline function closing over the parent's assigns is new on every change to
    # them; the new one is kept, but it doesn't change what's read
    test "a parent render giving an action a new function doesn't read the records again",
         %{conn: conn} do
      path =
        Fixture.register(fn assigns ->
          ~H"""
          <Cinder.Next.collection id="albums" resource={Music.Album} selectable>
            <:field :let={album} name="title">{album.title}</:field>
            <:bulk_action name="export" action={fn query, _opts -> {query, assigns[:user]} end} />
          </Cinder.Next.collection>
          """
        end)

      session = conn |> visit(path) |> assert_has("#albums tbody tr", count: 2)
      generate(album(title: "Zebra", artist_id: generate(artist()).id))

      session
      |> unwrap(fn view ->
        Fixture.run(view, &assign(&1, :user, "Someone"))
        render(view)
      end)
      |> assert_has("#albums tbody tr", count: 2)
    end
  end

  describe "selecting all matching" do
    # Two a page, so more can match than the page shows. Abbey (rock) and Blue (jazz)
    # are the setup's.
    defp more_albums do
      for {title, genre} <- [{"Cold", :jazz}, {"Dawn", :rock}, {"Echo", :jazz}] do
        generate(album(title: title, genre: genre))
      end
    end

    defp all_matching(opts \\ []) do
      Fixture.register(
        fn assigns ->
          assigns =
            assign(assigns,
              pagination: [size: 2, mode: Keyword.get(opts, :mode, :offset)],
              selectable: Map.get(assigns, :selectable, true)
            )

          ~H"""
          <Cinder.Next.collection
            id="albums"
            query={Ash.Query.sort(Music.Album, :title)}
            action="paginated"
            pagination={@pagination}
            selectable={@selectable}
            on_selection_change={:picked}
            on_bulk_action_result={:done}
          >
            <:field :let={album} name="title" label={assigns[:title_label]} sort search>
              {album.title}
            </:field>
            <:field name="genre" filter column={false} />
            <:field :if={assigns[:artist_search]} name="artist.name" search column={false} />
            <:bulk_action action={:destroy} label="Delete" confirm="Delete {count} albums?" />
            <:bulk_action name="remove" action={:destroy} />
          </Cinder.Next.collection>
          """
        end,
        forward_to: self()
      )
    end

    defp titles_left, do: Music.Album |> Ash.read!() |> Enum.map(& &1.title) |> Enum.sort()

    defp select_all_matching(view) do
      render_click(with_target(view, "#albums"), "select_all_matching", %{})
    end

    test "is offered once the whole page is selected, and selects every matching record",
         %{conn: conn} do
      more_albums()

      conn
      |> visit(all_matching())
      |> refute_has("#albums-bulk button", text: "matching")
      |> click_box("#albums th input")
      |> assert_has("#albums-bulk-count", text: "2 selected")
      |> click_button("Select all 5 matching")
      |> assert_has("#albums-bulk-count", text: "All 5 selected")
      |> refute_has("#albums-bulk button", text: "matching")
      |> checked(2)
      |> click_button("Next page")
      |> checked(2)
      |> assert_has("#albums th input[checked]")

      assert_receive {:picked,
                      %{
                        selected_ids: none,
                        selected_count: 5,
                        all_matching?: true,
                        excluded_ids: none,
                        component_id: "albums"
                      }}

      assert none == MapSet.new()
    end

    # The same search text matches more once another field is searched, so "all
    # matching" no longer means what the user chose
    test "ends when the parent changes which fields a search applied looks in, not their labels",
         %{conn: conn} do
      more_albums()
      {:ok, view, _html} = live(conn, all_matching())

      render_change(with_target(view, "#albums"), "filter", %{"search" => "e"})
      render_click(with_target(view, "#albums"), "select_page", %{})
      assert_receive {:picked, %{selected_count: 2}}
      select_all_matching(view)
      assert has_element?(view, "#albums-bulk-count", "All 3 selected")
      assert_receive {:picked, %{all_matching?: true}}

      Fixture.run(view, &assign(&1, :title_label, "Name"))
      assert has_element?(view, "#albums-bulk-count", "All 3 selected")
      refute_receive {:picked, _payload}

      Fixture.run(view, &assign(&1, :artist_search, true))
      refute render(view) =~ "All 3 selected"
      assert_receive {:picked, %{all_matching?: false, selected_count: 0}}
    end

    # The confirm and the result count what's selected, and the action leaves out the
    # record unticked, on whichever page
    test "a record unticked is left out, and the action runs on every other matching one",
         %{conn: conn} do
      more_albums()
      blue = album_id("Blue")

      conn
      |> visit(all_matching())
      |> choose("Jazz")
      |> click_box("#albums th input")
      |> click_button("Select all 3 matching")
      |> click_box("#albums-select-#{blue}")
      |> assert_has("#albums-bulk-count", text: "2 selected")
      |> refute_has("#albums th input[checked]")
      |> click_button("#albums-bulk button", "Delete")
      |> assert_has("#albums-bulk-confirm p", text: "Delete 2 albums?")
      |> tap(fn _session ->
        Process.sleep(Application.fetch_env!(:cinder, :bulk_action_confirm_delay))
      end)
      |> click_button("#albums-bulk-confirm button", "Delete")
      |> tap(fn _session ->
        assert_receive {:done, %{status: :success, selected_count: 2}}
      end)
      |> refute_has("#albums-bulk-count")

      assert titles_left() == ["Abbey", "Blue", "Dawn"]

      assert_receive {:picked, %{all_matching?: true, excluded_ids: excluded, selected_count: 2}}

      assert excluded == MapSet.new([blue])
    end

    # When it isn't offered is `RowSelection`'s; keyset pages have no count to offer it
    # with. Nor can it be forced.
    test "isn't offered when it can't be, nor forced", %{conn: conn} do
      more_albums()

      conn
      |> visit(all_matching(mode: :keyset))
      |> click_box("#albums th input")
      |> assert_has("#albums-bulk-count")
      |> refute_has("#albums-bulk button", text: "matching")
      |> unwrap(&select_all_matching/1)
      |> refute_has("#albums-bulk-count", text: "All")
    end

    # Nor can a function decide which of them a bulk action runs on. The rule is
    # `RowSelection.carry_over/4`'s; this checks the rebuild hands it the new `selectable`.
    test "ends when the parent makes `selectable` a function", %{conn: conn} do
      more_albums()

      conn
      |> visit(all_matching())
      |> click_box("#albums th input")
      |> click_button("Select all 5 matching")
      |> unwrap(fn view ->
        Fixture.run(view, &assign(&1, :selectable, fn album -> album.genre == :jazz end))
        render(view)
      end)
      |> refute_has("#albums-bulk-count")

      assert_receive {:picked, %{all_matching?: false, selected_count: 0}}
    end
  end
end
