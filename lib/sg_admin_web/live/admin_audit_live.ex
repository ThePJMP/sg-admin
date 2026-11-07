defmodule SgAdminWeb.AdminAuditLive do
  @moduledoc """
  Registro de auditoría (`/admin/audit`) — `design_handoff_admin` §8,
  PLAN.md Etapa 9. Lectura directa del paper trail de Ash
  (`SgAdmin.Groups.AuditLog`): cuándo, quién y qué — la acción, el objeto, y
  el cambio concreto («define presencia: no → sí») debajo en monoespaciada.

  Sin filtros, sin paginación, sin edición. No se purga desde aquí.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups.AuditLog
  alias SgAdminWeb.Helpers.EsDate

  @impl true
  def mount(_params, _session, socket) do
    entries = AuditLog.recent(socket.assigns.current_user)
    {:ok, assign(socket, page_title: "Registro de auditoría", entries: entries)}
  end

  defp when_label(%DateTime{} = at) do
    at = SgAdmin.LocalDate.to_local(at)
    date = DateTime.to_date(at)
    time = Calendar.strftime(at, "%H:%M")
    today = SgAdmin.LocalDate.today()

    cond do
      date == today -> "hoy, #{time}"
      Date.diff(today, date) == 1 -> "ayer, #{time}"
      date.year == today.year -> "#{EsDate.short(date)}, #{time}"
      true -> "#{EsDate.short(date)} #{date.year}"
    end
  end

  defp change_text(%{field: field, from: nil, to: to}), do: "#{field}: #{to}"
  defp change_text(%{field: field, from: from, to: to}), do: "#{field}: #{from} → #{to}"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:audit}
      page_title="Registro de auditoría"
      subtitle="Cada cambio que hace un administrador: quién lo hizo, cuándo, y qué valor tenía antes."
    >
      <div
        :if={@entries == []}
        class="rounded-lg border border-base-300 bg-base-100 p-6 text-sm text-base-content/70"
      >
        Todavía no hay nada registrado. Cada alta, edición o archivado desde el panel aparecerá aquí.
      </div>

      <div
        :if={@entries != []}
        class="overflow-x-auto rounded-lg border border-base-300 bg-base-100"
      >
        <table class="w-full min-w-[720px] text-[13px]">
          <thead>
            <tr class="text-[11px] font-semibold text-base-content/70 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-3 [&>th]:py-2.5 [&>th:first-child]:pl-4">
              <th class="w-[150px] text-left">Cuándo</th>
              <th class="w-[180px] text-left">Quién</th>
              <th class="text-left">Qué</th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={entry <- @entries}
              class="align-top [&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-3 [&>td:first-child]:pl-4 last:[&>td]:border-0"
            >
              <td class="whitespace-nowrap tabular-nums text-base-content/70">
                {when_label(entry.at)}
              </td>
              <td class="font-semibold">{entry.who}</td>
              <td>
                <div>
                  <span class="font-bold">{entry.verb}</span>
                  <span class="text-base-content/70">
                    · {entry.object_type} · {entry.object_label}
                  </span>
                </div>
                <div
                  :for={change <- entry.changes}
                  class="mt-1 font-mono text-xs text-base-content/70"
                >
                  {change_text(change)}
                </div>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <p :if={@entries != []} class="mt-3 text-xs text-base-content/70">
        Se muestran los últimos {AuditLog.limit()} cambios. El registro completo vive en las tablas de
        versiones y no se purga desde aquí.
      </p>
    </Layouts.admin>
    """
  end
end
