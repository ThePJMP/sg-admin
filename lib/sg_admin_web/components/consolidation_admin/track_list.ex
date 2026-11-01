defmodule SgAdminWeb.ConsolidationAdmin.TrackList do
  @moduledoc """
  The route list (`/admin/consolidation`): search, Activas/Todas and the new-route form.
  """
  use SgAdminWeb, :html

  import SgAdminWeb.ConsolidationAdmin.Helpers

  attr :tracks, :list, required: true
  attr :seg, :string, required: true
  attr :q, :string, required: true
  attr :creating_track?, :boolean, required: true
  attr :organization_id, :any, default: nil
  attr :flash, :map, required: true
  attr :current_profile, :map, required: true
  attr :admin_health, :map, required: true

  def track_list(assigns) do
    assigns = assign(assigns, :rows, visible_tracks(assigns.tracks, assigns.seg, assigns.q))

    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:consolidation_stages}
      page_title="Procesos de seguimiento"
      subtitle="Cada proceso define los pasos por los que avanza una persona hasta que su seguimiento se cierra."
    >
      <:primary_action :if={@organization_id}>
        <button type="button" phx-click="toggle_new_track" class="btn btn-primary btn-sm">
          Nuevo proceso
        </button>
      </:primary_action>

      <form
        :if={@creating_track?}
        id="new-track"
        phx-submit="create_track"
        class="mb-4 flex flex-wrap items-end gap-3 rounded-lg border border-base-300 bg-base-100 p-4"
      >
        <label class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            Nombre del proceso
          </span>
          <input
            type="text"
            name="name"
            autocomplete="off"
            placeholder="p. ej. Nuevo creyente"
            class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
        </label>
        <button type="submit" class="btn btn-primary btn-sm">Crear</button>
        <button type="button" phx-click="toggle_new_track" class="btn btn-ghost btn-sm">
          Cancelar
        </button>
      </form>

      <div class="mb-4 flex flex-wrap items-center gap-3">
        <div class="inline-flex gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5">
          <.link
            :for={{key, label} <- [{"active", "Activas"}, {"all", "Todas"}]}
            patch={
              if key == "all",
                do: ~p"/admin/consolidation?filter=all",
                else: ~p"/admin/consolidation"
            }
            class={[
              "whitespace-nowrap rounded-[5px] px-3 py-1 text-xs transition-colors",
              (@seg == key && "bg-base-100 font-semibold shadow-sm") ||
                "font-medium text-base-content/60"
            ]}
          >
            {label}
          </.link>
        </div>
        <form id="track-search" phx-change="search" phx-submit="search">
          <input
            type="search"
            name="q"
            value={@q}
            phx-debounce="200"
            autocomplete="off"
            placeholder="Buscar proceso…"
            aria-label="Buscar proceso"
            class="h-9 w-64 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
        </form>
      </div>

      <div class="flex flex-col gap-2.5">
        <div
          :for={t <- @rows}
          id={"track-#{t.id}"}
          class={[
            "rounded-lg border border-base-300 bg-base-100 px-4 py-3.5 hover:border-[#bab6b6]",
            t.archived_at && "opacity-60"
          ]}
        >
          <div class="flex flex-wrap items-center gap-2.5">
            <.link patch={track_path(t.id)} class="text-base font-bold hover:underline">
              {t.name}
            </.link>
            <span
              :if={t.public_signup_default?}
              class="rounded-full bg-warning px-2.5 py-0.5 text-xs font-semibold text-warning-content"
            >
              Alta pública
            </span>
            <span
              :if={t.absence_followup?}
              class="rounded-full bg-warning px-2.5 py-0.5 text-xs font-semibold text-warning-content"
            >
              Ausencias
            </span>
            <.admin_pill :if={t.archived_at} kind={:tag}>Archivada</.admin_pill>
            <span class="flex-1"></span>
            <span class="whitespace-nowrap text-[13px] text-base-content/70">
              {plural(length(active_stages(t)), "paso", "pasos")} · {plural(
                t.open_cases_count,
                "seguimiento abierto",
                "seguimientos abiertos"
              )} · {length(t.team)} en el equipo
            </span>
            <button
              :if={t.archived_at}
              type="button"
              phx-click="unarchive_track"
              phx-value-id={t.id}
              class="link link-hover text-sm text-primary"
            >
              Restaurar
            </button>
            <.link
              :if={!t.archived_at}
              patch={track_path(t.id)}
              class="text-[13px] font-semibold text-primary"
            >
              Abrir →
            </.link>
          </div>
          <div class="mt-3 flex flex-wrap items-center gap-1.5 text-[13px]">
            <span :for={s <- active_stages(t)} class="inline-flex items-center gap-1.5">
              <span class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-full border border-base-300 bg-base-200 px-2.5 py-0.5">
                {s.name} <b>{s.profiles_count}</b>
              </span>
              <span class="text-[#bab6b6]">›</span>
            </span>
            <span class="text-base-content/70">Cierre</span>
          </div>
        </div>
        <p :if={@rows == []} class="py-8 text-center text-sm text-base-content/70">
          <%= if @tracks == [] do %>
            Todavía no hay procesos. Crea el primero para empezar a dar seguimiento.
          <% else %>
            Ningún proceso coincide.
          <% end %>
        </p>
      </div>
    </Layouts.admin>
    """
  end

  defp visible_tracks(tracks, seg, q) do
    q = q |> String.trim() |> String.downcase()

    Enum.filter(tracks, fn t ->
      (seg == "all" or is_nil(t.archived_at)) and String.contains?(String.downcase(t.name), q)
    end)
  end
end
