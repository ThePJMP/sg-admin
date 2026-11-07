defmodule SgAdminWeb.ConsolidationReportsLive do
  @moduledoc """
  Reportes de la semana (`/consolidation/reports`) — `ETAPA_10.md` §12, 10d.

  Para quien lleva casos: los suyos que deben reporte esta semana, con el
  checklist de criterios **ya evaluado** (asistencia, visitas…) — el líder
  solo confirma lo que el sistema no puede saber (casillas y contadores
  manuales) y añade un comentario. Entregar de nuevo en la semana corrige.

  Para la coordinación de la ruta (y admin): además, quién no ha reportado,
  por responsable.

  Qué casos deben reporte lo decide `SgAdmin.FollowUp.CaseReports`; marcar
  criterios y entregar pasan por las policies de `CaseCheck`/`CaseReport`
  (`ActorCanWorkCase`), así que la pantalla no filtra alcance por su cuenta.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.{CaseCriteria, CaseReports}
  alias SgAdminWeb.CaseComponents
  alias SgAdminWeb.Helpers.EsDate

  @impl true
  def mount(_params, _session, socket) do
    tracks =
      [actor: socket.assigns.current_user]
      |> FollowUp.list_follow_up_tracks!()
      |> Enum.reject(&is_nil(&1.report_weekday))

    {:ok, assign(socket, page_title: "Reportes de la semana", tracks: tracks)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    track =
      Enum.find(socket.assigns.tracks, &(&1.id == params["track"])) ||
        List.first(socket.assigns.tracks)

    {:noreply, socket |> assign(track: track) |> load()}
  end

  @impl true
  def handle_event("select_track", %{"track" => track_id}, socket) do
    {:noreply, push_patch(socket, to: ~p"/consolidation/reports?track=#{track_id}")}
  end

  def handle_event(
        "toggle_check",
        %{"criterion_id" => criterion_id, "case_id" => case_id},
        socket
      ) do
    actor = socket.assigns.current_user

    result =
      case existing_check(case_id, criterion_id) do
        nil ->
          FollowUp.mark_case_check(%{follow_up_case_id: case_id, criterion_id: criterion_id},
            actor: actor
          )

        check ->
          FollowUp.clear_case_check(check, actor: actor)
      end

    {:noreply, after_write(socket, result)}
  end

  def handle_event(
        "set_count",
        %{"criterion_id" => criterion_id, "case_id" => case_id, "value" => value},
        socket
      ) do
    case Integer.parse(String.trim(value)) do
      {n, ""} when n >= 0 ->
        result =
          FollowUp.mark_case_check(
            %{follow_up_case_id: case_id, criterion_id: criterion_id, value: n},
            actor: socket.assigns.current_user
          )

        {:noreply, after_write(socket, result)}

      _ ->
        {:noreply, put_flash(socket, :error, "Escribe un número.")}
    end
  end

  def handle_event("submit_report", %{"case_id" => case_id} = params, socket) do
    comment = params |> Map.get("comment", "") |> String.trim()

    result =
      FollowUp.submit_case_report(
        %{follow_up_case_id: case_id, comment: if(comment != "", do: comment)},
        actor: socket.assigns.current_user
      )

    {:noreply, after_write(socket, result, "Reporte entregado.")}
  end

  defp after_write(socket, result, ok_message \\ nil)

  defp after_write(socket, {:error, error}, _ok),
    do: put_flash(socket, :error, error_message(error))

  defp after_write(socket, _ok, nil), do: load(socket)
  defp after_write(socket, _ok, message), do: socket |> put_flash(:info, message) |> load()

  defp error_message(%Ash.Error.Forbidden{}),
    do: "No tienes permiso para hacer eso en este seguimiento."

  defp error_message(%{errors: [first | _]}), do: Exception.message(first)
  defp error_message(_), do: "No se pudo completar la acción."

  defp existing_check(case_id, criterion_id) do
    FollowUp.list_case_checks!(
      query: [filter: [follow_up_case_id: case_id, criterion_id: criterion_id]],
      authorize?: false
    )
    |> List.first()
  end

  # --- data ------------------------------------------------------------

  defp load(%{assigns: %{track: nil}} = socket) do
    assign(socket,
      coordinator?: false,
      to_deliver: [],
      delivered: [],
      delivered_count: 0,
      pending_by_owner: [],
      criteria: %{}
    )
  end

  defp load(socket) do
    actor = socket.assigns.current_user
    me = socket.assigns.current_profile.id
    track = socket.assigns.track
    coordination = coordination(actor, me, track)
    coordinator? = coordination != :none

    delivered = CaseReports.delivered(owner_id: me, track_id: track.id)
    delivered_ids = MapSet.new(delivered, & &1.follow_up_case_id)

    to_deliver =
      [owner_id: me, track_id: track.id]
      |> CaseReports.owing()
      |> Enum.reject(&MapSet.member?(delivered_ids, &1.id))

    assign(socket,
      coordinator?: coordinator?,
      to_deliver: to_deliver,
      delivered: delivered,
      criteria: CaseCriteria.evaluate_many(to_deliver),
      pending_by_owner: if(coordinator?, do: pending_by_owner(track, coordination), else: []),
      delivered_count:
        if(coordinator?,
          do:
            [track_id: track.id]
            |> CaseReports.delivered()
            |> Enum.count(&covered?(coordination, &1.follow_up_case_id)),
          else: 0
        )
    )
  end

  # What the coordination of this route covers: `:all`, `:none`, or the ids of
  # the cases of the networks the actor coordinates.
  defp coordination(%{admin: true}, _profile_id, _track), do: :all

  defp coordination(actor, profile_id, track) do
    case SgAdmin.FollowUp.TeamScope.coverage(profile_id, [:coordinator])[track.id] do
      nil ->
        :none

      :all ->
        :all

      _networks ->
        cases =
          FollowUp.list_follow_up_cases!(actor: actor, query: [filter: [track_id: track.id]])

        {:cases, SgAdmin.FollowUp.TeamScope.coordinated_case_ids(profile_id, cases)}
    end
  end

  defp covered?(:all, _case_id), do: true
  defp covered?({:cases, ids}, case_id), do: MapSet.member?(ids, case_id)
  defp covered?(:none, _case_id), do: false

  defp pending_by_owner(track, coordination) do
    [track_id: track.id]
    |> CaseReports.pending()
    |> Enum.filter(&covered?(coordination, &1.id))
    |> Enum.group_by(&(&1.owner && &1.owner.name))
    |> Enum.sort_by(fn {name, _} -> name || "" end)
  end

  # --- rendering helpers ---------------------------------------------

  @weekday_names ~w(lunes martes miércoles jueves viernes sábado domingo)

  defp due_label(track) do
    due = CaseReports.due_on(SgAdmin.LocalDate.today(), track.report_weekday)
    "#{Enum.at(@weekday_names, track.report_weekday - 1)} #{EsDate.short(due)}"
  end

  defp due?(follow_up), do: CaseReports.due?(follow_up, SgAdmin.LocalDate.today())

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Reportes de la semana"
      active={:consolidation}
      back={~p"/consolidation"}
    >
      <:controls>
        <form :if={length(@tracks) > 1} phx-change="select_track" id="track-form">
          <select aria-label="Proceso" name="track" class="select select-sm rounded-[7px]">
            <option :for={t <- @tracks} value={t.id} selected={@track && @track.id == t.id}>
              {t.name}
            </option>
          </select>
        </form>
      </:controls>

      <.link
        navigate={~p"/consolidation"}
        class="text-xs font-semibold text-base-content/70 hover:text-primary"
      >
        ← Casos
      </.link>

      <p :if={!@track} id="no-report-tracks" class="py-10 text-center text-sm text-base-content/70">
        Ningún proceso pide reportes todavía. Se activan desde Administración → Procesos de seguimiento.
      </p>

      <div :if={@track} class="mt-3 flex flex-col gap-6">
        <p class="text-[13px] text-base-content/70">
          «{@track.name}» pide el reporte cada semana, a más tardar el {due_label(@track)}.
        </p>

        <section id="to-deliver" class="flex flex-col gap-3">
          <h2 class="text-sm font-semibold">Por entregar ({length(@to_deliver)})</h2>
          <p :if={@to_deliver == []} class="text-sm text-base-content/70">
            No tienes reportes por entregar esta semana.
          </p>

          <div
            :for={follow_up <- @to_deliver}
            id={"report-case-#{follow_up.id}"}
            class="rounded-lg border border-base-300 bg-base-100 p-4"
          >
            <div class="mb-2 flex flex-wrap items-center justify-between gap-2">
              <.link
                navigate={~p"/consolidation/cases/#{follow_up.id}"}
                class="text-sm font-semibold hover:text-primary"
              >
                {follow_up.profile.name}
              </.link>
              <span class="text-xs text-base-content/70">
                {(follow_up.stage && follow_up.stage.name) || "Sin paso"}
                <span :if={!due?(follow_up)}>· vence el {due_label(@track)}</span>
              </span>
            </div>

            <CaseComponents.criteria_list
              :if={Map.get(@criteria, follow_up.id, []) != []}
              criteria={Map.fetch!(@criteria, follow_up.id)}
              case_id={follow_up.id}
              scope={follow_up.id}
            />

            <form
              id={"report-form-#{follow_up.id}"}
              phx-submit="submit_report"
              class="mt-3 flex flex-col gap-2"
            >
              <input type="hidden" name="case_id" value={follow_up.id} />
              <textarea
                name="comment"
                rows="2"
                maxlength="1000"
                placeholder="Comentario (opcional)"
                class="w-full rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-2 text-[13px]"
              ></textarea>
              <button type="submit" class="btn btn-primary btn-sm self-start">
                Entregar reporte
              </button>
            </form>
          </div>
        </section>

        <section :if={@delivered != []} id="delivered" class="flex flex-col gap-2">
          <h2 class="text-sm font-semibold">Entregados esta semana ({length(@delivered)})</h2>
          <div
            :for={report <- @delivered}
            id={"report-#{report.id}"}
            class="rounded-lg border border-base-300 bg-base-100 px-4 py-3 text-[13px]"
          >
            <span class="font-semibold">{report.follow_up_case.profile.name}</span>
            <span class="text-base-content/70">
              · {EsDate.short(SgAdmin.LocalDate.from_utc(report.submitted_at))}
            </span>
            <p :if={report.comment} class="mt-1 text-base-content/80">{report.comment}</p>
          </div>
        </section>

        <section :if={@coordinator?} id="coordination" class="flex flex-col gap-2">
          <h2 class="text-sm font-semibold">Coordinación de la ruta</h2>
          <p class="text-[13px] text-base-content/70">
            {@delivered_count} {(@delivered_count == 1 && "reporte entregado") ||
              "reportes entregados"} esta semana.
          </p>

          <p :if={@pending_by_owner == []} id="nobody-missing" class="text-sm text-base-content/70">
            Nadie debe reporte por ahora.
          </p>

          <div
            :for={{owner, cases} <- @pending_by_owner}
            class="rounded-lg border border-base-300 bg-base-100 px-4 py-3 text-[13px]"
          >
            <div class="mb-1 font-semibold">
              {owner || "Sin responsable"}
              <span class="font-normal text-base-content/70">· sin reporte ({length(cases)})</span>
            </div>
            <ul class="flex flex-col gap-0.5">
              <li :for={follow_up <- cases}>
                <.link navigate={~p"/consolidation/cases/#{follow_up.id}"} class="link link-hover">
                  {follow_up.profile.name}
                </.link>
              </li>
            </ul>
          </div>
        </section>
      </div>
    </Layouts.dashboard>
    """
  end
end
