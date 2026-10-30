defmodule SgAdminWeb.ConsolidationAdmin.RulesPanel do
  @moduledoc """
  The «Plazos y reportes» tab: how often the route asks its owners for a
  report, when a case counts as gone stale, and each step's own deadline and
  report exemption. Everything is optional and per route
  (`SgAdmin.FollowUp.CaseReports`, `SgAdmin.FollowUp.CaseAging`).
  """
  use SgAdminWeb, :html

  import SgAdminWeb.ConsolidationAdmin.Helpers

  attr :track, :map, required: true
  attr :stages, :list, required: true, doc: "active steps, in order"

  def panel(assigns) do
    ~H"""
    <section id="rules" class="flex max-w-3xl flex-col gap-6">
      <div class="rounded-lg border border-base-300 bg-base-100 p-4">
        <h2 class="text-sm font-semibold">Reporte semanal</h2>
        <p class="mt-1 text-[13px] text-base-content/70">
          Si la ruta lo pide, quien lleva cada seguimiento debe entregar un reporte
          cada semana a partir de este día. Se avisa por correo hasta que lo entregue.
        </p>
        <form id="report-weekday-form" phx-change="set_report_weekday" class="mt-3">
          <label class="flex items-center gap-2 text-[13px] font-medium">
            Día de entrega
            <select name="weekday" class="select select-sm rounded-[7px]">
              <option value="" selected={is_nil(@track.report_weekday)}>No se pide</option>
              <option
                :for={{day, label} <- weekdays()}
                value={day}
                selected={@track.report_weekday == day}
              >
                {label}
              </option>
            </select>
          </label>
        </form>
      </div>

      <div class="rounded-lg border border-base-300 bg-base-100 p-4">
        <h2 class="text-sm font-semibold">Seguimientos envejecidos</h2>
        <p class="mt-1 text-[13px] text-base-content/70">
          Un seguimiento se marca como envejecido cuando la persona lleva este número de
          días sin contacto, o cuando pasa del plazo de su paso. Déjalo vacío para no vigilarlo.
        </p>
        <form id="aging-days-form" phx-change="set_aging_days" phx-debounce="blur" class="mt-3">
          <label class="flex items-center gap-2 text-[13px] font-medium">
            Sin contacto desde hace
            <input
              type="number"
              name="days"
              min="1"
              value={@track.aging_days}
              placeholder="—"
              class="h-8 w-20 rounded-[7px] border border-base-300 bg-base-100 px-2 text-sm"
            /> días
          </label>
        </form>
      </div>

      <div class="rounded-lg border border-base-300 bg-base-100">
        <div class="border-b border-base-200 px-4 py-3">
          <h2 class="text-sm font-semibold">Por paso</h2>
          <p class="mt-1 text-[13px] text-base-content/70">
            El plazo es cuántos días puede estar un seguimiento en el paso.
            <span :if={@track.report_weekday}>
              Quita «Pide reporte» en los pasos donde basta una actualización de progreso.
            </span>
          </p>
        </div>
        <p :if={@stages == []} class="px-4 py-6 text-center text-sm text-base-content/70">
          Todavía no hay pasos.
        </p>
        <table :if={@stages != []} class="w-full text-[13px]">
          <thead>
            <tr class="text-left text-[11px] uppercase tracking-wide text-base-content/70">
              <th class="px-4 py-2 font-semibold">Paso</th>
              <th class="w-32 px-2 py-2 font-semibold">Plazo (días)</th>
              <th :if={@track.report_weekday} class="w-32 px-2 py-2 font-semibold">Pide reporte</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={stage <- @stages} id={"rule-stage-#{stage.id}"} class="border-t border-base-200">
              <td class="px-4 py-2 font-medium">{stage.name}</td>
              <td class="px-2 py-2">
                <form id={"sla-stage-#{stage.id}"} phx-change="set_sla_days" phx-debounce="blur">
                  <input type="hidden" name="stage_id" value={stage.id} />
                  <input
                    type="number"
                    name="days"
                    min="1"
                    value={stage.sla_days}
                    placeholder="—"
                    aria-label={"Plazo en días del paso #{stage.name}"}
                    class="h-8 w-20 rounded-[7px] border border-base-300 bg-base-100 px-2 text-sm"
                  />
                </form>
              </td>
              <td :if={@track.report_weekday} class="px-2 py-2">
                <input
                  type="checkbox"
                  checked={stage.requires_report?}
                  phx-click="toggle_requires_report"
                  phx-value-id={stage.id}
                  aria-label={"Pide reporte en #{stage.name}"}
                  class="checkbox checkbox-sm"
                />
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </section>
    """
  end
end
