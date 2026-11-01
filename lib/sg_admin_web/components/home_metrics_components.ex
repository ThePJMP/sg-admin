defmodule SgAdminWeb.HomeMetricsComponents do
  @moduledoc """
  The «Métricas» block of `SgAdminWeb.HomeLive` for a network leader: KPIs,
  compliance by group, ranking, people in alert and absence reasons. Every
  piece reads the `NetworkAttendancePanel` map (`panel`) and the current
  `view` (`:today` | `:metrics`, which decides what shows on mobile).
  """
  use SgAdminWeb, :html

  alias SgAdmin.Groups.AttendanceThresholds
  alias SgAdminWeb.ContactLinks
  alias SgAdminWeb.Helpers.EsDate

  @doc "KPI row: compliance, delta vs. the previous period, groups reported, people in alert."
  attr :panel, :map, required: true
  attr :view, :atom, required: true

  def kpis(assigns) do
    ~H"""
    <% {disc, dropped, _no_data} = alert_breakdown(@panel.alerts) %>
    <% {reported, total_groups} = @panel.kpis.groups_reported %>
    <div
      class={[
        "grid gap-3",
        @view != :metrics && "max-lg:hidden"
      ]}
      style="grid-template-columns:repeat(auto-fit,minmax(150px,1fr))"
    >
      <div class="rounded-lg border border-base-300 bg-base-100 px-3.5 pb-3.5 pt-3.5">
        <div class="min-h-[26px] text-[11px] leading-tight text-base-content/70">
          Asistencia a {event_title(@panel.selected_event)} · {period_label(@panel.period)}
        </div>
        <div class="text-[27px] font-bold leading-none -tracking-[0.02em]">
          {format_percent(@panel.kpis.event_attendance)}
        </div>
        <div class="mt-1 text-[11px] text-base-content/70">
          {delta_line(@panel.kpis.event_attendance_delta, @panel.period)}
        </div>
      </div>

      <div class="rounded-lg border border-base-300 bg-base-100 px-3.5 pb-3.5 pt-3.5">
        <div class="min-h-[26px] text-[11px] leading-tight text-base-content/70">
          Grupos que reportaron
        </div>
        <div class="text-[27px] font-bold leading-none -tracking-[0.02em] text-[#ae1800]">
          {reported}<span class="text-base-content/70">/{total_groups}</span>
        </div>
        <div class="mt-1 text-[11px] text-base-content/70">
          {week_label(@panel.compliance_week)}
        </div>
      </div>

      <div class="rounded-lg border border-base-300 bg-base-100 px-3.5 pb-3.5 pt-3.5">
        <div class="min-h-[26px] text-[11px] leading-tight text-base-content/70">
          Personas en alerta
        </div>
        <div class="text-[27px] font-bold leading-none -tracking-[0.02em] text-[#ae1800]">
          {@panel.kpis.people_in_alert}
        </div>
        <div class="mt-1 text-[11px] text-base-content/70">
          {disc} se {(disc == 1 && "desconecta") || "desconectan"} · {dropped} {(dropped == 1 &&
                                                                                   "dejó") ||
            "dejaron"} un evento
        </div>
      </div>
    </div>
    """
  end

  @doc "Compliance by group for the selected week (table on desktop, tappable rows on mobile)."
  attr :panel, :map, required: true
  attr :view, :atom, required: true

  def compliance(assigns) do
    ~H"""
    <%!-- compliance --%>
    <div class={[
      "rounded-lg border border-base-300 bg-base-100",
      @view != :today && "max-lg:hidden"
    ]}>
      <div class="flex flex-wrap items-center justify-between gap-3 border-b border-base-200 px-4 py-3">
        <div>
          <div class="text-sm font-semibold">
            Cumplimiento de registro · {event_title(@panel.selected_event)}
          </div>
          <div class="mt-px text-xs text-base-content/70">
            {elem(@panel.kpis.groups_reported, 0)} de {elem(@panel.kpis.groups_reported, 1)} grupos que reportan este evento ya marcaron · semanal, no depende del periodo
          </div>
        </div>
        <div class="flex items-center overflow-hidden rounded-[7px] border border-base-300">
          <button
            type="button"
            phx-click="shift-week"
            phx-value-by="-1"
            class="h-[30px] w-[30px] border-r border-base-200 text-[13px] text-base-content/70 hover:bg-base-200"
          >
            ‹
          </button>
          <div class="whitespace-nowrap px-3 text-xs font-semibold">
            {EsDate.short(week_display_date(@panel.compliance_week, @panel.selected_event))}
          </div>
          <button
            type="button"
            phx-click="shift-week"
            phx-value-by="1"
            class="h-[30px] w-[30px] border-l border-base-200 text-[13px] text-base-content/70 hover:bg-base-200 disabled:opacity-30"
            disabled={
              Date.compare(
                @panel.compliance_week,
                Date.beginning_of_week(SgAdmin.LocalDate.today())
              ) !=
                :lt
            }
          >
            ›
          </button>
        </div>
      </div>

      <% stale =
        stale_week_note(
          @panel.compliance_meeting_date,
          @panel.compliance_week,
          @panel.selected_event
        ) %>
      <div
        :if={stale}
        class="border-b border-base-200 bg-[#fff2ef] px-4 py-2 text-xs text-[#7c1405]"
      >
        {stale}
      </div>

      <%!-- Mobile: tappable group rows (design_handoff Fase 1 "Hoy" for a network leader). --%>
      <div class="flex flex-col lg:hidden">
        <.link
          :for={row <- @panel.compliance}
          navigate={~p"/groups/#{row.group.id}/attendance?event_id=#{@panel.selected_event.id}"}
          class="flex items-center gap-3 border-b border-base-200 px-4 py-3 last:border-0"
        >
          <div class="min-w-0 flex-1">
            <div class="truncate text-[15px] font-semibold">{row.group.name}</div>
            <div class="truncate text-xs text-base-content/70">
              {row.leader_name || "—"}{row.type_name && " · #{row.type_name}"}
            </div>
          </div>
          <div class="flex-none text-right">
            <span class={[
              "rounded-full px-2 py-0.5 text-[11px] font-semibold",
              (row.reported? && "bg-[#eae7e7] text-base-content/70") ||
                (row.unmarked > 0 && row.present + row.absent + row.justified > 0 &&
                   "bg-[#fff2ef] text-[#7c1405]") || "bg-primary text-primary-content"
            ]}>
              {(row.reported? && "#{row.present + row.absent + row.justified} marcados") ||
                (row.present + row.absent + row.justified > 0 && "Incompleto") || "Sin marcar"}
            </span>
            <div class="mt-0.5 text-xs tabular-nums text-base-content/70">
              {format_percent(row.average_percent)} promedio
            </div>
          </div>
        </.link>
        <p
          :if={@panel.compliance == []}
          class="px-4 py-6 text-center text-sm text-base-content/70"
        >
          Ningún grupo reporta este evento.
        </p>
      </div>

      <div class="hidden overflow-x-auto lg:block">
        <table class="w-full min-w-[600px] text-[13px]">
          <thead>
            <tr class="text-[11px] font-semibold text-base-content/70 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-2.5 [&>th]:py-2.5 [&>th:first-child]:pl-4">
              <th class="text-left">Grupo</th>
              <th class="text-left">Líder</th>
              <th class="text-left">Tipo</th>
              <th class="text-left">Promedio</th>
              <th class="text-right">Pres.</th>
              <th class="text-right">Aus.</th>
              <th class="text-right">Just.</th>
              <th class="text-right">Sin marcar</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={row <- @panel.compliance}
              class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-2.5 [&>td]:py-2.5 [&>td:first-child]:pl-4"
            >
              <td class="font-semibold">{row.group.name}</td>
              <td class="text-base-content/70">{row.leader_name || "—"}</td>
              <td class="text-base-content/70">{row.type_name || "—"}</td>
              <td>
                <% {label, chip} = health_chip(row.average_percent) %>
                <span class={["rounded-full px-2 py-0.5 text-xs font-semibold", chip]}>
                  {label}
                </span>
              </td>
              <td class="text-right tabular-nums">{row.present}</td>
              <td class="text-right tabular-nums">{row.absent}</td>
              <td class="text-right tabular-nums">{row.justified}</td>
              <td class={[
                "text-right tabular-nums",
                (row.unmarked > 0 && "font-semibold text-[#ae1800]") || "text-base-content/70"
              ]}>
                {(row.unmarked == 0 && "—") || row.unmarked}
              </td>
              <td class="whitespace-nowrap py-2 pr-3 text-right">
                <.link
                  navigate={
                    ~p"/groups/#{row.group.id}/attendance?event_id=#{@panel.selected_event.id}"
                  }
                  class={[
                    "rounded-[7px] border px-2.5 py-1 text-xs font-semibold",
                    row.reported? && "border-base-300 bg-base-100 text-base-content/70",
                    !row.reported? && "border-primary bg-[#fff2ef] text-[#7c1405]"
                  ]}
                >
                  {if row.reported?, do: "Ver", else: "Marcar"}
                </.link>
              </td>
            </tr>
            <tr :if={@panel.compliance == []}>
              <td colspan="9" class="px-4 py-6 text-center text-sm text-base-content/70">
                Ningún grupo reporta este evento.
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  @doc "Groups ranked by attendance over the selected period."
  attr :panel, :map, required: true
  attr :view, :atom, required: true

  def ranking(assigns) do
    ~H"""
    <%!-- ranking --%>
    <div
      :if={@panel.ranking != []}
      class={[
        "rounded-lg border border-base-300 bg-base-100 px-4 pb-4.5 pt-3.5",
        @view != :metrics && "max-lg:hidden"
      ]}
    >
      <div class="mb-3.5 text-sm font-semibold">
        Asistencia a {event_title(@panel.selected_event)} · {period_label(@panel.period)}
      </div>
      <div class="flex flex-col gap-2.5">
        <div :for={row <- @panel.ranking} class="flex items-center gap-3.5">
          <div class="min-w-[88px] flex-[0_1_170px] truncate text-[13px] text-base-content/80">
            {row.name}
          </div>
          <div class="h-2 min-w-[150px] flex-1 overflow-hidden rounded-full bg-[#eae7e7]">
            <div
              class={["h-full rounded-full", bar_class(row.percent)]}
              style={"width:#{row.percent || 0}%"}
            >
            </div>
          </div>
          <div class="w-10 flex-none text-right text-[13px] font-semibold tabular-nums">
            {format_percent(row.percent)}
          </div>
        </div>
      </div>
    </div>
    """
  end

  @doc "People in alert (disconnecting or dropped from the event), each with a one-tap WhatsApp / call that logs the contact."
  attr :panel, :map, required: true
  attr :contacted, :map, default: %{}, doc: "profile_id => activity_id logged this session"
  attr :leader_name, :string, default: nil

  def alerts_card(%{panel: %{alerts: %{alerts: []}}} = assigns) do
    ~H"""
    <.link
      navigate={~p"/alerts"}
      class="flex items-center gap-2 rounded-lg bg-success/15 px-4 py-3 text-sm font-semibold text-success"
    >
      <span aria-hidden="true">✓</span> Nadie necesita contacto
    </.link>
    """
  end

  def alerts_card(assigns) do
    ~H"""
    <%!-- people in alert --%>
    <div class="rounded-lg border border-base-300 bg-base-100 px-4 pb-4 pt-3.5">
      <div class="flex flex-wrap items-baseline justify-between gap-2.5">
        <div class="text-sm font-semibold">Personas que necesitan un contacto</div>
        <.link navigate={~p"/alerts"} class="text-xs font-semibold text-primary">
          Ver todas →
        </.link>
      </div>
      <div class="mb-3 mt-0.5 text-xs leading-snug text-base-content/70">
        {alert_summary_line(@panel.alerts)}
      </div>
      <div class="flex flex-col gap-1.5">
        <div
          :for={alert <- Enum.take(@panel.alerts.alerts, 3)}
          id={"home-alert-#{alert.profile.id}"}
          class="flex flex-col gap-2 rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-2"
        >
          <.link
            navigate={~p"/profiles/#{alert.profile.id}"}
            class="flex items-center justify-between gap-2.5 text-left"
          >
            <span class="min-w-0">
              <span class="block text-[15px] font-semibold">{alert.profile.name}</span>
              <span class="block truncate text-xs text-base-content/70">
                {alert_context_line(alert)}
              </span>
            </span>
            <span class={[
              "flex-none rounded-full px-2 py-0.5 text-[10px] font-semibold",
              alert_tone(alert.level)
            ]}>
              {alert_weeks_label(alert)}
            </span>
          </.link>
          <div :if={@contacted[alert.profile.id]} class="flex items-center gap-2 text-sm">
            <span class="font-semibold text-base-content/70">✓ Contactado</span>
            <button
              type="button"
              phx-click="undo-contact"
              phx-value-profile={alert.profile.id}
              class="link text-xs text-base-content/70"
            >
              Deshacer
            </button>
          </div>
          <div
            :if={!@contacted[alert.profile.id] && is_binary(alert.profile.phone)}
            class="flex gap-2"
          >
            <a
              id={"home-wa-#{alert.profile.id}"}
              phx-hook=".LogContact"
              data-profile={alert.profile.id}
              data-kind="message"
              data-body={"WhatsApp · #{ContactLinks.template(:follow_up)}"}
              href={
                ContactLinks.whatsapp(alert.profile.phone, :follow_up, %{
                  name: alert.profile.first_name || alert.profile.name,
                  leader: @leader_name,
                  group: alert.membership.group.name
                })
              }
              target="_blank"
              rel="noopener noreferrer"
              class="btn btn-sm btn-primary h-11 flex-1 rounded-[7px] text-sm"
            >
              WhatsApp
            </a>
            <a
              id={"home-call-#{alert.profile.id}"}
              phx-hook=".LogContact"
              data-profile={alert.profile.id}
              data-kind="call"
              data-body="Llamada"
              href={"tel:#{alert.profile.phone}"}
              class="btn btn-sm h-11 flex-1 rounded-[7px] text-sm"
            >
              Llamar
            </a>
          </div>
        </div>
        <p
          :if={@panel.alerts.alerts == []}
          class="py-3 text-center text-xs text-base-content/70"
        >
          Todo al día: nadie necesita contacto por ahora.
        </p>
      </div>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".LogContact">
        export default {
          mounted() {
            this.el.addEventListener("click", () => {
              this.pushEvent("log-contact", {
                profile: this.el.dataset.profile,
                kind: this.el.dataset.kind,
                body: this.el.dataset.body
              })
            })
          }
        }
      </script>
    </div>
    """
  end

  @doc "Why people were absent over the period, by reason."
  attr :panel, :map, required: true
  attr :view, :atom, required: true

  def absence_reasons_card(assigns) do
    ~H"""
    <%!-- absence reasons --%>
    <div class={[
      "rounded-lg border border-base-300 bg-base-100 px-4 pb-4 pt-3.5",
      @view != :metrics && "max-lg:hidden"
    ]}>
      <div class="mb-3 text-sm font-semibold">
        Razones de ausencia · {period_label(@panel.period)}
      </div>
      <% reasons = Enum.sort_by(@panel.absence_reasons, fn {_, c} -> -c end) %>
      <% with_reason = reasons |> Enum.map(&elem(&1, 1)) |> Enum.sum() %>
      <% max_count = reasons |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 1 end) %>
      <% total_absences = with_reason + @panel.absences_without_reason %>
      <div class="flex flex-col gap-2">
        <div :for={{reason, count} <- reasons} class="flex items-center gap-2.5 text-[13px]">
          <div class="w-[118px] flex-none text-base-content/80">{reason}</div>
          <div class="h-2 flex-1 overflow-hidden rounded-full bg-[#eae7e7]">
            <div
              class="h-full rounded-full bg-secondary"
              style={"width:#{round(count / max_count * 100)}%"}
            >
            </div>
          </div>
          <div class="w-5 flex-none text-right font-semibold tabular-nums">{count}</div>
        </div>
        <p :if={reasons == []} class="text-xs text-base-content/70">
          Ninguna ausencia con motivo registrado en el periodo.
        </p>
      </div>
      <div
        :if={total_absences > 0}
        class="mt-3 border-t border-base-200 pt-2.5 text-xs leading-normal text-base-content/70"
      >
        {with_reason} de {total_absences} ausencias tienen motivo. Las que no, son las que hay que llamar.
      </div>
    </div>
    """
  end

  defp alert_breakdown(%{alerts: alerts, no_data: no_data}) do
    {
      Enum.count(alerts, &(&1.level == :disconnecting)),
      Enum.count(alerts, &(&1.level == :dropped_event)),
      length(no_data)
    }
  end

  defp delta_line(nil, _period), do: "sin datos previos"

  defp delta_line(delta, period) do
    cond do
      delta > 0 -> "+#{round(delta)} pts vs. #{period_label(period)} previas"
      delta < 0 -> "−#{abs(round(delta))} pts vs. #{period_label(period)} previas"
      true -> "igual que las #{period_label(period)} previas"
    end
  end

  defp event_title(nil), do: "el evento"

  defp event_title(%{title: title}) when is_binary(title) and title != "", do: title

  defp event_title(%{group: %{name: name}}) when is_binary(name), do: name

  defp event_title(%{organization: %{name: name}}) when is_binary(name), do: name

  defp event_title(_), do: "el evento"

  defp format_percent(nil), do: "—"

  defp format_percent(percent), do: "#{percent}%"

  @period_labels %{"6w" => "6 semanas", "3m" => "3 meses", "12m" => "12 meses"}

  @doc "Spanish label of a period key (`\"6w\"`, `\"3m\"`, `\"12m\"`)."
  def period_label(key), do: Map.fetch!(@period_labels, key)

  @doc "`Week of ...` label for a Monday date."
  def week_label(date), do: EsDate.week_of(date)

  # {text, classes} — the design uses a chip, not a hue: neutral ink for
  # "bien", accent tint for "regular", solid accent for "bajo".
  defp health_chip(nil), do: {"Sin datos", "bg-base-300 text-base-content/70"}

  defp health_chip(percent) do
    case AttendanceThresholds.status(percent) do
      :pending -> {"Sin datos", "bg-base-300 text-base-content/70"}
      :good -> {"#{percent}% · Bien", "bg-[#eae7e7] text-base-content/80"}
      :regular -> {"#{percent}% · Regular", "bg-[#fff2ef] text-[#7c1405]"}
      :low -> {"#{percent}% · Bajo", "bg-primary text-primary-content"}
    end
  end

  # The compliance table shows whatever meeting `week_report` resolved to;
  # when that isn't the selected week (no meeting that week), say so.
  defp stale_week_note(nil, _selected, _event), do: "Este evento no tiene reuniones registradas."

  defp stale_week_note(meeting_date, selected, event) do
    if Date.beginning_of_week(meeting_date) == Date.beginning_of_week(selected) do
      nil
    else
      "No hubo reunión esa semana — se muestra la del #{EsDate.short(week_display_date(meeting_date, event))}."
    end
  end

  # `Meeting.week_date` is always the Monday that starts its ISO week, even
  # for an event that actually meets on another weekday (e.g. a Sunday
  # "Celebración") — shift it to the event's real weekday before showing it,
  # so the panel says "20 sep" instead of the Monday "14 sep".
  defp week_display_date(week_date, %{weekday: weekday}) when is_integer(weekday) do
    Date.add(week_date, weekday - 1)
  end

  defp week_display_date(week_date, _event), do: week_date

  defp bar_class(nil), do: "bg-base-300"

  defp bar_class(percent) do
    if AttendanceThresholds.low_attendance?(percent), do: "bg-primary", else: "bg-secondary"
  end

  defp alert_context_line(%{level: :disconnecting}), do: "Sin aparecer en ninguno de sus eventos"

  defp alert_context_line(%{level: :dropped_event, events: events}) do
    "Dejó " <> (events |> Enum.map(&event_title(&1.event)) |> Enum.join(" y "))
  end

  defp alert_context_line(_), do: "—"

  # --- render ----------------------------------------------------------

  defp alert_summary_line(%{alerts: [], no_data: []}),
    do: "Nadie en alerta y todos los registros al día."

  defp alert_summary_line(%{} = data) do
    {disc, dropped, no_data_count} = alert_breakdown(data)

    "#{disc} se #{(disc == 1 && "está") || "están"} desconectando de todos sus eventos, " <>
      "#{dropped} solo #{(dropped == 1 && "dejó") || "dejaron"} uno. #{no_data_count} sin datos."
  end

  defp alert_tone(:disconnecting), do: "bg-primary text-primary-content"

  defp alert_tone(:dropped_event), do: "bg-[#fff2ef] text-[#7c1405]"

  defp alert_tone(_), do: "bg-base-300 text-base-content/70"

  defp alert_weeks_label(%{events: []}), do: "—"

  defp alert_weeks_label(%{events: events}) do
    weeks = events |> Enum.map(& &1.weeks) |> Enum.max()
    "#{weeks} sem"
  end
end
