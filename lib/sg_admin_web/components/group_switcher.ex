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

  A row may also carry `section: :other_types`, `type_name`, `type_color`
  and `network_name` — used by Asistencia to surface groups the actor leads
  that belong to a different `GroupType`/`Event` than the one currently
  being viewed (e.g. a mentor's own "Mentoría" group while marking a "Grupo
  pequeño" meeting), listed separately under "Otros grupos que lideras"
  since they don't share this screen's event/attendance state. `network_name`
  groups rows further under a subheading — a coordinator's own network (a
  Red, a Zona) has no attendance to take itself, so its rows are its
  attendance-taking descendant groups instead, labeled with the network's
  name (see `AttendanceLive.other_led_groups/3`). Rows with no `section`
  (every existing caller) render exactly as before, under "Grupos de la
  red".
  """
  use Phoenix.Component

  # Deterministic per-`GroupType` badge color, keyed by `group_type_id` —
  # never by name (types are per-organization and user-defined; see
  # `feedback_no_hardcoded_group_type_names`). Same id always maps to the
  # same pair here, so a type's badge color stays stable across renders
  # without a dedicated color column on `GroupType`.
  @type_palette [
    "bg-emerald-100 text-emerald-800",
    "bg-violet-100 text-violet-800",
    "bg-amber-100 text-amber-800",
    "bg-sky-100 text-sky-800",
    "bg-rose-100 text-rose-800",
    "bg-slate-200 text-slate-700"
  ]

  def type_badge_color(group_type_id) do
    Enum.at(@type_palette, :erlang.phash2(group_type_id, length(@type_palette)))
  end

  attr :rows, :list, required: true
  attr :current_group_id, :string, required: true
  attr :kind, :atom, default: :navigate

  attr :empty_text, :string,
    default:
      "Solo estás viendo este grupo. Los demás grupos de la red aparecen aquí cuando puedes acceder a ellos."

  def aside(assigns) do
    assigns = assign(assigns, :sections, split_sections(assigns.rows))

    ~H"""
    <aside
      id="group-switcher"
      class="hidden w-[284px] flex-none flex-col border-r border-base-300 bg-base-200 md:flex"
    >
      <div class="px-4 py-3 text-[11px] font-semibold text-base-content/70">Grupos de la red</div>
      <p :if={@rows == []} class="px-4 pb-3 text-xs leading-normal text-base-content/70">
        {@empty_text}
      </p>
      <div :if={@sections.network != []} class="flex flex-col gap-0.5 px-2 pb-2">
        <.rows rows={@sections.network} current_group_id={@current_group_id} kind={@kind} />
      </div>
      <div :if={@sections.other != []} class="flex flex-col gap-0.5 px-2 pb-2">
        <div class="px-2.5 py-1.5 text-[11px] font-semibold text-base-content/70">
          Otros grupos que lideras
        </div>
        <.other_rows rows={@sections.other} current_group_id={@current_group_id} kind={@kind} />
      </div>
    </aside>
    """
  end

  attr :current_group_name, :string, required: true
  attr :rows, :list, required: true

  def mobile_trigger(assigns) do
    ~H"""
    <button
      :if={length(@rows) > 1}
      type="button"
      phx-click="open_group_switcher"
      class="order-first flex h-11 min-w-0 flex-1 items-center justify-between gap-1.5 rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-[13px] font-semibold max-md:basis-full md:hidden"
    >
      {@current_group_name}
      <span class="text-xs text-base-content/70">▾</span>
    </button>
    """
  end

  attr :open, :boolean, required: true
  attr :rows, :list, required: true
  attr :current_group_id, :string, required: true
  attr :kind, :atom, default: :navigate

  def sheet(assigns) do
    assigns = assign(assigns, :sections, split_sections(assigns.rows))

    ~H"""
    <div :if={@open} class="fixed inset-0 z-50 md:hidden">
      <button
        type="button"
        phx-click="close_group_switcher"
        aria-label="Cerrar"
        class="absolute inset-0 bg-black/45"
      ></button>
      <div class="absolute inset-x-0 bottom-0 max-h-[75vh] overflow-y-auto rounded-t-[7px] border-t border-base-300 bg-base-100 p-4 pb-[calc(1rem+env(safe-area-inset-bottom))]">
        <div class="mb-2 px-1 text-[11px] font-semibold text-base-content/70">Grupos de la red</div>
        <div class="flex flex-col gap-0.5 rounded-[7px] bg-base-200 p-1">
          <.rows rows={@sections.network} current_group_id={@current_group_id} kind={@kind} />
        </div>
        <div
          :if={@sections.other != []}
          class="mt-3 mb-2 px-1 text-[11px] font-semibold text-base-content/70"
        >
          Otros grupos que lideras
        </div>
        <div :if={@sections.other != []} class="flex flex-col gap-0.5 rounded-[7px] bg-base-200 p-1">
          <.other_rows rows={@sections.other} current_group_id={@current_group_id} kind={@kind} />
        </div>
      </div>
    </div>
    """
  end

  defp split_sections(rows) do
    %{
      network: Enum.reject(rows, &(Map.get(&1, :section) == :other_types)),
      other: Enum.filter(rows, &(Map.get(&1, :section) == :other_types))
    }
  end

  # Rows in the "Otros grupos que lideras" section come in two shapes: a
  # directly-led group with its own event (`network_name: nil`, rendered
  # flat like any other row) and a coordinator's descendant groups pulled up
  # from a leadership-only network that doesn't itself take attendance (see
  # `AttendanceLive.other_led_groups/3`) — those carry the network's name and
  # get grouped under it so, e.g., every small group under "Hogares de
  # Compañerismo" a coordinator manages shows up without also listing that
  # umbrella itself (a dead end — it has no attendance to take).
  attr :rows, :list, required: true
  attr :current_group_id, :string, required: true
  attr :kind, :atom, required: true

  defp other_rows(assigns) do
    {flat, grouped} = Enum.split_with(assigns.rows, &is_nil(Map.get(&1, :network_name)))
    networks = grouped |> Enum.group_by(& &1.network_name) |> Enum.sort_by(&elem(&1, 0))

    assigns = assign(assigns, flat: flat, networks: networks)

    ~H"""
    <.rows :if={@flat != []} rows={@flat} current_group_id={@current_group_id} kind={@kind} />
    <div :for={{network_name, network_rows} <- @networks}>
      <div class="px-2.5 pt-1.5 pb-0.5 text-[10px] font-semibold text-base-content/70">
        {network_name}
      </div>
      <.rows rows={network_rows} current_group_id={@current_group_id} kind={@kind} />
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
      navigate={row_kind(row, @kind) == :navigate && row.path}
      patch={row_kind(row, @kind) == :patch && row.path}
      class={[
        "flex items-center gap-2.5 rounded-[7px] px-2.5 py-2",
        (row.group_id == @current_group_id &&
           "bg-base-100 shadow-[0_1px_2px_rgba(32,30,29,.10)] ring-1 ring-inset ring-base-300") ||
          "hover:bg-base-100/60"
      ]}
    >
      <span class="min-w-0 flex-1">
        <span class="block truncate text-[13px] font-semibold">{row.name}</span>
        <span :if={row.leader_name} class="block truncate text-xs text-base-content/70">
          {row.leader_name}
        </span>
      </span>
      <span
        :if={Map.get(row, :type_name)}
        class={[
          "flex-none rounded-full px-2 py-0.5 text-[10px] font-semibold",
          Map.get(row, :type_color)
        ]}
      >
        {row.type_name}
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

  # A row may force its own `kind`, overriding the caller's default — used
  # for "Otros grupos que lideras" rows (`AttendanceLive.other_group_rows/1`),
  # which point at a different event/entry context than whatever route is
  # currently mounted. `patch` only works for switching within the *same*
  # route pattern (`resolve_event_and_group/4` re-fetches based on which
  # entry — `:event` or `:group` — `mount/3` originally matched); jumping
  # across contexts needs a full `mount/3` remount so `entry` gets set
  # correctly for the target URL, or the params from the new URL get
  # mis-read against the stale `entry` and nothing changes on screen.
  defp row_kind(row, default), do: Map.get(row, :kind, default)

  defp tag_label(:done), do: "Listo"
  defp tag_label(:partial), do: "Incompleto"
  defp tag_label(:untouched), do: "Sin marcar"
  defp tag_label(:skipped), do: "Sin reunión"

  defp tag_class(:done), do: "bg-base-300 text-base-content/70"
  defp tag_class(:skipped), do: "bg-base-300 text-base-content/70"
  defp tag_class(:partial), do: "bg-[#fff2ef] text-[#7c1405]"
  defp tag_class(:untouched), do: "bg-primary text-primary-content"
end
