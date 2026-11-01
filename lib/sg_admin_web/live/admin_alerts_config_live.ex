defmodule SgAdminWeb.AdminAlertsConfigLive do
  @moduledoc """
  Configuración de alertas (`/admin/alerts`) — `design_handoff_admin` §7,
  PLAN.md Etapa 7. La regla base de toda la iglesia: cuántas ausencias
  seguidas marcan riesgo, la ventana que mira el motor, y dos conmutadores
  (avisar de grupos en silencio, vigilar a los recién llegados).

  El aside recalcula **en vivo** cuántas personas quedarían en riesgo hoy
  con el umbral elegido — corriendo `AttendanceAlerts` sobre todos los
  grupos de la organización — para que mover el número sea una decisión
  informada. "Guardar" persiste en el JSONB de `Organization`; el motor lo
  toma sin reiniciar.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.FollowUp
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{AttendanceAlerts, AttendanceAlertSettings}

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user

    organization = Groups.current_organization!(actor: actor)

    settings =
      case organization && organization.attendance_alert_settings do
        %AttendanceAlertSettings{} = s -> s
        _ -> %AttendanceAlertSettings{}
      end

    group_ids =
      Groups.list_groups!(actor: actor)
      |> Enum.map(& &1.id)

    {:ok,
     socket
     |> assign(
       page_title: "Configuración de alertas",
       organization: organization,
       group_ids: group_ids,
       tracks: FollowUp.list_follow_up_tracks!(actor: actor),
       saved: settings_map(settings),
       pending: settings_map(settings),
       dirty?: false
     )
     |> assign_at_risk()}
  end

  @impl true
  def handle_event("set", params, socket) do
    pending =
      socket.assigns.pending
      |> maybe_put_int(params, "consecutive_absences_threshold")
      |> maybe_put_int(params, "window_weeks")

    {:noreply, commit_pending(socket, pending)}
  end

  def handle_event("toggle", %{"key" => key}, socket) do
    field = String.to_existing_atom(key)
    pending = Map.update!(socket.assigns.pending, field, &(!&1))
    {:noreply, commit_pending(socket, pending)}
  end

  # Se guarda al instante: no forma parte de la regla de umbral/ventana.
  def handle_event("set_absence_track", %{"track_id" => track_id}, socket) do
    actor = socket.assigns.current_user
    tracks = socket.assigns.tracks

    if current = Enum.find(tracks, & &1.absence_followup?),
      do: FollowUp.clear_absence_followup!(current, actor: actor)

    if chosen = Enum.find(tracks, &(&1.id == track_id)),
      do: FollowUp.set_absence_followup!(chosen, actor: actor)

    {:noreply,
     socket
     |> assign(tracks: FollowUp.list_follow_up_tracks!(actor: actor))
     |> put_flash(:info, "Proceso de ausencias guardado")}
  end

  def handle_event("save", _params, socket) do
    org = socket.assigns.organization

    case Groups.update_organization_alert_settings(
           org,
           %{attendance_alert_settings: socket.assigns.pending},
           actor: socket.assigns.current_user
         ) do
      {:ok, _org} ->
        {:noreply,
         socket
         |> assign(saved: socket.assigns.pending, dirty?: false)
         |> put_flash(:info, "Regla de alertas guardada")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo guardar.")}
    end
  end

  def handle_event("reset", _params, socket) do
    {:noreply,
     socket
     |> assign(pending: socket.assigns.saved, dirty?: false)
     |> assign_at_risk()}
  end

  # --- data ----------------------------------------------------------

  defp commit_pending(socket, pending) do
    socket
    |> assign(pending: pending, dirty?: pending != socket.assigns.saved)
    |> assign_at_risk()
  end

  defp assign_at_risk(socket) do
    %{alerts: alerts, newcomers: newcomers, no_data: no_data} =
      AttendanceAlerts.for_groups(
        socket.assigns.group_ids,
        settings: struct(AttendanceAlertSettings, socket.assigns.pending)
      )

    assign(socket,
      at_risk: length(alerts),
      newcomer_count: length(newcomers),
      no_data_count: length(no_data)
    )
  end

  defp settings_map(%AttendanceAlertSettings{} = s) do
    %{
      consecutive_absences_threshold: s.consecutive_absences_threshold,
      window_weeks: s.window_weeks,
      notify_network_leader_on_silence?: s.notify_network_leader_on_silence?,
      watch_newcomers?: s.watch_newcomers?
    }
  end

  defp maybe_put_int(map, params, key) do
    with value when is_binary(value) <- params[key],
         {int, _} <- Integer.parse(value) do
      Map.put(map, String.to_existing_atom(key), clamp(key, int))
    else
      _ -> map
    end
  end

  defp clamp("consecutive_absences_threshold", n), do: min(max(n, 2), 4)
  defp clamp("window_weeks", n), do: min(max(n, 3), 26)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:alerts_config}
      page_title="Configuración de alertas"
      subtitle="La regla base de toda la iglesia. Un líder de red puede endurecerla desde su vista, nunca aflojarla."
    >
      <:primary_action>
        <button
          type="button"
          phx-click="save"
          disabled={!@dirty?}
          class="btn btn-primary btn-sm"
        >
          Guardar
        </button>
      </:primary_action>

      <div
        :if={!@organization}
        class="rounded-lg border border-base-300 bg-base-100 p-6 text-sm text-base-content/70"
      >
        Todavía no hay ninguna organización configurada.
      </div>

      <div :if={@organization} class="grid grid-cols-1 gap-6 lg:grid-cols-[minmax(0,1fr)_300px]">
        <div class="min-w-0 space-y-8">
          <section>
            <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Ausencias seguidas para marcar riesgo
            </h3>
            <p class="mt-1 max-w-[58ch] text-xs text-base-content/70">
              Cuántas veces seguidas puede faltar alguien a un evento antes de aparecer en rojo.
            </p>
            <div
              class="mt-2 flex flex-wrap gap-1 rounded-[7px] border border-base-300 bg-base-200 p-0.5"
              style="width:fit-content;max-width:100%"
            >
              <button
                :for={n <- [2, 3, 4]}
                type="button"
                phx-click="set"
                phx-value-consecutive_absences_threshold={n}
                class={[
                  "rounded-[5px] px-3 py-1.5 text-xs transition-colors",
                  (@pending.consecutive_absences_threshold == n &&
                     "bg-base-100 font-semibold shadow-sm") || "font-medium text-base-content/70"
                ]}
              >
                {n}
              </button>
            </div>
          </section>

          <section>
            <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Ventana del motor
            </h3>
            <p class="mt-1 max-w-[58ch] text-xs text-base-content/70">
              Cuántas semanas hacia atrás mira el motor para la racha y para saber si la persona
              alguna vez asistió.
            </p>
            <form id="alerts-window-form" phx-change="set" class="mt-2 flex items-center gap-2">
              <input
                type="number"
                name="window_weeks"
                aria-label="Ventana en semanas"
                value={@pending.window_weeks}
                min="3"
                max="26"
                phx-debounce="400"
                class="h-9 w-20 rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-sm"
              />
              <span class="text-xs text-base-content/70">semanas</span>
            </form>
          </section>

          <section class="space-y-3">
            <.toggle
              name="notify_network_leader_on_silence?"
              checked={@pending.notify_network_leader_on_silence?}
              label="Avisar de grupos en silencio"
              hint="Un líder de red ve los grupos suyos que llevan toda la ventana sin registrar asistencia."
            />
            <.toggle
              name="watch_newcomers?"
              checked={@pending.watch_newcomers?}
              label="Vigilar a los recién llegados"
              hint="Quien se integró hace menos de dos meses y ya faltó dos veces sale en un carril aparte."
            />
          </section>

          <section>
            <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Proceso de seguimiento de ausencias
            </h3>
            <p class="mt-1 max-w-[58ch] text-xs text-base-content/70">
              Donde se abren los casos con «Abrir seguimiento» en Alertas. Los motivos de
              ausencia se editan en <.link
                navigate={~p"/admin/absence-reasons"}
                class="link font-semibold"
              >Motivos de ausencia</.link>.
            </p>
            <form id="absence-track-form" phx-change="set_absence_track" class="mt-2">
              <select
                name="track_id"
                aria-label="Proceso de seguimiento de ausencias"
                class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-sm"
              >
                <option value="">Ninguno</option>
                <option :for={t <- @tracks} value={t.id} selected={t.absence_followup?}>
                  {t.name}
                </option>
              </select>
            </form>
            <p
              :if={!Enum.any?(@tracks, & &1.absence_followup?)}
              class="mt-2 text-xs text-warning-content"
            >
              Sin proceso elegido, Alertas no ofrece «Abrir seguimiento».
            </p>
          </section>

          <p :if={@dirty?} class="text-xs text-base-content/70">
            Hay cambios sin guardar.
            <button phx-click="reset" class="link link-hover font-semibold">Descartar</button>
          </p>
        </div>

        <aside class="rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            En riesgo hoy
          </div>
          <div class="mt-1 text-4xl font-extrabold tabular-nums tracking-tight">{@at_risk}</div>
          <p class="mt-2 text-xs text-base-content/70">
            Personas que saldrían en alerta ahora mismo con
            <span class="font-semibold text-base-content">
              {@pending.consecutive_absences_threshold} ausencias seguidas
            </span>
            en toda la iglesia. El número cambia al mover el umbral, antes de guardar.
          </p>

          <dl class="mt-4 space-y-1 border-t border-base-300 pt-3 text-xs text-base-content/70">
            <div :if={@pending.watch_newcomers?} class="flex justify-between gap-2">
              <dt>Recién llegados</dt>
              <dd class="font-semibold tabular-nums text-base-content">{@newcomer_count}</dd>
            </div>
            <div class="flex justify-between gap-2">
              <dt>Sin datos</dt>
              <dd class="font-semibold tabular-nums text-base-content">{@no_data_count}</dd>
            </div>
          </dl>
        </aside>
      </div>
    </Layouts.admin>
    """
  end

  attr :name, :string, required: true
  attr :checked, :boolean, required: true
  attr :label, :string, required: true
  attr :hint, :string, required: true

  defp toggle(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="toggle"
      phx-value-key={@name}
      class="flex w-full items-start gap-3 rounded-lg border border-base-300 bg-base-100 p-4 text-left"
    >
      <span class={[
        "mt-0.5 flex h-5 w-9 flex-none items-center rounded-full p-0.5 transition-colors",
        (@checked && "bg-primary") || "bg-base-300"
      ]}>
        <span class={[
          "h-4 w-4 rounded-full bg-base-100 shadow transition-transform",
          @checked && "translate-x-4"
        ]} />
      </span>
      <span class="min-w-0">
        <span class="block text-sm font-semibold">{@label}</span>
        <span class="mt-0.5 block text-xs text-base-content/70">{@hint}</span>
      </span>
    </button>
    """
  end
end
