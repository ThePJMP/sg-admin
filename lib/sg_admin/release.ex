defmodule SgAdmin.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.
  """
  @app :sg_admin
  require Ash.Query

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  @doc """
  BORRA todos los datos y carga el demo (`seeds.exs`, `seeds_usabilidad.exs` y `seeds_taller.exs`).
  Se niega si hay algún usuario que no sea `@example.com`: esa es la señal de que
  ya hay gente real. Corre con la app arriba (`rpc` no imprime lo que devuelve la función: va dentro de `IO.inspect`/`IO.puts`):

      bin/sg_admin rpc 'IO.inspect(SgAdmin.Release.reset_demo())'
  """
  def reset_demo do
    case real_users() do
      0 ->
        wipe_and_seed()

      n ->
        {:error,
         "Hay #{n} usuario(s) reales; no se borra nada. Si de verdad quieres vaciar la base, hazlo a mano."}
    end
  end

  defp real_users do
    %{rows: [[n]]} =
      SgAdmin.Repo.query!("SELECT count(*) FROM users WHERE email NOT LIKE '%@example.com'")

    n
  end

  defp wipe_and_seed do
    %{rows: rows} =
      SgAdmin.Repo.query!(
        "SELECT quote_ident(tablename) FROM pg_tables " <>
          "WHERE schemaname = 'public' AND tablename <> 'schema_migrations' " <>
          "AND tablename NOT LIKE 'oban_%'"
      )

    tables = Enum.map_join(rows, ", ", &hd/1)
    SgAdmin.Repo.query!("TRUNCATE #{tables} RESTART IDENTITY CASCADE")

    for file <- ~w(seeds.exs seeds_usabilidad.exs seeds_taller.exs) do
      Code.eval_file(Application.app_dir(@app, "priv/repo/#{file}"))
    end

    :ok
  end

  @doc """
  Magic link de una cuenta demo (el correo @example.com no llega a nadie).
  El token dura poco: genera el link justo antes de pasarlo.

      bin/sg_admin rpc 'IO.puts(SgAdmin.Release.demo_link("juan.perez@example.com"))'
  """
  def demo_link("" <> email)
      when binary_part(email, byte_size(email) - 12, 12) == "@example.com" do
    user =
      Ash.read_one!(Ash.Query.filter(SgAdmin.Accounts.User, email == ^email), authorize?: false)

    strategy = AshAuthentication.Info.strategy!(SgAdmin.Accounts.User, :magic_link)
    {:ok, token} = AshAuthentication.Strategy.MagicLink.request_token_for(strategy, user)
    "https://#{System.fetch_env!("PHX_HOST")}/magic_link/#{token}"
  end

  @doc """
  Envía un correo de prueba a `to` con el remitente configurado y devuelve lo que
  responde el proveedor (`{:ok, %{id: ...}}` o `{:error, motivo}`). No crea
  usuarios ni toca la base: sirve para comprobar `RESEND_API_KEY`,
  `MAIL_FROM_ADDRESS` y el dominio verificado.

      bin/sg_admin rpc 'IO.inspect(SgAdmin.Release.test_email("tu@correo.com"))'
  """
  def test_email("" <> to) do
    import Swoosh.Email, only: [to: 2, subject: 2, text_body: 2]

    SgAdmin.Mailer.new_email()
    |> to(to)
    |> subject("Prueba de correo de SG Admin")
    |> text_body("Si lees esto, el envío de correos de SG Admin funciona.")
    |> SgAdmin.Mailer.deliver()
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end
