defmodule CinderDevWeb.Next.ListLive do
  @moduledoc """
  The List page in the new shell (`Cinder.Next`).
  """
  use CinderDevWeb, :live_view
  use Cinder.UrlSync

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      theme={@theme}
      current_path={@current_path}
      query_params={@query_params}
    >
      <Layouts.parity not_yet={["Sort buttons", "Themes"]} />
      <Cinder.Next.collection
        id="albums-list"
        resource={Music.Album}
        layout={:list}
        url_state={@url_state}
      >
        <:field name="title" filter sort />
        <:field name="artist.name" label="Artist" filter sort />
        <:field name="release_date" sort />
        <:item :let={album}>
          <strong>{album.title}</strong> by {album.artist.name}, released {album.release_date}
        </:item>
      </Cinder.Next.collection>
    </Layouts.app>
    """
  end
end
