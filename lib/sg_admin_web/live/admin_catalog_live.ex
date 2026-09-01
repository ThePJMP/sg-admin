defmodule SgAdminWeb.AdminCatalogLive do
  @moduledoc """
  Admin-only CRUD for the `Organization` > self-referencing `Group`
  catalog itself (PLAN.md step 10) — leader/encargado assignment already
  lives in `AdminUsersLive`.

  Drill-down navigation instead of one flat page: the URL identifies only
  the current node (`/admin/catalog/:type/:id`), and breadcrumbs plus
  children are derived by walking `belongs_to`/`has_many` relations from
  there — no need to encode the full ancestor chain in the route.

  Uses plain HTML forms with direct Ash calls (no `AshPhoenix.Form`): the
  catalog fields are just a required `name`, so there's no validation
  complex enough to need form state, same reasoning as the leader toggles
  in `AdminUsersLive`.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups

  @label %{
    "organization" => "Organización",
    "group" => "Grupo"
  }
  @plural_label %{
    "organization" => "Organizaciones",
    "group" => "Grupos"
  }
  @role_priority %{member: 0, sub_leader: 1, leader: 2, coordinator: 3}

  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       editing: nil,
       expanded_ids: MapSet.new(),
       group_tree_cache: %{},
       members_query: nil
     )}
  end

  def handle_params(params, _uri, socket) do
    actor = socket.assigns.current_user

    {node, type} =
      case params do
        %{"type" => type, "id" => id} -> {fetch!(type, id, actor), type}
        _ -> {nil, nil}
      end

    children = list_children(type, node, actor)
    breadcrumbs = build_breadcrumbs(node, type, actor)
    siblings = list_siblings(type, breadcrumbs, actor)
    group_summary = if type == "group", do: group_summary(node, actor)

    available_profiles =
      if type == "group", do: available_profiles(group_summary.memberships, actor)

    members_query = if type == "group", do: build_members_query(group_summary)
    child_type = if is_nil(type), do: "organization", else: "group"
    group_type_options = group_type_options(child_type, node, actor)
    events = if type in ["group", "organization"], do: list_events(node, actor)

    reporting_group_type_options =
      if type in ["group", "organization"], do: organization_group_type_options(node, actor)

    reporting_title_options =
      if type in ["group", "organization"], do: organization_title_options(node, actor)

    reporting_title_scope_group_options =
      if type in ["group", "organization"], do: organization_group_options(node, actor)

    root_group_counts =
      if type in ["organization", "group"] do
        Map.new(children, &{&1.id, SgAdmin.Groups.Queries.SubtreeMemberCount.count(&1.id)})
      end

    {:noreply,
     socket
     |> assign(
       page_title: "Catálogo",
       editing: nil,
       node: node,
       type: type,
       child_type: child_type,
       children: children,
       breadcrumbs: breadcrumbs,
       siblings: siblings,
       group_summary: group_summary,
       available_profiles: available_profiles,
       members_query: members_query,
       new_person?: false,
       group_type_options: group_type_options,
       events: events,
       reporting_group_type_options: reporting_group_type_options,
       reporting_title_options: reporting_title_options,
       reporting_title_scope_group_options: reporting_title_scope_group_options,
       type_filter: nil,
       expanded_ids: MapSet.new(),
       group_tree_cache: %{},
       root_group_counts: root_group_counts
     )}
  end

  defp child_type_tabs(children) do
    children
    |> Enum.flat_map(fn
      %SgAdmin.Groups.Group{group_type: %SgAdmin.Groups.GroupType{} = group_type} -> [group_type]
      _ -> []
    end)
    |> Enum.uniq_by(& &1.id)
    |> Enum.sort_by(& &1.name)
  end

  defp filtered_children(children, nil), do: children

  defp filtered_children(children, group_type_id) do
    Enum.filter(children, fn
      %SgAdmin.Groups.Group{group_type_id: id} -> id == group_type_id
      _ -> true
    end)
  end

  defp group_type_options("organization", _node, _actor), do: []

  defp group_type_options("group", %SgAdmin.Groups.Organization{id: org_id}, actor) do
    require Ash.Query

    SgAdmin.Groups.GroupType
    |> Ash.Query.filter(organization_id == ^org_id and allow_root? == true)
    |> Ash.read!(actor: actor)
    |> Enum.sort_by(& &1.name)
    |> Enum.map(&{&1.id, &1.name})
  end

  defp group_type_options("group", %SgAdmin.Groups.Group{group_type_id: nil}, _actor), do: []

  defp group_type_options("group", %SgAdmin.Groups.Group{group_type_id: parent_type_id}, actor) do
    require Ash.Query

    SgAdmin.Groups.GroupTypeNesting
    |> Ash.Query.filter(parent_type_id == ^parent_type_id)
    |> Ash.Query.load(:child_type)
    |> Ash.read!(actor: actor)
    |> Enum.map(&{&1.child_type.id, &1.child_type.name})
    |> Enum.sort_by(&elem(&1, 1))
  end

  defp organization_group_type_options(%SgAdmin.Groups.Group{organization_id: org_id}, actor),
    do: organization_group_type_options(org_id, actor)

  defp organization_group_type_options(%SgAdmin.Groups.Organization{id: org_id}, actor),
    do: organization_group_type_options(org_id, actor)

  defp organization_group_type_options(org_id, actor) do
    require Ash.Query

    SgAdmin.Groups.GroupType
    |> Ash.Query.filter(organization_id == ^org_id)
    |> Ash.read!(actor: actor)
    |> Enum.sort_by(& &1.name)
    |> Enum.map(&{&1.id, &1.name})
  end

  defp organization_title_options(%SgAdmin.Groups.Group{organization_id: org_id}, actor),
    do: organization_title_options(org_id, actor)

  defp organization_title_options(%SgAdmin.Groups.Organization{id: org_id}, actor),
    do: organization_title_options(org_id, actor)

  defp organization_title_options(org_id, actor) do
    require Ash.Query

    SgAdmin.Groups.Title
    |> Ash.Query.filter(organization_id == ^org_id)
    |> Ash.read!(actor: actor)
    |> Enum.sort_by(& &1.name)
    |> Enum.map(&{&1.id, &1.name})
  end

  defp organization_group_options(%SgAdmin.Groups.Group{organization_id: org_id}, actor),
    do: organization_group_options(org_id, actor)

  defp organization_group_options(%SgAdmin.Groups.Organization{id: org_id}, actor),
    do: organization_group_options(org_id, actor)

  defp organization_group_options(org_id, actor) do
    require Ash.Query

    SgAdmin.Groups.Group
    |> Ash.Query.filter(organization_id == ^org_id)
    |> Ash.read!(actor: actor)
    |> Enum.sort_by(& &1.name)
    |> Enum.map(&{&1.id, &1.name})
  end

  defp list_events(%SgAdmin.Groups.Group{id: group_id}, actor) do
    require Ash.Query

    SgAdmin.Groups.Event
    |> Ash.Query.filter(group_id == ^group_id)
    |> Ash.Query.load([:reporting_group_type, :reporting_title, :reporting_title_scope_group])
    |> Ash.read!(actor: actor)
    |> Enum.sort_by(&{!&1.is_recurring?, &1.weekday || 0, &1.date || ~D[0001-01-01]}, :asc)
  end

  defp list_events(%SgAdmin.Groups.Organization{id: organization_id}, actor) do
    require Ash.Query

    SgAdmin.Groups.Event
    |> Ash.Query.filter(organization_id == ^organization_id)
    |> Ash.Query.load([:reporting_group_type, :reporting_title, :reporting_title_scope_group])
    |> Ash.read!(actor: actor)
    |> Enum.sort_by(&{!&1.is_recurring?, &1.weekday || 0, &1.date || ~D[0001-01-01]}, :asc)
  end

  defp reporting_source_label(%{reporting_group_type: %{name: name}, reporting_title: nil}),
    do: name

  defp reporting_source_label(%{
         reporting_title: %{name: name},
         reporting_title_scope_group: nil
       }),
       do: "Cargo: #{name}"

  defp reporting_source_label(%{
         reporting_title: %{name: name},
         reporting_title_scope_group: %{name: scope_name}
       }),
       do: "Cargo: #{name} (#{scope_name})"

  @weekday_names %{
    1 => "Lunes",
    2 => "Martes",
    3 => "Miércoles",
    4 => "Jueves",
    5 => "Viernes",
    6 => "Sábado",
    7 => "Domingo"
  }

  defp weekday_name(weekday), do: Map.get(@weekday_names, weekday)
  defp weekday_options, do: @weekday_names |> Enum.sort_by(&elem(&1, 0))

  def handle_event("edit", %{"scope" => scope, "id" => id}, socket) do
    {:noreply, assign(socket, editing: {scope, id})}
  end

  def handle_event("select_type_tab", %{"group_type_id" => ""}, socket) do
    {:noreply, assign(socket, type_filter: nil)}
  end

  def handle_event("select_type_tab", %{"group_type_id" => group_type_id}, socket) do
    {:noreply, assign(socket, type_filter: group_type_id)}
  end

  def handle_event("switch_sibling", %{"type" => type, "id" => id}, socket) do
    {:noreply, push_patch(socket, to: catalog_path(type, id))}
  end

  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, editing: nil)}
  end

  def handle_event("toggle_group_node", %{"id" => id}, socket) do
    %{expanded_ids: expanded_ids, group_tree_cache: cache} = socket.assigns

    if MapSet.member?(expanded_ids, id) do
      {:noreply, assign(socket, expanded_ids: MapSet.delete(expanded_ids, id))}
    else
      actor = socket.assigns.current_user

      cache = Map.put_new_lazy(cache, id, fn -> list_group_children_with_counts(id, actor) end)

      {:noreply,
       assign(socket,
         expanded_ids: MapSet.put(expanded_ids, id),
         group_tree_cache: cache
       )}
    end
  end

  def handle_event("delete", %{"scope" => scope, "id" => id}, socket) do
    actor = socket.assigns.current_user
    destroy!(scope, id, actor)
    socket = put_flash(socket, :info, "Eliminado")

    if socket.assigns.node && socket.assigns.node.id == id do
      case Enum.reverse(socket.assigns.breadcrumbs) do
        [_current, {parent_type, parent} | _] ->
          {:noreply, push_patch(socket, to: catalog_path(parent_type, parent.id))}

        _ ->
          {:noreply, push_patch(socket, to: ~p"/admin/catalog")}
      end
    else
      root_group_counts =
        if socket.assigns.type in ["organization", "group"] do
          Map.new(
            list_children(socket.assigns.type, socket.assigns.node, actor),
            &{&1.id, SgAdmin.Groups.Queries.SubtreeMemberCount.count(&1.id)}
          )
        end

      {:noreply,
       assign(socket,
         children: list_children(socket.assigns.type, socket.assigns.node, actor),
         expanded_ids: MapSet.new(),
         group_tree_cache: %{},
         root_group_counts: root_group_counts
       )}
    end
  end

  def handle_event("save_edit", %{"scope" => scope, "record_id" => id, "name" => name}, socket) do
    actor = socket.assigns.current_user
    update!(scope, id, name, actor)

    node = if socket.assigns.type, do: fetch!(socket.assigns.type, socket.assigns.node.id, actor)

    group_summary =
      if socket.assigns.type == "group", do: group_summary(node, actor)

    {:noreply,
     socket
     |> put_flash(:info, "Actualizado")
     |> assign(
       editing: nil,
       node: node,
       group_summary: group_summary,
       group_tree_cache: %{},
       expanded_ids: MapSet.new()
     )
     |> assign(children: list_children(socket.assigns.type, node, actor))}
  end

  def handle_event("create_child", %{"name" => name} = params, socket) when name != "" do
    actor = socket.assigns.current_user
    group_type_id = params["group_type_id"]
    create_child!(socket.assigns.child_type, socket.assigns.node, name, group_type_id, actor)

    children = list_children(socket.assigns.type, socket.assigns.node, actor)

    root_group_counts =
      if socket.assigns.type in ["organization", "group"] do
        Map.new(children, &{&1.id, SgAdmin.Groups.Queries.SubtreeMemberCount.count(&1.id)})
      end

    {:noreply,
     socket
     |> put_flash(:info, "#{Map.get(@label, socket.assigns.child_type)} creada")
     |> assign(children: children, root_group_counts: root_group_counts)
     |> push_event("close_modal", %{id: "new_child_modal"})}
  end

  def handle_event("create_child", _params, socket), do: {:noreply, socket}

  def handle_event("create_event", %{"title" => title} = params, socket) do
    actor = socket.assigns.current_user
    is_recurring? = params["is_recurring?"] == "true"
    tracks_attendance? = params["tracks_attendance?"] == "true"

    scope_attrs =
      case socket.assigns.type do
        "organization" -> %{organization_id: socket.assigns.node.id}
        "group" -> %{group_id: socket.assigns.node.id}
      end

    attrs =
      Map.merge(scope_attrs, %{
        title: blank_to_nil(title),
        description: blank_to_nil(params["description"]),
        is_recurring?: is_recurring?,
        tracks_attendance?: tracks_attendance?
      })

    attrs =
      if is_recurring? do
        Map.merge(attrs, %{weekday: params["weekday"] && String.to_integer(params["weekday"])})
      else
        Map.merge(attrs, %{date: blank_to_nil(params["date"]), time: blank_to_nil(params["time"])})
      end

    attrs =
      if tracks_attendance? do
        Map.merge(attrs, %{
          allow_visitors?: params["allow_visitors?"] == "true",
          defines_presence?: params["defines_presence?"] == "true",
          reporting_group_type_id: blank_to_nil(params["reporting_group_type_id"]),
          reporting_title_id: blank_to_nil(params["reporting_title_id"]),
          reporting_title_scope_group_id: blank_to_nil(params["reporting_title_scope_group_id"])
        })
      else
        attrs
      end

    case SgAdmin.Groups.create_event(attrs, actor: actor) do
      {:ok, event} ->
        if tracks_attendance? && !is_recurring? do
          SgAdmin.Groups.generate_event_meeting!(event, actor: actor)
        end

        {:noreply,
         socket
         |> put_flash(:info, "Evento creado")
         |> assign(events: list_events(socket.assigns.node, actor))
         |> push_event("close_modal", %{id: "add_event_modal"})}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, "Revisa los datos del evento")}
    end
  end

  def handle_event("create_event", _params, socket),
    do: {:noreply, put_flash(socket, :error, "El título es obligatorio")}

  def handle_event("delete_event", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    id
    |> SgAdmin.Groups.get_event!(actor: actor)
    |> SgAdmin.Groups.destroy_event!(actor: actor)

    {:noreply, assign(socket, events: list_events(socket.assigns.node, actor))}
  end

  def handle_event("toggle_new_person", _params, socket) do
    {:noreply, assign(socket, new_person?: !socket.assigns.new_person?)}
  end

  def handle_event("create_member", %{"new_name" => name} = params, socket) when name != "" do
    actor = socket.assigns.current_user
    group = socket.assigns.node
    role = member_role_param(params)

    profile = SgAdmin.Accounts.create_roster_member!(%{name: name}, actor: actor)

    Groups.create_membership!(%{profile_id: profile.id, group_id: group.id, role: role},
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Miembro agregado")
     |> refresh_group_summary(actor)
     |> assign(new_person?: false)
     |> push_event("close_modal", %{id: "add_member_modal"})}
  end

  def handle_event("create_member", %{"profile_id" => profile_id} = params, socket)
      when profile_id != "" do
    actor = socket.assigns.current_user
    group = socket.assigns.node
    role = member_role_param(params)

    reactivate_or_create_membership!(profile_id, group.id, role, actor)

    {:noreply,
     socket
     |> put_flash(:info, "Miembro agregado")
     |> refresh_group_summary(actor)
     |> push_event("close_modal", %{id: "add_member_modal"})}
  end

  def handle_event("create_member", _params, socket), do: {:noreply, socket}

  def handle_event("remove_member", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    membership = Groups.get_membership!(id, actor: actor)
    Groups.update_membership!(membership, %{active: false}, actor: actor)

    {:noreply,
     socket
     |> put_flash(:info, "Miembro quitado")
     |> refresh_group_summary(actor)}
  end

  defp refresh_group_summary(socket, actor) do
    group_summary = group_summary(socket.assigns.node, actor)

    socket
    |> assign(
      group_summary: group_summary,
      available_profiles: available_profiles(group_summary.memberships, actor),
      members_query: build_members_query(group_summary)
    )
    |> Cinder.Refresh.refresh_table("members-table")
  end

  # A profile can hold more than one active membership within the subtree
  # (e.g. a mentee who leads their own downline group is also a member of
  # their mentor's group). The members table shows one row per person, so we
  # keep only their highest-role membership and let the nested group name on
  # that row point back to where it actually lives.
  defp build_members_query(group_summary) do
    require Ash.Query

    visible_ids =
      group_summary.memberships
      |> Enum.filter(&(&1.approval_status == :approved))
      |> dedupe_memberships_by_profile()
      |> Enum.map(& &1.id)

    SgAdmin.Groups.Membership
    |> Ash.Query.filter(id in ^visible_ids)
    |> Ash.Query.sort(inserted_at: :desc)
  end

  defp dedupe_memberships_by_profile(memberships) do
    memberships
    |> Enum.group_by(& &1.profile_id)
    |> Enum.map(fn {_profile_id, profile_memberships} ->
      Enum.max_by(profile_memberships, &{@role_priority[&1.role], &1.inserted_at})
    end)
  end

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp fetch!("organization", id, actor), do: Groups.get_organization!(id, actor: actor)

  defp fetch!("group", id, actor),
    do: Groups.get_group!(id, actor: actor, load: [:group_type])

  defp destroy!("organization", id, actor),
    do: Groups.destroy_organization!(Groups.get_organization!(id, actor: actor), actor: actor)

  defp destroy!("group", id, actor),
    do: Groups.destroy_group!(Groups.get_group!(id, actor: actor), actor: actor)

  defp update!("organization", id, name, actor),
    do:
      Groups.update_organization!(Groups.get_organization!(id, actor: actor), %{name: name},
        actor: actor
      )

  defp update!("group", id, name, actor),
    do: Groups.update_group!(Groups.get_group!(id, actor: actor), %{name: name}, actor: actor)

  defp create_child!("organization", nil, name, _group_type_id, actor),
    do: Groups.create_organization!(%{name: name}, actor: actor)

  defp create_child!(
         "group",
         %SgAdmin.Groups.Organization{id: org_id},
         name,
         group_type_id,
         actor
       ) do
    Groups.create_group!(
      %{name: name, group_type_id: group_type_id, organization_id: org_id, parent_id: nil},
      actor: actor
    )
  end

  defp create_child!(
         "group",
         %SgAdmin.Groups.Group{id: id, organization_id: org_id},
         name,
         group_type_id,
         actor
       ) do
    Groups.create_group!(
      %{name: name, group_type_id: group_type_id, organization_id: org_id, parent_id: id},
      actor: actor
    )
  end

  defp list_children(nil, nil, actor),
    do: Groups.list_organizations!(actor: actor) |> Enum.sort_by(& &1.name)

  defp list_children("organization", %{id: org_id}, actor) do
    Groups.list_groups!(actor: actor, load: [:group_type])
    |> Enum.filter(&(&1.organization_id == org_id && is_nil(&1.parent_id)))
    |> Enum.sort_by(& &1.name)
  end

  defp list_children("group", %{id: group_id}, actor) do
    Groups.list_groups!(actor: actor, load: [:group_type])
    |> Enum.filter(&(&1.parent_id == group_id))
    |> Enum.sort_by(& &1.name)
  end

  defp list_group_children_with_counts(group_id, actor) do
    require Ash.Query

    SgAdmin.Groups.Group
    |> Ash.Query.filter(parent_id == ^group_id)
    |> Ash.Query.load([:group_type])
    |> Ash.read!(actor: actor)
    |> Enum.sort_by(& &1.name)
    |> Enum.map(&{&1, SgAdmin.Groups.Queries.SubtreeMemberCount.count(&1.id)})
  end

  defp group_summary(%{id: group_id, group_type: group_type} = group, actor) do
    settings = group_type && group_type.settings

    all_group_ids =
      if settings && settings.shows_nested_members? do
        subtree_group_ids(group_id)
      else
        [group_id]
      end

    all_memberships =
      Groups.list_group_memberships!(
        actor: actor,
        query: [filter: [group_id: [in: all_group_ids]]],
        load: [:profile, :group]
      )

    leaders =
      all_memberships
      |> Enum.filter(&(&1.group_id == group_id and &1.role == :leader))
      |> Enum.sort_by(& &1.profile.name)

    active_memberships =
      all_memberships
      |> Enum.filter(& &1.active)
      |> Enum.sort_by(&{&1.group.name, &1.profile.name})

    approved_member_count =
      active_memberships
      |> Enum.filter(&(&1.approval_status == :approved))
      |> Enum.uniq_by(& &1.profile_id)
      |> Enum.count()

    %{
      leaders: leaders,
      memberships: active_memberships,
      member_count: approved_member_count,
      subgroup_count:
        Groups.list_groups!(actor: actor) |> Enum.count(&(&1.parent_id == group_id)),
      group: group,
      all_group_ids: all_group_ids
    }
  end

  defp subtree_group_ids(root_id), do: collect_subtree_ids([root_id], [root_id], 10)

  defp collect_subtree_ids([], acc, _hops_left), do: acc
  defp collect_subtree_ids(_frontier, acc, 0), do: acc

  defp collect_subtree_ids(frontier, acc, hops_left) do
    require Ash.Query

    child_ids =
      SgAdmin.Groups.Group
      |> Ash.Query.filter(parent_id in ^frontier)
      |> Ash.Query.select([:id])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.id)

    collect_subtree_ids(child_ids, acc ++ child_ids, hops_left - 1)
  end

  defp reactivate_or_create_membership!(profile_id, group_id, role, actor) do
    existing =
      Groups.list_group_memberships!(actor: actor)
      |> Enum.find(&(&1.profile_id == profile_id and &1.group_id == group_id))

    case existing do
      nil ->
        Groups.create_membership!(%{profile_id: profile_id, group_id: group_id, role: role},
          actor: actor
        )

      membership ->
        Groups.update_membership!(membership, %{active: true, role: role}, actor: actor)
    end
  end

  defp member_role_param(%{"role" => role}) when role in ~w[member sub_leader leader coordinator],
    do: String.to_existing_atom(role)

  defp member_role_param(_params), do: :member

  defp available_profiles(memberships, actor) do
    member_profile_ids = MapSet.new(memberships, & &1.profile_id)

    SgAdmin.Accounts.list_profiles!(actor: actor)
    |> Enum.reject(&MapSet.member?(member_profile_ids, &1.id))
    |> Enum.sort_by(& &1.name)
  end

  defp initials(name) do
    name
    |> String.split(" ", trim: true)
    |> Enum.take(2)
    |> Enum.map_join("", &String.first/1)
    |> String.upcase()
  end

  @month_names %{
    1 => "ene",
    2 => "feb",
    3 => "mar",
    4 => "abr",
    5 => "may",
    6 => "jun",
    7 => "jul",
    8 => "ago",
    9 => "sep",
    10 => "oct",
    11 => "nov",
    12 => "dic"
  }

  defp format_date(%Date{} = date) do
    month = Map.get(@month_names, date.month)
    "#{String.pad_leading(to_string(date.day), 2, "0")} #{month} #{date.year}"
  end

  defp format_date(%_{} = datetime) do
    datetime |> DateTime.to_date() |> format_date()
  end

  defp group_type_label(%{group_type: %SgAdmin.Groups.GroupType{name: name}}), do: name
  defp group_type_label(_group), do: nil

  defp allows_direct_members?(%{group_type: %{settings: %{allow_direct_members?: false}}}),
    do: false

  defp allows_direct_members?(_group), do: true

  defp list_siblings(nil, _breadcrumbs, _actor), do: []
  defp list_siblings("organization", _breadcrumbs, _actor), do: []

  defp list_siblings(_type, breadcrumbs, actor) do
    case Enum.reverse(breadcrumbs) do
      [{_current_type, %{group_type_id: group_type_id}}, {parent_type, parent} | _] ->
        parent_type
        |> list_children(parent, actor)
        |> Enum.filter(&(&1.group_type_id == group_type_id))

      _ ->
        list_children(nil, nil, actor)
    end
  end

  defp build_breadcrumbs(nil, _type, _actor), do: []

  defp build_breadcrumbs(%{} = node, "organization", _actor), do: [{"organization", node}]

  defp build_breadcrumbs(%{} = node, "group", actor) do
    org = Groups.get_organization!(node.organization_id, actor: actor)
    breadcrumbs = [{"organization", org}]

    if is_nil(node.parent_id) do
      breadcrumbs ++ [{"group", node}]
    else
      parent = Groups.get_group!(node.parent_id, actor: actor)
      build_breadcrumbs(parent, "group", actor) ++ [{"group", node}]
    end
  end

  defp editing?(editing, scope, id), do: editing == {scope, id}

  defp label(type), do: Map.get(@label, type)
  defp plural_label(type), do: Map.get(@plural_label, type)

  defp catalog_path(nil, _id), do: ~p"/admin/catalog"
  defp catalog_path(type, id), do: ~p"/admin/catalog/#{type}/#{id}"

  defp last?(list, item), do: List.last(list) == item

  attr :node, :any, required: true
  attr :member_count, :integer, required: true
  attr :depth, :integer, required: true
  attr :editing, :any, required: true
  attr :expanded_ids, :any, required: true
  attr :group_tree_cache, :any, required: true

  defp tree_row(assigns) do
    ~H"""
    <tr>
      <td>
        <div
          :if={!editing?(@editing, "group", @node.id)}
          class="flex items-center gap-1"
          style={"padding-left: #{@depth * 1.5}rem"}
        >
          <button
            type="button"
            phx-click="toggle_group_node"
            phx-value-id={@node.id}
            class="btn btn-ghost btn-xs btn-square"
          >
            <.icon
              name="hero-chevron-right"
              class={"size-4 transition-transform #{if MapSet.member?(@expanded_ids, @node.id), do: "rotate-90"}"}
            />
          </button>
          <.link navigate={catalog_path("group", @node.id)} class="link link-hover">
            {@node.name}
          </.link>
          <span :if={group_type_label(@node)} class="badge badge-ghost badge-sm">
            {group_type_label(@node)}
          </span>
        </div>

        <form
          :if={editing?(@editing, "group", @node.id)}
          phx-submit="save_edit"
          class="flex gap-2 items-center"
          style={"margin-left: #{@depth * 1.5}rem"}
        >
          <input type="hidden" name="scope" value="group" />
          <input type="hidden" name="record_id" value={@node.id} />
          <input type="text" name="name" value={@node.name} class="input input-sm" />
          <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
          <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">Cancelar</button>
        </form>
      </td>
      <td class="text-right">{@member_count}</td>
      <td class="text-right">
        <div :if={!editing?(@editing, "group", @node.id)} class="flex gap-2 justify-end">
          <button
            phx-click="edit"
            phx-value-scope="group"
            phx-value-id={@node.id}
            class="btn btn-ghost btn-xs"
          >
            Editar
          </button>
          <button
            phx-click="delete"
            phx-value-scope="group"
            phx-value-id={@node.id}
            data-confirm={"¿Eliminar \"#{@node.name}\"?"}
            class="btn btn-ghost btn-xs text-error"
          >
            Eliminar
          </button>
        </div>
      </td>
    </tr>
    <.tree_row
      :for={{child, count} <- Map.get(@group_tree_cache, @node.id, [])}
      :if={MapSet.member?(@expanded_ids, @node.id)}
      node={child}
      member_count={count}
      depth={@depth + 1}
      editing={@editing}
      expanded_ids={@expanded_ids}
      group_tree_cache={@group_tree_cache}
    />
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title="Eventos, tipos y grupos"
      active={:groups}
      badges={@admin_health.badges}
    >
      <div class="space-y-6">
        <nav class="breadcrumbs text-sm px-0">
          <ul>
            <li>
              <.link
                navigate={~p"/admin/catalog"}
                class="link link-hover opacity-70 hover:opacity-100"
              >
                Catálogo
              </.link>
            </li>
            <li :for={{crumb_type, crumb} <- @breadcrumbs}>
              <span :if={last?(@breadcrumbs, {crumb_type, crumb})} class="font-medium">
                {crumb.name}
              </span>
              <.link
                :if={!last?(@breadcrumbs, {crumb_type, crumb})}
                navigate={catalog_path(crumb_type, crumb.id)}
                class="link link-hover opacity-70 hover:opacity-100"
              >
                {crumb.name}
              </.link>
            </li>
          </ul>
        </nav>

        <div :if={@node}>
          <div :if={!editing?(@editing, @type, @node.id)} class="flex items-center justify-between">
            <h1 class="text-2xl font-bold">
              {@node.name}
              <span class="opacity-60 text-base font-normal">
                ({label(@type)}
                <%= if @type == "group" && group_type_label(@node) do %>
                  · {group_type_label(@node)}
                <% end %>)
              </span>
            </h1>
            <div class="flex gap-2 items-center">
              <form :if={length(@siblings) > 1} phx-change="switch_sibling">
                <input type="hidden" name="type" value={@type} />
                <select id={"sibling-select-#{@node.id}"} name="id" class="select select-sm">
                  <option
                    :for={sibling <- @siblings}
                    value={sibling.id}
                    selected={sibling.id == @node.id}
                  >
                    {sibling.name}
                  </option>
                </select>
              </form>
              <button
                phx-click="edit"
                phx-value-scope={@type}
                phx-value-id={@node.id}
                class="btn btn-soft btn-sm gap-1"
              >
                <.icon name="hero-pencil-square" class="size-4" /> Editar
              </button>
              <div class="dropdown dropdown-end">
                <div
                  tabindex="0"
                  role="button"
                  class="btn btn-ghost btn-sm btn-square"
                  title="Más acciones"
                >
                  <.icon name="hero-ellipsis-vertical" class="size-5" />
                </div>
                <ul
                  tabindex="0"
                  class="dropdown-content menu bg-base-100 rounded-box z-10 mt-2 w-56 p-2 shadow border border-base-300"
                >
                  <li :if={@type == "organization"}>
                    <.link navigate={~p"/admin/group-types/#{@node.id}"}>
                      <.icon name="hero-squares-2x2" class="size-4" /> Tipos de grupo
                    </.link>
                  </li>
                  <li :if={@type == "organization"}>
                    <.link navigate={~p"/admin/titles/organization/#{@node.id}"}>
                      <.icon name="hero-identification" class="size-4" /> Cargos
                    </.link>
                  </li>
                  <div :if={@type == "organization"} class="divider my-1"></div>
                  <li>
                    <button
                      phx-click="delete"
                      phx-value-scope={@type}
                      phx-value-id={@node.id}
                      data-confirm={"¿Eliminar #{label(@type) |> String.downcase()} \"#{@node.name}\"?"}
                      class="text-error"
                    >
                      <.icon name="hero-trash" class="size-4" /> Eliminar
                    </button>
                  </li>
                </ul>
              </div>
            </div>
          </div>

          <form
            :if={editing?(@editing, @type, @node.id)}
            phx-submit="save_edit"
            class="flex gap-2 items-center"
          >
            <input type="hidden" name="scope" value={@type} />
            <input type="hidden" name="record_id" value={@node.id} />
            <input type="text" name="name" value={@node.name} class="input" />
            <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
            <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">Cancelar</button>
          </form>
        </div>

        <div :if={@type == "group"} class="grid grid-cols-2 gap-4">
          <div class="card bg-base-100 shadow-sm border border-base-300">
            <div class="card-body p-4">
              <span class="text-sm opacity-60">Subgrupos</span>
              <span class="text-2xl font-bold">{@group_summary.subgroup_count}</span>
            </div>
          </div>
          <div class="card bg-base-100 shadow-sm border border-base-300">
            <div class="card-body p-4">
              <span class="text-sm opacity-60">Miembros</span>
              <span class="text-2xl font-bold">{@group_summary.member_count}</span>
            </div>
          </div>
        </div>

        <div class={if @node, do: "card bg-base-100 shadow-sm border border-base-300"}>
          <div class={if @node, do: "card-body"}>
            <div class="flex items-center gap-3 mb-6">
              <h2 class="card-title text-lg">
                {if @type == "group", do: "Subgrupos", else: plural_label(@child_type)}
              </h2>
              <button
                type="button"
                class="btn btn-primary btn-sm gap-1"
                onclick="new_child_modal.showModal()"
              >
                <.icon name="hero-plus" class="size-4" />
                Agregar {label(@child_type) |> String.downcase()}
              </button>
            </div>

            <div
              :if={length(child_type_tabs(@children)) > 1}
              role="tablist"
              class="tabs tabs-boxed tabs-sm mb-3 w-fit"
            >
              <a
                role="tab"
                class={"tab #{if is_nil(@type_filter), do: "tab-active"}"}
                phx-click="select_type_tab"
                phx-value-group_type_id=""
              >
                Todos
              </a>
              <a
                :for={group_type <- child_type_tabs(@children)}
                role="tab"
                class={"tab #{if @type_filter == group_type.id, do: "tab-active"}"}
                phx-click="select_type_tab"
                phx-value-group_type_id={group_type.id}
              >
                {group_type.name}
              </a>
            </div>

            <p
              :if={filtered_children(@children, @type_filter) == []}
              class="text-center opacity-60 py-6"
            >
              Sin {plural_label(@child_type) |> String.downcase()} todavía
            </p>

            <div
              :if={filtered_children(@children, @type_filter) != [] && !@node}
              class="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-4 gap-4"
            >
              <div
                :for={child <- filtered_children(@children, @type_filter)}
                class="group card bg-base-100 shadow-sm border border-base-300 hover:border-primary/50 hover:shadow-md transition-all"
              >
                <div class="card-body p-4 gap-3">
                  <div
                    :if={!editing?(@editing, @child_type, child.id)}
                    class="flex items-start justify-between gap-2"
                  >
                    <.link
                      navigate={catalog_path(@child_type, child.id)}
                      class="flex items-center gap-2.5 min-w-0"
                    >
                      <span class="flex items-center justify-center size-9 rounded-full bg-primary/10 text-primary shrink-0">
                        <.icon name="hero-building-office-2" class="size-5" />
                      </span>
                      <span class="link link-hover font-medium text-base truncate">
                        {child.name}
                      </span>
                    </.link>
                    <div class="flex gap-1 opacity-0 group-hover:opacity-100 transition-opacity shrink-0">
                      <button
                        phx-click="edit"
                        phx-value-scope={@child_type}
                        phx-value-id={child.id}
                        class="btn btn-ghost btn-xs btn-square"
                        title="Editar"
                      >
                        <.icon name="hero-pencil-square" class="size-4" />
                      </button>
                      <button
                        phx-click="delete"
                        phx-value-scope={@child_type}
                        phx-value-id={child.id}
                        data-confirm={"¿Eliminar \"#{child.name}\"?"}
                        class="btn btn-ghost btn-xs btn-square text-error"
                        title="Eliminar"
                      >
                        <.icon name="hero-trash" class="size-4" />
                      </button>
                    </div>
                  </div>

                  <form
                    :if={editing?(@editing, @child_type, child.id)}
                    phx-submit="save_edit"
                    class="flex gap-2 items-center"
                  >
                    <input type="hidden" name="scope" value={@child_type} />
                    <input type="hidden" name="record_id" value={child.id} />
                    <input type="text" name="name" value={child.name} class="input input-sm w-full" />
                    <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
                    <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">
                      Cancelar
                    </button>
                  </form>
                </div>
              </div>
            </div>

            <div
              :if={filtered_children(@children, @type_filter) != [] && @node && @type == "group"}
              class="overflow-x-auto"
            >
              <table class="table">
                <thead>
                  <tr>
                    <th>Nombre</th>
                    <th class="text-right">Miembros</th>
                    <th class="text-right">Acciones</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={child <- filtered_children(@children, @type_filter)}>
                    <td>
                      <div :if={!editing?(@editing, @child_type, child.id)}>
                        <.link navigate={catalog_path(@child_type, child.id)} class="link link-hover">
                          {child.name}
                        </.link>
                      </div>

                      <form
                        :if={editing?(@editing, @child_type, child.id)}
                        phx-submit="save_edit"
                        class="flex gap-2 items-center"
                      >
                        <input type="hidden" name="scope" value={@child_type} />
                        <input type="hidden" name="record_id" value={child.id} />
                        <input type="text" name="name" value={child.name} class="input input-sm" />
                        <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
                        <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">
                          Cancelar
                        </button>
                      </form>
                    </td>
                    <td class="text-right">
                      {Map.get(@root_group_counts || %{}, child.id)} miembros
                    </td>
                    <td class="text-right">
                      <div
                        :if={!editing?(@editing, @child_type, child.id)}
                        class="flex gap-2 justify-end"
                      >
                        <button
                          phx-click="edit"
                          phx-value-scope={@child_type}
                          phx-value-id={child.id}
                          class="btn btn-ghost btn-xs"
                        >
                          Editar
                        </button>
                        <button
                          phx-click="delete"
                          phx-value-scope={@child_type}
                          phx-value-id={child.id}
                          data-confirm={"¿Eliminar \"#{child.name}\"?"}
                          class="btn btn-ghost btn-xs text-error"
                        >
                          Eliminar
                        </button>
                      </div>
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>

            <div
              :if={
                filtered_children(@children, @type_filter) != [] && @node && @type == "organization"
              }
              class="overflow-x-auto"
            >
              <table class="table">
                <thead>
                  <tr>
                    <th>Nombre</th>
                    <th class="text-right">Miembros</th>
                    <th class="text-right">Acciones</th>
                  </tr>
                </thead>
                <tbody>
                  <.tree_row
                    :for={child <- filtered_children(@children, @type_filter)}
                    node={child}
                    member_count={Map.get(@root_group_counts || %{}, child.id)}
                    depth={0}
                    editing={@editing}
                    expanded_ids={@expanded_ids}
                    group_tree_cache={@group_tree_cache}
                  />
                </tbody>
              </table>
            </div>
          </div>
        </div>

        <div
          :if={@type in ["group", "organization"]}
          class="card bg-base-100 shadow-sm border border-base-300"
        >
          <div class="card-body">
            <div class="flex items-center justify-between mb-2">
              <h2 class="card-title text-lg">Eventos</h2>
              <button
                type="button"
                class="btn btn-primary btn-sm gap-1"
                onclick="add_event_modal.showModal()"
                disabled={@reporting_group_type_options == [] && @reporting_title_options == []}
              >
                <.icon name="hero-plus" class="size-4" /> Agregar evento
              </button>
            </div>

            <p :if={@events == []} class="text-sm opacity-60 py-2">
              Sin eventos programados.
            </p>

            <ul :if={@events != []} class="divide-y divide-base-200">
              <li :for={event <- @events} class="py-2 flex items-center justify-between">
                <span>
                  <span :if={event.is_recurring?}>
                    {weekday_name(event.weekday)} · {event.title || reporting_source_label(event)}
                  </span>
                  <span :if={!event.is_recurring?}>
                    {format_date(event.date)}{if event.time,
                      do: " · #{Calendar.strftime(event.time, "%H:%M")}"} · {event.title}
                  </span>
                  <span :if={event.tracks_attendance?} class="badge badge-sm ml-1">asistencia</span>
                  <span :if={event.defines_presence?} class="badge badge-sm badge-primary ml-1">
                    define presencia
                  </span>
                </span>
                <div class="flex gap-2">
                  <.link
                    :if={event.tracks_attendance?}
                    navigate={~p"/events/#{event.id}/attendance"}
                    class="btn btn-ghost btn-xs"
                  >
                    Asistencia
                  </.link>
                  <.link
                    :if={event.tracks_attendance?}
                    navigate={~p"/events/#{event.id}/dashboard"}
                    class="btn btn-ghost btn-xs"
                  >
                    Panel
                  </.link>
                  <button
                    type="button"
                    phx-click="delete_event"
                    phx-value-id={event.id}
                    data-confirm="¿Archivar este evento? Sale de las listas activas; el historial permanece."
                    class="btn btn-ghost btn-xs text-error"
                  >
                    Archivar
                  </button>
                </div>
              </li>
            </ul>

            <p
              :if={@reporting_group_type_options == [] && @reporting_title_options == []}
              class="text-sm opacity-60"
            >
              Esta organización no tiene tipos de grupo ni cargos todavía. Configúralo en "Tipos de grupo" o "Cargos".
            </p>
          </div>
        </div>

        <dialog
          :if={@type in ["group", "organization"]}
          id="add_event_modal"
          class="modal"
          phx-update="ignore"
        >
          <div class="modal-box">
            <h3 class="font-bold text-lg mb-4">Agregar evento</h3>

            <form id="add_event_form" phx-submit="create_event" class="flex flex-col gap-3">
              <input type="text" name="title" placeholder="Título del evento" class="input w-full" />
              <textarea
                name="description"
                placeholder="Descripción (opcional)"
                class="textarea w-full"
              />

              <label class="label cursor-pointer justify-start gap-2">
                <input
                  type="checkbox"
                  name="is_recurring?"
                  value="true"
                  class="toggle toggle-sm"
                  onchange="
                    document.getElementById('add_event_unico_fields').classList.toggle('hidden', this.checked);
                    document.getElementById('add_event_recurrente_fields').classList.toggle('hidden', !this.checked);
                  "
                />
                <span class="label-text">¿Es recurrente? (se repite cada semana)</span>
              </label>

              <div id="add_event_unico_fields" class="flex flex-col gap-3">
                <input type="date" name="date" placeholder="Fecha" class="input w-full" />
                <input type="time" name="time" class="input w-full" />
              </div>

              <div id="add_event_recurrente_fields" class="hidden flex-col gap-3">
                <select name="weekday" class="select w-full">
                  <option :for={{weekday, name} <- weekday_options()} value={weekday}>{name}</option>
                </select>
              </div>

              <label class="label cursor-pointer justify-start gap-2">
                <input
                  type="checkbox"
                  name="tracks_attendance?"
                  value="true"
                  class="toggle toggle-sm"
                  onchange="document.getElementById('add_event_tracking_fields').classList.toggle('hidden', !this.checked)"
                />
                <span class="label-text">¿Trackear asistencia?</span>
              </label>

              <div id="add_event_tracking_fields" class="hidden flex-col gap-3">
                <label class="label cursor-pointer justify-start gap-2">
                  <input
                    type="checkbox"
                    name="allow_visitors?"
                    value="true"
                    class="toggle toggle-sm"
                    checked
                  />
                  <span class="label-text">Permitir conteo de visitantes</span>
                </label>

                <label class="label cursor-pointer justify-start gap-2">
                  <input
                    type="checkbox"
                    name="defines_presence?"
                    value="true"
                    class="toggle toggle-sm"
                  />
                  <span class="label-text">
                    Define la presencia del tipo de grupo
                    <span class="opacity-60">(su promedio es la cifra principal)</span>
                  </span>
                </label>

                <div class="flex flex-col gap-1">
                  <p class="text-sm font-medium">¿Quién reporta asistencia?</p>
                  <p class="text-xs opacity-60">
                    Elige un tipo de grupo, un cargo, o ambos — cada roster que coincida se adjunta automáticamente.
                  </p>
                </div>

                <select name="reporting_group_type_id" class="select w-full">
                  <option value="">— No reportar por tipo de grupo —</option>
                  <option :for={{id, name} <- @reporting_group_type_options} value={id}>
                    {name}
                  </option>
                </select>

                <select
                  name="reporting_title_id"
                  class="select w-full"
                  onchange="document.getElementById('add_event_title_scope_field').classList.toggle('hidden', this.value === '')"
                >
                  <option value="">— No reportar por cargo —</option>
                  <option :for={{id, name} <- @reporting_title_options} value={id}>{name}</option>
                </select>

                <div id="add_event_title_scope_field" class="hidden flex-col gap-1">
                  <label class="label-text text-xs opacity-60">Ámbito del cargo (en qué grupo se busca a los titulares)</label>
                  <select name="reporting_title_scope_group_id" class="select w-full">
                    <option value="">Cargo a nivel organización</option>
                    <option :for={{id, name} <- @reporting_title_scope_group_options} value={id}>
                      {name}
                    </option>
                  </select>
                </div>
              </div>

              <button type="submit" class="btn btn-primary self-end">Agregar</button>
            </form>
          </div>
          <form method="dialog" class="modal-backdrop">
            <button>close</button>
          </form>
        </dialog>

        <div :if={@type == "group"} class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body">
            <div class="flex items-center justify-between mb-4">
              <h2 class="card-title text-lg">Miembros</h2>
              <button
                :if={allows_direct_members?(@group_summary.group)}
                type="button"
                class="btn btn-primary btn-sm gap-1"
                onclick="add_member_modal.showModal()"
              >
                <.icon name="hero-plus" class="size-4" /> Agregar miembro
              </button>
            </div>

            <Cinder.collection
              id="members-table"
              query={@members_query}
              actor={@current_user}
              query_opts={[load: [:profile, group: :group_type]]}
              page_size={25}
            >
              <:col :let={membership} label="Nombre" field="profile.name" filter>
                <div class="flex items-center gap-2.5">
                  <span class="flex items-center justify-center size-8 rounded-full bg-primary/10 text-primary text-xs font-semibold shrink-0">
                    {initials(membership.profile.name)}
                  </span>
                  <div>
                    <.person_link profile={membership.profile} />
                    <span :if={membership.group_id != @node.id} class="block text-xs opacity-60">
                      {membership.group.name}
                    </span>
                  </div>
                </div>
              </:col>
              <:col
                :let={membership}
                label="Rol"
                field="role"
                filter={:select}
                filter_options={[
                  options: [
                    {"Miembro", "member"},
                    {"Sublíder", "sub_leader"},
                    {"Líder", "leader"},
                    {"Coordinador", "coordinator"}
                  ],
                  prompt: "Todos los roles"
                ]}
              >
                <span class="badge badge-sm">
                  {role_label(membership_role_settings(membership), membership.role)}
                </span>
              </:col>
              <:col :let={membership} label="Ingreso" field="inserted_at" sort>
                {format_date(membership.inserted_at)}
              </:col>
              <:col :let={membership} label="">
                <button
                  :if={membership.group_id == @node.id}
                  type="button"
                  phx-click="remove_member"
                  phx-value-id={membership.id}
                  data-confirm={"¿Quitar a \"#{membership.profile.name}\" del grupo?"}
                  class="btn btn-ghost btn-xs text-error"
                >
                  Quitar
                </button>
              </:col>
              <:empty>
                <p class="text-center opacity-60 py-6">Sin miembros todavía</p>
              </:empty>
            </Cinder.collection>
          </div>
        </div>

        <dialog
          :if={@type == "group" && allows_direct_members?(@group_summary.group)}
          id="add_member_modal"
          class="modal"
          phx-update="ignore"
        >
          <div class="modal-box">
            <h3 class="font-bold text-lg mb-4">Agregar miembro</h3>

            <form phx-submit="create_member" class="flex flex-col gap-3">
              <select :if={!@new_person?} name="profile_id" class="select w-full">
                <option value="">Selecciona una persona</option>
                <option :for={profile <- @available_profiles} value={profile.id}>
                  {profile.name}
                </option>
              </select>
              <input
                :if={@new_person?}
                type="text"
                name="new_name"
                placeholder="Nombre"
                class="input w-full"
              />
              <select name="role" class="select w-full">
                <option :for={role <- [:member, :sub_leader, :leader, :coordinator]} value={role}>
                  {role_label(
                    @group_summary.group.group_type && @group_summary.group.group_type.settings,
                    role
                  )}
                </option>
              </select>
              <button
                type="button"
                phx-click="toggle_new_person"
                class="link link-hover text-sm self-start"
              >
                {if @new_person?, do: "Elegir de la lista", else: "Nueva persona"}
              </button>
              <button type="submit" class="btn btn-primary self-end">Agregar</button>
            </form>
          </div>
          <form method="dialog" class="modal-backdrop">
            <button>close</button>
          </form>
        </dialog>

        <dialog id="new_child_modal" class="modal" phx-update="ignore">
          <div class="modal-box">
            <h3 class="font-bold text-lg mb-4">Nuevo {label(@child_type) |> String.downcase()}</h3>

            <form phx-submit="create_child" id="create_child_form" class="flex flex-col gap-3">
              <input
                type="text"
                name="name"
                placeholder="Nombre"
                class="input w-full"
              />
              <select :if={@child_type == "group"} name="group_type_id" class="select w-full">
                <option :for={{id, name} <- @group_type_options} value={id}>{name}</option>
              </select>
              <button
                type="submit"
                class="btn btn-primary self-end"
                disabled={@child_type == "group" && @group_type_options == []}
              >
                Agregar
              </button>
            </form>
            <p
              :if={@child_type == "group" && @group_type_options == []}
              class="text-sm opacity-60 mt-2"
            >
              <%= if @node do %>
                Este grupo no tiene tipos de hijo permitidos todavía. Configúralo en "Tipos de grupo".
              <% else %>
                Esta organización no tiene tipos de grupo permitidos como raíz todavía. Configúralo en "Tipos de grupo".
              <% end %>
            </p>
          </div>
          <form method="dialog" class="modal-backdrop">
            <button>close</button>
          </form>
        </dialog>
      </div>
    </Layouts.admin>
    """
  end
end
