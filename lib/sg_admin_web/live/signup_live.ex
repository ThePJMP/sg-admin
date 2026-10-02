defmodule SgAdminWeb.SignupLive do
  @moduledoc """
  Alta pública sin login (`/registro/:token`, `design_handoff_asistencia`
  ETAPA_9.md §5e). Fuera de todo `live_session` autenticado — ver
  `router.ex`. Token inválido, revocado o de un grupo archivado responden
  con la misma página neutra (§8: no enumerar). Honeypot y throttle por IP
  (`SgAdmin.RateLimiter`) también responden con la página de "gracias",
  sin crear nada, para no delatar la detección a un bot.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.{Accounts, Groups}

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
       client_ip: client_ip(socket)
     )}
  end

  # `get_connect_info/2` only works during `mount/3` (LiveView raises if
  # called later, e.g. from `handle_event/3`) — capture it once here.
  defp client_ip(socket) do
    case get_connect_info(socket, :peer_data) do
      %{address: address} -> address
      _ -> :unknown
    end
  end

  @impl true
  def handle_event("save", %{"signup" => params}, %{assigns: %{group: group}} = socket)
      when not is_nil(group) do
    if String.trim(params["website"] || "") != "" or rate_limited?(socket) do
      {:noreply, assign(socket, submitted?: true)}
    else
      attrs = %{
        first_name: params["first_name"],
        paternal_last_name: params["paternal_last_name"],
        phone: params["phone"],
        group_id: group.id,
        how_did_you_hear: params["how_did_you_hear"],
        photo_consent: params["photo_consent"] == "true"
      }

      case Accounts.create_public_signup(attrs, actor: nil, authorize?: false) do
        {:ok, _profile} ->
          {:noreply, assign(socket, submitted?: true, errors: [])}

        {:error, %Ash.Error.Invalid{errors: errors}} ->
          {:noreply, assign(socket, errors: errors)}

        {:error, _error} ->
          {:noreply, assign(socket, errors: [])}
      end
    end
  end

  def handle_event("save", _params, socket), do: {:noreply, socket}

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

          <button type="submit" class="btn btn-primary mt-2">Enviar</button>
        </form>
      </div>
    </Layouts.app>
    """
  end
end
