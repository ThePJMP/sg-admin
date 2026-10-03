defmodule SgAdminWeb.EventDashboardComponents do
  @moduledoc """
  Pieces of the event attendance dashboard (`SgAdminWeb.EventDashboardLive`):
  the metric label with its tooltip, the group roll-up rows, a group's member
  table and the weekly trend chart.
  """
  use SgAdminWeb, :html

  alias SgAdmin.Groups.AttendanceThresholds

  attr :text, :string, required: true
  attr :tip, :string, default: nil
  attr :tip_position, :string, default: "tooltip-top"

  # A stat-tile label with an optional hover tooltip explaining how that
  # figure is calculated. Several tiles on this dashboard compute
  # "average attendance" differently (per-member average vs. total
  # presentes÷marcados for a week), which is easy to misread as
  # inconsistent data unless the method is spelled out.
  #
  # Defaults to opening upward: daisyUI's `.card` sets `position: relative`
  # with no z-index, so a sideways tooltip bubble that spills into a
  # sibling card gets painted underneath that card's opaque background
  # instead of over it — a stacking issue no z-index on the tooltip itself
  # can fix, since the sibling card never establishes its own stacking
  # context to be out-ranked. Opening into the clear space above/below the
  # grid sidesteps the problem instead of fighting it.
  def metric_label(assigns) do
    ~H"""
    <p class="text-xs uppercase opacity-70 flex items-center gap-1">
      {@text}
      <span :if={@tip} class={["tooltip", @tip_position, "normal-case font-normal"]} data-tip={@tip}>
        <svg
          xmlns="http://www.w3.org/2000/svg"
          viewBox="0 0 24 24"
          fill="currentColor"
          class="w-3 h-3 opacity-50 cursor-help shrink-0"
        >
          <path
            fill-rule="evenodd"
            d="M2.25 12c0-5.385 4.365-9.75 9.75-9.75s9.75 4.365 9.75 9.75-4.365 9.75-9.75 9.75S2.25 17.385 2.25 12Zm8.706-1.442c1.146-.573 2.437.463 2.126 1.706l-.709 2.836.042-.02a.75.75 0 0 1 .67 1.34l-.04.022c-1.147.573-2.438-.463-2.127-1.706l.71-2.836-.042.02a.75.75 0 1 1-.671-1.34l.041-.022ZM12 9a.75.75 0 1 0 0-1.5.75.75 0 0 0 0 1.5Z"
            clip-rule="evenodd"
          />
        </svg>
      </span>
    </p>
    """
  end

  attr :nodes, :list, required: true
  attr :depth, :integer, required: true
  attr :show_visitors?, :boolean, default: false

  def group_rollup_rows(assigns) do
    ~H"""
    <%= for node <- @nodes do %>
      <tr>
        <td class="font-medium" style={"padding-left: #{1 + @depth * 1.5}rem"}>{node.group.name}</td>
        <td>{node.leader_name || "—"}</td>
        <td>
          <% {label, class} = health_label(node.average_percent) %>
          <span class={"badge badge-sm #{class}"}>{label}</span>
        </td>
        <td>{node.present} / {length(node.rows)}</td>
        <td>{node.absent}</td>
        <td>{node.justified}</td>
        <td>{node.unmarked}</td>
        <td :if={@show_visitors?}>{node.visitor_count}</td>
      </tr>
      <.group_rollup_rows nodes={node.children} depth={@depth + 1} show_visitors?={@show_visitors?} />
    <% end %>
    """
  end

  attr :node, :map, required: true
  attr :weeks, :list, required: true

  def group_section(assigns) do
    ~H"""
    <div :if={@node.rows != []} class="card bg-base-100 shadow-sm border border-base-300 mb-6">
      <div class="card-body pb-2">
        <h2 class="card-title text-base">
          {@node.group.name}
          <span :if={@node.leader_name} class="text-sm font-normal opacity-70">· {@node.leader_name}</span>
        </h2>
      </div>
      <.member_table rows={@node.rows} weeks={@weeks} />
    </div>

    <div :for={child <- @node.children} class="ml-6">
      <.group_section node={child} weeks={@weeks} />
    </div>
    """
  end

  attr :rows, :list, required: true
  attr :weeks, :list, required: true

  def member_table(assigns) do
    ~H"""
    <div class="overflow-x-auto">
      <table class="table">
        <thead>
          <tr>
            <th>Miembro</th>
            <th>Presente</th>
            <th>Última reunión</th>
            <th>Tendencia ({length(@weeks)} sem.)</th>
            <th>Racha global</th>
            <th>Estado</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={row <- @rows}>
            <td class="font-medium">
              <span>{row.membership.profile.name}</span>
              <span :if={row.membership.role == :leader} class="badge badge-sm ml-1">líder</span>
            </td>
            <td>
              <span :if={row.meeting_count > 0}>{row.present_count} / {row.meeting_count}</span>
              <span :if={row.meeting_count == 0} class="opacity-70">Sin registrar</span>
            </td>
            <td>
              <span class={"badge badge-sm #{status_badge_class(row.last_status)}"}>
                {status_label(row.last_status)}
              </span>
            </td>
            <td>
              <div :if={trend_points(row.statuses)} class="flex items-center gap-2">
                <svg viewBox="0 0 60 20" width="60" height="20" class="opacity-80">
                  <polyline
                    points={trend_points(row.statuses)}
                    fill="none"
                    stroke="currentColor"
                    stroke-width="2"
                    class={
                      if(is_number(trend_delta(row.statuses)) && trend_delta(row.statuses) < 0,
                        do: "text-error",
                        else: "text-success"
                      )
                    }
                  />
                </svg>
                <span
                  :if={trend_delta(row.statuses)}
                  class={"text-xs #{if trend_delta(row.statuses) < 0, do: "text-error", else: "text-success"}"}
                >
                  {if trend_delta(row.statuses) > 0, do: "+"}{trunc(trend_delta(row.statuses))} pts
                </span>
              </div>
              <span :if={!trend_points(row.statuses)} class="opacity-70 text-xs">Sin datos</span>
            </td>
            <td>
              <span
                :if={row.cross_event_streak >= 3}
                class="badge badge-sm badge-error"
                title="Semanas consecutivas con ausencias en todos sus eventos"
              >
                {row.cross_event_streak} sem.
              </span>
              <span
                :if={row.cross_event_streak == 2}
                class="badge badge-sm badge-warning"
                title="Semanas consecutivas con ausencias en todos sus eventos"
              >
                {row.cross_event_streak} sem.
              </span>
              <span :if={row.cross_event_streak < 2} class="opacity-70 text-xs">—</span>
            </td>
            <td>
              <% {label, class} = health_label(row.percent) %>
              <span class={"badge badge-sm #{class}"}>{label}</span>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  # Reference lines/labels for the trend chart's Y axis. Drawing these
  # explicitly (rather than leaving the axis implicit) is what lets a
  # viewer judge how big a gap between two dots actually is — without
  # them the chart's non-zero-feeling vertical layout (see `dot_bottom/1`)
  # can make a 75%→95% swing look far more dramatic than 20 points.
  @axis_marks [
    {"100%", 100.0},
    {"80%", AttendanceThresholds.good_threshold()},
    {"65%", AttendanceThresholds.regular_threshold()},
    {"0%", 0.0}
  ]

  attr :report, :map, required: true

  def weekly_trend_chart(assigns) do
    weekly_percents = weekly_group_percents(assigns.report)

    assigns =
      assigns
      |> assign(:weekly_percents, weekly_percents)
      |> assign(:trend_path, weekly_trend_path(weekly_percents))
      |> assign(:axis_marks, @axis_marks)

    ~H"""
    <div
      :if={length(@report.weeks) >= 2}
      class="card bg-base-100 shadow-sm border border-base-300 mb-6"
    >
      <div class="card-body p-4">
        <.metric_label
          text="Tendencia semanal del grupo"
          tip="Cada punto es presentes÷marcados de esa semana entre todos los miembros (distinto del promedio por miembro de la tarjeta 'Asistencia promedio')."
          tip_position="tooltip-bottom"
        />
        <p :if={length(@report.weeks) < 3} class="text-xs text-warning mb-2">
          Solo {length(@report.weeks)} semanas con datos — insuficiente para leer una tendencia (mínimo 3).
        </p>
        <div class="flex gap-2 mt-3 pt-6 pb-2">
          <div class="relative h-24 w-8 shrink-0 text-right">
            <span
              :for={{label, pct} <- @axis_marks}
              class="absolute right-0 -translate-y-1/2 text-[9px] tabular-nums opacity-70"
              style={"bottom: #{dot_bottom(pct)}%"}
            >
              {label}
            </span>
          </div>
          <div class="relative flex-1 flex gap-1 h-24">
            <div class="absolute inset-0 pointer-events-none">
              <div
                :for={{_label, pct} <- @axis_marks}
                class="absolute inset-x-0 border-t border-dashed border-base-content/10"
                style={"bottom: #{dot_bottom(pct)}%"}
              />
            </div>
            <svg
              class="absolute inset-0 w-full h-full pointer-events-none"
              viewBox="0 0 100 100"
              preserveAspectRatio="none"
            >
              <path
                :if={@trend_path != ""}
                d={@trend_path}
                fill="none"
                stroke="currentColor"
                stroke-width="2"
                vector-effect="non-scaling-stroke"
                class="text-base-content/25"
              />
            </svg>
            <%= for {date, pct, present, marked} <- @weekly_percents do %>
              <div class="flex-1 relative">
                <span
                  class="absolute left-1/2 -translate-x-1/2 text-[10px] font-medium tabular-nums whitespace-nowrap opacity-70"
                  style={"bottom: calc(#{dot_bottom(pct)}% + 10px)"}
                >
                  {if pct, do: "#{present}/#{marked}", else: "s/d"}
                </span>
                <div
                  class={[
                    "absolute left-1/2 w-2.5 h-2.5 rounded-full ring-2 ring-base-100 -translate-x-1/2 translate-y-1/2",
                    dot_color(pct)
                  ]}
                  style={"bottom: #{dot_bottom(pct)}%"}
                  title={"#{Date.to_string(date)}: #{if pct, do: "#{present}/#{marked} presentes (#{pct}%)", else: "sin datos"}"}
                />
              </div>
            <% end %>
          </div>
        </div>
        <div class="flex gap-1 mt-1 pl-10">
          <span
            :for={{date, _pct, _present, _marked} <- @weekly_percents}
            class="flex-1 text-center text-[10px] opacity-70 tabular-nums"
          >
            {Calendar.strftime(date, "%d/%m")}
          </span>
        </div>
        <div class="flex items-center gap-4 mt-2 text-xs opacity-70">
          <span class="flex items-center gap-1">
            <span class="inline-block w-2.5 h-2.5 rounded-full bg-success opacity-80" /> ≥ 80%
          </span>
          <span class="flex items-center gap-1">
            <span class="inline-block w-2.5 h-2.5 rounded-full bg-warning opacity-80" /> 65–79%
          </span>
          <span class="flex items-center gap-1">
            <span class="inline-block w-2.5 h-2.5 rounded-full bg-error opacity-80" /> &lt; 65%
          </span>
          <span class="flex items-center gap-1">
            <span class="inline-block w-2.5 h-2.5 rounded-full bg-base-300" /> Sin datos
          </span>
        </div>
      </div>
    </div>
    """
  end

  # Builds an SVG path (0-100 coordinate space) connecting known weekly
  # percents in order, breaking the line rather than bridging across weeks
  # with no data.
  defp weekly_trend_path(weekly_percents) do
    n = length(weekly_percents)

    weekly_percents
    |> Enum.with_index()
    |> Enum.reduce({[], false}, fn
      {{_date, nil, _present, _marked}, _i}, {segments, _connected?} ->
        {segments, false}

      {{_date, pct, _present, _marked}, i}, {segments, connected?} ->
        x = Float.round((i + 0.5) / n * 100, 2)
        y = Float.round(100 - dot_bottom(pct), 2)
        command = if connected?, do: "L", else: "M"
        {["#{command} #{x} #{y}" | segments], true}
    end)
    |> elem(0)
    |> Enum.reverse()
    |> Enum.join(" ")
  end

  # True linear 0-100 mapping so the 100/80/65/0 axis labels sit at
  # evenly-proportional heights instead of crowding into the top third of
  # the chart (the old 8-63% compressed range put the 100/80/65 lines
  # within ~10px of each other while leaving the bottom two-thirds empty).
  # "Sin datos" sits just below the 0% line, in the padding reserved by
  # the chart row's `pb-2`, so it never collides with a real 0% value.
  defp dot_bottom(nil), do: -6.0
  defp dot_bottom(pct), do: pct

  defp dot_color(percent) do
    case AttendanceThresholds.status(percent) do
      :pending -> "bg-base-300"
      :good -> "bg-success opacity-80"
      :regular -> "bg-warning opacity-80"
      :low -> "bg-error opacity-80"
    end
  end

  defp status_label(:present), do: "Presente"

  defp status_label(:absent), do: "Ausente"

  defp status_label(:justified), do: "Justificado"

  defp status_label(:unmarked), do: "Sin registrar"

  defp status_label(nil), do: "Sin registrar"

  defp status_badge_class(:present), do: "badge-success"

  defp status_badge_class(:justified), do: "badge-warning"

  defp status_badge_class(:absent), do: "badge-error"

  defp status_badge_class(_), do: "badge-ghost"

  defp health_label(percent) do
    case AttendanceThresholds.status(percent) do
      :pending -> {"Pendiente", "badge-ghost"}
      :good -> {"#{percent}%", "badge-success"}
      :regular -> {"#{percent}%", "badge-warning"}
      :low -> {"#{percent}%", "badge-error"}
    end
  end

  defp trend_points(statuses) do
    marked = Enum.reject(statuses, &(&1 in [:unmarked, :skipped]))
    values = Enum.map(marked, &if(&1 == :present, do: 1, else: 0))
    width = 60
    height = 20

    case values do
      [] ->
        nil

      [single] ->
        y = height - single * height
        "0,#{y} #{width},#{y}"

      _ ->
        step = width / (length(values) - 1)

        values
        |> Enum.with_index()
        |> Enum.map_join(" ", fn {v, i} ->
          "#{Float.round(i * step, 1)},#{height - v * height}"
        end)
    end
  end

  defp trend_delta(statuses) do
    marked = Enum.reject(statuses, &(&1 in [:unmarked, :skipped]))
    values = Enum.map(marked, &if(&1 == :present, do: 1, else: 0))
    half = div(length(values), 2)

    case values do
      list when length(list) < 2 ->
        nil

      list ->
        {first_half, second_half} = Enum.split(list, half)
        avg = fn xs -> Enum.sum(xs) / length(xs) end
        Float.round((avg.(second_half) - avg.(first_half)) * 100, 0)
    end
  end

  # Returns [{week_date, attendance_percent | nil, present_count, marked_count}, ...]
  # for the group as a whole, one entry per week in report.weeks order (oldest to newest).
  def weekly_group_percents(report) do
    Enum.with_index(report.weeks)
    |> Enum.map(fn {week, idx} ->
      statuses_this_week =
        report.rows
        |> Enum.map(fn row -> Enum.at(row.statuses, idx) end)
        |> Enum.reject(&(&1 in [:unmarked, :skipped]))

      present = Enum.count(statuses_this_week, &(&1 == :present))
      marked = length(statuses_this_week)

      percent =
        case marked do
          0 -> nil
          _ -> Float.round(present / marked * 100, 1)
        end

      {week.date, percent, present, marked}
    end)
  end
end
