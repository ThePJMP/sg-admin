defmodule SgAdminWeb.CasoLive do
  @moduledoc """
  Detalle de un caso de seguimiento (`/consolidacion/casos/:id`) —
  `design_handoff_asistencia/ETAPA_10.md` §6c. Cabecera (persona, ruta,
  etapa, responsable, antigüedad), línea de tiempo del caso y las
  transiciones de la máquina de estados (`FollowUpCase`):

    * quien lleva el caso (responsable, quien gestiona a la persona o la
      coordinación) cambia de etapa, reasigna y **propone el cierre**;
    * la coordinación de la ruta aprueba (con motivo), devuelve (con nota),
      cierra por excepción o reabre.

  La pantalla solo decide qué botones mostrar; la autorización real vive
  en las policies del recurso, así que un botón de más termina en un error,
  nunca en una acción permitida.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.FollowUp

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{CaseCriteria, EligibleOwners}
  alias SgAdminWeb.Helpers.EsDate

  @case_load [
    :track,
    :stage,
    :owner,
    :closure_reason,
    :closed_by,
    :closure_requested_by,
    :source_event,
    profile: [:memberships]
  ]

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case FollowUp.get_follow_up_case(id, actor: socket.assigns.current_user, load: @case_load) do
      {:ok, follow_up} ->
        {:ok,
         socket
         |> assign(page_title: follow_up.profile.name, follow_up: follow_up)
         |> assign_context()}

      {:error, _} ->
        {:ok,
         socket
         |> put_flash(:error, "No encontramos ese caso.")
         |> push_navigate(to: ~p"/consolidacion")}
    end
  end

  @impl true
  def handle_event("assign_owner", %{"owner_id" => owner_id}, socket) do
    transition(
      socket,
      &FollowUp.assign_case_owner(&1, %{owner_id: blank_to_nil(owner_id)}, opts(socket)),
      ok: "Responsable actualizado."
    )
  end

  def handle_event("set_stage", %{"stage_id" => stage_id}, socket) do
    transition(socket, &FollowUp.set_case_stage(&1, %{stage_id: stage_id}, opts(socket)),
      ok: "Etapa actualizada."
    )
  end

  def handle_event("propose_closure", _params, socket) do
    transition(socket, &FollowUp.propose_case_closure(&1, %{}, opts(socket)),
      ok: "Cierre propuesto: la coordinación lo revisará."
    )
  end

  def handle_event("return_to_owner", %{"note" => note}, socket) do
    transition(
      socket,
      &FollowUp.return_case_to_owner(&1, %{note: String.trim(note)}, opts(socket)),
      ok: "Cierre devuelto al responsable."
    )
  end

  def handle_event("approve_closure", params, socket) do
    attrs = closure_attrs(params)

    transition(socket, &FollowUp.approve_case_closure(&1, attrs, opts(socket)),
      ok: "Caso cerrado."
    )
  end

  def handle_event("close_by_exception", params, socket) do
    attrs = closure_attrs(params)

    transition(socket, &FollowUp.close_case_by_exception(&1, attrs, opts(socket)),
      ok: "Caso cerrado por excepción."
    )
  end

  def handle_event("toggle_check", %{"criterion_id" => criterion_id}, socket) do
    case existing_check(socket, criterion_id) do
      nil ->
        mark(socket, %{criterion_id: criterion_id})

      check ->
        case FollowUp.clear_case_check(check, actor: socket.assigns.current_user) do
          :ok -> {:noreply, reload(socket)}
          {:error, error} -> {:noreply, put_flash(socket, :error, error_message(error))}
        end
    end
  end

  def handle_event("set_count", %{"criterion_id" => criterion_id, "value" => value}, socket) do
    case Integer.parse(String.trim(value)) do
      {n, ""} when n >= 0 -> mark(socket, %{criterion_id: criterion_id, value: n})
      _ -> {:noreply, put_flash(socket, :error, "Escribe un número.")}
    end
  end

  def handle_event("reopen", _params, socket) do
    transition(socket, &FollowUp.reopen_case(&1, %{}, opts(socket)), ok: "Caso reabierto.")
  end

  defp mark(socket, attrs) do
    attrs = Map.put(attrs, :follow_up_case_id, socket.assigns.follow_up.id)

    case FollowUp.mark_case_check(attrs, actor: socket.assigns.current_user) do
      {:ok, _check} -> {:noreply, reload(socket)}
      {:error, error} -> {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  defp existing_check(socket, criterion_id) do
    Enum.find(socket.assigns.checks, &(&1.criterion_id == criterion_id))
  end

  defp transition(socket, fun, ok: message) do
    case fun.(socket.assigns.follow_up) do
      {:ok, _case} ->
        {:noreply, socket |> put_flash(:info, message) |> reload()}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  defp opts(socket), do: [actor: socket.assigns.current_user]

  defp closure_attrs(params) do
    %{
      closure_reason_id: blank_to_nil(params["closure_reason_id"]),
      closure_note: blank_to_nil(String.trim(params["closure_note"] || ""))
    }
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp error_message(%Ash.Error.Forbidden{}), do: "No tienes permiso para hacer eso en este caso."

  defp error_message(%{errors: [first | _]}), do: Exception.message(first)
  defp error_message(_), do: "No se pudo completar la acción."

  defp reload(socket) do
    follow_up =
      FollowUp.get_follow_up_case!(socket.assigns.follow_up.id,
        actor: socket.assigns.current_user,
        load: @case_load
      )

    socket |> assign(follow_up: follow_up) |> assign_context()
  end

  # Todo lo que depende del caso y del actor: coordinación, etapas, motivos,
  # líderes elegibles y la línea de tiempo.
  defp assign_context(socket) do
    follow_up = socket.assigns.follow_up
    actor = socket.assigns.current_user

    assign(socket,
      coordinator?: coordinator?(follow_up, socket.assigns.current_profile, actor),
      stages: FollowUp.list_track_stages!(follow_up.track_id, actor: actor),
      reasons: FollowUp.list_closure_reasons!(follow_up.track_id, actor: actor),
      leaders: EligibleOwners.list(),
      criteria: CaseCriteria.evaluate(follow_up),
      checks:
        FollowUp.list_case_checks!(
          query: [filter: [follow_up_case_id: follow_up.id]],
          authorize?: false
        ),
      timeline: timeline(follow_up)
    )
  end

  defp coordinator?(_follow_up, _profile, %{admin: true}), do: true

  defp coordinator?(follow_up, profile, _actor) do
    Groups.TrackTeamMember
    |> Ash.Query.filter(
      track_id == ^follow_up.track_id and profile_id == ^profile.id and role == :coordinator
    )
    |> Ash.exists?(authorize?: false)
  end

  defp timeline(follow_up) do
    SgAdmin.Groups.Activity
    |> Ash.Query.filter(follow_up_case_id == ^follow_up.id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.load(:created_by)
    |> Ash.read!(authorize?: false)
  end

  defp progress_label(%{criterion: %{kind: kind}, current: current, target: target})
       when kind in [:attendance, :activity_count, :time_elapsed, :manual_count],
       do: "#{current} de #{target}#{if kind == :time_elapsed, do: " días", else: ""}"

  defp progress_label(_result), do: nil

  defp missing(criteria), do: Enum.filter(criteria, &(&1.criterion.required? and not &1.met?))

  defp status_label(:open), do: "Abierto"
  defp status_label(:closure_requested), do: "Cierre solicitado"
  defp status_label(:closed), do: "Cerrado"

  defp tag(%{kind: :case_opened}), do: "Caso abierto"
  defp tag(%{kind: :case_closed}), do: "Caso cerrado"
  defp tag(%{kind: :case_update}), do: "Caso"
  defp tag(%{kind: :handoff}), do: "Responsable"
  defp tag(%{kind: :stage_change}), do: "Etapa"
  defp tag(_), do: "Actividad"

  defp age_days(follow_up) do
    Date.diff(SgAdmin.LocalDate.today(), SgAdmin.LocalDate.from_utc(follow_up.opened_at))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title={@follow_up.profile.name}
      crumb={"#{@follow_up.track.name} · #{status_label(@follow_up.status)}"}
      active={:consolidation}
      back={~p"/consolidacion?ruta=#{@follow_up.track_id}"}
    >
      <div class="grid gap-4 lg:grid-cols-[1fr_340px]">
        <section class="flex flex-col gap-4">
          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <div class="flex flex-wrap items-start justify-between gap-3">
              <div>
                <.link
                  navigate={~p"/profiles/#{@follow_up.profile_id}"}
                  class="text-base font-semibold hover:text-primary"
                >
                  {@follow_up.profile.name}
                </.link>
                <div class="text-xs text-base-content/70">
                  Abierto el {EsDate.short(SgAdmin.LocalDate.from_utc(@follow_up.opened_at))} · {age_days(
                    @follow_up
                  )} días
                  <span :if={@follow_up.source_event}>
                    · {@follow_up.source_event.title}
                  </span>
                </div>
                <div :if={@follow_up.source_note} class="mt-1 text-xs text-base-content/70">
                  {@follow_up.source_note}
                </div>
              </div>
              <span
                id="case-status"
                class="rounded-full bg-base-200 px-2.5 py-1 text-[11px] font-semibold"
              >
                {status_label(@follow_up.status)}
              </span>
            </div>

            <dl class="mt-4 grid gap-3 text-[13px] sm:grid-cols-2">
              <div>
                <dt class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                  Etapa
                </dt>
                <dd>
                  <form
                    :if={@follow_up.status != :closed}
                    id="case-stage-form"
                    phx-change="set_stage"
                  >
                    <select
                      name="stage_id"
                      aria-label="Etapa"
                      class="select select-xs w-full rounded-[7px]"
                    >
                      <option
                        :for={stage <- @stages}
                        value={stage.id}
                        selected={@follow_up.stage_id == stage.id}
                      >
                        {stage.name}
                      </option>
                    </select>
                  </form>
                  <span :if={@follow_up.status == :closed}>{@follow_up.stage.name}</span>
                </dd>
              </div>
              <div>
                <dt class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                  Responsable
                </dt>
                <dd>
                  <form
                    :if={@follow_up.status != :closed}
                    id="case-owner-form"
                    phx-change="assign_owner"
                  >
                    <select
                      name="owner_id"
                      aria-label="Responsable"
                      class="select select-xs w-full rounded-[7px]"
                    >
                      <option value="">Sin asignar</option>
                      <option
                        :for={p <- @leaders}
                        value={p.id}
                        selected={@follow_up.owner_id == p.id}
                      >
                        {p.label}
                      </option>
                    </select>
                  </form>
                  <span :if={@follow_up.status == :closed}>
                    {(@follow_up.owner && @follow_up.owner.name) || "Sin asignar"}
                  </span>
                </dd>
              </div>
            </dl>
          </div>

          <div
            :if={@follow_up.status != :closed and @criteria != []}
            id="case-criteria"
            class="rounded-lg border border-base-300 bg-base-100 p-4"
          >
            <h2 class="mb-3 text-sm font-semibold">Requisitos de cierre</h2>
            <ul class="flex flex-col divide-y divide-base-200">
              <li
                :for={r <- @criteria}
                id={"criterion-#{r.criterion.id}"}
                class="flex flex-wrap items-center gap-3 py-2.5 text-[13px]"
              >
                <span
                  class={[
                    "flex size-5 flex-none items-center justify-center rounded-full text-[11px] font-bold",
                    (r.met? && "bg-success/20 text-success") || "bg-base-200 text-base-content/50"
                  ]}
                  aria-label={(r.met? && "Cumplido") || "Pendiente"}
                >
                  {(r.met? && "✓") || "·"}
                </span>
                <span class="min-w-0 flex-1">
                  {r.criterion.label}
                  <span :if={!r.criterion.required?} class="text-[11px] text-base-content/70">
                    · opcional
                  </span>
                </span>
                <span :if={progress_label(r)} class="text-xs tabular-nums text-base-content/70">
                  {progress_label(r)}
                </span>
                <button
                  :if={r.criterion.kind == :manual_check}
                  type="button"
                  phx-click="toggle_check"
                  phx-value-criterion_id={r.criterion.id}
                  class="btn btn-ghost btn-xs"
                >
                  {(r.met? && "Desmarcar") || "Marcar"}
                </button>
                <form
                  :if={r.criterion.kind == :manual_count}
                  id={"count-form-#{r.criterion.id}"}
                  phx-submit="set_count"
                  class="flex items-center gap-1"
                >
                  <input type="hidden" name="criterion_id" value={r.criterion.id} />
                  <input
                    type="number"
                    name="value"
                    min="0"
                    value={r.current}
                    aria-label={"Avance de #{r.criterion.label}"}
                    class="h-7 w-16 rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-xs"
                  />
                  <button type="submit" class="btn btn-ghost btn-xs">Guardar</button>
                </form>
              </li>
            </ul>
          </div>

          <div
            :if={
              @follow_up.status == :closed and
                @follow_up.closure_snapshot["criteria"] not in [nil, []]
            }
            id="case-closure-criteria"
            class="rounded-lg border border-base-300 bg-base-100 p-4"
          >
            <h2 class="mb-3 text-sm font-semibold">Lo que se exigía al cerrar</h2>
            <ul class="flex flex-col gap-1.5 text-[13px]">
              <li :for={item <- @follow_up.closure_snapshot["criteria"]}>
                <span class={(item["met"] && "text-success") || "text-base-content/60"}>
                  {(item["met"] && "✓") || "·"}
                </span>
                {item["label"]}
                <span :if={!item["required"]} class="text-[11px] text-base-content/70">· opcional</span>
              </li>
            </ul>
          </div>

          <div
            :if={@follow_up.status == :closed}
            id="case-closure"
            class="rounded-lg border border-base-300 bg-base-100 p-4 text-[13px]"
          >
            <div class="font-semibold">
              Cerrado: {@follow_up.closure_reason && @follow_up.closure_reason.name}
              <span :if={@follow_up.closure_snapshot["exception"]} class="font-normal">
                (por excepción)
              </span>
            </div>
            <div class="text-xs text-base-content/70">
              {EsDate.short(SgAdmin.LocalDate.from_utc(@follow_up.closed_at))}
              <span :if={@follow_up.closed_by}>· {@follow_up.closed_by.name}</span>
            </div>
            <p :if={@follow_up.closure_note} class="mt-2">{@follow_up.closure_note}</p>
            <button
              :if={@coordinator?}
              type="button"
              phx-click="reopen"
              class="btn btn-ghost btn-sm mt-3"
            >
              Reabrir
            </button>
          </div>

          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <h2 class="mb-3 text-sm font-semibold">Línea de tiempo</h2>
            <ul id="case-timeline" class="flex flex-col gap-3">
              <li :for={a <- @timeline} class="text-[13px]">
                <div class="text-[11px] text-base-content/70">
                  <span class="font-semibold">{tag(a)}</span>
                  · {EsDate.short(SgAdmin.LocalDate.from_utc(a.inserted_at))}
                  <span :if={a.created_by}>· {a.created_by.name}</span>
                </div>
                <div>{a.body}</div>
              </li>
              <li :if={@timeline == []} class="text-xs text-base-content/70">Sin movimientos.</li>
            </ul>
          </div>
        </section>

        <aside class="flex flex-col gap-4">
          <div
            :if={@follow_up.status == :open}
            id="propose-closure"
            class="rounded-lg border border-base-300 bg-base-100 p-4"
          >
            <h2 class="text-sm font-semibold">Cierre</h2>
            <p class="mt-1 text-xs text-base-content/70">
              Cuando el seguimiento esté completo, propón el cierre; la coordinación de la ruta lo revisa.
            </p>
            <p
              :if={missing(@criteria) != []}
              id="closure-missing"
              class="mt-2 text-xs text-base-content/70"
            >
              Faltan: {Enum.map_join(missing(@criteria), ", ", & &1.criterion.label)}.
            </p>
            <button
              type="button"
              phx-click="propose_closure"
              disabled={missing(@criteria) != []}
              class="btn btn-primary btn-sm mt-3"
            >
              Proponer cierre
            </button>
          </div>

          <div
            :if={@follow_up.status == :closure_requested}
            id="closure-requested"
            class="rounded-lg border border-base-300 bg-base-100 p-4"
          >
            <h2 class="text-sm font-semibold">Cierre solicitado</h2>
            <p class="mt-1 text-xs text-base-content/70">
              <span :if={@follow_up.closure_requested_by}>
                Lo propuso {@follow_up.closure_requested_by.name}.
              </span>
              Esperando a la coordinación.
            </p>
          </div>

          <div
            :if={@coordinator? and @follow_up.status == :closure_requested}
            id="approve-closure"
            class="rounded-lg border border-base-300 bg-base-100 p-4"
          >
            <h2 class="text-sm font-semibold">Revisión de la coordinación</h2>
            <form
              id="approve-closure-form"
              phx-submit="approve_closure"
              class="mt-3 flex flex-col gap-2"
            >
              <.reason_select reasons={@reasons} />
              <textarea
                name="closure_note"
                rows="2"
                placeholder="Nota (opcional)"
                class="textarea textarea-sm rounded-[7px]"
              ></textarea>
              <button type="submit" class="btn btn-primary btn-sm">Aprobar cierre</button>
            </form>
            <form id="return-form" phx-submit="return_to_owner" class="mt-4 flex flex-col gap-2">
              <textarea
                name="note"
                rows="2"
                required
                placeholder="¿Qué le falta? (obligatorio)"
                class="textarea textarea-sm rounded-[7px]"
              ></textarea>
              <button type="submit" class="btn btn-ghost btn-sm">Devolver al responsable</button>
            </form>
          </div>

          <div
            :if={@coordinator? and @follow_up.status != :closed}
            id="close-by-exception"
            class="rounded-lg border border-base-300 bg-base-100 p-4"
          >
            <h2 class="text-sm font-semibold">Cerrar por excepción</h2>
            <p class="mt-1 text-xs text-base-content/70">
              Sin esperar propuesta. Motivo y nota son obligatorios y quedan marcados en el historial.
            </p>
            <form id="exception-form" phx-submit="close_by_exception" class="mt-3 flex flex-col gap-2">
              <.reason_select reasons={@reasons} />
              <textarea
                name="closure_note"
                rows="2"
                required
                placeholder="¿Por qué se cierra así?"
                class="textarea textarea-sm rounded-[7px]"
              ></textarea>
              <button type="submit" class="btn btn-ghost btn-sm">Cerrar por excepción</button>
            </form>
          </div>
        </aside>
      </div>
    </Layouts.dashboard>
    """
  end

  attr :reasons, :list, required: true

  defp reason_select(assigns) do
    ~H"""
    <select
      name="closure_reason_id"
      aria-label="Motivo de cierre"
      class="select select-sm rounded-[7px]"
    >
      <option value="">Motivo de cierre…</option>
      <option :for={r <- @reasons} value={r.id}>{r.name}</option>
    </select>
    """
  end
end
