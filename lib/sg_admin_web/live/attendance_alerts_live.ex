defmodule SgAdminWeb.AttendanceAlertsLive do
  @moduledoc """
  The Alertas screen (`design_handoff_asistencia` §3, PLAN.md Etapa 6):
  identifies *who a leader should contact and why*, from the streak-based
  engine in `SgAdmin.Groups.AttendanceAlerts` — three separate signals
  (`:disconnecting` / `:dropped_event` / `:no_data`), each with its own
  suggested action.

  La regla (umbral, ventana, conmutadores) se configura desde
  `/admin/alertas` (`SgAdminWeb.AdminAlertsConfigLive`); esta pantalla solo
  la muestra en texto. Un líder de red con `notify_network_leader_on_silence?`
  activo ve además los grupos suyos que llevan semanas sin registrar, y con
  `watch_newcomers?` un carril aparte de recién llegados que ya faltaron dos
  veces (PLAN.md Etapa 7).

  "Registrar contacto" logs an `Activity` (`kind: :call/:visit/:message`,
  `design_handoff_asistencia/ETAPA_8.md` §4c), which flips the row to
  attended for the current window — that's what makes this a tool and not
  just a board. Deletable in the same session only (`@undoable`) — once the
  page reloads or the leader navigates away, it's a fact like any other.
  """
  use SgAdminWeb, :live_view
  require Ash.Query

  alias SgAdmin.FollowUp

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{AttendanceAlerts, AttendanceAlertSettings}
  alias SgAdmin.Groups.Queries.GroupSubtree
  alias SgAdminWeb.ContactLinks
  alias SgAdminWeb.Helpers.EsDate

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user
    profile = socket.assigns.current_profile

    scope_groups =
      Groups.list_groups_led_by!(actor: actor, query: [filter: [leaders: [id: profile.id]]])

    {:ok,
     socket
     |> assign(
       scope_groups: scope_groups,
       admin?: socket.assigns.current_user.admin,
       page_title: "Alertas",
       contact_form_for: nil,
       undoable: MapSet.new()
     )
     |> assign_assignable_leaders()
     |> load_alerts()}
  end

  # Candidatos a responsable de seguimiento (ETAPA_9.md §2): todo
  # líder/sub-líder/coordinador activo en el subárbol que el actor ya
  # gestiona — mismo pool que valida `FollowUpOwnerInScope` en la acción.
  defp assign_assignable_leaders(socket) do
    actor = socket.assigns.current_user
    group_ids = GroupSubtree.ids(socket.assigns.scope_groups)

    leaders =
      case group_ids do
        [] ->
          []

        _ ->
          Groups.list_group_memberships!(
            actor: actor,
            query: [
              filter: [
                group_id: [in: group_ids],
                role: [in: [:leader, :sub_leader, :coordinator]],
                active: true
              ],
              load: [:profile]
            ]
          )
          |> Enum.map(& &1.profile)
          |> Enum.uniq_by(& &1.id)
          |> Enum.sort_by(& &1.name)
      end

    assign(socket, assignable_leaders: leaders)
  end

  @impl true
  def handle_event("open-contact-form", %{"profile" => profile_id}, socket) do
    {:noreply, assign(socket, contact_form_for: profile_id)}
  end

  def handle_event("cancel-contact-form", _params, socket) do
    {:noreply, assign(socket, contact_form_for: nil)}
  end

  def handle_event("log-contact", %{"profile" => profile_id} = params, socket) do
    kind = String.to_existing_atom(params["kind"] || "call")
    body = params["body"] |> to_string() |> String.trim()
    participant_ids = params["participant_ids"] || []

    attrs =
      %{kind: kind, profile_id: profile_id, participant_ids: participant_ids}
      |> then(&if body == "", do: &1, else: Map.put(&1, :body, body))

    case FollowUp.log_activity(attrs, actor: socket.assigns.current_user) do
      {:ok, activity} ->
        {:noreply,
         socket
         |> update(:undoable, &MapSet.put(&1, activity.id))
         |> assign(contact_form_for: nil)
         |> put_flash(:info, "Contacto registrado.")
         |> load_alerts()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo registrar el contacto.")}
    end
  end

  def handle_event(
        "assign-follow-up-owner",
        %{"profile" => profile_id, "owner_id" => owner_id},
        socket
      ) do
    actor = socket.assigns.current_user

    with {:ok, profile} <- Ash.get(SgAdmin.Accounts.Profile, profile_id, actor: actor),
         {:ok, _profile} <-
           SgAdmin.Accounts.assign_follow_up_owner(
             profile,
             %{follow_up_owner_id: blank_to_nil(owner_id)},
             actor: actor
           ) do
      {:noreply,
       socket
       |> put_flash(:info, "Responsable de seguimiento actualizado.")
       |> load_alerts()}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo asignar el responsable.")}
    end
  end

  def handle_event("undo-contact", %{"activity" => activity_id}, socket) do
    actor = socket.assigns.current_user

    with true <- MapSet.member?(socket.assigns.undoable, activity_id),
         {:ok, activity} <- Ash.get(SgAdmin.FollowUp.Activity, activity_id, actor: actor),
         :ok <- FollowUp.destroy_activity(activity, actor: actor) do
      {:noreply,
       socket
       |> update(:undoable, &MapSet.delete(&1, activity_id))
       |> put_flash(:info, "Contacto deshecho.")
       |> load_alerts()}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo deshacer.")}
    end
  end

  # --- data ------------------------------------------------------------

  defp load_alerts(%{assigns: %{scope_groups: []}} = socket) do
    assign(socket,
      settings: %AttendanceAlertSettings{},
      alerts: [],
      no_data: [],
      followups: [],
      newcomers: [],
      silent_groups: [],
      contacted: %{},
      follow_up_owners: %{},
      counts: %{disconnecting: 0, dropped_event: 0, no_data: 0}
    )
  end

  # How long a contact-kind activity postpones a followup row before it
  # would resurface (`design_handoff_asistencia/ETAPA_8.md` §3/§7, decided
  # 8b: 3 weeks — the followup lane is already "the leader is on it", so a
  # fresh contact just extends that, it doesn't need alert-window scrutiny).
  @followup_postpone_weeks 3

  defp load_alerts(socket) do
    group_ids = GroupSubtree.ids(socket.assigns.scope_groups)

    %{
      alerts: alerts,
      no_data: no_data,
      followups: all_followups,
      newcomers: newcomers,
      silent_groups: silent_groups,
      settings: settings
    } = AttendanceAlerts.for_groups(group_ids)

    profile_ids = Enum.map(alerts, & &1.profile.id)
    contacted = recent_activities(profile_ids, settings.window_weeks)

    followup_ids = Enum.map(all_followups, & &1.profile.id)
    followup_contacted = recent_activities(followup_ids, @followup_postpone_weeks)
    followups = Enum.reject(all_followups, &Map.has_key?(followup_contacted, &1.profile.id))

    follow_up_owners = follow_up_owners(Enum.uniq(profile_ids ++ followup_ids))

    assign(socket,
      settings: settings,
      alerts: alerts,
      no_data: no_data,
      followups: followups,
      newcomers: newcomers,
      silent_groups: silent_groups,
      contacted: contacted,
      follow_up_owners: follow_up_owners,
      counts: %{
        disconnecting: Enum.count(alerts, &(&1.level == :disconnecting)),
        dropped_event: Enum.count(alerts, &(&1.level == :dropped_event)),
        no_data: no_data |> Enum.map(& &1.profile.id) |> Enum.uniq() |> length()
      }
    )
  end

  # profile_id => most recent contact-kind activity within the alert window
  defp recent_activities([], _window_weeks), do: %{}

  defp recent_activities(profile_ids, window_weeks) do
    cutoff = DateTime.add(DateTime.utc_now(), -window_weeks * 7 * 24 * 3600, :second)

    FollowUp.list_activities!(
      authorize?: false,
      query: [
        filter: [
          profile_id: [in: profile_ids],
          kind: [in: [:call, :visit, :message]],
          inserted_at: [greater_than_or_equal: cutoff]
        ],
        sort: [inserted_at: :desc],
        load: [:created_by]
      ]
    )
    |> Enum.reduce(%{}, fn activity, acc ->
      Map.put_new(acc, activity.profile_id, activity)
    end)
  end

  # profile_id => current follow_up_owner Profile (or nil), for the
  # responsable picker on each alert/followup row (ETAPA_9.md §2).
  defp follow_up_owners([]), do: %{}

  defp follow_up_owners(profile_ids) do
    SgAdmin.Accounts.Profile
    |> Ash.Query.filter(id in ^profile_ids)
    |> Ash.Query.load(:follow_up_owner)
    |> Ash.read!(authorize?: false)
    |> Map.new(&{&1.id, &1.follow_up_owner})
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  # --- formatting ----------------------------------------------------

  defp people(1), do: "1 persona"
  defp people(n), do: "#{n} personas"

  defp threshold_note(settings, count) do
    salen =
      case count do
        0 -> "hoy no sale nadie"
        1 -> "hoy sale 1 persona"
        n -> "hoy salen #{n} personas"
      end

    "Con #{settings.consecutive_absences_threshold} ausencias seguidas, #{salen}."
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

  # "Completar registros" apunta directo al primer grupo/evento sin marcar —
  # mismo patrón de deep-link que `cta_path/1` y las filas de cumplimiento
  # en `home_live.ex` (`/groups/:id/attendance?event_id=...`), en vez de
  # dejar al líder volver a ubicarlo manualmente desde el Home.
  defp no_data_path([%{membership: membership, events: [event | _]} | _]) do
    ~p"/groups/#{membership.group_id}/attendance?event_id=#{event.id}"
  end

  defp no_data_path(_no_data), do: ~p"/"

  defp followup_reason(%{events: events}) do
    Enum.map_join(events, ", ", fn e ->
      weeks = if e.weeks == 1, do: "1 semana", else: "#{e.weeks} semanas"
      phrase = "#{weeks} sin #{event_title(e.event)}"

      case e.reason do
        nil -> phrase
        label -> "#{phrase} · #{String.downcase(label)}"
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

  # --- render -------------------------------------------------------

  @impl true
  def render(%{scope_groups: []} = assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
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
      can_take_attendance?={@can_take_attendance?}
      page_title="Alertas"
      crumb={"umbral #{@settings.consecutive_absences_threshold} ausencias · #{people(length(@alerts))} en alerta"}
      active={:alerts}
      back={~p"/"}
    >
      <div class="flex flex-col gap-4">
        <%!-- rule read-out; configured in /admin/alertas --%>
        <div class="flex flex-wrap items-center gap-x-4 gap-y-2 rounded-lg border border-base-300 bg-base-100 px-4 py-3 text-xs text-base-content/70">
          <span class="font-semibold text-base-content">
            Alerta tras {@settings.consecutive_absences_threshold} ausencias seguidas
          </span>
          <span>· {threshold_note(@settings, length(@alerts))}</span>
          <.link
            :if={@admin?}
            navigate={~p"/admin/alertas"}
            class="link link-hover ml-auto font-semibold text-primary"
          >
            Configurar la regla
          </.link>
        </div>

        <%!-- newcomers: joined recently, already missed twice --%>
        <div :if={@newcomers != []} class="rounded-lg border border-base-300 bg-base-100">
          <div class="border-b border-base-200 px-4 py-3">
            <div class="text-sm font-semibold">Recién llegados · {people(length(@newcomers))}</div>
            <div class="text-xs text-base-content/70">
              Se integraron hace poco y ya faltaron dos veces
            </div>
          </div>
          <div
            :for={n <- @newcomers}
            class="flex flex-wrap items-center gap-x-3 gap-y-1 border-b border-base-200 px-4 py-3 last:border-b-0"
          >
            <.link
              navigate={~p"/profiles/#{n.profile.id}"}
              class="text-[13px] font-semibold hover:text-primary"
            >
              {n.profile.name}
            </.link>
            <span class="text-xs text-base-content/70">{n.membership.group.name}</span>
            <span class="text-xs text-base-content/70">
              · alta {EsDate.short(n.joined_at)} · {n.absences} ausencias
            </span>
          </div>
        </div>

        <%!-- silent groups: a network leader should notice --%>
        <div :if={@silent_groups != []} class="rounded-lg border border-error/40 bg-error/5">
          <div class="border-b border-base-200 px-4 py-3">
            <div class="text-sm font-semibold">
              Grupos sin registrar · {length(@silent_groups)}
            </div>
            <div class="text-xs text-base-content/70">
              Nadie ha marcado asistencia en estos grupos en toda la ventana
            </div>
          </div>
          <div
            :for={s <- @silent_groups}
            class="flex flex-wrap items-center gap-x-3 border-b border-base-200 px-4 py-3 last:border-b-0"
          >
            <span class="text-[13px] font-semibold">{s.group.name}</span>
            <span class="text-xs text-base-content/70">· {s.weeks}+ semanas sin registro</span>
          </div>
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
            <div class="mt-1 text-[11px] leading-snug text-base-content/70">{hint}</div>
          </div>
        </div>

        <%!-- alert list --%>
        <div class="rounded-lg border border-base-300 bg-base-100">
          <div class="flex flex-wrap items-baseline justify-between gap-2.5 border-b border-base-200 px-4 py-3">
            <div class="text-sm font-semibold">{alert_title(length(@alerts))}</div>
            <div class="text-xs text-base-content/70">Ordenadas por gravedad</div>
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
                <span class="text-xs text-base-content/70">{alert.membership.group.name}</span>
              </div>
              <p class="mt-0.5 text-[13px] leading-normal">{alert_reason(alert)}</p>
              <p class="mt-0.5 text-xs text-base-content/70">{action_line(alert.level)}</p>
            </div>

            <.follow_up_owner_picker
              form_id={"alert-owner-#{alert.profile.id}"}
              profile_id={alert.profile.id}
              owner={@follow_up_owners[alert.profile.id]}
              assignable_leaders={@assignable_leaders}
              current_profile={@current_profile}
            />
            <.contact_actions
              profile={alert.profile}
              group_name={alert.membership.group.name}
              leader_name={@current_profile.name}
              current_profile={@current_profile}
              assignable_leaders={@assignable_leaders}
              contact={@contacted[alert.profile.id]}
              contact_form_for={@contact_form_for}
              undoable={@undoable}
            />
          </div>

          <p :if={@alerts == []} class="px-4 py-8 text-center text-sm text-base-content/70">
            Nadie en alerta con el umbral actual.
          </p>

          <div class="flex flex-wrap items-center justify-between gap-3 px-4 py-3">
            <p class="min-w-0 flex-1 basis-72 text-xs leading-normal text-base-content/70">
              {no_data_line(@no_data)}
            </p>
            <.link
              :if={@no_data != []}
              navigate={no_data_path(@no_data)}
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
            <div class="text-xs text-base-content/70">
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
                <span class="text-xs text-base-content/70">{f.membership.group.name}</span>
              </div>
              <p class="mt-0.5 text-[13px] leading-normal">{followup_reason(f)}</p>
              <p class="mt-0.5 text-xs text-base-content/70">{followup_action(f)}</p>
            </div>

            <.follow_up_owner_picker
              form_id={"followup-owner-#{f.profile.id}"}
              profile_id={f.profile.id}
              owner={@follow_up_owners[f.profile.id]}
              assignable_leaders={@assignable_leaders}
              current_profile={@current_profile}
            />
            <.contact_actions
              profile={f.profile}
              group_name={f.membership.group.name}
              leader_name={@current_profile.name}
              current_profile={@current_profile}
              assignable_leaders={@assignable_leaders}
              contact={@contacted[f.profile.id]}
              contact_form_for={@contact_form_for}
              undoable={@undoable}
            />
          </div>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end

  # Responsable de seguimiento (ETAPA_9.md §2): un <select> de auto-submit
  # por fila, para asignar sin salir de la pantalla de triage — la misma
  # acción/validación que el bloque "Seguimiento" en ProfileLive.
  defp follow_up_owner_picker(assigns) do
    ~H"""
    <form
      id={@form_id}
      phx-change="assign-follow-up-owner"
      class="w-full lg:w-auto lg:flex-none"
    >
      <input type="hidden" name="profile" value={@profile_id} />
      <select
        name="owner_id"
        aria-label="Responsable de seguimiento"
        class="select select-xs w-full rounded-[7px] lg:w-40"
      >
        <option value="">Sin responsable</option>
        <option value={@current_profile.id} selected={@owner && @owner.id == @current_profile.id}>
          Yo mismo
        </option>
        <option
          :for={p <- @assignable_leaders}
          :if={p.id != @current_profile.id}
          value={p.id}
          selected={@owner && @owner.id == p.id}
        >
          {p.name}
        </option>
      </select>
    </form>
    """
  end

  # Shared between the alerts list and the followups lane: the "already
  # contacted" chip (+ same-session "Deshacer"), the "Registrar contacto"
  # button, and the inline mini-form it opens — keyed by `profile_id` so
  # both lists can drive the same `open-contact-form`/`log-contact`/
  # `undo-contact` handlers.
  defp contact_actions(assigns) do
    ~H"""
    <div class="flex w-full flex-wrap gap-1.5 pl-5.5 lg:w-auto lg:flex-none lg:pl-0">
      <span
        :if={@contact}
        class="whitespace-nowrap rounded-[7px] border border-base-300 bg-base-200 px-2.5 py-1.5 text-xs font-semibold text-base-content/70"
        title={@contact.created_by && "por #{@contact.created_by.name}"}
      >
        {@contact.body || "Contacto"} · {EsDate.short(DateTime.to_date(@contact.inserted_at))}
      </span>
      <button
        :if={@contact && MapSet.member?(@undoable, @contact.id)}
        type="button"
        phx-click="undo-contact"
        phx-value-activity={@contact.id}
        class="whitespace-nowrap rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-1.5 text-xs font-semibold text-base-content/70 hover:bg-base-200"
      >
        Deshacer
      </button>
      <a
        :if={!@contact && @profile.phone}
        href={
          ContactLinks.whatsapp(@profile.phone, :first_contact, %{
            nombre: @profile.first_name || @profile.name,
            lider: @leader_name,
            grupo: @group_name
          })
        }
        target="_blank"
        rel="noopener noreferrer"
        id={"wa-#{@profile.id}"}
        data-profile={@profile.id}
        data-body={"WhatsApp · #{ContactLinks.template(:first_contact)}"}
        phx-hook=".LogWhatsappContact"
        class="whitespace-nowrap rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-1.5 text-xs font-semibold text-base-content/70 hover:bg-base-200"
      >
        WhatsApp
      </a>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".LogWhatsappContact">
        export default {
          mounted() {
            this.el.addEventListener("click", () => {
              this.pushEvent("log-contact", {
                profile: this.el.dataset.profile,
                kind: "message",
                body: this.el.dataset.body
              })
            })
          }
        }
      </script>
      <button
        :if={!@contact && @contact_form_for != @profile.id}
        type="button"
        phx-click="open-contact-form"
        phx-value-profile={@profile.id}
        class="whitespace-nowrap rounded-[7px] border border-primary bg-primary px-2.5 py-1.5 text-xs font-semibold text-primary-content hover:bg-primary/90"
      >
        Registrar contacto
      </button>
      <.link
        navigate={~p"/profiles/#{@profile.id}"}
        class="whitespace-nowrap rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-1.5 text-xs font-semibold text-base-content/70 hover:bg-base-200"
      >
        Ver perfil
      </.link>
    </div>

    <form
      :if={!@contact && @contact_form_for == @profile.id}
      phx-submit="log-contact"
      class="mt-1 flex w-full flex-wrap items-center gap-1.5 pl-5.5"
    >
      <input type="hidden" name="profile" value={@profile.id} />
      <select aria-label="Tipo de membresía" name="kind" class="select select-xs rounded-[7px]">
        <option value="call">Llamada</option>
        <option value="visit">Visita</option>
        <option value="message">Mensaje</option>
      </select>
      <input
        type="text"
        name="body"
        placeholder="Nota (opcional)"
        class="min-w-40 flex-1 rounded-[7px] border border-base-300 bg-base-100 px-2 py-1 text-xs"
      />
      <select
        name="participant_ids[]"
        multiple
        title="¿Quién participó?"
        class="select select-xs min-w-32 rounded-[7px]"
      >
        <option value={@current_profile.id} selected>Yo mismo</option>
        <option :for={p <- @assignable_leaders} :if={p.id != @current_profile.id} value={p.id}>
          {p.name}
        </option>
      </select>
      <button type="submit" class="btn btn-xs btn-primary rounded-[7px]">Guardar</button>
      <button type="button" phx-click="cancel-contact-form" class="btn btn-xs btn-ghost rounded-[7px]">
        Cancelar
      </button>
    </form>
    """
  end
end
