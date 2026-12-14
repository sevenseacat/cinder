defmodule CinderDevWeb.Next.GridLive do
  @moduledoc """
  The Grid page in the new shell (`Cinder.Next`).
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
      <Layouts.parity not_yet={["Sort buttons", "`grid_columns`", "Themes"]} />
      <Cinder.Next.collection
        id="albums-grid"
        resource={Music.Album}
        layout={:grid}
        url_state={@url_state}
      >
        <:field name="title" filter sort />
        <:field name="artist.name" />
        <:field name="genre" filter />
        <:field name="price" sort />
        <:item :let={album}>
          <h3>{album.title}</h3>
          <p>{album.artist.name}, {album.genre}</p>
          <p>${Decimal.to_string(album.price)}</p>
        </:item>
      </Cinder.Next.collection>
    </Layouts.app>
    """
  end
end
