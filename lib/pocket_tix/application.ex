defmodule PocketTix.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      PocketTixWeb.Telemetry,
      PocketTix.Repo,
      {DNSCluster, query: Application.get_env(:pocket_tix, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: PocketTix.PubSub},
      # Start a worker by calling: PocketTix.Worker.start_link(arg)
      # {PocketTix.Worker, arg},
      # Start to serve requests, typically the last entry
      PocketTixWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: PocketTix.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    PocketTixWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
