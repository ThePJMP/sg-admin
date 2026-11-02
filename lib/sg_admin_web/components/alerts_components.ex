defmodule SgAdminWeb.AlertsComponents do
  @moduledoc """
  Sections of the alerts screen (`SgAdminWeb.AttendanceAlertsLive`): the rule
  read-out, newcomers, silent groups, the signal summary, the alert list and
  the follow-ups, with the contact and owner-picker controls they share.
  Events (`phx-click`, `phx-submit`, `phx-change`) go to the parent LiveView.
  """
  use SgAdminWeb, :html

  alias SgAdminWeb.Components.ContactPanel
  alias SgAdminWeb.Helpers.EsDate

  @doc "The active alert rule and the link to configure it."
  attr :admin?, :any, required: true
  attr :alerts, :any, required: true
  attr :settings, :any, required: true

  def rule_readout(assigns) do
    ~H"""
    <div class={[
      "flex flex-wrap items-center gap-x-4 gap-y-2 rounded-lg border border-base-300 bg-base-100 px-4 py-3 text-xs text-base-content/70",
      !@admin? && "max-lg:hidden"
    ]}>
      <span class="font-semibold text-base-content">
        Alerta tras {@settings.consecutive_absences_threshold} ausencias seguidas
      </span>
      <span>· {threshold_note(@settings, length(@alerts))}</span>
      <.link
        :if={@admin?}
        navigate={~p"/admin/alerts"}
        class="link link-hover ml-auto font-semibold text-primary"
      >
        Configurar la regla
      </.link>
    </div>
    """
  end

  @doc "Newcomers who joined recently and already missed twice."
  attr :newcomers, :any, required: true

  def newcomers(assigns) do
    ~H"""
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
          class="text-[13px] font-semibold underline decoration-base-content/30 decoration-dotted underline-offset-4 hover:text-primary"
        >
          {n.profile.name}
        </.link>
        <span class="text-xs text-base-content/70">{n.membership.group.name}</span>
        <span class="text-xs text-base-content/70">
          · alta {EsDate.short(n.joined_at)} · {n.absences} ausencias
        </span>
      </div>
    </div>
    """
  end

  @doc "Groups that stopped reporting, for a network leader."
  attr :silent_groups, :any, required: true

  def silent_groups(assigns) do
    ~H"""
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
    """
  end

  @doc "Tab pills: one list at a time instead of three stacked sections."
  attr :tab, :atom, required: true
  attr :counts, :map, required: true

  def tabs(assigns) do
    ~H"""
    <div id="alerts-tabs" class="flex gap-2 overflow-x-auto">
      <button
        :for={{key, label} <- [contact: "Contactar", followup: "Seguimiento", no_data: "Sin datos"]}
        type="button"
        phx-click="tab"
        phx-value-tab={key}
        aria-current={(@tab == key && "page") || nil}
        class={[
          "whitespace-nowrap rounded-full border px-3 py-1.5 text-[13px] font-semibold",
          (@tab == key && "border-primary bg-primary text-primary-content") ||
            "border-base-300 bg-base-100 text-base-content/80"
        ]}
      >
        {label} · {Map.fetch!(@counts, key)}
      </button>
    </div>
    """
  end

  @doc "People whose leader never marked the last week; not a signal about the person."
  attr :no_data, :list, required: true

  def no_data_list(assigns) do
    ~H"""
    <div class="rounded-lg border border-base-300 bg-base-100">
      <div
        :for={entry <- Enum.uniq_by(@no_data, & &1.profile.id)}
        class="flex items-center justify-between gap-3 border-b border-base-200 px-4 py-3"
      >
        <.link navigate={~p"/profiles/#{entry.profile.id}"} class="text-[13px] font-semibold">
          {entry.profile.name}
        </.link>
        <span class="text-xs text-base-content/70">{entry.membership.group.name}</span>
      </div>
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
    """
  end

  @doc "People who need a contact now, with reason, action and owner."
  attr :alerts, :any, required: true
  attr :assignable_leaders, :any, required: true
  attr :absence_track, :map, default: nil
  attr :absence_cases, :map, default: %{}
  attr :contacted, :any, required: true
  attr :current_profile, :any, required: true
  attr :actor, :any, required: true
  attr :follow_up_owners, :any, required: true
  # The group name only says something when the scope spans several groups.
  attr :show_group?, :boolean, default: true

  def alert_list(assigns) do
    ~H"""
    <div class="rounded-lg border border-base-300 bg-base-100">
      <div class="flex flex-wrap items-baseline justify-between gap-2.5 border-b border-base-200 px-4 py-3">
        <div class="text-sm font-semibold">{alert_title(length(@alerts))}</div>
        <div class="text-xs text-base-content/70">Ordenadas por gravedad</div>
      </div>

      <div
        :for={alert <- @alerts}
        class={[
          "flex gap-x-3 border-b border-base-200 px-4 py-3",
          Map.has_key?(@contacted, alert.profile.id) && "bg-base-200"
        ]}
      >
        <span class={["mt-1.5 size-2.5 flex-none rounded-full", signal_dot(alert.level)]}></span>

        <div class="flex min-w-0 flex-1 flex-col gap-2.5">
          <div>
            <div class="flex flex-wrap items-center gap-2">
              <.link
                navigate={~p"/profiles/#{alert.profile.id}"}
                class="text-[13px] font-semibold underline decoration-base-content/30 decoration-dotted underline-offset-4 hover:text-primary"
              >
                {alert.profile.name}
              </.link>
              <span class={[
                "rounded-full px-2 py-0.5 text-[10px] font-semibold",
                signal_tag_class(alert.level)
              ]}>
                {signal_label(alert.level)}
              </span>
              <span :if={@show_group?} class="text-xs text-base-content/70">
                {alert.membership.group.name}
              </span>
            </div>
            <p class="mt-0.5 text-[13px] leading-normal">{alert_reason(alert)}</p>
            <p class="mt-0.5 text-xs text-base-content/70">
              {action_line(alert.level, @contacted[alert.profile.id])}
            </p>
          </div>

          <.live_component
            module={ContactPanel}
            id={"contact-alert-#{alert.profile.id}"}
            profile={alert.profile}
            actor={@actor}
            current_profile={@current_profile}
            group_name={alert.membership.group.name}
            contact={@contacted[alert.profile.id]}
            assignable_leaders={@assignable_leaders}
            follow_up_case={@absence_cases[alert.profile.id]}
          />
          <.case_actions
            profile_id={alert.profile.id}
            absence_track={@absence_track}
            absence_case={@absence_cases[alert.profile.id]}
          />
          <.follow_up_owner_picker
            form_id={"alert-owner-#{alert.profile.id}"}
            profile_id={alert.profile.id}
            owner={@follow_up_owners[alert.profile.id]}
            assignable_leaders={@assignable_leaders}
            current_profile={@current_profile}
          />
        </div>
      </div>

      <p :if={@alerts == []} class="px-4 py-8 text-center text-sm text-base-content/70">
        Nadie en alerta con el umbral actual.
      </p>
    </div>
    """
  end

  @doc "People away for a while whose leader is already on it."
  attr :assignable_leaders, :any, required: true
  attr :absence_track, :map, default: nil
  attr :absence_cases, :map, default: %{}
  attr :contacted, :any, required: true
  attr :current_profile, :any, required: true
  attr :actor, :any, required: true
  attr :follow_up_owners, :any, required: true
  attr :followups, :any, required: true
  # The group name only says something when the scope spans several groups.
  attr :show_group?, :boolean, default: true

  def followups(assigns) do
    ~H"""
    <p :if={@followups == []} class="px-4 py-8 text-center text-sm text-base-content/70">
      Nadie en seguimiento.
    </p>
    <div :if={@followups != []} class="rounded-lg border border-base-300 bg-base-100">
      <div class="flex flex-wrap items-baseline justify-between gap-2.5 border-b border-base-200 px-4 py-3">
        <div class="text-sm font-semibold">En seguimiento · {people(length(@followups))}</div>
        <div class="text-xs text-base-content/70">
          Ausencias largas que el líder ya está registrando
        </div>
      </div>

      <div
        :for={f <- @followups}
        class="flex gap-x-3 border-b border-base-200 px-4 py-3 last:border-b-0"
      >
        <span class="mt-1.5 size-2.5 flex-none rounded-full bg-[#bab6b6]"></span>

        <div class="flex min-w-0 flex-1 flex-col gap-2.5">
          <div>
            <div class="flex flex-wrap items-center gap-2">
              <.link
                navigate={~p"/profiles/#{f.profile.id}"}
                class="text-[13px] font-semibold underline decoration-base-content/30 decoration-dotted underline-offset-4 hover:text-primary"
              >
                {f.profile.name}
              </.link>
              <span :if={@show_group?} class="text-xs text-base-content/70">
                {f.membership.group.name}
              </span>
            </div>
            <p class="mt-0.5 text-[13px] leading-normal">{followup_reason(f)}</p>
            <p class="mt-0.5 text-xs text-base-content/70">{followup_action(f)}</p>
          </div>

          <.live_component
            module={ContactPanel}
            id={"contact-followup-#{f.profile.id}"}
            profile={f.profile}
            actor={@actor}
            current_profile={@current_profile}
            group_name={f.membership.group.name}
            contact={@contacted[f.profile.id]}
            assignable_leaders={@assignable_leaders}
            follow_up_case={@absence_cases[f.profile.id]}
          />
          <.case_actions
            profile_id={f.profile.id}
            absence_track={@absence_track}
            absence_case={@absence_cases[f.profile.id]}
          />
          <.follow_up_owner_picker
            form_id={"followup-owner-#{f.profile.id}"}
            profile_id={f.profile.id}
            owner={@follow_up_owners[f.profile.id]}
            assignable_leaders={@assignable_leaders}
            current_profile={@current_profile}
          />
        </div>
      </div>
    </div>
    """
  end

  # Responsable de seguimiento (ETAPA_9.md §2): un <select> de auto-submit
  # por fila, para asignar sin salir de la pantalla de triage — la misma
  # acción/validación que el bloque "Seguimiento" en ProfileLive.
  #
  # Sin responsable es una tarea pendiente: el selector va a la vista con su
  # etiqueta. Con responsable es un dato informativo: una línea compacta que
  # no compite con las acciones y despliega el selector solo al cambiarlo.
  def follow_up_owner_picker(%{owner: nil} = assigns) do
    ~H"""
    <label class="flex w-full flex-col gap-1 lg:w-40 lg:flex-none">
      <span class="text-[11px] font-semibold text-base-content/70">Responsable de seguimiento</span>
      <.owner_form {assigns} />
    </label>
    """
  end

  def follow_up_owner_picker(assigns) do
    ~H"""
    <details class="group w-full text-xs lg:w-auto lg:flex-none">
      <summary class="flex cursor-pointer list-none items-center gap-1.5 text-base-content/70 [&::-webkit-details-marker]:hidden">
        <span>
          Responsable:
          <span class="font-semibold text-base-content">{owner_label(@owner, @current_profile)}</span>
        </span>
        <span class="underline group-open:hidden">Cambiar</span>
      </summary>
      <div class="mt-1.5 lg:w-40">
        <.owner_form {assigns} />
      </div>
    </details>
    """
  end

  defp owner_form(assigns) do
    ~H"""
    <form id={@form_id} phx-change="assign-follow-up-owner" class="w-full">
      <input type="hidden" name="profile" value={@profile_id} />
      <select
        name="owner_id"
        aria-label="Responsable de seguimiento"
        class="select select-xs w-full rounded-[7px]"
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

  defp owner_label(%{id: id}, %{id: id}), do: "Yo mismo"
  defp owner_label(owner, _current_profile), do: owner.name

  # The follow-up case of an absence, next to the contact panel: the case it
  # already has, or the link that opens one.
  attr :profile_id, :string, required: true
  attr :absence_track, :map, default: nil
  attr :absence_case, :map, default: nil

  def case_actions(assigns) do
    ~H"""
    <div :if={@absence_case || @absence_track} class="flex flex-wrap items-center gap-x-4">
      <.link
        :if={@absence_case}
        navigate={~p"/consolidation/cases/#{@absence_case.id}"}
        class="inline-flex min-h-9 items-center whitespace-nowrap px-1 text-xs font-semibold text-base-content/70 underline decoration-base-content/30 decoration-dotted underline-offset-4"
      >
        En seguimiento · {@absence_case.stage.name} ›
      </.link>
      <button
        :if={@absence_track && !@absence_case}
        type="button"
        phx-click="open-case"
        phx-value-profile={@profile_id}
        class="link inline-flex min-h-9 items-center whitespace-nowrap px-1 text-xs font-semibold text-base-content/70"
      >
        Abrir seguimiento
      </button>
    </div>
    """
  end

  def people(1), do: "1 persona"

  def people(n), do: "#{n} personas"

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

  # Once someone logged a contact the first-contact advice is stale: say it was
  # done and what is left to watch.
  defp action_line(_level, %{occurred_on: contacted_on}),
    do:
      "Contactado el #{EsDate.short(contacted_on)}. " <>
        "Ver si asiste la próxima semana."

  defp action_line(:disconnecting, nil), do: "Llamar esta semana."

  defp action_line(:dropped_event, nil), do: "Preguntar qué cambió; puede ser horario."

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

    "#{who}. ¿Necesita apoyo con este seguimiento?"
  end

  # --- render -------------------------------------------------------
end
