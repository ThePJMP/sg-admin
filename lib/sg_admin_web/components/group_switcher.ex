defmodule SgAdminWeb.Components.GroupSwitcher do
  @moduledoc """
  Shared "Grupos de la red" switcher — a desktop `<aside>` (visible at `md+`)
  plus a mobile compact trigger + bottom sheet, extracted from
  `SgAdminWeb.AttendanceLive` so `MembersLive` and `GroupDashboardLive` can
  offer the same "jump to another of my groups" navigation without leaving
  their own screen.

  Each caller computes its own `rows` — what counts as "a group to switch
  to" differs per screen (Asistencia: groups reporting to the current event
  that the actor manages; Miembros/Panel: groups the actor leads directly)
  — as a list of `%{group_id, name, leader_name, path, status}`, `status`
  being `nil` when the screen has no per-group state to badge (only
  Asistencia sets it, via `sidebar_status/1` there).

  `kind` picks how each row links: `:patch` (default `:navigate`) for
  Asistencia, which stays on the same LiveView and swaps the group via a
  query param instead of a full remount; `:navigate` for Miembros/Panel,
  which are their own per-group routes.
  """
  use Phoenix.Component

  attr :rows, :list, required: true
  attr :current_group_id, :string, required: true
  attr :kind, :atom, default: :navigate

  attr :empty_text, :string,
    default:
      "Solo estás viendo este grupo. Los demás grupos de la red aparecen aquí cuando puedes acceder a ellos."

  def aside(assigns) do
    ~H"""
    <aside
      id="group-switcher"
      class="hidden w-[284px] flex-none flex-col border-r border-base-300 bg-base-200 md:flex"
    >
      <div class="px-4 py-3 text-[11px] font-semibold text-base-content/60">Grupos de la red</div>
      <p :if={@rows == []} class="px-4 pb-3 text-xs leading-normal text-base-content/50">
        {@empty_text}
      </p>
      <div :if={@rows != []} class="flex flex-col gap-0.5 px-2 pb-2">
        <.rows rows={@rows} current_group_id={@current_group_id} kind={@kind} />
      </div>
    </aside>
    """
  end

  attr :current_group_name, :string, required: true
  attr :rows, :list, required: true

  def mobile_trigger(assigns) do
    ~H"""
    <button
      :if={@rows != []}
      type="button"
      phx-click="open_group_switcher"
      class="order-first flex h-8 items-center gap-1.5 rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-[13px] font-semibold md:hidden"
    >
      {@current_group_name}
      <span class="text-xs text-base-content/50">▾</span>
    </button>
    """
  end

  attr :open, :boolean, required: true
  attr :rows, :list, required: true
  attr :current_group_id, :string, required: true
  attr :kind, :atom, default: :navigate

  def sheet(assigns) do
    ~H"""
    <div :if={@open} class="fixed inset-0 z-50 md:hidden">
      <button
        type="button"
        phx-click="close_group_switcher"
        aria-label="Cerrar"
        class="absolute inset-0 bg-black/45"
      ></button>
      <div class="absolute inset-x-0 bottom-0 max-h-[75vh] overflow-y-auto rounded-t-[7px] border-t border-base-300 bg-base-100 p-4 pb-[calc(1rem+env(safe-area-inset-bottom))]">
        <div class="mb-2 px-1 text-[11px] font-semibold text-base-content/60">Grupos de la red</div>
        <div class="flex flex-col gap-0.5 rounded-[7px] bg-base-200 p-1">
          <.rows rows={@rows} current_group_id={@current_group_id} kind={@kind} />
        </div>
      </div>
    </div>
    """
  end

  attr :rows, :list, required: true
  attr :current_group_id, :string, required: true
  attr :kind, :atom, required: true

  defp rows(assigns) do
    ~H"""
    <.link
      :for={row <- @rows}
      navigate={@kind == :navigate && row.path}
      patch={@kind == :patch && row.path}
      class={[
        "flex items-center gap-2.5 rounded-[7px] px-2.5 py-2",
        (row.group_id == @current_group_id &&
           "bg-base-100 shadow-[0_1px_2px_rgba(32,30,29,.10)] ring-1 ring-inset ring-base-300") ||
          "hover:bg-base-100/60"
      ]}
    >
      <span class="min-w-0 flex-1">
        <span class="block truncate text-[13px] font-semibold">{row.name}</span>
        <span :if={row.leader_name} class="block truncate text-xs text-base-content/60">
          {row.leader_name}
        </span>
      </span>
      <span
        :if={row.status}
        class={[
          "flex-none rounded-full px-2 py-0.5 text-[10px] font-semibold",
          tag_class(row.status)
        ]}
      >
        {tag_label(row.status)}
      </span>
    </.link>
    """
  end

  defp tag_label(:done), do: "Listo"
  defp tag_label(:partial), do: "Incompleto"
  defp tag_label(:untouched), do: "Sin marcar"

  defp tag_class(:done), do: "bg-base-300 text-base-content/70"
  defp tag_class(:partial), do: "bg-[#fff2ef] text-[#7c1405]"
  defp tag_class(:untouched), do: "bg-primary text-primary-content"
end
