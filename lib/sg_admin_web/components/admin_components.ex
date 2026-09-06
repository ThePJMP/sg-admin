defmodule SgAdminWeb.AdminComponents do
  @moduledoc """
  Shared pieces of the admin table screens (`design_handoff_admin/README.md`
  §3, PLAN.md Etapa 4): the search + Activos/Todos toolbar, the row count,
  and the three cell treatments the design allows (plain text, an outline
  pill for catalog values, and a red pill for what's wrong). Styled to match
  the rest of the system (`PersonasLive`'s toolbar), not the mockup's strict
  2px Modernist — see PLAN.md's Etapa 1 note on that decision.
  """
  use Phoenix.Component

  @doc """
  Search input + Activos/Todos segment + "N de M registros" count. The
  LiveView owns `query`/`filter` state (query params, same idiom as
  `PersonasLive`) and wires `on_query`/`on_filter`.
  """
  attr :query, :string, required: true
  attr :placeholder, :string, required: true
  attr :filter, :string, required: true, doc: "\"activos\" or \"todos\""
  attr :count, :integer, required: true
  attr :total, :integer, required: true
  attr :on_query, :string, default: "search"
  attr :on_filter, :string, default: "filter"

  attr :show_filter, :boolean,
    default: true,
    doc: "hide the Activos/Todos segment for tables with no archival axis (e.g. Usuarios)"

  def admin_toolbar(assigns) do
    ~H"""
    <div class="flex flex-col gap-3 lg:flex-row lg:flex-wrap lg:items-center lg:justify-between">
      <div class="flex flex-col gap-2 lg:flex-row lg:flex-wrap lg:items-center">
        <form id="admin-table-search" phx-change={@on_query} phx-submit={@on_query}>
          <input
            type="text"
            name="q"
            value={@query}
            placeholder={@placeholder}
            autocomplete="off"
            phx-debounce="200"
            class="h-11 w-full rounded-[7px] border border-[#bab6b6] bg-base-100 px-2.5 text-[13px] lg:h-8 lg:w-64"
          />
        </form>
        <div
          :if={@show_filter}
          class="-mx-1 flex gap-0.5 overflow-x-auto rounded-[7px] border border-base-300 bg-base-200 p-0.5 lg:mx-0"
        >
          <button
            :for={{key, label} <- [{"activos", "Activos"}, {"todos", "Todos"}]}
            type="button"
            phx-click={@on_filter}
            phx-value-filtro={key}
            class={[
              "whitespace-nowrap rounded-[5px] px-3 py-1.5 text-xs transition-colors lg:px-2.5 lg:py-1",
              (@filter == key && "bg-base-100 font-semibold shadow-sm") ||
                "font-medium text-base-content/60"
            ]}
          >
            {label}
          </button>
        </div>
      </div>
      <div class="text-xs text-base-content/60">{@count} de {@total} registros</div>
    </div>
    """
  end

  @doc """
  One of the three cell treatments the design allows: plain text, an outline
  "tag" pill (catalog values — role, sí/no, cadencia), or a red "alert" pill
  (what's wrong — Sin líder, Sin eventos asignados, Duplicado…).
  """
  attr :kind, :atom, default: :plain, values: [:plain, :tag, :alert]
  slot :inner_block, required: true

  def admin_pill(assigns) do
    ~H"""
    <span :if={@kind == :plain} class="text-base-content/70">{render_slot(@inner_block)}</span>
    <span
      :if={@kind == :tag}
      class="inline-block whitespace-nowrap rounded-full border border-base-300 px-2 py-0.5 text-xs font-medium text-base-content/70"
    >
      {render_slot(@inner_block)}
    </span>
    <span
      :if={@kind == :alert}
      class="inline-block whitespace-nowrap rounded-full border border-error/40 bg-error/10 px-2 py-0.5 text-xs font-semibold text-error"
    >
      {render_slot(@inner_block)}
    </span>
    """
  end

  @doc "Abrir (link) + Archivar/Restaurar (button), right-aligned row actions."
  attr :id, :string, required: true, doc: "record id, sent as phx-value-id"
  attr :open_href, :string, required: true
  attr :archived?, :boolean, required: true
  attr :on_toggle_archive, :string, required: true
  attr :confirm, :string, required: true

  def admin_row_actions(assigns) do
    ~H"""
    <div class="flex items-center justify-end gap-3 whitespace-nowrap">
      <.link navigate={@open_href} class="link link-hover text-sm font-semibold">Abrir</.link>
      <button
        type="button"
        phx-click={@on_toggle_archive}
        phx-value-id={@id}
        data-confirm={@confirm}
        class={[
          "link link-hover text-sm",
          (@archived? && "text-primary") || "text-base-content/60"
        ]}
      >
        {(@archived? && "Restaurar") || "Archivar"}
      </button>
    </div>
    """
  end
end
