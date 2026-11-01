defmodule SgAdminWeb.MetricsComponents do
  @moduledoc """
  The sections of a route's metrics screen (`SgAdminWeb.ConsolidationMetricsLive`),
  fed by `SgAdmin.FollowUp.TrackMetrics`: summary tiles, origin table, steps,
  outcomes and the aged list. Pure presentation — events (`set_by`) go to the
  parent LiveView.
  """
  use SgAdminWeb, :html

  # ── Resumen ──

  attr :kpis, :map, required: true

  def kpi_tiles(assigns) do
    assigns = assign(assigns, :tiles, tiles(assigns.kpis))

    ~H"""
    <section aria-label="Resumen" id="metrics-kpis" class="flex flex-wrap gap-3">
      <div
        :for={{id, label, value, sub} <- @tiles}
        id={"kpi-#{id}"}
        class="min-w-0 flex-[1_1_190px] rounded-lg border border-base-300 bg-base-100 px-4 py-3.5"
      >
        <div class="text-xs text-base-content/70">{label}</div>
        <div class="mt-0.5 text-[28px] font-bold leading-tight tracking-tight tabular-nums">
          {value}
        </div>
        <div class="mt-0.5 text-xs text-base-content/70">{sub}</div>
      </div>
    </section>
    """
  end

  defp tiles(kpis) do
    [
      {"cases", "Seguimientos abiertos", kpis.cases, "#{kpis.still_open} siguen abiertos hoy"},
      {"first-contact", "Primer contacto", days(kpis.first_contact_median, 1),
       first_contact_sub(kpis)},
      {"cycle", "Ciclo completo", days(kpis.cycle_median_days, 0), cycle_sub(kpis)},
      {"success", "Cierre exitoso", percent(kpis.success_rate), success_sub(kpis)},
      {"aged", "Envejecidos", kpis.aged,
       "sin contacto o fuera de plazo, de #{kpis.open_now} abiertos"}
    ]
  end

  defp first_contact_sub(%{contacted: 0}), do: "nadie contactado todavía"

  defp first_contact_sub(kpis),
    do: "mediana · #{kpis.first_contact_fast_pct} % en menos de 3 días"

  defp cycle_sub(%{closed: 0}), do: "sin cierres todavía"
  defp cycle_sub(kpis), do: "mediana de los #{kpis.closed} cerrados"

  defp success_sub(%{closed: 0}), do: "sin cierres todavía"
  defp success_sub(kpis), do: "#{kpis.success} de #{kpis.closed} cerrados"

  # ── Origen ──

  attr :rows, :list, required: true
  attr :by, :atom, required: true, values: [:event, :source]

  def origin_table(assigns) do
    ~H"""
    <section
      id="metrics-origin"
      class="rounded-lg border border-base-300 bg-base-100 px-[18px] py-4"
    >
      <div class="flex flex-wrap items-start justify-between gap-3">
        <div class="min-w-0 flex-[1_1_280px]">
          <h2 class="text-[15px] font-semibold">De dónde llegan y cuántos terminan bien</h2>
          <p class="mt-0.5 text-xs text-base-content/70">
            Cierre exitoso = motivo de cierre con resultado «Éxito», sobre los casos ya cerrados de ese origen.
          </p>
        </div>
        <div
          role="group"
          aria-label="Agrupar por"
          class="flex gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5"
        >
          <button
            :for={{key, label} <- [event: "Evento de origen", source: "Fuente"]}
            type="button"
            phx-click="set_by"
            phx-value-by={key}
            aria-pressed={to_string(@by == key)}
            class={[
              "min-h-9 rounded-[5px] px-3 text-xs",
              (@by == key && "bg-base-100 font-semibold shadow-sm") ||
                "font-medium text-base-content/70"
            ]}
          >
            {label}
          </button>
        </div>
      </div>

      <p :if={@rows == []} class="mt-4 text-sm text-base-content/70">
        Todavía no hay seguimientos abiertos en este periodo.
      </p>

      <div :if={@rows != []} class="mt-3 overflow-x-auto">
        <table class="w-full min-w-[560px] border-collapse text-[13px]">
          <thead>
            <tr class="text-left text-[11px] uppercase tracking-wide text-base-content/70">
              <th class="py-2 font-semibold">{(@by == :event && "Evento de origen") || "Fuente"}</th>
              <th class="px-3 py-2 text-right font-semibold">Casos</th>
              <th class="px-3 py-2 text-right font-semibold">Cerrados</th>
              <th class="w-[34%] px-3 py-2 font-semibold">Cierre exitoso</th>
              <th class="py-2 pl-3 text-right font-semibold">Ciclo (mediana)</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @rows} class="border-t border-base-200">
              <td class="py-2.5 font-semibold">{row.name}</td>
              <td class="px-3 py-2.5 text-right tabular-nums">{row.cases}</td>
              <td class="px-3 py-2.5 text-right tabular-nums">{row.closed}</td>
              <td class="px-3 py-2.5">
                <div class="flex items-center gap-2.5">
                  <div class="h-2 flex-1 overflow-hidden rounded bg-base-200">
                    <div class="h-full bg-neutral" style={"width: #{row.success_rate || 0}%"}></div>
                  </div>
                  <span class="w-10 text-right font-semibold tabular-nums">
                    {percent(row.success_rate)}
                  </span>
                </div>
              </td>
              <td class="py-2.5 pl-3 text-right tabular-nums">{days(row.cycle_median_days, 0)}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </section>
    """
  end

  # ── Dónde están ahora ──

  attr :stages, :list, required: true

  def stage_bars(assigns) do
    assigns =
      assign(assigns, :max, assigns.stages |> Enum.map(& &1.count) |> Enum.max(fn -> 0 end))

    ~H"""
    <section
      id="metrics-stages"
      class="min-w-0 flex-[3_1_420px] rounded-lg border border-base-300 bg-base-100 px-[18px] py-4"
    >
      <h2 class="text-[15px] font-semibold">Dónde están ahora</h2>
      <p class="mb-3.5 mt-0.5 text-xs text-base-content/70">
        Seguimientos abiertos por paso, cuánto llevan en él y cuántos pasaron su plazo o se enfriaron.
        No depende del periodo.
      </p>
      <p :if={@stages == []} class="text-sm text-base-content/70">
        Esta ruta todavía no tiene pasos.
      </p>
      <div class="flex flex-col gap-3.5">
        <div :for={s <- @stages} id={"metrics-stage-#{s.stage.id}"}>
          <div class="mb-1 flex flex-wrap items-baseline justify-between gap-x-3 gap-y-1">
            <div class="font-semibold">
              {s.stage.name}
              <span class="font-normal tabular-nums text-base-content/70">· {s.count}</span>
            </div>
            <div class="text-xs text-base-content/70">{stage_time(s)}</div>
          </div>
          <div class="h-2.5 overflow-hidden rounded-[5px] bg-base-200">
            <div class="h-full bg-neutral" style={"width: #{bar_width(s.count, @max)}%"}></div>
          </div>
          <div :if={s.aged > 0} class="mt-1.5">
            <span class="rounded-full bg-[#fff2ef] px-2 py-0.5 text-[11px] font-semibold text-[#7c1405]">
              {s.aged} {(s.aged == 1 && "envejecido") || "envejecidos"}
            </span>
          </div>
        </div>
      </div>
    </section>
    """
  end

  defp stage_time(%{count: 0}), do: "nadie en este paso"

  # Exit stages have no "time in step" worth averaging.
  defp stage_time(%{stage: %{kind: kind}}) when kind in [:done, :lost], do: "etapa de salida"

  defp stage_time(%{avg_days: avg, stage: %{sla_days: nil}}),
    do: "#{decimal(avg)} días en el paso"

  defp stage_time(%{avg_days: avg, stage: %{sla_days: sla}}),
    do: "#{decimal(avg)} días en el paso · plazo #{sla}"

  defp bar_width(_count, 0), do: 0
  defp bar_width(count, max), do: round(count / max * 100)

  # ── Cómo terminan ──

  attr :outcomes, :list, required: true

  def outcome_breakdown(assigns) do
    total = assigns.outcomes |> Enum.map(& &1.total) |> Enum.sum()

    assigns =
      assigns
      |> assign(:total, total)
      |> assign(:summary, outcome_summary(assigns.outcomes, total))

    ~H"""
    <section
      id="metrics-outcomes"
      class="min-w-0 flex-[2_1_320px] rounded-lg border border-base-300 bg-base-100 px-[18px] py-4"
    >
      <h2 class="text-[15px] font-semibold">Cómo terminan</h2>
      <p class="mb-3.5 mt-0.5 text-xs text-base-content/70">
        Casos cerrados por motivo, agrupados por su resultado.
      </p>
      <p :if={@total == 0} class="text-sm text-base-content/70">
        Todavía no hay seguimientos cerrados en este periodo.
      </p>
      <div :if={@total > 0}>
        <div
          role="img"
          aria-label={@summary}
          class="flex h-3.5 overflow-hidden rounded-[7px] bg-base-200"
        >
          <div
            :for={o <- @outcomes}
            class={outcome_color(o.outcome)}
            style={"width: #{share(o.total, @total)}%"}
          >
          </div>
        </div>
        <div class="mt-4 flex flex-col gap-3.5">
          <div :for={o <- @outcomes} :if={o.total > 0} id={"outcome-#{o.outcome}"}>
            <div class="flex items-baseline justify-between gap-3 font-semibold">
              <span class="flex items-center gap-2">
                <span class={["inline-block size-3 rounded-[3px]", outcome_color(o.outcome)]}></span>
                {outcome_label(o.outcome)}
              </span>
              <span class="tabular-nums">{o.total}</span>
            </div>
            <ul class="ml-5 mt-1.5 text-[13px] text-base-content/70">
              <li :for={reason <- o.reasons} class="flex justify-between gap-3 py-0.5">
                <span>{reason.name}</span>
                <span class="tabular-nums">{reason.count}</span>
              </li>
            </ul>
          </div>
        </div>
      </div>
    </section>
    """
  end

  # Tone, not just hue: dark ink / accent / grey differ in lightness.
  defp outcome_color(:success), do: "bg-neutral"
  defp outcome_color(:lost), do: "bg-primary"
  defp outcome_color(:other), do: "bg-[#a19d9d]"

  defp outcome_label(:success), do: "Éxito"
  defp outcome_label(:lost), do: "Perdido"
  defp outcome_label(:other), do: "Otro"

  defp outcome_summary(_outcomes, 0), do: ""

  defp outcome_summary(outcomes, total) do
    outcomes
    |> Enum.filter(&(&1.total > 0))
    |> Enum.map_join(
      ", ",
      &"#{share(&1.total, total)} % #{String.downcase(outcome_label(&1.outcome))}"
    )
  end

  defp share(_part, 0), do: 0
  defp share(part, total), do: round(part / total * 100)

  # ── Los que más urge retomar ──

  attr :aged, :list, required: true
  attr :aged_count, :integer, required: true
  attr :board_path, :string, required: true

  def aged_list(assigns) do
    ~H"""
    <section
      id="metrics-aged"
      class="rounded-lg border border-base-300 bg-base-100 px-[18px] py-4"
    >
      <div class="flex flex-wrap items-baseline justify-between gap-x-4 gap-y-2">
        <div>
          <h2 class="text-[15px] font-semibold">Los que más urge retomar</h2>
          <p class="mt-0.5 text-xs text-base-content/70">
            Seguimientos envejecidos, de más a menos tiempo sin contacto.
          </p>
        </div>
        <.link :if={@aged_count > 0} navigate={@board_path} class="text-[13px] font-semibold">
          Ver {(@aged_count == 1 && "el") || "los"} {@aged_count} en el tablero →
        </.link>
      </div>
      <p :if={@aged == []} class="mt-3 text-sm text-base-content/70">
        Ningún seguimiento envejecido. Si la ruta no define días sin contacto ni plazos por paso,
        esta lista siempre estará vacía.
      </p>
      <ul :if={@aged != []} class="mt-2.5">
        <li
          :for={item <- @aged}
          id={"aged-#{item.follow_up.id}"}
          class="flex flex-wrap items-center gap-x-4 gap-y-1 border-t border-base-200 py-2.5"
        >
          <.link
            navigate={~p"/consolidation/cases/#{item.follow_up.id}"}
            class="min-w-0 flex-[1_1_180px] truncate font-semibold hover:text-primary"
          >
            {item.follow_up.profile.name}
          </.link>
          <span class="flex-[1_1_140px] text-[13px] text-base-content/70">
            {(item.follow_up.stage && item.follow_up.stage.name) || "Sin paso"}
          </span>
          <span class="flex flex-none flex-wrap gap-1">
            <span
              :if={item.aging?}
              class="rounded-full bg-[#fff2ef] px-2 py-0.5 text-[11px] font-semibold text-[#7c1405]"
            >
              Sin contacto hace {item.idle_days} días
            </span>
            <span
              :if={item.over_sla?}
              class="rounded-full bg-[#fff2ef] px-2 py-0.5 text-[11px] font-semibold text-[#7c1405]"
            >
              Pasó el plazo del paso
            </span>
          </span>
          <span class="flex-[1_1_130px] text-right text-[13px] text-base-content/70">
            {(item.follow_up.owner && item.follow_up.owner.name) || "Sin responsable"}
          </span>
        </li>
      </ul>
    </section>
    """
  end

  # ── Formato ──

  defp days(nil, _decimals), do: "—"
  defp days(value, 0), do: "#{value} días"
  defp days(value, 1), do: "#{decimal(value)} días"

  defp percent(nil), do: "—"
  defp percent(value), do: "#{value} %"

  defp decimal(nil), do: "—"

  defp decimal(value),
    do: value |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")
end
