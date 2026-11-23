defmodule SgAdminWeb.Components.ContactPanel do
  @moduledoc """
  The one way to contact someone and to leave a note, visit or reminder about
  them, shared by Hoy, Alertas and the profile page so the three behave the same:

    * **WhatsApp** and **Llamar** act *and* log in one tap (`quick`), and the row
      then reads «✓ Llamada · 1 nov · Deshacer».
    * Everything else goes through the same form: type chips (Nota / Llamada /
      Visita / Mensaje / Recordar), the day in chips, who took part, and
      «Guardar». Each entry point just opens it with a type already chosen.

  It owns the form state and the writes. When something changes it tells the
  parent LiveView with `{:contact_panel, event}`; the parent only has to call
  `handle_message/2` and reload what it shows.

  Assigns: `id`, `profile` (needs `:id`, `:name`, `:first_name`, `:phone`),
  `actor`, `current_profile`, `group_name`, `contact` (the person's recent
  contact `Activity`, or `nil`), `variant` (`:triage` — Hoy/Alertas — or
  `:profile`, which shows the four explicit buttons), `assignable_leaders`,
  `template` (the WhatsApp message, `:follow_up` by default), `follow_up_case`
  (the person's open case, if the screen knows it: what is logged from here is
  then linked to it, so the case timeline and its criteria see the same fact).

  A call or visit can be marked as *not reaching* the person («No contestó» /
  «No estaba»): it stays on the timeline as an attempt but is not a contact — it
  does not silence the alert nor count toward a case's closure criteria.
  """
  use SgAdminWeb, :live_component

  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.MessageDraft
  alias SgAdmin.LocalDate
  alias SgAdmin.RateLimiter
  alias SgAdminWeb.ContactLinks
  alias SgAdminWeb.Helpers.EsDate

  @kinds ~w(note call visit message task)
  @draft_failed "No pude sugerir un mensaje ahora. Usa la plantilla."
  @draft_limit "Llegaste al límite de sugerencias por ahora. Usa la plantilla."
  @draft_tag "WhatsApp (sugerido con IA) · "
  @kind_chips [
    note: "Nota",
    call: "Llamada",
    visit: "Visita",
    message: "Mensaje",
    task: "Recordar"
  ]
  @contact_kinds [:call, :visit, :message]
  @attempt_text "Quedó anotado como intento. No cuenta como contacto: la persona sigue en la lista."

  @doc "Turns a `{:contact_panel, event}` message into the matching flash."
  def handle_message({:contact_panel, {:logged, %{outcome: :not_reached}}}, socket),
    do: Phoenix.LiveView.put_flash(socket, :info, @attempt_text)

  def handle_message({:contact_panel, {:logged, %{kind: kind}}}, socket),
    do: Phoenix.LiveView.put_flash(socket, :info, logged_text(kind))

  def handle_message({:contact_panel, {:not_reached, _activity}}, socket),
    do: Phoenix.LiveView.put_flash(socket, :info, @attempt_text)

  def handle_message({:contact_panel, :undone}, socket),
    do: Phoenix.LiveView.put_flash(socket, :info, "Contacto deshecho.")

  def handle_message({:contact_panel, {:error, text}}, socket),
    do: Phoenix.LiveView.put_flash(socket, :error, text)

  defp logged_text(:note), do: "Nota guardada."
  defp logged_text(:task), do: "Recordatorio creado."
  defp logged_text(_contact), do: "Contacto registrado."

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       open?: false,
       kind: :call,
       outcome: :reached,
       day: :today,
       due: :tomorrow,
       extras: %{},
       results: [],
       searching?: false,
       draft: nil,
       draft_variant: 1
     )}
  end

  @impl true
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:variant, fn -> :triage end)
     |> assign_new(:contact, fn -> nil end)
     |> assign_new(:assignable_leaders, fn -> [] end)
     |> assign_new(:template, fn -> :follow_up end)
     |> assign_new(:group_name, fn -> nil end)
     |> assign_new(:follow_up_case, fn -> nil end)
     |> assign_ai()}
  end

  # «Sugerir mensaje» solo en la pantalla del caso y con llave de API.
  defp assign_ai(socket),
    do: assign(socket, :ai?, SgAdmin.AI.enabled?() and socket.assigns.follow_up_case != nil)

  @impl true
  def handle_event("open", %{"kind" => kind}, socket) when kind in @kinds do
    {:noreply,
     assign(socket,
       open?: true,
       kind: String.to_existing_atom(kind),
       outcome: :reached,
       day: :today,
       due: :tomorrow,
       extras: %{},
       results: [],
       searching?: false
     )}
  end

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, open?: false)}

  # --- Mensaje sugerido con IA (docs/PLAN_MENSAJE_SUGERIDO_IA.md) -------------

  def handle_event("suggest", _params, %{assigns: %{ai?: true}} = socket),
    do: {:noreply, request_draft(assign(socket, draft_variant: 1))}

  def handle_event("suggest-again", _params, %{assigns: %{ai?: true}} = socket),
    do: {:noreply, request_draft(update(socket, :draft_variant, &(&1 + 1)))}

  def handle_event("draft-change", %{"draft" => text}, socket),
    do: {:noreply, assign(socket, draft: {:ok, text})}

  def handle_event("draft-cancel", _params, socket), do: {:noreply, assign(socket, draft: nil)}

  def handle_event("change", params, socket) do
    {:noreply,
     assign(socket,
       kind: pick(params["kind"], @kinds, socket.assigns.kind),
       outcome: pick(params["outcome"], ~w(reached not_reached), socket.assigns.outcome),
       day: pick(params["day"], ~w(today yesterday other), socket.assigns.day),
       due: pick(params["due"], ~w(tomorrow saturday week other), socket.assigns.due)
     )}
  end

  # Chips are server-tracked (not checkboxes) so a re-render can't drop a pick.
  def handle_event("toggle-participant", %{"id" => id, "name" => name}, socket) do
    extras =
      case socket.assigns.extras do
        %{^id => _} = extras -> Map.delete(extras, id)
        extras -> Map.put(extras, id, name)
      end

    {:noreply, assign(socket, extras: extras, results: [])}
  end

  def handle_event("show-search", _params, socket),
    do: {:noreply, assign(socket, searching?: !socket.assigns.searching?)}

  def handle_event("search-participant", %{"participant_query" => q}, socket),
    do: {:noreply, assign(socket, results: search_participants(q, socket.assigns))}

  # WhatsApp / Llamar: the browser follows the link, this logs it.
  def handle_event("quick", %{"kind" => kind, "body" => body}, socket)
      when kind in ~w(call message) do
    {:noreply,
     log(
       socket,
       with_case(socket, %{
         kind: String.to_existing_atom(kind),
         profile_id: socket.assigns.profile.id,
         body: body
       })
     )}
  end

  # «No contestó» / «No estaba» right after the one-tap Llamar: it was an attempt.
  def handle_event("not-reached", _params, %{assigns: %{contact: %{id: id}}} = socket) do
    actor = socket.assigns.actor

    with {:ok, activity} <- FollowUp.get_activity(id, actor: actor),
         {:ok, activity} <-
           FollowUp.set_activity_outcome(activity, %{outcome: :not_reached}, actor: actor) do
      send(self(), {:contact_panel, {:not_reached, activity}})
    else
      _ -> send(self(), {:contact_panel, {:error, "No se pudo actualizar."}})
    end

    {:noreply, socket}
  end

  def handle_event("not-reached", _params, socket), do: {:noreply, socket}

  def handle_event("undo", _params, %{assigns: %{contact: %{id: id}}} = socket) do
    actor = socket.assigns.actor

    with {:ok, activity} <- FollowUp.get_activity(id, actor: actor),
         :ok <- FollowUp.destroy_activity(activity, actor: actor) do
      send(self(), {:contact_panel, :undone})
    else
      _ -> send(self(), {:contact_panel, {:error, "No se pudo deshacer."}})
    end

    {:noreply, socket}
  end

  def handle_event("undo", _params, socket), do: {:noreply, socket}

  def handle_event("save", params, socket) do
    kind = pick(params["kind"], @kinds, socket.assigns.kind)
    body = params["body"] |> to_string() |> String.trim()

    cond do
      kind in [:note, :task] and body == "" ->
        send(self(), {:contact_panel, {:error, "Escribe algo antes de guardar."}})
        {:noreply, socket}

      kind == :task ->
        {:noreply, save_task(socket, body, params)}

      true ->
        {:noreply, save_log(socket, kind, body, params)}
    end
  end

  defp save_log(socket, kind, body, params) do
    attrs =
      %{kind: kind, profile_id: socket.assigns.profile.id}
      |> put_unless_blank(:body, body)
      |> put_unless_blank(:occurred_on, occurred_on(params))
      |> then(&if kind in [:call, :visit], do: Map.put(&1, :outcome, outcome(params)), else: &1)
      |> then(&with_case(socket, &1))
      |> then(fn attrs ->
        if kind in @contact_kinds,
          do: Map.put(attrs, :participant_ids, participant_ids(socket)),
          else: attrs
      end)

    log(socket, attrs)
  end

  defp save_task(socket, body, params) do
    attrs =
      %{body: body, profile_id: socket.assigns.profile.id}
      |> put_unless_blank(:due_on, due_on(params))
      |> put_unless_blank(:assigned_to_id, params["assigned_to_id"])
      |> then(&with_case(socket, &1))

    case FollowUp.add_activity_task(attrs, actor: socket.assigns.actor) do
      {:ok, activity} -> done(socket, activity)
      {:error, _} -> failed(socket, "No se pudo crear el recordatorio.")
    end
  end

  @impl true
  def handle_async(:draft, {:ok, {:ok, text}}, socket),
    do: {:noreply, assign(socket, draft: {:ok, text})}

  def handle_async(:draft, _result, socket),
    do: {:noreply, assign(socket, draft: {:error, @draft_failed})}

  defp log(socket, attrs) do
    case FollowUp.log_activity(attrs, actor: socket.assigns.actor) do
      {:ok, activity} -> done(socket, activity)
      {:error, _} -> failed(socket, "No se pudo registrar.")
    end
  end

  defp done(socket, activity) do
    send(self(), {:contact_panel, {:logged, activity}})
    assign(socket, open?: false, draft: nil)
  end

  # El contexto se arma aquí (proceso del LiveView, con BD); a `start_async`
  # solo va la llamada HTTP.
  defp request_draft(socket) do
    %{actor: actor, follow_up_case: follow_up, draft_variant: variant} = socket.assigns
    {limit, window} = SgAdmin.AI.rate_limit()

    with true <- RateLimiter.check({:ai_draft, actor.id}, limit, window),
         {:ok, draft} <- MessageDraft.prepare(follow_up, actor) do
      socket
      |> assign(draft: :loading)
      |> start_async(:draft, fn -> MessageDraft.generate(draft, variant: variant) end)
    else
      false -> assign(socket, draft: {:error, @draft_limit})
      _error -> assign(socket, draft: {:error, @draft_failed})
    end
  end

  defp failed(socket, text) do
    send(self(), {:contact_panel, {:error, text}})
    socket
  end

  defp participant_ids(socket),
    do: [socket.assigns.current_profile.id | Map.keys(socket.assigns.extras)]

  defp pick(value, allowed, current) do
    if value in allowed, do: String.to_existing_atom(value), else: current
  end

  defp put_unless_blank(map, _key, value) when value in [nil, ""], do: map
  defp put_unless_blank(map, key, value), do: Map.put(map, key, value)

  defp outcome(%{"outcome" => "not_reached"}), do: :not_reached
  defp outcome(_params), do: :reached

  defp with_case(%{assigns: %{follow_up_case: %{id: id}}}, attrs),
    do: Map.put(attrs, :follow_up_case_id, id)

  defp with_case(_socket, attrs), do: attrs

  defp occurred_on(%{"day" => "yesterday"}), do: Date.add(LocalDate.today(), -1)
  defp occurred_on(%{"day" => "other", "occurred_on" => day}), do: day
  defp occurred_on(_params), do: nil

  defp due_on(%{"due" => "tomorrow"}), do: Date.add(LocalDate.today(), 1)
  defp due_on(%{"due" => "week"}), do: Date.add(LocalDate.today(), 7)
  defp due_on(%{"due" => "saturday"}), do: next_saturday(LocalDate.today())
  defp due_on(%{"due" => "other", "due_on" => day}), do: day
  defp due_on(_params), do: nil

  # The coming Saturday, never today.
  defp next_saturday(today) do
    days = rem(6 - Date.day_of_week(today) + 7, 7)
    Date.add(today, if(days == 0, do: 7, else: days))
  end

  # Anyone with a login (church staff can join a visit without belonging to
  # the group); same pool `ParticipantsInScope` accepts.
  defp search_participants(q, assigns) do
    q = String.trim(q)

    if String.length(q) < 2 do
      []
    else
      require Ash.Query
      pattern = "%" <> String.replace(q, ~w(% _ \\), &("\\" <> &1)) <> "%"
      taken = [assigns.current_profile.id | Map.keys(assigns.extras)]

      SgAdmin.Accounts.Profile
      |> Ash.Query.filter(
        not is_nil(user_id) and id not in ^taken and fragment("? ILIKE ?", name, ^pattern)
      )
      |> Ash.Query.sort(:name)
      |> Ash.Query.limit(5)
      |> Ash.Query.select([:id, :name])
      |> Ash.read!(actor: assigns.actor)
    end
  end

  # --- view ---------------------------------------------------------------

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :phone?, is_binary(assigns.profile.phone))

    ~H"""
    <div id={@id} class="flex flex-col gap-2">
      <.form_view :if={@open?} {assigns} />
      <.logged_view :if={!@open? && @contact} {assigns} />
      <.entry_view :if={!@open? && !@contact} {assigns} />
    </div>
    """
  end

  defp logged_view(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-2">
      <span class="inline-flex min-h-9 items-center rounded-[8px] border border-base-300 bg-base-200 px-3 text-xs font-semibold text-base-content/70">
        ✓ {kind_label(@contact.kind)} · {EsDate.short(@contact.occurred_on)}
      </span>
      <button
        :if={@contact.kind in [:call, :visit]}
        type="button"
        phx-click="not-reached"
        phx-target={@myself}
        class="link inline-flex min-h-9 items-center text-xs text-base-content/70"
      >
        {not_reached_label(@contact.kind)}
      </button>
      <button
        type="button"
        phx-click="undo"
        phx-target={@myself}
        class="link inline-flex min-h-9 items-center text-xs text-base-content/70"
      >
        Deshacer
      </button>
    </div>
    """
  end

  defp entry_view(%{variant: :profile} = assigns) do
    ~H"""
    <.quick_row :if={@phone?} {assigns} />
    <div class="flex flex-wrap gap-2">
      <button
        :for={
          {kind, label} <- [
            {"note", "Agregar una nota"},
            {"call", "Registrar una llamada"},
            {"visit", "Registrar una visita"},
            {"task", "Dejar un recordatorio"}
          ]
        }
        type="button"
        phx-click="open"
        phx-value-kind={kind}
        phx-target={@myself}
        class="min-h-11 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-[13px] font-semibold hover:bg-base-200"
      >
        {label}
      </button>
    </div>
    """
  end

  defp entry_view(assigns) do
    ~H"""
    <.quick_row :if={@phone?} {assigns} />
    <.draft_view :if={@phone? && @ai?} {assigns} />
    <p :if={!@phone?} class="text-xs text-base-content/70">Sin teléfono registrado.</p>
    <button
      :if={!@phone?}
      type="button"
      phx-click="open"
      phx-value-kind="call"
      phx-target={@myself}
      class="btn btn-primary min-h-11 rounded-[9px]"
    >
      Anotar contacto
    </button>
    <div class="flex flex-wrap items-center gap-x-4">
      <button
        :if={@phone?}
        type="button"
        phx-click="open"
        phx-value-kind="call"
        phx-target={@myself}
        class={link_class()}
      >
        Anotar otro contacto
      </button>
      <button
        type="button"
        phx-click="open"
        phx-value-kind="task"
        phx-target={@myself}
        class={link_class()}
      >
        Dejar un recordatorio
      </button>
    </div>
    """
  end

  defp link_class,
    do: "link inline-flex min-h-9 items-center whitespace-nowrap text-xs text-base-content/70"

  defp quick_row(assigns) do
    ~H"""
    <div class="flex gap-2">
      <a
        id={"#{@id}-wa"}
        href={
          ContactLinks.whatsapp(@profile.phone, @template, %{
            name: @profile.first_name || @profile.name,
            leader: @current_profile.name,
            group: @group_name || "tu grupo"
          })
        }
        target="_blank"
        rel="noopener noreferrer"
        phx-click="quick"
        phx-value-kind="message"
        phx-value-body={"WhatsApp · #{ContactLinks.template(@template)}"}
        phx-target={@myself}
        class="btn btn-primary min-h-11 flex-1 rounded-[9px]"
      >
        WhatsApp
      </a>
      <a
        id={"#{@id}-call"}
        href={"tel:#{@profile.phone}"}
        phx-click="quick"
        phx-value-kind="call"
        phx-value-body="Llamada"
        phx-target={@myself}
        class="btn min-h-11 flex-1 rounded-[9px]"
      >
        Llamar
      </a>
    </div>
    """
  end

  defp draft_view(%{draft: {:ok, text}} = assigns) do
    assigns = assign(assigns, text: text, draft_tag: @draft_tag)

    ~H"""
    <form
      id={"#{@id}-draft"}
      phx-change="draft-change"
      phx-submit="draft-change"
      phx-target={@myself}
      class="flex flex-col gap-2 rounded-[9px] border border-base-300 bg-base-200/50 p-3"
    >
      <label for={"#{@id}-draft-text"} class="text-[11px] font-semibold text-base-content/70">
        ✨ Sugerido con IA. Revísalo antes de enviarlo.
      </label>
      <textarea
        id={"#{@id}-draft-text"}
        name="draft"
        rows="4"
        maxlength="1000"
        phx-debounce="300"
        class="textarea w-full rounded-[7px] text-[14px] leading-snug"
      >{@text}</textarea>
      <div class="flex flex-wrap items-center gap-2">
        <a
          id={"#{@id}-draft-wa"}
          href={ContactLinks.whatsapp_text(@profile.phone, @text)}
          target="_blank"
          rel="noopener noreferrer"
          phx-click="quick"
          phx-value-kind="message"
          phx-value-body={@draft_tag <> @text}
          phx-target={@myself}
          class="btn btn-primary min-h-11 flex-1 rounded-[9px]"
        >
          Abrir en WhatsApp
        </a>
        <button
          id={"#{@id}-draft-again"}
          type="button"
          phx-click="suggest-again"
          phx-target={@myself}
          class="btn min-h-11 rounded-[9px]"
        >
          Otra versión
        </button>
        <button
          id={"#{@id}-draft-cancel"}
          type="button"
          phx-click="draft-cancel"
          phx-target={@myself}
          class={link_class()}
        >
          Cancelar
        </button>
      </div>
    </form>
    """
  end

  defp draft_view(%{draft: :loading} = assigns) do
    ~H"""
    <p id={"#{@id}-draft-loading"} class="text-xs text-base-content/70" aria-live="polite">
      ✨ Redactando una sugerencia…
    </p>
    """
  end

  defp draft_view(assigns) do
    ~H"""
    <p
      :if={match?({:error, _}, @draft)}
      id={"#{@id}-draft-error"}
      class="text-xs text-error"
      role="status"
    >
      {elem(@draft, 1)}
    </p>
    <button
      id={"#{@id}-suggest"}
      type="button"
      phx-click="suggest"
      phx-target={@myself}
      class="btn btn-ghost min-h-11 rounded-[9px] border border-base-300"
    >
      ✨ Sugerir mensaje
    </button>
    """
  end

  defp form_view(assigns) do
    assigns = assign(assigns, :kind_chips, @kind_chips)

    ~H"""
    <form
      id={"#{@id}-form"}
      phx-change="change"
      phx-submit="save"
      phx-target={@myself}
      class="flex flex-col gap-3"
    >
      <div class="flex gap-0.5 rounded-[9px] bg-base-300/60 p-0.5">
        <label :for={{key, label} <- @kind_chips} class="flex-1 cursor-pointer">
          <input
            type="radio"
            name="kind"
            value={key}
            checked={@kind == key}
            class="peer sr-only"
          />
          <span class="flex min-h-10 items-center justify-center rounded-[7px] px-1 text-[13px] font-semibold text-base-content/70 peer-checked:bg-base-100 peer-checked:text-base-content peer-checked:shadow-sm peer-focus-visible:ring-2 peer-focus-visible:ring-primary">
            {label}
          </span>
        </label>
      </div>
      <p class="-mt-1 text-xs text-base-content/70">{kind_hint(@kind)}</p>

      <fieldset :if={@kind in [:call, :visit, :message]} class="flex flex-col gap-1.5">
        <legend class="mb-1 text-[11px] font-semibold text-base-content/70">¿Cuándo fue?</legend>
        <div class="flex flex-wrap gap-1.5">
          <.chip
            :for={{value, label} <- [today: "Hoy", yesterday: "Ayer", other: "Otra fecha"]}
            name="day"
            value={value}
            checked={@day == value}
            label={label}
          />
        </div>
        <input
          :if={@day == :other}
          id={"#{@id}-date"}
          phx-update="ignore"
          type="date"
          name="occurred_on"
          value={LocalDate.today()}
          max={LocalDate.today()}
          aria-label="Día en que ocurrió"
          class="input input-sm w-fit rounded-[7px]"
        />
      </fieldset>

      <fieldset :if={@kind in [:call, :visit]} class="flex flex-col gap-1.5">
        <legend class="mb-1 text-[11px] font-semibold text-base-content/70">
          {outcome_legend(@kind)}
        </legend>
        <div class="flex flex-wrap gap-1.5">
          <.chip
            :for={{value, label} <- outcome_chips(@kind)}
            name="outcome"
            value={value}
            checked={@outcome == value}
            label={label}
          />
        </div>
      </fieldset>

      <fieldset :if={@kind == :task} class="flex flex-col gap-1.5">
        <legend class="mb-1 text-[11px] font-semibold text-base-content/70">¿Para cuándo?</legend>
        <div class="flex flex-wrap gap-1.5">
          <.chip
            :for={
              {value, label} <- [
                tomorrow: "Mañana",
                saturday: "El sábado",
                week: "En una semana",
                other: "Otra fecha"
              ]
            }
            name="due"
            value={value}
            checked={@due == value}
            label={label}
          />
        </div>
        <input
          :if={@due == :other}
          id={"#{@id}-due-date"}
          phx-update="ignore"
          type="date"
          name="due_on"
          min={Date.add(LocalDate.today(), 1)}
          aria-label="Fecha del recordatorio"
          class="input input-sm w-fit rounded-[7px]"
        />
      </fieldset>

      <%!-- phx-update="ignore": chips and searches re-render this form and must not wipe what was typed --%>
      <textarea
        id={"#{@id}-body"}
        phx-update="ignore"
        name="body"
        rows="3"
        placeholder="¿Qué pasó? ¿Qué sigue?"
        aria-label="Detalle"
        class="w-full rounded-[8px] border border-base-300 bg-base-100 px-3 py-2 text-sm"
      ></textarea>

      <label :if={@kind == :task && @assignable_leaders != []} class="flex flex-col gap-1">
        <span class="text-[11px] font-semibold text-base-content/70">Quién se encarga</span>
        <select name="assigned_to_id" class="select select-sm w-full rounded-[7px]">
          <option value="">Yo mismo</option>
          <option :for={p <- @assignable_leaders} value={p.id}>{p.name}</option>
        </select>
      </label>

      <fieldset :if={@kind in [:call, :visit, :message]} class="flex flex-wrap items-center gap-1.5">
        <legend class="mb-1 text-[11px] font-semibold text-base-content/70">Participó</legend>
        <span class="inline-flex min-h-10 items-center rounded-full border border-primary bg-primary px-3.5 text-[13px] font-semibold text-primary-content">
          ✓ Yo mismo
        </span>
        <.participant_chip
          :for={p <- participant_chips(@current_profile, @assignable_leaders, @extras)}
          person={p}
          on?={Map.has_key?(@extras, p.id)}
          target={@myself}
        />
        <button
          type="button"
          phx-click="show-search"
          phx-target={@myself}
          class="inline-flex min-h-10 items-center rounded-full border border-base-300 px-3.5 text-[13px] font-semibold text-base-content/70"
        >
          + Otra persona
        </button>
        <input
          :if={@searching?}
          id={"#{@id}-query"}
          type="search"
          name="participant_query"
          phx-change="search-participant"
          phx-target={@myself}
          phx-debounce="300"
          autocomplete="off"
          placeholder="Buscar por nombre"
          aria-label="Buscar persona para añadir como participante"
          class="min-h-10 w-full rounded-full border border-base-300 bg-base-100 px-3.5 text-[13px]"
        />
        <div :if={@results != []} class="flex w-full flex-wrap gap-1.5">
          <.participant_chip :for={p <- @results} person={p} on?={false} target={@myself} />
        </div>
      </fieldset>

      <div class="flex gap-2">
        <button type="submit" class="btn btn-primary min-h-11 flex-1 rounded-[9px]">
          Guardar {save_label(@kind)}
        </button>
        <button
          type="button"
          phx-click="cancel"
          phx-target={@myself}
          class="btn min-h-11 rounded-[9px]"
        >
          Cancelar
        </button>
      </div>
    </form>
    """
  end

  attr :name, :string, required: true
  attr :value, :atom, required: true
  attr :checked, :boolean, required: true
  attr :label, :string, required: true

  defp chip(assigns) do
    ~H"""
    <label class="cursor-pointer">
      <input type="radio" name={@name} value={@value} checked={@checked} class="peer sr-only" />
      <span class="inline-flex min-h-10 items-center rounded-full border border-base-300 px-3.5 text-[13px] font-semibold text-base-content/70 peer-checked:border-primary peer-checked:bg-primary peer-checked:text-primary-content peer-focus-visible:ring-2 peer-focus-visible:ring-primary">
        {@label}
      </span>
    </label>
    """
  end

  attr :person, :map, required: true
  attr :on?, :boolean, required: true
  attr :target, :any, required: true

  defp participant_chip(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="toggle-participant"
      phx-value-id={@person.id}
      phx-value-name={@person.name}
      phx-target={@target}
      aria-pressed={to_string(@on?)}
      class={[
        "inline-flex min-h-10 items-center rounded-full border px-3.5 text-[13px] font-semibold",
        (@on? && "border-primary bg-primary text-primary-content") ||
          "border-base-300 text-base-content/70"
      ]}
    >
      {(@on? && "✓ ") || ""}{@person.name}
    </button>
    """
  end

  # Leaders of the actor's tree first, then picked outsiders (found by search).
  defp participant_chips(me, leaders, extras) do
    leaders = Enum.reject(leaders, &(&1.id == me.id))
    known = MapSet.new(leaders, & &1.id)
    outsiders = for {id, name} <- extras, id not in known, do: %{id: id, name: name}
    leaders ++ Enum.sort_by(outsiders, & &1.name)
  end

  defp outcome_legend(:call), do: "¿Contestó?"
  defp outcome_legend(:visit), do: "¿La encontraste?"

  defp outcome_chips(:call), do: [reached: "Sí", not_reached: "No contestó"]
  defp outcome_chips(:visit), do: [reached: "Sí", not_reached: "No estaba"]

  defp not_reached_label(:call), do: "No contestó"
  defp not_reached_label(:visit), do: "No estaba"

  defp kind_label(:call), do: "Llamada"
  defp kind_label(:visit), do: "Visita"
  defp kind_label(:message), do: "Mensaje"
  defp kind_label(_kind), do: "Contacto"

  defp save_label(:note), do: "nota"
  defp save_label(:call), do: "llamada"
  defp save_label(:visit), do: "visita"
  defp save_label(:message), do: "mensaje"
  defp save_label(:task), do: "recordatorio"

  defp kind_hint(:note), do: "Un apunte sobre la persona."
  defp kind_hint(:call), do: "Una llamada que ya hiciste."

  defp kind_hint(:visit),
    do: "Una visita que ya hiciste. Para acordarte de una futura, usa «Recordar»."

  defp kind_hint(:message), do: "Un mensaje que ya enviaste."
  defp kind_hint(:task), do: "Algo que quieres hacer después. Aparece en Pendientes y en Hoy."
end
