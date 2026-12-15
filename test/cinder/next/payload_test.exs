defmodule Cinder.Next.PayloadTest do
  # What the collection sends to the browser for each change, as LiveView only
  # sends what changed: a change that re-sends every row is a bug no other test
  # sees. The Music records are shared ETS data.
  use Cinder.ConnCase, async: false

  import Phoenix.ConnTest, only: [get: 2]
  import Phoenix.LiveViewTest, only: [element: 2, element: 3, live: 2, render_click: 1]

  alias Cinder.TestLive.Fixture

  setup do
    artist = generate(artist(name: "Payload Artist"))

    for n <- 1..25 do
      generate(album(title: "Album #{String.pad_leading("#{n}", 2, "0")}", artist_id: artist.id))
    end

    on_exit(fn ->
      Ash.bulk_destroy!(Music.Album, :destroy, %{})
      Ash.bulk_destroy!(Music.Artist, :destroy, %{})
    end)
  end

  defp collection do
    Fixture.register(fn assigns ->
      ~H"""
      <Cinder.Next.collection id="albums" resource={Music.Album} selectable>
        <:field :let={album} name="title" sort>{album.title}</:field>
      </Cinder.Next.collection>
      """
    end)
  end

  # Every diff the LiveView sends while `action` runs, as JSON
  defp sent(view, action) do
    :erlang.trace(view.pid, true, [:send])
    action.()
    diffs = collect([])
    :erlang.trace(view.pid, false, [:send])
    diffs
  end

  defp collect(diffs) do
    receive do
      {:trace, _pid, :send, %Phoenix.Socket.Reply{payload: %{diff: diff}}, _to} ->
        collect([Jason.encode!(diff) | diffs])

      {:trace, _pid, :send, %Phoenix.Socket.Message{event: "diff", payload: diff}, _to} ->
        collect([Jason.encode!(diff) | diffs])

      {:trace, _pid, :send, _other, _to} ->
        collect(diffs)
    after
      300 -> diffs |> Enum.reverse() |> Enum.join("\n")
    end
  end

  defp titles(json), do: length(Regex.scan(~r/Album \d\d/, json))

  defp albums, do: Music.Album |> Ash.Query.sort(:title) |> Ash.read!()

  # Each box is sent whether it's checked and disabled, as they read the selection,
  # but nothing that doesn't change: no record's id
  test "ticking a box sends whether each box is checked, not the rows", %{conn: conn} do
    {:ok, view, _html} = live(conn, collection())
    albums = [ticked | _others] = albums()

    json = sent(view, fn -> view |> element("#albums-select-#{ticked.id}") |> render_click() end)
    assert Enum.filter(albums, &(json =~ &1.id)) == []
    assert titles(json) == 0
    assert length(Regex.scan(~r/ checked/, json)) == 1
  end
end
