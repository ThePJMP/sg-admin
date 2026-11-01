defmodule SgAdminWeb.GroupRosterComponents do
  @moduledoc """
  Pieces of the group roster screens that `SgAdminWeb.AdminGroupLive` (admin)
  and `SgAdminWeb.MembersLive` (leader) share: the leadership section, the
  «Añadir personas» modal and the small helpers that label people. Events go
  to the parent LiveView.
  """
  use SgAdminWeb, :html

  alias SgAdminWeb.Helpers.GroupRoster

  @doc "Leadership roles and their people. `admin?` adds the pointer to «Usuarios y roles» and the admin wording."
  attr :group, :map, required: true
  attr :group_type_settings, :any, required: true
  attr :leadership, :list, required: true
  attr :admin?, :boolean, default: false

  def leadership_section(assigns) do
    ~H"""
    <section>
      <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
        Responsables
      </h3>
      <p :if={@admin?} class="mt-1 max-w-[56ch] text-xs text-base-content/70">
        Un grupo puede tener varios. Los nombres de los roles los define
        <%= if @group.group_type do %>
          el tipo <strong class="text-base-content">{@group.group_type.name}</strong>
        <% else %>
          el tipo de grupo
        <% end %>; el rol se asigna en la tabla de abajo.
      </p>
      <p :if={!@admin?} class="mt-1 max-w-[56ch] text-xs text-base-content/70">
        Un grupo puede tener varios. Los nombres de los roles los define
        <%= if @group.group_type do %>
          el tipo <strong class="text-base-content">{@group.group_type.name}</strong>.
        <% else %>
          el tipo de grupo.
        <% end %>
      </p>

      <div class="mt-2 rounded-lg border border-base-300 bg-base-100">
        <div
          :for={{role, people} <- @leadership}
          class={[
            "flex gap-4 border-b border-base-200 px-4 py-3.5",
            !@admin? && "last:border-0"
          ]}
        >
          <div class="w-[104px] flex-none pt-0.5 text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            {role_label(@group_type_settings, role)}
          </div>
          <div class="min-w-0 flex-1 space-y-1">
            <p :if={people == []} class="text-sm text-base-content/70">Sin asignar</p>
            <div :for={m <- people} class="flex flex-wrap items-center gap-2">
              <span class="text-sm font-semibold">{m.profile.name}</span>
              <span :if={m.label} class="text-xs text-base-content/70">· {m.label}</span>
              <% {kind, text} = leadership_status(m) %>
              <.admin_pill kind={kind}>{text}</.admin_pill>
            </div>
          </div>
        </div>
        <p :if={@admin?} class="px-4 py-3 text-xs text-base-content/70">
          Lo que cada rol puede hacer en el sistema se decide en <.link
            navigate={~p"/admin/users"}
            class="link link-hover font-semibold"
          >
            Usuarios y roles
          </.link>, no aquí.
        </p>
      </div>
    </section>
    """
  end

  @doc "«Añadir personas» modal: search the church catalog, select, create inline. Pass `add_kind` to offer the member/guest toggle."
  attr :add_kind, :atom, default: nil
  attr :add_modal_open?, :boolean, required: true
  attr :add_query, :string, required: true
  attr :add_selected, :list, required: true
  attr :catalog, :list, required: true
  attr :group, :map, required: true
  attr :member_profile_ids, :any, required: true

  def add_people_modal(assigns) do
    ~H"""
    <div
      :if={@add_modal_open?}
      class="fixed inset-0 z-[60] flex items-start justify-center bg-black/50 p-6 sm:p-12"
      phx-window-keydown="close_add_modal"
      phx-key="escape"
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="add-people-title"
        class="flex max-h-full w-full max-w-[620px] flex-col rounded-lg bg-base-100 shadow-xl"
      >
        <div class="p-6 pb-0">
          <h2 id="add-people-title" class="text-xl font-extrabold tracking-tight">
            Añadir personas a {@group.name}
          </h2>
          <p class="mt-2 text-sm text-base-content/70">
            Busca a quien ya existe en la iglesia. Si alguien está en otro grupo, añadirlo aquí lo
            mueve a este.
          </p>

          <div :if={@add_kind} class="mt-4 flex items-center gap-2">
            <span class="text-xs font-semibold text-base-content/70">Añadir como</span>
            <button
              type="button"
              phx-click="set_add_kind"
              phx-value-kind="member"
              class={[
                "rounded-full px-3 py-1 text-xs font-semibold",
                (@add_kind == :member && "bg-primary text-primary-content") || "bg-base-200"
              ]}
            >
              Miembro
            </button>
            <button
              type="button"
              phx-click="set_add_kind"
              phx-value-kind="guest"
              class={[
                "rounded-full px-3 py-1 text-xs font-semibold",
                (@add_kind == :guest && "bg-primary text-primary-content") || "bg-base-200"
              ]}
            >
              Invitado
            </button>
          </div>
          <p :if={@add_kind} class="mt-1 text-xs text-base-content/70">
            {if @add_kind == :guest,
              do:
                "Invitado: viene de visita; no cuenta en las cifras oficiales hasta que lo pases a miembro.",
              else: "Miembro: forma parte del grupo y cuenta en las cifras."}
          </p>

          <div :if={@add_selected != []} class="mt-4 flex flex-wrap gap-2">
            <button
              :for={s <- @add_selected}
              type="button"
              phx-click="toggle_add_select"
              phx-value-id={s.id}
              phx-value-name={s.name}
              aria-label={"Quitar a #{s.name}"}
              class="inline-flex items-center gap-2 bg-neutral px-2.5 py-1.5 text-[13px] font-semibold text-neutral-content hover:bg-error hover:text-error-content"
            >
              {s.name} <span class="opacity-70">×</span>
            </button>
          </div>

          <form
            id="add-search-form"
            phx-change="add_search"
            phx-submit="add_search_submit"
            class="mt-4"
          >
            <input
              type="text"
              name="q"
              value={@add_query}
              phx-mounted={JS.focus()}
              autocomplete="off"
              phx-debounce="150"
              placeholder="Buscar por nombre"
              class="w-full rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 py-2.5 text-sm"
            />
          </form>
        </div>

        <div class="mt-4 min-h-[120px] flex-1 overflow-y-auto border-y border-base-300">
          <% results = GroupRoster.add_results(assigns) %>
          <div
            :if={match?({:empty_query, _}, results)}
            class="px-6 py-6 text-sm text-base-content/70"
          >
            Escribe para buscar entre las {elem(results, 1)} personas de la iglesia.
          </div>

          <div :if={match?({:no_results, _}, results)} class="px-6 py-6">
            <p class="text-sm text-base-content/80">
              No hay nadie llamado <strong>«{elem(results, 1)}»</strong> en la iglesia.
            </p>
            <button type="button" phx-click="add_create_new" class="btn btn-outline btn-sm mt-3.5">
              Crear persona nueva con ese nombre
            </button>
          </div>

          <div :if={match?({:results, _}, results)}>
            <div :for={r <- elem(results, 1)} class="border-b border-base-200 last:border-0">
              <button
                :if={!r.member?}
                type="button"
                phx-click="toggle_add_select"
                phx-value-id={r.id}
                phx-value-name={r.name}
                aria-pressed={to_string(r.selected?)}
                class="flex w-full items-center gap-3 px-6 py-2.5 text-left hover:bg-base-200"
              >
                <span class={[
                  "flex h-[19px] w-[19px] flex-none items-center justify-center border text-xs font-extrabold",
                  (r.selected? && "border-primary bg-primary text-primary-content") ||
                    "border-base-content/70"
                ]}>
                  {if r.selected?, do: "✓"}
                </span>
                <span class="min-w-0 flex-1">
                  <span class="block text-sm font-semibold">{r.name}</span>
                  <span class="block text-xs text-base-content/70">{r.meta}</span>
                  <span :if={r.moves?} class="block text-xs font-semibold text-warning">
                    Se moverá a {@group.name}
                  </span>
                </span>
              </button>
              <div :if={r.member?} class="flex items-center gap-3 px-6 py-2.5 opacity-45">
                <span class="h-[19px] w-[19px] flex-none border border-base-content/40"></span>
                <span class="min-w-0 flex-1">
                  <span class="block text-sm font-semibold">{r.name}</span>
                  <span class="block text-xs text-base-content/70">Ya está en el grupo</span>
                </span>
              </div>
            </div>
          </div>
        </div>

        <div class="flex items-center gap-2.5 p-6">
          <button
            type="button"
            phx-click="confirm_add"
            disabled={@add_selected == []}
            class="btn btn-primary btn-sm"
          >
            {GroupRoster.add_cta(@add_selected)}
          </button>
          <button type="button" phx-click="close_add_modal" class="btn btn-outline btn-sm">
            Cancelar
          </button>
        </div>
      </div>
    </div>
    """
  end

  @doc "Label of what the person's login lets them do in the group, or `nil` without a login."
  def access_label(%{profile: %{user_id: user_id}} = m) when not is_nil(user_id) do
    case m.role do
      :leader -> "Líder de grupo"
      :coordinator -> "Coordinador"
      _ -> "Con acceso"
    end
  end

  def access_label(_), do: nil

  @doc """
  Account status of a person in a leadership role, as `{pill_kind, text}`.
  A leader with no user can't take attendance — that's the one flagged red.
  """
  def leadership_status(%{profile: %{user_id: user_id}} = m) when not is_nil(user_id),
    do: {:tag, access_label(m)}

  def leadership_status(%{role: :leader}), do: {:alert, "Sin cuenta: no puede registrar"}

  def leadership_status(_m), do: {:tag, "Sin cuenta"}

  @doc "Whether a last-attendance date (or its absence) puts someone at risk: more than 21 days ago."
  def at_risk_date?(nil), do: true
  def at_risk_date?(%Date{} = date), do: Date.diff(SgAdmin.LocalDate.today(), date) > 21
end
