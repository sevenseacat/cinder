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
      <Layouts.parity not_yet={["`grid_columns`", "Themes"]} />
      <Cinder.Next.collection
        id="albums-grid"
        resource={Music.Album}
        layout={[:grid, :table]}
        url_state={@url_state}
      >
        <:field :let={album} name="title" filter sort>{album.title}</:field>
        <:field :let={album} name="artist.name" label="Artist">{album.artist.name}</:field>
        <:field :let={album} name="genre" filter>{album.genre}</:field>
        <:field :let={album} name="price" sort>${Decimal.to_string(album.price)}</:field>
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
