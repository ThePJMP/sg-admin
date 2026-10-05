defmodule SgAdminWeb.ConsolidationAdmin.ReasonsPanel do
  @moduledoc """
  The «Motivos de cierre» tab: closing reasons grouped by outcome.
  """
  use SgAdminWeb, :html

  attr :reasons, :list, required: true
  attr :outcomes, :list, required: true
  attr :form_key, :integer, required: true

  def panel(assigns) do
    assigns = assign(assigns, :by_outcome, Enum.group_by(assigns.reasons, & &1.outcome))

    ~H"""
    <section id="closure-reasons" class="flex flex-col gap-4">
      <p class="text-[13px] text-base-content/70">
        Opciones que se muestran al cerrar un seguimiento, agrupadas por resultado.
      </p>
      <p
        :if={@reasons == []}
        class="rounded-lg border border-base-300 bg-base-100 py-6 text-center text-sm text-base-content/70"
      >
        Sin motivos: nadie podrá cerrar seguimientos de este proceso.
      </p>
      <div :for={{key, label} <- @outcomes} :if={@by_outcome[key]} class="flex flex-col gap-1.5">
        <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
          {label}
        </h3>
        <div class="rounded-lg border border-base-300 bg-base-100">
          <div
            :for={reason <- @by_outcome[key]}
            id={"reason-#{reason.id}"}
            class="flex items-center gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
          >
            <span class="flex-1 text-sm font-semibold">{reason.name}</span>
            <button
              type="button"
              phx-click="archive_reason"
              phx-value-id={reason.id}
              data-confirm={"¿Archivar «#{reason.name}»?"}
              class="link link-hover text-sm text-base-content/70"
            >
              Archivar
            </button>
          </div>
        </div>
      </div>
      <form
        id={"new-reason-#{@form_key}"}
        phx-submit="create_reason"
        class="flex flex-wrap items-end gap-3"
      >
        <input
          type="text"
          name="name"
          autocomplete="off"
          placeholder="Nuevo motivo"
          aria-label="Nuevo motivo"
          class="h-9 min-w-48 flex-1 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
        />
        <select aria-label="Resultado" name="outcome" class="select select-sm rounded-[7px]">
          <option :for={{key, label} <- @outcomes} value={key}>{label}</option>
        </select>
        <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
      </form>
    </section>
    """
  end

  # ── Fuentes ──
end
