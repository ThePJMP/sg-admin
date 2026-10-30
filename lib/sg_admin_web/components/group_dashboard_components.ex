defmodule SgAdminWeb.GroupDashboardComponents do
  @moduledoc """
  Pieces of the group panel (`SgAdminWeb.GroupDashboardLive`): the member ×
  week attendance matrix (`design_handoff_asistencia` README §5).
  """
  use SgAdminWeb, :html

  alias SgAdminWeb.Helpers.EsDate

  @doc """
  One row per member, one 18px cell per week of the event, oldest first.
  `rows` are `EventAttendanceReport` rows (their `statuses` line up with
  `weeks`); a member with fewer meetings than weeks gets blank leading
  cells. A legend follows.
  """
  attr :id, :string, required: true
  attr :weeks, :list, required: true, doc: "`%{date: Date}` per meeting"
  attr :rows, :list, required: true

  def attendance_matrix(assigns) do
    assigns = assign(assigns, :rows, Enum.sort_by(assigns.rows, & &1.membership.profile.name))

    ~H"""
    <div id={@id} class="overflow-x-auto">
      <div :if={@rows == []} class="text-xs opacity-70">Este grupo todavía no tiene miembros.</div>
      <table :if={@rows != []} class="border-separate border-spacing-y-1 text-[13px]">
        <thead>
          <tr>
            <th class="pr-3 text-left text-[11px] font-medium opacity-70"></th>
            <th
              :for={week <- @weeks}
              class="w-[18px] px-0.5 text-center text-[10px] font-medium opacity-70"
            >
              {Calendar.strftime(week.date, "%d/%m")}
            </th>
          </tr>
        </thead>
        <tbody>
          <tr :for={row <- @rows} id={"#{@id}-row-#{row.membership.profile_id}"}>
            <td class="max-w-52 truncate pr-3">
              <.link navigate={~p"/profiles/#{row.membership.profile_id}"} class="link link-hover">
                {row.membership.profile.name}
              </.link>
            </td>
            <td
              :for={{week, status, reason} <- cells(row, @weeks)}
              class="px-0.5"
            >
              <span
                class={["block size-[18px] rounded-[3px]", cell_class(status)]}
                title={cell_title(week, status, reason)}
                data-status={status}
              ></span>
            </td>
          </tr>
        </tbody>
      </table>
      <ul class="mt-3 flex flex-wrap gap-x-4 gap-y-1 text-[11px] opacity-80">
        <li :for={status <- [:present, :justified, :absent]} class="flex items-center gap-1.5">
          <span class={["size-3 rounded-[3px]", cell_class(status)]}></span>{status_label(status)}
        </li>
      </ul>
    </div>
    """
  end

  # `{week, status, reason}` for every week, padding the front when a member
  # joined after the first meeting shown.
  defp cells(row, weeks) do
    pad = max(length(weeks) - length(row.statuses), 0)
    statuses = List.duplicate(nil, pad) ++ row.statuses
    reasons = List.duplicate(nil, pad) ++ row.absence_reasons

    [weeks, statuses, reasons]
    |> Enum.zip()
    |> Enum.map(&Tuple.to_list/1)
    |> Enum.map(&List.to_tuple/1)
  end

  defp cell_class(:present), do: "bg-[#605d5d]"
  defp cell_class(:justified), do: "bg-[#ffe0d9]"
  defp cell_class(:absent), do: "bg-[#ec3013]"
  defp cell_class(_unmarked_or_skipped), do: "bg-[#eae7e7]"

  defp status_label(:present), do: "Presente"
  defp status_label(:justified), do: "Justificada"
  defp status_label(:absent), do: "Ausente"
  defp status_label(:skipped), do: "No hubo reunión"
  defp status_label(_), do: "Sin marcar"

  defp cell_title(week, status, reason) do
    base = "#{EsDate.short(week.date)} · #{status_label(status)}"
    if reason, do: "#{base} (#{reason})", else: base
  end
end
