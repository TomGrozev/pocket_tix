defmodule PocketTixWeb.PageController do
  use PocketTixWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
