defmodule SgAdminWeb.CaptureLive do
  @moduledoc """
  Captura de una decisión en la celebración (`/consolidation/capture`) —
  `design_handoff_asistencia/ETAPA_10.md` §6a. Una pantalla móvil para el
  equipo de la ruta (cualquier rol) y los admins: nombre, teléfono, de qué
  celebración viene, fecha de la decisión y, si el capturista lo sabe, a
  quién le tocaría.

  Antes de crear nada busca coincidencias por teléfono y por nombre y ofrece
  abrir el caso sobre una persona que ya existe — así no se multiplican los
  duplicados que luego haya que fusionar. El caso nace sin responsable
  (cae en "Sin asignar" de la coordinación); `suggested_owner_id` es solo
  una pista.

  "Registrados hoy" permite deshacer una captura propia durante los primeros
  minutos (`FollowUpCase.undo_capture`); deshacer quita el caso, no el perfil.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.{Accounts, FollowUp, Groups}
  alias SgAdmin.Groups.Checks.ActorCapturedRecently
  alias SgAdmin.FollowUp.{EligibleOwners, FollowUpCase}
  alias SgAdminWeb.Helpers.EsDate

  @matches_limit 5

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user
    profile = socket.assigns.current_profile

    case capture_tracks(actor, profile) do
      [] ->
        {:ok,
         socket
         |> put_flash(:error, "No formas parte del equipo de ningún proceso de seguimiento.")
         |> push_navigate(to: ~p"/consolidation")}

      tracks ->
        {:ok,
         socket
         |> assign(
           page_title: "Registrar nuevo seguimiento",
           tracks: tracks,
           events: Groups.list_events!(actor: actor),
           leaders: EligibleOwners.list(),
           selected: nil,
           matches: [],
           params: initial_params(tracks),
           sources: sources_for(hd(tracks).id),
           undo_minutes: ActorCapturedRecently.window_minutes()
         )
         |> load_recent()}
    end
  end

  @impl true
  def handle_event("validate", %{"capture" => params}, socket) do
    previous = socket.assigns.params
    params = Map.merge(previous, params)
    # A source belongs to one track: switching track drops the previous pick.
    params =
      if params["track_id"] == previous["track_id"],
        do: params,
        else: Map.put(params, "source_id", "")

    {:noreply,
     socket
     |> assign(params: params, sources: sources_for(params["track_id"]))
     |> search_matches()}
  end

  def handle_event("use_profile", %{"id" => id}, socket) do
    selected = Enum.find(socket.assigns.matches, &(&1.id == id))
    {:noreply, assign(socket, selected: selected, matches: [])}
  end

  def handle_event("clear_profile", _params, socket) do
    {:noreply, socket |> assign(selected: nil) |> search_matches()}
  end

  def handle_event("save", %{"capture" => params}, socket) do
    params = Map.merge(socket.assigns.params, params)
    socket = assign(socket, params: params)

    case capture(socket.assigns.selected, params, socket.assigns.current_user) do
      {:ok, %{name: name}} ->
        {:noreply,
         socket
         |> assign(selected: nil, matches: [], params: next_params(params))
         |> put_flash(:info, "#{name} registrado. Quedó en «Sin asignar» para la coordinación.")
         |> load_recent()}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("undo", %{"id" => id}, socket) do
    with %{} = follow_up <- Enum.find(socket.assigns.recent, &(&1.id == id)),
         :ok <- FollowUp.undo_case_capture(follow_up, actor: socket.assigns.current_user) do
      {:noreply, socket |> put_flash(:info, "Registro deshecho.") |> load_recent()}
    else
      _ -> {:noreply, put_flash(socket, :error, "Ya no se puede deshacer este registro.")}
    end
  end

  # Tracks the actor can capture into: those whose team they sit on (admins:
  # all of them), and only ones with at least one active stage — a case needs
  # a first stage to start in.
  defp capture_tracks(actor, profile) do
    team_track_ids =
      FollowUp.list_track_team_members!(
        authorize?: false,
        query: [filter: [profile_id: profile.id]]
      )
      |> MapSet.new(& &1.track_id)

    [actor: actor]
    |> FollowUp.list_follow_up_tracks!()
    |> Enum.filter(&(actor.admin or MapSet.member?(team_track_ids, &1.id)))
    |> Enum.filter(&(FollowUp.list_track_stages!(&1.id, authorize?: false) != []))
  end

  defp initial_params(tracks) do
    %{
      "track_id" => hd(tracks).id,
      "first_name" => "",
      "paternal_last_name" => "",
      "phone" => "",
      "source_id" => "",
      "source_event_id" => "",
      "source_note" => "",
      "decided_on" => Date.to_iso8601(SgAdmin.LocalDate.today()),
      "suggested_owner_id" => ""
    }
  end

  # The next person usually comes from the same celebration, same day.
  defp next_params(params) do
    Map.merge(params, %{
      "first_name" => "",
      "paternal_last_name" => "",
      "phone" => "",
      "source_note" => "",
      "suggested_owner_id" => ""
    })
  end

  defp capture(selected, params, actor) do
    Ash.transact([Accounts.Profile, FollowUpCase], fn ->
      with {:ok, profile} <- person(selected, params, actor),
           {:ok, _case} <- FollowUp.open_follow_up_case(case_attrs(profile, params), actor: actor) do
        profile
      end
    end)
  end

  defp person(%{} = selected, _params, _actor), do: {:ok, selected}

  defp person(nil, params, actor) do
    Accounts.create_roster_member(
      %{
        first_name: String.trim(params["first_name"]),
        paternal_last_name: blank_to_nil(String.trim(params["paternal_last_name"])),
        phone: blank_to_nil(String.trim(params["phone"])),
        default_country_code: Groups.default_country_code()
      },
      actor: actor
    )
  end

  defp case_attrs(profile, params) do
    %{
      profile_id: profile.id,
      track_id: params["track_id"],
      source_id: blank_to_nil(params["source_id"]),
      source_event_id: blank_to_nil(params["source_event_id"]),
      source_note: blank_to_nil(String.trim(params["source_note"])),
      suggested_owner_id: blank_to_nil(params["suggested_owner_id"]),
      opened_at: decided_at(params["decided_on"])
    }
  end

  # Mediodía local (UTC-5) del día elegido: ni cae en la víspera por la zona
  # horaria ni parece una hora exacta que nadie capturó.
  defp decided_at(date_string) do
    case Date.from_iso8601(date_string || "") do
      {:ok, date} -> DateTime.new!(date, ~T[17:00:00], "Etc/UTC")
      _ -> nil
    end
  end

  defp search_matches(%{assigns: %{selected: %{}}} = socket), do: socket

  defp search_matches(socket) do
    params = socket.assigns.params
    actor = socket.assigns.current_user
    by_phone = phone_matches(params["phone"])
    by_name = name_matches(params["first_name"], params["paternal_last_name"], actor)

    matches =
      (by_phone ++ by_name)
      |> Enum.uniq_by(& &1.id)
      |> Enum.take(@matches_limit)

    assign(socket, matches: matches)
  end

  # Formato libre: compara los últimos 10 dígitos contra el teléfono guardado
  # (que viene normalizado a E.164), así "55 1234 5678" encuentra "+525512345678".
  defp phone_matches(phone) do
    digits = String.replace(phone || "", ~r/[^0-9]/, "")

    if String.length(digits) >= 7 do
      tail = String.slice(digits, -10..-1//1)

      # Sin autorizar a propósito: detectar duplicados es de toda la iglesia.
      # Solo se trae el nombre; el teléfono ajeno no se muestra (`shown_phone/1`).
      Accounts.list_profiles!(
        authorize?: false,
        query: [filter: [phone: [contains: tail]], select: [:id, :name], limit: @matches_limit]
      )
    else
      []
    end
  end

  # Vedado (`%Ash.ForbiddenField{}`) o no cargado: no hay teléfono que mostrar.
  defp shown_phone(%{phone: phone}) when is_binary(phone), do: phone
  defp shown_phone(_profile), do: nil

  defp name_matches(first, last, actor) do
    first = String.trim(first || "")
    last = String.trim(last || "")

    if String.length(first) >= 2 and String.length(last) >= 2 do
      Accounts.search_profiles_by_name!(first, last, actor: actor, limit: @matches_limit)
    else
      []
    end
  end

  defp load_recent(socket) do
    since = DateTime.add(DateTime.utc_now(), -1, :day)
    me = socket.assigns.current_profile.id

    recent =
      [actor: socket.assigns.current_user, load: [:profile, :track]]
      |> Keyword.put(:query,
        filter: [opened_by_id: me, inserted_at: [greater_than: since]],
        sort: [inserted_at: :desc]
      )
      |> FollowUp.list_follow_up_cases!()

    assign(socket, recent: recent)
  end

  defp sources_for(track_id), do: FollowUp.list_case_sources!(track_id, authorize?: false)

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp error_message(%{errors: [first | _]}), do: Exception.message(first)
  defp error_message(_), do: "No se pudo guardar el registro."

  defp undoable?(follow_up, minutes) do
    follow_up.status == :open and is_nil(follow_up.owner_id) and
      DateTime.diff(DateTime.utc_now(), follow_up.inserted_at, :minute) < minutes
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Registrar nuevo seguimiento"
      crumb="Equipo de seguimiento"
      active={:consolidation}
      back={~p"/consolidation"}
    >
      <div class="mx-auto flex max-w-xl flex-col gap-4">
        <form
          id="capture-form"
          phx-change="validate"
          phx-submit="save"
          class="flex flex-col gap-3 rounded-lg border border-base-300 bg-base-100 p-4"
        >
          <label :if={length(@tracks) > 1} class="flex flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">Proceso</span>
            <select aria-label="Proceso" name="capture[track_id]" class="select rounded-[7px]">
              <option
                :for={t <- @tracks}
                value={t.id}
                selected={@params["track_id"] == t.id}
              >
                {t.name}
              </option>
            </select>
          </label>

          <div
            :if={@selected}
            id="selected-profile"
            class="flex items-center justify-between gap-3 rounded-[7px] border border-primary/40 bg-primary/5 p-3"
          >
            <div class="min-w-0">
              <div class="truncate text-sm font-semibold">{@selected.name}</div>
              <div class="text-xs text-base-content/70">
                Persona que ya existe{(shown_phone(@selected) && " · #{shown_phone(@selected)}") || ""}
              </div>
            </div>
            <button type="button" phx-click="clear_profile" class="btn btn-ghost btn-xs">
              Cambiar
            </button>
          </div>

          <div :if={!@selected} class="grid gap-3 sm:grid-cols-2">
            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">Nombre</span>
              <input
                type="text"
                name="capture[first_name]"
                value={@params["first_name"]}
                required
                autocomplete="off"
                phx-debounce="300"
                class="h-11 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-base"
              />
            </label>
            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">Apellido</span>
              <input
                type="text"
                name="capture[paternal_last_name]"
                value={@params["paternal_last_name"]}
                autocomplete="off"
                phx-debounce="300"
                class="h-11 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-base"
              />
            </label>
            <label class="flex flex-col gap-1.5 sm:col-span-2">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">Teléfono</span>
              <input
                type="tel"
                name="capture[phone]"
                value={@params["phone"]}
                autocomplete="off"
                phx-debounce="300"
                class="h-11 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-base"
              />
            </label>
          </div>

          <div
            :if={@matches != []}
            id="capture-matches"
            class="rounded-[7px] border border-warning/50 bg-warning/10 p-3"
          >
            <div class="mb-2 text-xs font-semibold">¿Es alguna de estas personas?</div>
            <ul class="flex flex-col gap-2">
              <li :for={m <- @matches} class="flex items-center justify-between gap-3 text-sm">
                <span class="min-w-0 truncate">
                  {m.name}
                  <span :if={shown_phone(m)} class="text-xs text-base-content/70">
                    · {shown_phone(m)}
                  </span>
                </span>
                <button
                  type="button"
                  phx-click="use_profile"
                  phx-value-id={m.id}
                  class="btn btn-outline btn-xs"
                >
                  Usar esta persona
                </button>
              </li>
            </ul>
          </div>

          <label :if={@sources != []} class="flex flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Fuente
            </span>
            <select aria-label="Fuente" name="capture[source_id]" class="select rounded-[7px]">
              <option value="">—</option>
              <option :for={s <- @sources} value={s.id} selected={@params["source_id"] == s.id}>
                {s.name}
              </option>
            </select>
          </label>

          <div class="grid gap-3 sm:grid-cols-2">
            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">Evento de origen</span>
              <select
                aria-label="Evento de origen"
                name="capture[source_event_id]"
                class="select rounded-[7px]"
              >
                <option value="">—</option>
                <option
                  :for={e <- @events}
                  value={e.id}
                  selected={@params["source_event_id"] == e.id}
                >
                  {e.title}
                </option>
              </select>
            </label>
            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">Fecha de inicio</span>
              <input
                type="date"
                name="capture[decided_on]"
                value={@params["decided_on"]}
                class="h-11 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-base"
              />
            </label>
          </div>

          <label class="flex flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">Nota (opcional)</span>
            <input
              type="text"
              name="capture[source_note]"
              value={@params["source_note"]}
              autocomplete="off"
              placeholder="Vino con su hermana, prefiere visita en la tarde…"
              class="h-11 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-base"
            />
          </label>

          <label class="flex flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">¿Quién crees que le toca? (opcional)</span>
            <select
              aria-label="Responsable sugerido"
              name="capture[suggested_owner_id]"
              class="select rounded-[7px]"
            >
              <option value="">No sé</option>
              <option
                :for={l <- @leaders}
                value={l.id}
                selected={@params["suggested_owner_id"] == l.id}
              >
                {l.label}
              </option>
            </select>
            <span class="text-[11px] text-base-content/70">
              Es solo una pista: la coordinación decide quién le da seguimiento.
            </span>
          </label>

          <button type="submit" class="btn btn-primary h-11">Registrar</button>
        </form>

        <section :if={@recent != []} id="recent-captures">
          <h2 class="mb-2 text-sm font-semibold">Registrados hoy</h2>
          <ul class="flex flex-col rounded-lg border border-base-300 bg-base-100">
            <li
              :for={c <- @recent}
              id={"recent-#{c.id}"}
              class="flex items-center justify-between gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
            >
              <div class="min-w-0">
                <div class="truncate text-sm font-semibold">{c.profile.name}</div>
                <div class="text-xs text-base-content/70">
                  {c.track.name} · decisión del {EsDate.short(SgAdmin.LocalDate.from_utc(c.opened_at))}
                </div>
              </div>
              <button
                :if={undoable?(c, @undo_minutes)}
                type="button"
                phx-click="undo"
                phx-value-id={c.id}
                data-confirm="¿Deshacer este registro? La persona sigue existiendo, pero sin seguimiento."
                class="link link-hover text-sm text-base-content/70"
              >
                Deshacer
              </button>
            </li>
          </ul>
        </section>
      </div>
    </Layouts.dashboard>
    """
  end
end
