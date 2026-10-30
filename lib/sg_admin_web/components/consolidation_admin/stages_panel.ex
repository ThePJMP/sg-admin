defmodule SgAdminWeb.ConsolidationAdmin.StagesPanel do
  @moduledoc """
  The «Pasos» tab: the process's steps in order, with reorder, rename and archive.
  """
  use SgAdminWeb, :html

  import SgAdminWeb.ConsolidationAdmin.Helpers

  attr :stages, :list, required: true
  attr :reports?, :boolean, default: false, doc: "the route asks for a weekly report"
  attr :show_archived?, :boolean, required: true
  attr :form_key, :integer, required: true

  def panel(assigns) do
    ~H"""
    <section id="stages">
      <div class="mb-3 flex flex-wrap items-center justify-between gap-3">
        <p class="text-[13px] text-base-content/70">
          Orden en que avanza cada seguimiento por el tablero. Usa las flechas para reordenar.
        </p>
        <label class="flex items-center gap-2 whitespace-nowrap text-[13px]">
          <input
            type="checkbox"
            checked={@show_archived?}
            phx-click="toggle_archived"
            class="checkbox checkbox-sm"
          /> Mostrar archivadas
        </label>
      </div>

      <div class="rounded-lg border border-base-300 bg-base-100">
        <div
          :for={{stage, i} <- Enum.with_index(@stages)}
          id={"stage-#{stage.id}"}
          class={[
            "flex items-center gap-3 border-b border-base-200 px-4 py-2.5",
            stage.archived_at && "opacity-60"
          ]}
        >
          <span class="flex size-[26px] flex-none items-center justify-center rounded-full bg-neutral text-xs font-semibold text-neutral-content">
            {if stage.archived_at, do: "—", else: i + 1}
          </span>
          <form
            id={"rename-stage-#{stage.id}"}
            phx-change="rename"
            phx-debounce="blur"
            class="min-w-0 flex-1"
          >
            <input type="hidden" name="stage_id" value={stage.id} />
            <input
              type="text"
              name="name"
              value={stage.name}
              disabled={!is_nil(stage.archived_at)}
              aria-label="Nombre del paso"
              class="h-8 w-full rounded-[7px] border border-transparent bg-transparent px-2 text-sm font-semibold hover:border-base-300 focus:border-[#bab6b6]"
            />
          </form>
          <form
            :if={!stage.archived_at}
            id={"sla-stage-#{stage.id}"}
            phx-change="set_sla_days"
            phx-debounce="blur"
            class="flex items-center gap-1.5 whitespace-nowrap text-xs text-base-content/70"
          >
            <input type="hidden" name="stage_id" value={stage.id} /> Plazo
            <input
              type="number"
              name="days"
              min="1"
              value={stage.sla_days}
              placeholder="—"
              aria-label={"Plazo en días del paso #{stage.name}"}
              class="h-7 w-14 rounded-[7px] border border-base-300 bg-base-100 px-1.5 text-xs"
            /> días
          </form>
          <label
            :if={@reports? and !stage.archived_at}
            class="flex items-center gap-1.5 whitespace-nowrap text-xs text-base-content/70"
          >
            <input
              type="checkbox"
              checked={stage.requires_report?}
              phx-click="toggle_requires_report"
              phx-value-id={stage.id}
              class="checkbox checkbox-xs"
            /> Pide reporte
          </label>
          <span class="whitespace-nowrap text-xs text-base-content/70">
            {plural(stage.profiles_count, "seguimiento", "seguimientos")}
          </span>
          <.admin_pill :if={stage.archived_at} kind={:alert}>Archivada</.admin_pill>
          <div :if={!stage.archived_at} class="flex gap-0.5">
            <button
              type="button"
              phx-click="move"
              phx-value-id={stage.id}
              phx-value-dir="up"
              aria-label="Subir"
              class="btn btn-ghost btn-xs"
            >
              <.icon name="hero-chevron-up" class="size-4" />
            </button>
            <button
              type="button"
              phx-click="move"
              phx-value-id={stage.id}
              phx-value-dir="down"
              aria-label="Bajar"
              class="btn btn-ghost btn-xs"
            >
              <.icon name="hero-chevron-down" class="size-4" />
            </button>
          </div>
          <button
            type="button"
            phx-click="toggle_archive"
            phx-value-id={stage.id}
            data-confirm={
              if stage.archived_at,
                do: "¿Restaurar «#{stage.name}»?",
                else:
                  "¿Archivar «#{stage.name}»? Sale del tablero; los seguimientos que estén en él lo conservan hasta que alguien los mueva."
            }
            class={[
              "link link-hover min-w-16 text-right text-sm",
              (stage.archived_at && "text-primary") || "text-base-content/70"
            ]}
          >
            {(stage.archived_at && "Restaurar") || "Archivar"}
          </button>
        </div>
        <p :if={@stages == []} class="py-8 text-center text-sm text-base-content/70">
          Todavía no hay pasos. Agrega el primero abajo para usar el tablero de seguimiento de nuevos.
        </p>
        <form
          id={"new-stage-#{@form_key}"}
          phx-submit="create"
          class="flex gap-2 bg-base-200 px-4 py-2.5"
        >
          <input
            type="text"
            name="name"
            autocomplete="off"
            placeholder="+ Nuevo paso (Enter para agregar)"
            aria-label="Nuevo paso"
            class="h-9 min-w-0 flex-1 rounded-[7px] border border-dashed border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
          <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
        </form>
      </div>
    </section>
    """
  end

  # ── Requisitos ──
end
