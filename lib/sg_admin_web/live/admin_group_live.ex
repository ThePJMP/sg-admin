defmodule SgAdminWeb.AdminGroupLive do
  @moduledoc """
  Detalle de un grupo (`/admin/groups/:id`) — `design_handoff_admin` §§
  "Detalle de grupo" y "5b. Personas del grupo". Quién lo lidera y quién lo
  compone: el tipo decide a qué eventos responde, el grupo solo decide quién
  está dentro.

  **Responsables** lista los tres roles de liderazgo (coordinador, líder,
  sublíder), cada uno con sus personas — un grupo puede tener varias en cada
  rol. Los nombres de los roles salen del `GroupType`
  (`RoleLabels.role_label/2`); el rol se cambia desde el
  `<select>` de cada fila de la tabla (`set_role`), sin degradar a nadie más.
  Un líder sin usuario se marca en rojo ("no puede registrar").

  Añadir personas pasa por un modal que busca sobre el catálogo completo de la
  iglesia (comparación sin acentos ni mayúsculas) y solo ofrece "crear persona
  nueva" cuando la búsqueda no devuelve nada; sacar del grupo se confirma en la
  propia fila, sin modal. Estilo DaisyUI como el resto del panel, no las reglas
  de 2px del mockup.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups
  alias SgAdmin.Groups.AttendanceAlerts
  alias SgAdminWeb.AdminGroupComponents
  alias SgAdminWeb.GroupRosterComponents
  alias SgAdminWeb.Helpers.GroupRoster

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket
     |> assign(
       group_id: id,
       moving?: false,
       add_modal_open?: false,
       add_query: "",
       add_selected: [],
       add_kind: :member,
       pending_remove_id: nil,
       just_added_ids: MapSet.new(),
       dialog: nil,
       dialog_typed: ""
     )
     |> load()}
  end

  defp load(socket) do
    actor = socket.assigns.current_user
    id = socket.assigns.group_id

    group =
      Groups.get_group_including_archived!(id,
        actor: actor,
        load: [:group_type, parent: [:group_type]]
      )

    memberships =
      Groups.list_group_memberships!(
        actor: actor,
        authorize?: false,
        query: [filter: [group_id: id, approval_status: :approved, active: true]],
        load: [profile: [:user]]
      )
      |> Enum.sort_by(&{role_rank(&1.role), &1.profile.name})

    # design "Responsables": every leadership role, each with its people
    # (roles are named by the GroupType — see role_label/2).
    leadership =
      for role <- [:coordinator, :leader] do
        {role, Enum.filter(memberships, &(&1.role == role))}
      end

    type_options =
      [actor: actor, query: [filter: [organization_id: group.organization_id]]]
      |> Groups.list_group_types!()
      |> Enum.sort_by(& &1.name)

    # Candidates for "Dentro de": any group in the org except this one and
    # its own descendants (moving under a descendant would make a cycle).
    # The GroupType nesting rules are enforced by the update action.
    excluded = MapSet.new(SgAdmin.Groups.Queries.GroupSubtree.ids([group]))

    parent_options =
      Groups.list_groups!(
        actor: actor,
        query: [filter: [organization_id: group.organization_id]],
        load: [:group_type]
      )
      |> Enum.reject(&MapSet.member?(excluded, &1.id))
      |> Enum.map(fn g ->
        %{id: g.id, label: (g.group_type && "#{g.name} · #{g.group_type.name}") || g.name}
      end)
      |> Enum.sort_by(& &1.label)

    reporting_events =
      if group.group_type_id do
        Groups.list_events!(
          actor: actor,
          query: [filter: [reporting_group_type_id: group.group_type_id]]
        )
        |> Enum.map(&(&1.title || "Evento"))
        |> Enum.sort()
      else
        []
      end

    member_profile_ids = MapSet.new(memberships, & &1.profile_id)

    socket
    |> assign(
      page_title: group.name,
      group: group,
      memberships: memberships,
      leadership: leadership,
      group_type_settings: group.group_type && group.group_type.settings,
      type_options: type_options,
      parent_options: parent_options,
      reporting_events: reporting_events,
      member_profile_ids: member_profile_ids,
      catalog: GroupRoster.catalog(actor, group.organization_id),
      last_attendance: GroupRoster.last_attendance(id),
      attendance_record: attendance_record(id, memberships),
      form:
        to_form(%{
          "name" => group.name,
          "group_type_id" => group.group_type_id
        })
    )
  end

  defp attendance_record(group_id, memberships) do
    anchor = Date.beginning_of_week(SgAdmin.LocalDate.today())
    cutoff = Date.add(anchor, -7 * 6)

    weeks_with_meeting =
      Groups.list_group_meetings!(
        authorize?: false,
        query: [filter: [group_id: group_id, week_date: [greater_than_or_equal: cutoff]]]
      )
      |> Enum.map(& &1.week_date)
      |> Enum.uniq()
      |> length()

    at_risk =
      AttendanceAlerts.for_groups([group_id]).alerts
      |> length()

    %{
      weeks_with_meeting: weeks_with_meeting,
      window: 6,
      active_people: memberships |> Enum.uniq_by(& &1.profile_id) |> length(),
      at_risk: at_risk
    }
  end

  @impl true
  def handle_event("dialog_open", %{"which" => which}, socket) do
    {:noreply,
     assign(socket, dialog: group_dialog(which, socket.assigns.group), dialog_typed: "")}
  end

  def handle_event("dialog_close", _params, socket), do: {:noreply, assign(socket, dialog: nil)}

  def handle_event("dialog_type", %{"confirmation" => value}, socket) do
    {:noreply, assign(socket, dialog_typed: value)}
  end

  def handle_event("save", %{"name" => name} = params, socket) do
    actor = socket.assigns.current_user

    attrs = %{
      name: name,
      group_type_id: blank(params["group_type_id"])
    }

    case Groups.update_group(socket.assigns.group, attrs, actor: actor) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, "Grupo guardado") |> load()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo guardar: revisa el tipo de grupo.")}
    end
  end

  # "Dentro de": move this group under another (or up to the organization).
  # A group's parent isn't always a "red" — it can sit inside any group whose
  # type allows it, so we show the actual container, not a network field.
  def handle_event("toggle_move", _params, socket) do
    {:noreply, assign(socket, moving?: !socket.assigns.moving?)}
  end

  def handle_event("move", %{"parent_id" => parent_id}, socket) do
    actor = socket.assigns.current_user

    case Groups.update_group(socket.assigns.group, %{parent_id: blank(parent_id)}, actor: actor) do
      {:ok, _} ->
        {:noreply, socket |> assign(moving?: false) |> put_flash(:info, "Grupo movido") |> load()}

      {:error, _} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Ahí no puede ir: el tipo de destino no admite grupos de este tipo."
         )}
    end
  end

  # A group can have several people in each role; changing one row's role
  # never touches another's (no demotion — that was the old single-leader
  # model). "Responsables" is the read-out; this is where it's set.
  def handle_event("set_role", %{"id" => membership_id, "role" => role}, socket)
      when role in ~w(member leader coordinator) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == membership_id))

    Groups.update_membership!(membership, %{role: String.to_existing_atom(role)}, actor: actor)

    {:noreply,
     socket
     |> put_flash(:info, "#{membership.profile.name}: rol actualizado")
     |> load()}
  end

  # `label` is display-only and `responsible?` only marks the point person —
  # neither changes what the person may do (that's `role`).
  def handle_event("set_details", %{"id" => membership_id} = params, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == membership_id))

    attrs = %{
      label: params |> Map.get("label", "") |> String.trim() |> blank(),
      responsible?: params["responsible"] == "true"
    }

    Groups.update_membership!(membership, attrs, actor: actor)

    {:noreply, load(socket)}
  end

  # --- Sacar del grupo: confirmación en la propia fila, sin modal --------------

  def handle_event("ask_remove", %{"id" => membership_id}, socket) do
    {:noreply, assign(socket, pending_remove_id: membership_id)}
  end

  def handle_event("cancel_remove", _params, socket) do
    {:noreply, assign(socket, pending_remove_id: nil)}
  end

  def handle_event("do_remove", %{"id" => membership_id}, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == membership_id))
    Groups.update_membership!(membership, %{active: false}, actor: actor)

    {:noreply,
     socket
     |> assign(pending_remove_id: nil)
     |> put_flash(
       :info,
       "#{membership.profile.name} salió del grupo · su historial anterior se conserva"
     )
     |> load()}
  end

  # --- Añadir personas: modal -------------------------------------------------

  def handle_event("open_add_modal", _params, socket) do
    {:noreply,
     assign(socket, add_modal_open?: true, add_query: "", add_selected: [], add_kind: :member)}
  end

  def handle_event("close_add_modal", _params, socket) do
    {:noreply, assign(socket, add_modal_open?: false, add_query: "", add_selected: [])}
  end

  def handle_event("add_search", %{"q" => query}, socket) do
    {:noreply, assign(socket, add_query: query)}
  end

  def handle_event("set_add_kind", %{"kind" => kind}, socket) do
    {:noreply, assign(socket, add_kind: String.to_existing_atom(kind))}
  end

  def handle_event("toggle_add_select", %{"id" => id} = params, socket) do
    selected = socket.assigns.add_selected

    selected =
      if Enum.any?(selected, &(&1.id == id)) do
        Enum.reject(selected, &(&1.id == id))
      else
        selected ++ [%{id: id, name: params["name"], new?: GroupRoster.new_ref?(id)}]
      end

    {:noreply, assign(socket, add_selected: selected)}
  end

  # Enter in the search field: pick the first person not already in the group or
  # selected; if the name matches nobody, fall through to "create new".
  def handle_event("add_search_submit", _params, socket) do
    case GroupRoster.add_results(socket.assigns) do
      {:results, rows} ->
        case Enum.find(rows, &(not &1.member? and not &1.selected?)) do
          nil ->
            {:noreply, socket}

          r ->
            selected =
              socket.assigns.add_selected ++
                [%{id: r.id, name: r.name, new?: GroupRoster.new_ref?(r.id)}]

            {:noreply, assign(socket, add_selected: selected)}
        end

      {:no_results, _} ->
        handle_event("add_create_new", %{}, socket)

      {:empty_query, _} ->
        {:noreply, socket}
    end
  end

  def handle_event("add_create_new", _params, socket) do
    name = String.trim(socket.assigns.add_query)
    id = "new:" <> name

    selected =
      if name == "" or Enum.any?(socket.assigns.add_selected, &(&1.id == id)) do
        socket.assigns.add_selected
      else
        socket.assigns.add_selected ++ [%{id: id, name: name, new?: true}]
      end

    {:noreply, assign(socket, add_selected: selected, add_query: "")}
  end

  def handle_event("confirm_add", _params, socket) do
    actor = socket.assigns.current_user
    group_id = socket.assigns.group_id

    added_ids =
      for selection <- socket.assigns.add_selected do
        profile_id = GroupRoster.resolve_profile_id(selection, actor)
        GroupRoster.move_to_group(profile_id, group_id, actor, kind: socket.assigns.add_kind)
        profile_id
      end

    {:noreply,
     socket
     |> assign(
       add_modal_open?: false,
       add_query: "",
       add_selected: [],
       add_kind: :member,
       just_added_ids: MapSet.union(socket.assigns.just_added_ids, MapSet.new(added_ids))
     )
     |> put_flash(:info, GroupRoster.added_toast(length(added_ids)))
     |> load()}
  end

  def handle_event("archive", _params, socket) do
    Groups.destroy_group!(socket.assigns.group, actor: socket.assigns.current_user)
    {:noreply, push_navigate(socket, to: ~p"/admin/groups")}
  end

  def handle_event("unarchive", _params, socket) do
    Groups.unarchive_group!(socket.assigns.group, actor: socket.assigns.current_user)
    {:noreply, socket |> put_flash(:info, "Grupo restaurado") |> load()}
  end

  def handle_event("delete", _params, socket) do
    Groups.delete_group_permanently!(socket.assigns.group, actor: socket.assigns.current_user)
    {:noreply, push_navigate(socket, to: ~p"/admin/groups")}
  end

  defp group_dialog("archive", group) do
    %{
      title: "Archivar #{group.name}",
      body:
        "El grupo y todo su subárbol salen de las listas activas y dejan de contar en promedios. El historial permanece y puedes restaurarlo cuando quieras.",
      confirm_label: "Archivar",
      event: "archive"
    }
  end

  defp group_dialog("delete", group) do
    %{
      title: "Borrar #{group.name} definitivamente",
      body:
        "Se borran el grupo, sus miembros y su historial de asistencia. Los porcentajes históricos que lo incluían dejarán de cuadrar. No se puede deshacer.",
      confirm_label: "Borrar definitivamente",
      event: "delete",
      require: group.name
    }
  end

  defp blank(""), do: nil
  defp blank(v), do: v

  defp role_rank(:coordinator), do: 0
  defp role_rank(:leader), do: 1
  defp role_rank(_), do: 2

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:groups}
      back={~p"/admin/groups"}
      back_label="Grupos y líderes"
      page_title={@group.name}
      subtitle="Quién lo lidera y quién lo compone. El tipo decide a qué eventos responde; el grupo solo decide quién está dentro."
    >
      <:primary_action>
        <button type="submit" form="group-form" class="btn btn-primary btn-sm">Guardar grupo</button>
      </:primary_action>

      <div
        :if={@group.archived_at}
        class="mb-5 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-error/40 bg-error/5 px-4 py-3 text-sm text-error"
      >
        <span>Este grupo está archivado. No aparece en listas activas ni cuenta en promedios.</span>
        <button phx-click="unarchive" class="btn btn-outline btn-xs">Restaurar</button>
      </div>

      <div class="grid grid-cols-1 gap-6 lg:grid-cols-[minmax(0,1fr)_320px]">
        <div class="min-w-0 space-y-8">
          <AdminGroupComponents.identity_form
            form={@form}
            group={@group}
            type_options={@type_options}
          />

          <AdminGroupComponents.move_section
            group={@group}
            moving?={@moving?}
            parent_options={@parent_options}
          />

          <GroupRosterComponents.leadership_section
            admin?
            group={@group}
            group_type_settings={@group_type_settings}
            leadership={@leadership}
          />

          <AdminGroupComponents.members_section
            group_type_settings={@group_type_settings}
            just_added_ids={@just_added_ids}
            last_attendance={@last_attendance}
            memberships={@memberships}
            pending_remove_id={@pending_remove_id}
          />
        </div>

        <AdminGroupComponents.attendance_record_card
          group={@group}
          attendance_record={@attendance_record}
          reporting_events={@reporting_events}
        />
      </div>

      <.destructive_dialog dialog={@dialog} typed={@dialog_typed} />

      <GroupRosterComponents.add_people_modal
        add_kind={@add_kind}
        add_modal_open?={@add_modal_open?}
        add_query={@add_query}
        add_selected={@add_selected}
        group={@group}
        catalog={@catalog}
        member_profile_ids={@member_profile_ids}
      />
    </Layouts.admin>
    """
  end
end
