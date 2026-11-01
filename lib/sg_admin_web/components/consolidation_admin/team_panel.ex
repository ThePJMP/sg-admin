defmodule SgAdminWeb.ConsolidationAdmin.TeamPanel do
  @moduledoc """
  The «Equipo» tab: who coordinates and who captures on the route.
  """
  use SgAdminWeb, :html

  import SgAdminWeb.ConsolidationAdmin.Helpers

  attr :team, :list, required: true
  attr :profiles, :list, required: true
  attr :groups, :list, default: []
  attr :roles, :list, required: true
  attr :form_key, :integer, required: true

  def panel(assigns) do
    ~H"""
    <section id="track-team" class="flex flex-col gap-3">
      <p class="text-[13px] text-base-content/70">
        Coordinación administra el proceso. Registro anota las nuevas decisiones.
        Cada persona puede cubrir toda la ruta o solo una red (un grupo y todo lo que
        cuelga de él). Para que alguien cubra varias redes, agrégala una vez por red.
      </p>
      <div class="rounded-lg border border-base-300 bg-base-100">
        <div
          :for={member <- @team}
          id={"member-#{member.id}"}
          class="flex items-center gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
        >
          <span class="flex size-8 flex-none items-center justify-center rounded-full bg-base-300 text-xs font-bold">
            {initials(member.profile.name)}
          </span>
          <span class="flex-1 text-sm font-semibold">{member.profile.name}</span>
          <span class="whitespace-nowrap rounded-full bg-base-200 px-2.5 py-0.5 text-xs font-semibold text-base-content/70">
            {(member.scope_group && member.scope_group.name) || "Toda la ruta"}
          </span>
          <form id={"role-#{member.id}"} phx-change="set_role">
            <input type="hidden" name="member_id" value={member.id} />
            <select aria-label="Rol" name="role" class="select select-sm rounded-[7px]">
              <option :for={{key, label} <- @roles} value={key} selected={member.role == key}>
                {label}
              </option>
            </select>
          </form>
          <button
            type="button"
            phx-click="remove_member"
            phx-value-id={member.id}
            class="link link-hover text-sm text-base-content/70"
          >
            Quitar
          </button>
        </div>
        <p :if={@team == []} class="py-6 text-center text-sm text-base-content/70">
          Sin equipo: solo los administradores y quienes gestionan a la persona pueden operar este proceso.
        </p>
      </div>
      <form
        id={"new-member-#{@form_key}"}
        phx-submit="add_member"
        class="flex flex-wrap items-end gap-3"
      >
        <input
          type="text"
          name="person"
          list="profiles-list"
          autocomplete="off"
          placeholder="Buscar persona…"
          aria-label="Persona"
          class="h-9 min-w-48 max-w-xs flex-1 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
        />
        <datalist id="profiles-list">
          <option :for={p <- @profiles} value={p.name}></option>
        </datalist>
        <select aria-label="Rol" name="role" class="select select-sm rounded-[7px]">
          <option :for={{key, label} <- @roles} value={key} selected={key == :capture}>
            {label}
          </option>
        </select>
        <select aria-label="Alcance" name="scope" class="select select-sm rounded-[7px]">
          <option value="">Toda la ruta</option>
          <option :for={g <- @groups} value={g.id}>{g.name}</option>
        </select>
        <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
      </form>
    </section>
    """
  end
end
