defmodule SgAdminWeb.SignupLive do
  @moduledoc """
  Alta pública sin login (`/signup/:token`, `design_handoff_asistencia`
  ETAPA_9.md §5e). Fuera de todo `live_session` autenticado — ver
  `router.ex`. Token inválido, revocado o de un grupo archivado responden
  con la misma página neutra (§8: no enumerar). Honeypot y throttle por IP
  (`SgAdmin.RateLimiter`) también responden con la página de "gracias",
  sin crear nada, para no delatar la detección a un bot.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups
  alias SgAdmin.Groups.PublicSignup

  @rate_limit 5
  @rate_window :timer.minutes(10)

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    group =
      case token do
        "" ->
          nil

        token ->
          Groups.list_groups!(authorize?: false, query: [filter: [public_signup_token: token]])
          |> List.first()
      end

    {:ok,
     assign(socket,
       page_title: "Regístrate",
       group: group,
       submitted?: false,
       errors: [],
       throttled?: false,
       client_ip: client_ip(socket)
     )}
  end

  # `get_connect_info/2` only works during `mount/3` (LiveView raises if
  # called later, e.g. from `handle_event/3`) — capture it once here.
  # Behind the proxy `peer_data` is the proxy itself, so everyone would share
  # one bucket. The proxy appends the address it saw to `x-forwarded-for`: take
  # the last entry (earlier ones are client-supplied and spoofable).
  defp client_ip(socket) do
    forwarded =
      for {"x-forwarded-for", value} <- get_connect_info(socket, :x_headers) || [],
          ip <- value |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.take(-1),
          ip != "",
          do: ip

    case {forwarded, get_connect_info(socket, :peer_data)} do
      {[ip | _], _} -> ip
      {[], %{address: address}} -> address
      _ -> :unknown
    end
  end

  @impl true
  def handle_event("save", %{"signup" => params}, %{assigns: %{group: group}} = socket)
      when not is_nil(group) do
    cond do
      String.trim(params["website"] || "") != "" ->
        {:noreply, assign(socket, submitted?: true)}

      rate_limited?(socket) ->
        {:noreply, assign(socket, throttled?: true)}

      true ->
        register(params, group, socket)
    end
  end

  def handle_event("save", _params, socket), do: {:noreply, socket}

  defp register(params, group, socket) do
    attrs = %{
      first_name: params["first_name"],
      paternal_last_name: params["paternal_last_name"],
      phone: params["phone"],
      group_id: group.id,
      how_did_you_hear: params["how_did_you_hear"],
      photo_consent: params["photo_consent"] == "true"
    }

    case PublicSignup.register(attrs) do
      {:ok, _profile} ->
        {:noreply, assign(socket, submitted?: true, errors: [], throttled?: false)}

      {:error, %Ash.Error.Invalid{errors: errors}} ->
        {:noreply, assign(socket, errors: errors, throttled?: false)}

      {:error, _error} ->
        {:noreply, assign(socket, errors: [], throttled?: false)}
    end
  end

  defp rate_limited?(socket) do
    not SgAdmin.RateLimiter.check(
      {socket.assigns.client_ip, :public_signup},
      @rate_limit,
      @rate_window
    )
  end

  defp field_error(errors, field) do
    Enum.find_value(errors, fn
      %{field: ^field, message: message} -> message
      _ -> nil
    end)
  end

  @impl true
  def render(%{group: nil} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-md rounded-lg border border-base-300 bg-base-100 p-6 text-center">
        <p class="text-sm">Este enlace ya no está activo.</p>
      </div>
    </Layouts.app>
    """
  end

  def render(%{submitted?: true} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-md rounded-lg border border-base-300 bg-base-100 p-6 text-center">
        <p class="text-sm font-semibold">¡Gracias por registrarte!</p>
        <p class="mt-1 text-sm opacity-70">Un líder se pondrá en contacto contigo pronto.</p>
      </div>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-md rounded-lg border border-base-300 bg-base-100 p-6">
        <h1 class="text-lg font-semibold">Regístrate con {@group.name}</h1>

        <form phx-submit="save" class="mt-4 flex flex-col gap-3">
          <input
            type="text"
            name="signup[website]"
            tabindex="-1"
            autocomplete="off"
            class="hidden"
            aria-hidden="true"
          />

          <label class="flex flex-col gap-1 text-sm">
            Nombre
            <input
              type="text"
              name="signup[first_name]"
              required
              class="input input-bordered w-full"
            />
            <span :if={field_error(@errors, :first_name)} class="text-xs text-error">
              {field_error(@errors, :first_name)}
            </span>
          </label>

          <label class="flex flex-col gap-1 text-sm">
            Apellido paterno
            <input
              type="text"
              name="signup[paternal_last_name]"
              required
              class="input input-bordered w-full"
            />
            <span :if={field_error(@errors, :paternal_last_name)} class="text-xs text-error">
              {field_error(@errors, :paternal_last_name)}
            </span>
          </label>

          <label class="flex flex-col gap-1 text-sm">
            Teléfono <input type="tel" name="signup[phone]" class="input input-bordered w-full" />
          </label>

          <label class="flex flex-col gap-1 text-sm">
            ¿Cómo nos conociste?
            <input type="text" name="signup[how_did_you_hear]" class="input input-bordered w-full" />
          </label>

          <label class="flex items-start gap-2 text-sm">
            <input type="hidden" name="signup[photo_consent]" value="false" />
            <input
              type="checkbox"
              name="signup[photo_consent]"
              value="true"
              class="checkbox checkbox-sm mt-0.5"
            />
            <span>Acepto que la iglesia use mis fotos y datos de contacto para darme seguimiento.</span>
          </label>

          <p :if={@throttled?} class="text-sm text-error">
            Demasiados intentos, vuelve a intentar en unos minutos.
          </p>

          <button type="submit" class="btn btn-primary mt-2">Enviar</button>
        </form>
      </div>
    </Layouts.app>
    """
  end
end
