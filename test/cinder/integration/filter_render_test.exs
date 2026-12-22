defmodule Cinder.Integration.FilterRenderTest do
  use Cinder.ConnCase, async: false

  import Phoenix.ConnTest, only: [get: 2]
  import Phoenix.LiveViewTest, only: [live: 2, element: 2, render_click: 1, render_change: 2]

  defp collection(assigns) do
    ~H"""
    <Cinder.collection resource={Music.Album} url_state={@url_state}>
      <:col :let={album} field="title" filter sort>{album.title}</:col>
    </Cinder.collection>
    """
  end

  test "a URL-synced sort skips unchanged filter inputs but editing a filter renders it", %{
    conn: conn
  } do
    {:ok, view, _html} = live(conn, Cinder.TestLive.Fixture.register(&collection/1))

    Mimic.set_mimic_global()
    test = self()

    Mimic.stub(Cinder.Filters.Text, :render, fn column, value, theme, assigns ->
      send(test, {:render_filter, value})
      Mimic.call_original(Cinder.Filters.Text, :render, [column, value, theme, assigns])
    end)

    view |> element("[phx-click=toggle_sort][phx-value-key=title]") |> render_click()
    assert Phoenix.LiveViewTest.assert_patch(view) =~ "sort=title"
    refute_received {:render_filter, _}

    view
    |> element("form[phx-change=filter_change]")
    |> render_change(%{"filters" => %{"title" => "Album"}})

    assert_received {:render_filter, "Album"}
  end
end
