defmodule SgAdminWeb.ConsolidationAdmin.SourcesPanel do
  @moduledoc """
  The «Fuentes» tab: where people come from when a case is captured.
  """
  use SgAdminWeb, :html

  attr :sources, :list, required: true
  attr :form_key, :integer, required: true

  def panel(assigns) do
    ~H"""
    <section id="case-sources" class="flex flex-col gap-3">
      <p class="text-[13px] text-base-content/70">De dónde llegó la persona.</p>
      <p :if={@sources == []} class="text-sm text-base-content/70">
        Sin fuentes: el registro no pedirá de dónde llegó la persona.
      </p>
      <div class="flex flex-wrap gap-2">
        <span
          :for={source <- @sources}
          id={"source-#{source.id}"}
          class="flex items-center gap-1.5 rounded-full border border-base-300 bg-base-100 py-1.5 pl-3.5 pr-1.5 text-sm font-semibold"
        >
          {source.name}
          <button
            type="button"
            phx-click="archive_source"
            phx-value-id={source.id}
            data-confirm={"¿Archivar «#{source.name}»?"}
            aria-label={"Archivar #{source.name}"}
            class="flex size-6 items-center justify-center rounded-full text-base-content/70 hover:bg-warning hover:text-primary"
          >
            ×
          </button>
        </span>
      </div>
      <form
        id={"new-source-#{@form_key}"}
        phx-submit="create_source"
        class="flex flex-wrap items-end gap-3"
      >
        <input
          type="text"
          name="name"
          autocomplete="off"
          placeholder="Nueva fuente"
          aria-label="Nueva fuente"
          class="h-9 min-w-48 max-w-xs flex-1 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
        />
        <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
      </form>
    </section>
    """
  end

  # ── Equipo ──
end
