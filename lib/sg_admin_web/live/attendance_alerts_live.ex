defmodule SgAdminWeb.AttendanceAlertsLive do
  @moduledoc """
  The Alertas screen (`design_handoff_asistencia` §3, PLAN.md Etapa 6):
  identifies *who a leader should contact and why*, from the streak-based
  engine in `SgAdmin.Groups.AttendanceAlerts` — three separate signals
  (`:disconnecting` / `:dropped_event` / `:no_data`), each with its own
  suggested action.

  The two engine knobs (streak threshold, whether a justified absence
  breaks the streak) live in the header and recompute live. They persist to
  `AttendanceAlertSettings` on the organization, so only an admin can move
  them; everyone else sees them read-only.

  "Registrar contacto" logs an `AttendanceContact`, which flips the row to
  attended for the current window — that's what makes this a tool and not
  just a board.
  """
  use SgAdminWeb, :live_view
  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{AttendanceAlerts, AttendanceAlertSettings}
  alias SgAdmin.Groups.Queries.GroupSubtree
  alias SgAdminWeb.Helpers.EsDate

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user
    profile = socket.assigns.current_profile

    scope_groups =
      Groups.list_groups_led_by!(actor: actor, query: [filter: [leaders: [id: profile.id]]])

    org_id = scope_groups |> List.first() |> then(&(&1 && &1.organization_id))

    {:ok,
     socket
     |> assign(
       scope_groups: scope_groups,
       org_id: org_id,
       can_configure?: profile.admin,
       page_title: "Alertas"
     )
     |> load_alerts()}
  end

  @impl true
  def handle_event("set-threshold", %{"value" => value}, socket) do
    {:noreply,
     update_settings(socket, %{consecutive_absences_threshold: String.to_integer(value)})}
  end

  def handle_event("set-justified", %{"value" => value}, socket) do
    {:noreply, update_settings(socket, %{justified_breaks_streak?: value == "breaks"})}
  end

  def handle_event("log-contact", %{"profile" => profile_id}, socket) do
    case Groups.log_attendance_contact(profile_id, actor: socket.assigns.current_user) do
      {:ok, _contact} ->
        {:noreply, socket |> put_flash(:info, "Contacto registrado.") |> load_alerts()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo registrar el contacto.")}
    end
  end

  # --- data ------------------------------------------------------------

  defp update_settings(%{assigns: %{can_configure?: false}} = socket, _attrs), do: socket

  defp update_settings(socket, attrs) do
    current = socket.assigns.settings

    merged = %{
      consecutive_absences_threshold: current.consecutive_absences_threshold,
      justified_breaks_streak?: current.justified_breaks_streak?,
      window_weeks: current.window_weeks
    }

    merged = Map.merge(merged, attrs)

    socket.assigns.org_id
    |> then(&Groups.get_organization!(&1, authorize?: false))
    |> Ash.Changeset.for_update(
      :update_attendance_alert_settings,
      %{attendance_alert_settings: merged},
      actor: socket.assigns.current_user
    )
    |> Ash.update()
    |> case do
      {:ok, _org} -> load_alerts(socket)
      {:error, _} -> put_flash(socket, :error, "No se pudo guardar la configuración.")
    end
  end

  defp load_alerts(%{assigns: %{scope_groups: []}} = socket) do
    assign(socket,
      settings: %AttendanceAlertSettings{},
      alerts: [],
      no_data: [],
      followups: [],
      contacted: %{},
      counts: %{disconnecting: 0, dropped_event: 0, no_data: 0}
    )
  end

  defp load_alerts(socket) do
    group_ids = GroupSubtree.ids(socket.assigns.scope_groups)

    %{alerts: alerts, no_data: no_data, followups: followups, settings: settings} =
      AttendanceAlerts.for_groups(group_ids)

    profile_ids = Enum.map(alerts, & &1.profile.id)
    contacted = recent_contacts(profile_ids, settings.window_weeks)

    assign(socket,
      settings: settings,
      alerts: alerts,
      no_data: no_data,
      followups: followups,
      contacted: contacted,
      counts: %{
        disconnecting: Enum.count(alerts, &(&1.level == :disconnecting)),
        dropped_event: Enum.count(alerts, &(&1.level == :dropped_event)),
        no_data: no_data |> Enum.map(& &1.profile.id) |> Enum.uniq() |> length()
      }
    )
  end

  # profile_id => most recent contact within the alert window
  defp recent_contacts([], _window_weeks), do: %{}

  defp recent_contacts(profile_ids, window_weeks) do
    cutoff = DateTime.add(DateTime.utc_now(), -window_weeks * 7 * 24 * 3600, :second)

    Groups.list_attendance_contacts!(
      authorize?: false,
      query: [
        filter: [profile_id: [in: profile_ids], contacted_at: [greater_than_or_equal: cutoff]],
        sort: [contacted_at: :desc],
        load: [:by_profile]
      ]
    )
    |> Enum.reduce(%{}, fn contact, acc ->
      Map.put_new(acc, contact.profile_id, contact)
    end)
  end

  # --- formatting ----------------------------------------------------

  defp people(1), do: "1 persona"
  defp people(n), do: "#{n} personas"

  defp threshold_note(settings, count) do
    just =
      if settings.justified_breaks_streak?,
        do: "una justificada corta la racha",
        else: "una justificada cuenta como ausencia"

    salen =
      case count do
        0 -> "hoy no sale nadie"
        1 -> "hoy sale 1 persona"
        n -> "hoy salen #{n} personas"
      end

    "Lo configura la iglesia, no el código. Con #{settings.consecutive_absences_threshold} ausencias seguidas y #{just}, #{salen}."
  end

  defp alert_title(0), do: "Nadie necesita un contacto ahora"
  defp alert_title(1), do: "1 persona necesita un contacto"
  defp alert_title(n), do: "#{n} personas necesitan un contacto"

  defp signal_label(:disconnecting), do: "Se está desconectando"
  defp signal_label(:dropped_event), do: "Se apagó en un evento"

  defp signal_dot(:disconnecting), do: "bg-primary"
  defp signal_dot(:dropped_event), do: "bg-[#ffc4b8]"
  defp signal_dot(:no_data), do: "bg-[#bab6b6]"

  defp signal_tag_class(:disconnecting), do: "bg-primary text-primary-content"
  defp signal_tag_class(:dropped_event), do: "bg-[#fff2ef] text-[#7c1405]"

  defp event_title(%{title: t}) when is_binary(t) and t != "", do: t
  defp event_title(%{group: %{name: n}}) when is_binary(n), do: n
  defp event_title(%{organization: %{name: n}}) when is_binary(n), do: n
  defp event_title(_), do: "el evento"

  defp streak_phrase(%{event: event, weeks: 1}), do: "1 semana sin #{event_title(event)}"
  defp streak_phrase(%{event: event, weeks: w}), do: "#{w} semanas sin #{event_title(event)}"

  defp alert_reason(%{level: :disconnecting, events: events}) do
    detail = events |> Enum.sort_by(&(-&1.weeks)) |> Enum.map_join(", ", &streak_phrase/1)

    tail =
      if length(events) > 1,
        do: " — son todos los eventos que reporta su grupo.",
        else: " — su único evento."

    detail <> tail
  end

  defp alert_reason(%{level: :dropped_event, events: events, active_events: active}) do
    detail = events |> Enum.sort_by(&(-&1.weeks)) |> Enum.map_join(", ", &streak_phrase/1)
    still = active |> Enum.map(&event_title/1) |> Enum.join(" y ")

    case still do
      "" -> detail <> "."
      names -> detail <> ", pero sigue asistiendo a #{names}."
    end
  end

  defp action_line(:disconnecting), do: "Llamar esta semana."
  defp action_line(:dropped_event), do: "Preguntar qué cambió; puede ser horario."

  defp no_data_line([]), do: "Todos los grupos de esta vista tienen su registro completo."

  defp no_data_line(no_data) do
    n = no_data |> Enum.map(& &1.profile.id) |> Enum.uniq() |> length()
    verb = if n == 1, do: "queda", else: "quedan"

    "#{people(n)} #{verb} sin evaluar porque su líder no marcó la última semana. No aparecen como ausentes."
  end

  defp followup_reason(%{events: events}) do
    Enum.map_join(events, ", ", fn e ->
      weeks = if e.weeks == 1, do: "1 semana", else: "#{e.weeks} semanas"
      phrase = "#{weeks} sin #{event_title(e.event)}"

      case e.reason && reason_label(e.reason) do
        nil -> phrase
        label -> "#{phrase} · #{label}"
      end
    end)
  end

  defp followup_action(%{events: events}) do
    who =
      case Enum.find_value(events, & &1.marked_by) do
        nil -> "El líder registra el motivo cada semana"
        name -> "#{name} registra el motivo cada semana"
      end

    "#{who}. ¿Necesita apoyo con este caso?"
  end

  defp reason_label(:illness), do: "enfermedad"
  defp reason_label(:travel), do: "viaje"
  defp reason_label(:work_or_study), do: "trabajo o estudio"
  defp reason_label(:family), do: "familia"
  defp reason_label(:other), do: "otro motivo"
  defp reason_label(_), do: nil

  # --- render -------------------------------------------------------

  @impl true
  def render(%{scope_groups: []} = assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title="Alertas"
      active={:alerts}
    >
      <p class="text-sm opacity-70">No lideras ningún grupo todavía.</p>
    </Layouts.dashboard>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title="Alertas"
      crumb={"umbral #{@settings.consecutive_absences_threshold} ausencias · #{people(length(@alerts))} en alerta"}
      active={:alerts}
      back={~p"/"}
    >
      <div class="flex flex-col gap-4">
        <%!-- config bar --%>
        <div class="flex flex-wrap items-center gap-x-6 gap-y-3.5 rounded-lg border border-base-300 bg-base-100 px-4 py-3">
          <div class="flex items-center gap-2">
            <span class="text-[11px] font-semibold text-base-content/60">Alerta tras</span>
            <div class="flex gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5">
              <button
                :for={n <- [2, 3, 4]}
                type="button"
                disabled={!@can_configure?}
                phx-click="set-threshold"
                phx-value-value={n}
                class={[
                  "rounded-[5px] px-2.5 py-1 text-xs transition-colors disabled:cursor-not-allowed",
                  (@settings.consecutive_absences_threshold == n &&
                     "bg-base-100 font-semibold shadow-sm") ||
                    "font-medium text-base-content/60"
                ]}
              >
                {n}
              </button>
            </div>
            <span class="text-[11px] font-semibold text-base-content/60">ausencias seguidas</span>
          </div>

          <div class="flex items-center gap-2">
            <span class="text-[11px] font-semibold text-base-content/60">Una ausencia justificada</span>
            <div class="flex gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5">
              <button
                :for={
                  {key, label} <- [{"breaks", "corta la racha"}, {"counts", "cuenta como ausencia"}]
                }
                type="button"
                disabled={!@can_configure?}
                phx-click="set-justified"
                phx-value-value={key}
                class={[
                  "rounded-[5px] px-2.5 py-1 text-xs transition-colors disabled:cursor-not-allowed",
                  (justified_selected?(@settings, key) && "bg-base-100 font-semibold shadow-sm") ||
                    "font-medium text-base-content/60"
                ]}
              >
                {label}
              </button>
            </div>
          </div>

          <p class="min-w-0 flex-1 basis-60 text-xs leading-normal text-base-content/60">
            {threshold_note(@settings, length(@alerts))}
            <span :if={!@can_configure?}>· solo un admin puede cambiarlo</span>
          </p>
        </div>

        <%!-- signal summary --%>
        <div class="grid gap-3" style="grid-template-columns:repeat(auto-fit,minmax(180px,1fr))">
          <div
            :for={
              {level, hint} <- [
                {:disconnecting, "Sin asistir a ninguno de sus eventos"},
                {:dropped_event, "Sigue presente en otro evento suyo"},
                {:no_data, "Su líder no ha reportado; no es señal de la persona"}
              ]
            }
            class="rounded-lg border border-base-300 bg-base-100 px-4 pb-3.5 pt-3.5"
          >
            <div class="flex items-center gap-2">
              <span class={["size-2.5 rounded-full", signal_dot(level)]}></span>
              <div class="text-xs font-semibold">
                {(level == :no_data && "Sin datos") || signal_label(level)}
              </div>
            </div>
            <div class="mt-1 text-[26px] font-bold leading-tight -tracking-[0.02em]">
              {Map.fetch!(@counts, level)}
            </div>
            <div class="mt-1 text-[11px] leading-snug text-base-content/60">{hint}</div>
          </div>
        </div>

        <%!-- alert list --%>
        <div class="rounded-lg border border-base-300 bg-base-100">
          <div class="flex flex-wrap items-baseline justify-between gap-2.5 border-b border-base-200 px-4 py-3">
            <div class="text-sm font-semibold">{alert_title(length(@alerts))}</div>
            <div class="text-xs text-base-content/60">Ordenadas por gravedad</div>
          </div>

          <div
            :for={alert <- @alerts}
            class={[
              "flex flex-wrap items-start gap-x-3 gap-y-2.5 border-b border-base-200 px-4 py-3 lg:flex-nowrap",
              Map.has_key?(@contacted, alert.profile.id) && "bg-base-200"
            ]}
          >
            <span class={["mt-1.5 size-2.5 flex-none rounded-full", signal_dot(alert.level)]}></span>

            <div class="min-w-0 flex-1 basis-[calc(100%-1.5rem)] lg:basis-auto">
              <div class="flex flex-wrap items-center gap-2">
                <.link
                  navigate={~p"/profiles/#{alert.profile.id}"}
                  class="text-[13px] font-semibold hover:text-primary"
                >
                  {alert.profile.name}
                </.link>
                <span class={[
                  "rounded-full px-2 py-0.5 text-[10px] font-semibold",
                  signal_tag_class(alert.level)
                ]}>
                  {signal_label(alert.level)}
                </span>
                <span class="text-xs text-base-content/60">{alert.membership.group.name}</span>
              </div>
              <p class="mt-0.5 text-[13px] leading-normal">{alert_reason(alert)}</p>
              <p class="mt-0.5 text-xs text-base-content/60">{action_line(alert.level)}</p>
            </div>

            <div class="flex w-full flex-wrap gap-1.5 pl-[1.375rem] lg:w-auto lg:flex-none lg:pl-0">
              <% contact = @contacted[alert.profile.id] %>
              <span
                :if={contact}
                class="whitespace-nowrap rounded-[7px] border border-base-300 bg-base-200 px-2.5 py-1.5 text-xs font-semibold text-base-content/60"
                title={contact.by_profile && "por #{contact.by_profile.name}"}
              >
                Contacto · {EsDate.short(DateTime.to_date(contact.contacted_at))}
              </span>
              <button
                :if={!contact}
                type="button"
                phx-click="log-contact"
                phx-value-profile={alert.profile.id}
                class="whitespace-nowrap rounded-[7px] border border-primary bg-primary px-2.5 py-1.5 text-xs font-semibold text-primary-content hover:bg-primary/90"
              >
                Registrar contacto
              </button>
              <.link
                navigate={~p"/profiles/#{alert.profile.id}"}
                class="whitespace-nowrap rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-1.5 text-xs font-semibold text-base-content/70 hover:bg-base-200"
              >
                Ver perfil
              </.link>
            </div>
          </div>

          <p :if={@alerts == []} class="px-4 py-8 text-center text-sm text-base-content/60">
            Nadie en alerta con el umbral actual.
          </p>

          <div class="flex flex-wrap items-center justify-between gap-3 px-4 py-3">
            <p class="min-w-0 flex-1 basis-72 text-xs leading-normal text-base-content/60">
              {no_data_line(@no_data)}
            </p>
            <.link
              :if={@no_data != []}
              navigate={~p"/"}
              class="whitespace-nowrap rounded-[7px] border border-[#bab6b6] bg-base-100 px-2.5 py-1.5 text-xs font-semibold hover:bg-base-200"
            >
              Completar registros
            </.link>
          </div>
        </div>

        <%!-- followups: away a while, but the leader is already on it --%>
        <div :if={@followups != []} class="rounded-lg border border-base-300 bg-base-100">
          <div class="flex flex-wrap items-baseline justify-between gap-2.5 border-b border-base-200 px-4 py-3">
            <div class="text-sm font-semibold">En seguimiento · {people(length(@followups))}</div>
            <div class="text-xs text-base-content/60">
              Ausencias largas que el líder ya está registrando
            </div>
          </div>

          <div
            :for={f <- @followups}
            class="flex flex-wrap items-start gap-x-3 gap-y-2.5 border-b border-base-200 px-4 py-3 last:border-b-0 lg:flex-nowrap"
          >
            <span class="mt-1.5 size-2.5 flex-none rounded-full bg-[#bab6b6]"></span>

            <div class="min-w-0 flex-1 basis-[calc(100%-1.5rem)] lg:basis-auto">
              <div class="flex flex-wrap items-center gap-2">
                <.link
                  navigate={~p"/profiles/#{f.profile.id}"}
                  class="text-[13px] font-semibold hover:text-primary"
                >
                  {f.profile.name}
                </.link>
                <span class="text-xs text-base-content/60">{f.membership.group.name}</span>
              </div>
              <p class="mt-0.5 text-[13px] leading-normal">{followup_reason(f)}</p>
              <p class="mt-0.5 text-xs text-base-content/60">{followup_action(f)}</p>
            </div>

            <.link
              navigate={~p"/profiles/#{f.profile.id}"}
              class="whitespace-nowrap rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-1.5 text-xs font-semibold text-base-content/70 hover:bg-base-200 lg:flex-none"
            >
              Ver perfil
            </.link>
          </div>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end

  defp justified_selected?(settings, "breaks"), do: settings.justified_breaks_streak?
  defp justified_selected?(settings, "counts"), do: !settings.justified_breaks_streak?
end
