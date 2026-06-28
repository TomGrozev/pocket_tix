defmodule PocketTix.Repo do
  use Ecto.Repo,
    otp_app: :pocket_tix,
    adapter: Ecto.Adapters.Postgres
end
