defmodule SgAdminWeb.HomeComponents do
  @moduledoc """
  Pieces of `SgAdminWeb.HomeLive` ("Hoy"): the panel header controls, the home
  of a user with no groups and the two personal cards — pending tasks and
  recent activities. Events (`phx-click`, `phx-change`) go to the parent.
  """
  use SgAdminWeb, :html
  alias Phoenix.LiveView.JS

  alias SgAdminWeb.Helpers.EsDate
  alias SgAdminWeb.HomeMetricsComponents

  @doc "Event picker, period picker and the «Pasar lista» link of the panel header."
  attr :panel, :map, required: true
  attr :view, :atom, required: true
  attr :cta_path, :string, default: nil
  attr :cta_done, :map, default: nil

  def controls(assigns) do
    ~H"""
    <div
      :if={@panel.events != []}
      class={[
        "flex flex-1 items-center gap-2 lg:flex-none",
        match?([_], @panel.events) && "max-lg:hidden"
      ]}
    >
      <span class="text-[11px] font-semibold text-base-content/70">Evento</span>
      <form id="panel-event-form" class="min-w-0 flex-1 lg:flex-none" phx-change="pick-event">
        <select
          aria-label="Evento"
          name="event_id"
          class="h-8 w-full rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-[13px] font-semibold lg:w-auto"
        >
          <option
            :for={opt <- @panel.events}
            value={opt.event.id}
            selected={@panel.selected_event && opt.event.id == @panel.selected_event.id}
          >
            {event_option_label(opt)}
          </option>
        </select>
      </form>
    </div>

    <div
      :if={@panel.selected_event && @view == :metrics}
      class="flex items-center gap-2"
    >
      <span class="text-[11px] font-semibold text-base-content/70">Periodo</span>
      <div class="flex gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5">
        <button
          :for={key <- ~w(6w 3m 12m)}
          type="button"
          phx-click="pick-period"
          phx-value-range={key}
          class={[
            "rounded-[5px] px-2.5 py-1 text-xs font-medium transition-colors",
            @panel.period == key && "bg-base-100 font-semibold shadow-sm",
            @panel.period != key && "text-base-content/70"
          ]}
        >
          {HomeMetricsComponents.period_label(key)}
        </button>
      </div>
    </div>

    <%!-- redundant with the "Pasar lista" bottom-nav tab on mobile --%>
    <span
      :if={@cta_path && @cta_done}
      class="hidden text-xs text-base-content/70 lg:inline"
    >
      {done_summary(@cta_done)}
    </span>
    <.link
      :if={@cta_path}
      navigate={@cta_path}
      class={[
        "btn btn-sm hidden whitespace-nowrap rounded-[7px] lg:inline-flex",
        (@cta_done && "btn-outline") || "btn-primary"
      ]}
    >
      {(@cta_done && "✓ Editar lista") || "Pasar lista"}
    </.link>
    """
  end

  @doc """
  Big «Pasar lista» button for the top of Hoy on mobile (desktop has it in the header).
  Once the week is recorded (`done`) it becomes a quiet confirmation with an «Editar» link.
  """
  attr :path, :string, default: nil
  attr :done, :map, default: nil
  attr :groups, :list, default: [], doc: "per-group status when there are only a few groups"

  def attendance_cta(%{groups: [_, _ | _]} = assigns) do
    ~H"""
    <div
      id="attendance-cta"
      class="card flex flex-col gap-1 border border-base-300 bg-base-100 p-2"
    >
      <.link
        :for={group <- @groups}
        navigate={group.path}
        class="flex min-h-12 items-center justify-between gap-3 rounded-lg px-2 py-2 hover:bg-base-200/50"
      >
        <span class="text-sm font-semibold">{group.name}</span>
        <span class={[
          "rounded-full px-2.5 py-1 text-xs font-semibold",
          (group.done? && "bg-success/15 text-success") || "bg-primary text-primary-content"
        ]}>
          {(group.done? && "✓ Lista pasada") || "Pasar lista"}
        </span>
      </.link>
    </div>
    """
  end

  def attendance_cta(%{done: %{}} = assigns) do
    ~H"""
    <div
      :if={@path}
      id="attendance-cta"
      class="card flex flex-row items-center gap-3 border border-base-300 bg-base-100 p-4"
    >
      <span class="text-success text-xl" aria-hidden="true">✓</span>
      <div class="min-w-0 flex-1">
        <p class="font-semibold">Lista de esta semana</p>
        <p class="text-sm text-base-content/70">
          {done_summary(@done)}
        </p>
      </div>
      <.link navigate={@path} class="btn btn-sm btn-outline">Editar</.link>
    </div>
    """
  end

  def attendance_cta(assigns) do
    ~H"""
    <.link
      :if={@path}
      id="attendance-cta"
      navigate={@path}
      class="btn btn-primary btn-lg h-14 w-full text-base"
    >
      Pasar lista de esta semana
    </.link>
    """
  end

  @doc """
  «¿Qué quieres hacer?» shortcuts for the top of Hoy: one tile per intent with a
  red count when something waits, so a new user can act without reading the cards below.
  """
  attr :alerts, :integer, required: true
  attr :tasks, :integer, required: true
  attr :overdue_tasks, :integer, required: true
  attr :cases, :integer, required: true
  attr :metrics_path, :string, required: true

  def shortcuts(assigns) do
    ~H"""
    <nav
      id="home-shortcuts"
      aria-label="¿Qué quieres hacer?"
      class="grid grid-cols-2 gap-3 lg:grid-cols-4"
    >
      <.shortcut_tile
        href="#alerts-panel"
        phx-click={JS.toggle(to: "#alerts-panel")}
        icon="hero-bell"
        title="Personas a quienes escribir"
        hint={(@alerts > 0 && "Dejaron de venir") || "Nadie necesita contacto"}
        count={@alerts}
      />
      <.shortcut_tile
        href="#pending-tasks"
        phx-click={JS.toggle(to: "#pending-tasks-panel")}
        icon="hero-clipboard-document-check"
        title="Mis tareas"
        hint={(@overdue_tasks > 0 && "#{@overdue_tasks} vencidas") || "Al día"}
        count={@tasks}
      />
      <.shortcut_tile
        navigate={~p"/consolidation"}
        icon="hero-user-plus"
        title="Nuevos en el grupo"
        hint="Su seguimiento"
        count={@cases}
      />
      <.shortcut_tile
        patch={@metrics_path}
        icon="hero-chart-bar"
        title="Cómo va el grupo"
        hint="Asistencia y tendencias"
        count={0}
      />
    </nav>
    """
  end

  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :hint, :string, required: true
  attr :count, :integer, required: true
  attr :rest, :global, include: ~w(navigate patch href)

  defp shortcut_tile(assigns) do
    ~H"""
    <.link
      {@rest}
      class="relative flex min-h-28 flex-col lg:min-h-32 gap-1 rounded-2xl border border-base-300 bg-base-100 p-4 hover:bg-base-200/50"
    >
      <span
        :if={@count > 0}
        class="absolute right-3 top-3 rounded-full bg-error px-2 text-xs font-bold text-error-content"
      >
        {@count}
      </span>
      <.icon name={@icon} class="size-8 text-primary" />
      <span class="text-sm font-semibold leading-tight">{@title}</span>
      <span class="text-xs text-base-content/70">{@hint}</span>
    </.link>
    """
  end

  defp done_summary(%{skipped?: true} = done), do: "#{done.group} · Sin reunión esta semana"

  defp done_summary(done) do
    "#{done.group} · Presentes: #{done.present} · Ausentes: #{done.absent} · Justificadas: #{done.justified}"
  end

  @doc "Home for someone with no groups: their pending tasks and activities, plus the admin setup checklist."
  attr :admin_summary, :any, default: nil
  attr :can_take_attendance?, :boolean, required: true
  attr :approvals, :list, default: []
  attr :case_inbox, :list, default: []
  attr :current_profile, :map, required: true
  attr :flash, :map, required: true
  attr :my_activities, :list, required: true
  attr :pending_tasks, :list, required: true

  def no_groups_home(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Panel"
      active={:panel}
    >
      <div class="flex flex-col gap-4">
        <.approvals_card approvals={@approvals} />
        <.case_inbox_card inbox={@case_inbox} />
        <.pending_tasks_card tasks={@pending_tasks} />
        <.my_activities_card activities={@my_activities} me={@current_profile.id} />
      </div>

      <div
        :if={@admin_summary && @admin_summary.group_count == 0}
        id="first-steps"
        class="rounded-lg border border-base-300 bg-base-100"
      >
        <div class="border-b border-base-200 px-4 py-3">
          <div class="text-sm font-semibold">Primeros pasos</div>
          <p class="text-xs text-base-content/70">
            Tu iglesia todavía no tiene grupos. Sigue estos pasos para empezar.
          </p>
        </div>
        <.link
          :for={{title, hint, done?, href} <- setup_steps(@admin_summary)}
          navigate={href}
          class="flex items-center gap-3 border-b border-base-200 px-4 py-3 last:border-b-0 hover:bg-base-200/50"
        >
          <span class={[
            "flex size-5 flex-none items-center justify-center rounded-full border text-[11px] font-bold",
            (done? && "border-secondary bg-secondary text-secondary-content") ||
              "border-base-content/30"
          ]}>
            {if done?, do: "✓"}
          </span>
          <span class="min-w-0">
            <span class={["block text-[13px] font-semibold", done? && "line-through opacity-70"]}>
              {title}
            </span>
            <span class="block text-xs text-base-content/70">{hint}</span>
          </span>
        </.link>
      </div>

      <div :if={@admin_summary && @admin_summary.group_count > 0} class="flex flex-col gap-4">
        <p class="text-sm opacity-70">
          No lideras ningún grupo todavía, pero tienes acceso de administrador.
        </p>
        <div class="grid grid-cols-1 gap-4 sm:grid-cols-3">
          <.link
            navigate={~p"/admin"}
            class="card border border-base-300 bg-base-100 p-4 shadow-sm transition-all hover:border-primary/50"
          >
            <p class="text-xs uppercase opacity-70">Organizaciones</p>
            <p class="text-2xl font-bold">{@admin_summary.organization_count}</p>
            <p class="text-sm link">Ver panel</p>
          </.link>
          <.link
            navigate={~p"/admin/groups"}
            class="card border border-base-300 bg-base-100 p-4 shadow-sm transition-all hover:border-primary/50"
          >
            <p class="text-xs uppercase opacity-70">Grupos</p>
            <p class="text-2xl font-bold">{@admin_summary.group_count}</p>
            <p class="text-sm link">Ver grupos</p>
          </.link>
          <.link
            navigate={~p"/admin/users"}
            class="card border border-base-300 bg-base-100 p-4 shadow-sm transition-all hover:border-primary/50"
          >
            <p class="text-xs uppercase opacity-70">Usuarios</p>
            <p class="text-2xl font-bold">{@admin_summary.user_count}</p>
            <p class="text-sm link">Ver usuarios</p>
          </.link>
        </div>
      </div>

      <p :if={!@admin_summary} class="text-sm opacity-70">
        No lideras ningún grupo todavía. Contacta a un administrador.
      </p>
    </Layouts.dashboard>
    """
  end

  @doc """
  «Casos que te esperan»: per route, what waits for me (`SgAdmin.FollowUp.CaseInbox`).
  Each count opens that route's board already filtered. Hidden when nothing waits.
  """
  attr :inbox, :list, required: true

  def case_inbox_card(assigns) do
    ~H"""
    <div :if={@inbox != []} id="case-inbox" class="rounded-lg border border-base-300 bg-base-100">
      <div class="border-b border-base-200 px-4 py-3">
        <div class="text-sm font-semibold">
          Casos que te esperan · {Enum.sum(Enum.map(@inbox, & &1.total))}
        </div>
      </div>
      <div :for={entry <- @inbox} class="border-b border-base-200 px-4 py-3 last:border-b-0">
        <div class="text-[13px] font-semibold">{entry.track.name}</div>
        <div class="mt-2 flex flex-wrap gap-1.5">
          <.link
            :for={
              {key, filter} <- [
                unassigned: "unassigned",
                aged: "aging",
                closure_requested: "closure_requested"
              ]
            }
            :if={Map.fetch!(entry, key) > 0}
            navigate={~p"/consolidation?#{[track: entry.track.id, filter: filter]}"}
            class="rounded-full border border-base-300 bg-base-200 px-3 py-1.5 text-xs font-semibold"
          >
            {inbox_label(key, Map.fetch!(entry, key))}
          </.link>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  «Por aprobar»: member suggestions waiting for me (`SgAdmin.Groups.PendingApprovals`),
  oldest first, answerable in place. Hidden when nothing waits.
  """
  attr :approvals, :list, required: true

  def approvals_card(assigns) do
    ~H"""
    <div
      :if={@approvals != []}
      id="pending-approvals"
      class="rounded-lg border border-base-300 bg-base-100"
    >
      <div class="border-b border-base-200 px-4 py-3">
        <div class="text-sm font-semibold">Por aprobar · {length(@approvals)}</div>
        <div class="text-xs text-base-content/70">
          Personas que un líder sugirió y esperan tu respuesta
        </div>
      </div>
      <div
        :for={a <- @approvals}
        id={"approval-#{a.membership.id}"}
        class="flex flex-wrap items-center gap-x-3 gap-y-2 border-b border-base-200 px-4 py-3 last:border-b-0"
      >
        <div class="min-w-0 flex-1">
          <div class="text-[13px] font-semibold">{a.membership.profile.name}</div>
          <div class="text-xs text-base-content/70">
            <.link navigate={~p"/groups/#{a.membership.group_id}/members"} class="underline">
              {a.membership.group.name}
            </.link>
            · {waiting_label(a.days)}
          </div>
        </div>
        <div class="flex gap-1.5">
          <button
            type="button"
            phx-click="approve_membership"
            phx-value-id={a.membership.id}
            class="rounded-full bg-primary px-3 py-1.5 text-xs font-semibold text-primary-content"
          >
            Aprobar
          </button>
          <button
            type="button"
            phx-click="reject_membership"
            phx-value-id={a.membership.id}
            class="rounded-full border border-base-300 bg-base-200 px-3 py-1.5 text-xs font-semibold"
          >
            Rechazar
          </button>
        </div>
      </div>
    </div>
    """
  end

  defp waiting_label(0), do: "sugerida hoy"
  defp waiting_label(1), do: "esperando desde ayer"
  defp waiting_label(n), do: "esperando hace #{n} días"

  defp inbox_label(:unassigned, n), do: "#{n} sin responsable"
  defp inbox_label(:aged, 1), do: "1 envejecido"
  defp inbox_label(:aged, n), do: "#{n} envejecidos"
  defp inbox_label(:closure_requested, 1), do: "1 cierre por aprobar"
  defp inbox_label(:closure_requested, n), do: "#{n} cierres por aprobar"

  # "Pendientes" (design_handoff_asistencia/ETAPA_8.md §4b): my own pending
  # tasks, shared between both render clauses (an admin with no groups still
  # sees theirs).
  attr :tasks, :list, required: true
  attr :max_visible, :integer, default: 3

  def pending_tasks_card(assigns) do
    ~H"""
    <div id="pending-tasks" class="scroll-mt-4 rounded-lg border border-base-300 bg-base-100">
      <div class="border-b border-base-200 px-4 py-3">
        <div class="text-sm font-semibold">Pendientes · {length(@tasks)}</div>
      </div>
      <p :if={@tasks == []} class="px-4 py-6 text-center text-sm text-base-content/70">
        Sin tareas pendientes.
      </p>
      <.task_row :for={task <- Enum.take(@tasks, @max_visible)} task={task} />
      <details :if={length(@tasks) > @max_visible} class="border-t border-base-200">
        <summary class="cursor-pointer px-4 py-3 text-xs font-semibold text-primary">
          Ver {length(@tasks) - @max_visible} más
        </summary>
        <.task_row :for={task <- Enum.drop(@tasks, @max_visible)} task={task} />
      </details>
    </div>
    """
  end

  attr :task, :map, required: true

  defp task_row(assigns) do
    ~H"""
    <div class="flex items-center gap-3 border-b border-base-200 px-4 py-3 last:border-b-0">
      <button
        type="button"
        phx-click="complete-task"
        phx-value-activity={@task.id}
        aria-label="Completar"
        class="size-6 flex-none rounded-full border-2 border-base-content/40 hover:border-primary hover:bg-primary/20"
      ></button>
      <div class="min-w-0 flex-1">
        <div class="flex flex-wrap items-center gap-2">
          <span class="text-[13px] font-semibold">{@task.body}</span>
          <span
            :if={task_due_label(@task.due_on)}
            class={[
              "rounded-full px-2 py-0.5 text-[10px] font-semibold",
              (task_overdue?(@task.due_on) && "bg-primary text-primary-content") ||
                "bg-base-200 text-base-content/70"
            ]}
          >
            {task_due_label(@task.due_on)}
          </span>
        </div>
        <p :if={task_target_line(@task)} class="mt-0.5 text-xs text-base-content/70">
          {task_target_line(@task)}
        </p>
      </div>
      <button
        type="button"
        phx-click="postpone-task"
        phx-value-activity={@task.id}
        class="flex-none text-xs font-semibold text-base-content/70 hover:text-base-content"
      >
        Posponer
      </button>
    </div>
    """
  end

  # "Mis actividades": recent contacts I registered or took part in.
  attr :activities, :list, required: true
  attr :me, :string, required: true

  def my_activities_card(assigns) do
    ~H"""
    <div id="my-activities" class="rounded-lg border border-base-300 bg-base-100">
      <div class="border-b border-base-200 px-4 py-3">
        <div class="text-sm font-semibold">Mis actividades</div>
      </div>
      <p :if={@activities == []} class="px-4 py-6 text-center text-sm text-base-content/70">
        Todavía no hay actividades tuyas.
      </p>
      <div
        :for={activity <- @activities}
        id={"my-activity-#{activity.id}"}
        class="border-b border-base-200 px-4 py-3 last:border-b-0"
      >
        <div class="flex flex-wrap items-baseline gap-x-2 text-[13px]">
          <span class="font-semibold">{activity_kind_label(activity.kind)}</span>
          <.link
            :if={activity.profile}
            navigate={~p"/profiles/#{activity.profile.id}"}
            class="hover:text-primary"
          >
            {activity.profile.name}
          </.link>
          <span :if={with_line(activity, @me)} class="text-base-content/70">
            · {with_line(activity, @me)}
          </span>
          <span class="text-xs text-base-content/70">
            · {SgAdminWeb.Helpers.EsDate.short(activity.occurred_on)}
          </span>
        </div>
        <p :if={activity.body} class="mt-0.5 truncate text-xs text-base-content/70">
          {activity.body}
        </p>
      </div>
    </div>
    """
  end

  @doc "Last few contacts, as plain lines (reassurance that what I logged was saved). Hidden when empty."
  attr :activities, :list, required: true
  attr :me, :string, required: true
  attr :max_visible, :integer, default: 3

  def recent_activity(assigns) do
    ~H"""
    <section :if={@activities != []} id="recent-activity" aria-labelledby="recent-activity-title">
      <h3 id="recent-activity-title" class="px-1 pb-1 text-sm font-semibold text-base-content/70">
        Tu actividad reciente
      </h3>
      <ul class="flex flex-col gap-1 text-sm text-base-content/70">
        <li
          :for={activity <- Enum.take(@activities, @max_visible)}
          class="flex items-center gap-2 px-1"
        >
          <.icon name={activity_icon(activity.kind)} class="size-4 shrink-0" />
          <span class="truncate">
            {activity_kind_label(activity.kind)}
            <.link
              :if={activity.profile}
              navigate={~p"/profiles/#{activity.profile.id}"}
              class="font-semibold text-base-content hover:text-primary"
            >
              {activity.profile.name}
            </.link>
            · {SgAdminWeb.Helpers.EsDate.short(activity.occurred_on)}
          </span>
        </li>
      </ul>
    </section>
    """
  end

  defp activity_icon(:call), do: "hero-phone"
  defp activity_icon(:visit), do: "hero-home"
  defp activity_icon(:message), do: "hero-chat-bubble-left"
  defp activity_icon(_), do: "hero-pencil-square"

  defp event_option_label(%{label: label, group_count: 0}), do: label

  defp event_option_label(%{label: label, group_count: 1}), do: "#{label} · 1 grupo"

  defp event_option_label(%{label: label, group_count: n}), do: "#{label} · #{n} grupos"

  defp task_target_line(%{profile: %{name: name}}) when is_binary(name), do: name

  defp task_target_line(%{group: %{name: name}}) when is_binary(name), do: name

  defp task_target_line(%{event: %{title: title}}) when is_binary(title), do: title

  defp task_target_line(_), do: nil

  defp task_due_label(nil), do: nil

  defp task_due_label(due_on) do
    cond do
      Date.compare(due_on, SgAdmin.LocalDate.today()) == :lt -> "Venció #{EsDate.short(due_on)}"
      due_on == SgAdmin.LocalDate.today() -> "Vence hoy"
      true -> "Vence #{EsDate.short(due_on)}"
    end
  end

  defp task_overdue?(nil), do: false

  defp task_overdue?(due_on), do: Date.compare(due_on, SgAdmin.LocalDate.today()) == :lt

  # --- formatting --------------------------------------------------------

  defp activity_kind_label(:call), do: "Llamada"

  defp activity_kind_label(:visit), do: "Visita"

  defp activity_kind_label(:message), do: "Mensaje"

  defp activity_kind_label(_), do: "Nota"

  # "Con Luis" — the other participants, not me; nil when I was alone.
  defp with_line(activity, me) do
    case activity.participants |> Enum.reject(&(&1.id == me)) |> Enum.map(& &1.name) do
      [] -> nil
      names -> "con " <> Enum.join(Enum.sort(names), ", ")
    end
  end

  # "Primeros pasos" (ETAPA_9.md §5g/9e): the admin's setup checklist, in the
  # order the work has to happen (groups need types, leaders need groups).
  defp setup_steps(summary) do
    [
      {"Crear tipos de grupo", "Red, Zona, Grupo pequeño… lo que use tu iglesia.",
       summary.group_type_count > 0, ~p"/admin/group-types"},
      {"Crear grupos", "La estructura real: quién cuelga de quién.", summary.group_count > 0,
       ~p"/admin/groups"},
      {"Crear un evento", "La reunión cuya asistencia quieres seguir.", summary.event_count > 0,
       ~p"/admin/events"},
      {"Asignar líderes", "Cada líder carga su propia lista y toma asistencia.",
       summary.leader_count > 0, ~p"/admin/groups"}
    ]
  end
end
