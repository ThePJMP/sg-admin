defmodule SgAdminWeb.AdminComponents do
  @moduledoc """
  Shared pieces of the admin table screens (`design_handoff_admin/README.md`
  §3, PLAN.md Etapa 4): the Activos/Todos segment that sits above a
  `Cinder.collection`, and the three cell treatments the design allows
  (plain text, an outline pill for catalog values, and a red pill for what's
  wrong) used inside the collection's `<:col>` slots. Styled to match the
  rest of the system, not the mockup's strict 2px Modernist — see PLAN.md's
  Etapa 1 note on that decision.

  Search, per-column filters, sorting and pagination are Cinder's own
  controls (daisy_ui theme), synced to the URL via `Cinder.UrlSync`; this
  module only owns the archival axis, which Cinder has no notion of.
  """
  use Phoenix.Component

  # `permitirBorrado` (design_handoff_admin §10): set
  # `config :sg_admin, admin_permanent_delete: false` to hide "Borrar
  # definitivamente" from every detail page's destructive zone.
  @permanent_delete Application.compile_env(:sg_admin, :admin_permanent_delete, true)

  @doc "Whether the detail pages expose permanent deletion (`permitirBorrado`)."
  def permanent_delete_enabled?, do: @permanent_delete

  @doc """
  Activos / Todos segment for the tables with an archival axis. Two
  `<.link patch>` that carry `?filtro=todos` alongside whatever Cinder state
  is already in the URL (sort/search/filters), so switching segment keeps the
  view. `page` is dropped so we never land past the last page of the other
  segment. The LiveView's `handle_params` reads `filtro` and swaps the
  collection's read action.
  """
  attr :segment, :atom, required: true, values: [:activos, :todos]
  attr :base_path, :string, required: true
  attr :url_state, :any, required: true, doc: "the Cinder url_state assign (map or false)"

  def admin_segment(assigns) do
    ~H"""
    <div class="-mx-1 flex gap-0.5 overflow-x-auto rounded-[7px] border border-base-300 bg-base-200 p-0.5 lg:mx-0 lg:inline-flex">
      <.link
        :for={{key, label} <- [{:activos, "Activos"}, {:todos, "Todos"}]}
        patch={admin_segment_path(@base_path, @url_state, key)}
        class={[
          "whitespace-nowrap rounded-[5px] px-3 py-1.5 text-xs transition-colors lg:px-2.5 lg:py-1",
          (@segment == key && "bg-base-100 font-semibold shadow-sm") ||
            "font-medium text-base-content/60"
        ]}
      >
        {label}
      </.link>
    </div>
    """
  end

  defp admin_segment_path(base, url_state, segment) do
    carried =
      case url_state do
        %{filters: %{} = filters} -> filters
        _ -> %{}
      end
      |> Map.drop(["filtro", "page"])

    params =
      case segment do
        :todos -> Map.put(carried, "filtro", "todos")
        :activos -> carried
      end

    if params == %{}, do: base, else: "#{base}?#{URI.encode_query(params)}"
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

  @doc "Enlace al detalle sobre el nombre de la fila."
  attr :navigate, :string, required: true
  slot :inner_block, required: true

  def admin_name_link(assigns) do
    ~H"""
    <.link navigate={@navigate} class="link link-hover">{render_slot(@inner_block)}</.link>
    """
  end

  @doc """
  Right-aligned row actions: "Abrir" (navigate to the row's detail page) and
  Archivar/Restaurar — `design_handoff_admin` §3, replacing the earlier
  first-column-as-link pattern (`admin_name_link`) so the name column is
  plain text and every table makes navigation explicit the same way.
  """
  attr :id, :string, required: true, doc: "record id, sent as phx-value-id"
  attr :open_href, :string, required: true, doc: "detail page for this row's \"Abrir\" link"
  attr :archived?, :boolean, required: true
  attr :on_toggle_archive, :string, required: true
  attr :confirm, :string, required: true

  def admin_row_actions(assigns) do
    ~H"""
    <div class="flex items-center justify-end gap-3 whitespace-nowrap">
      <.link navigate={@open_href} class="link link-hover text-sm text-base-content/60">
        Abrir
      </.link>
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
