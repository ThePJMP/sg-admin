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

  def mount(_params, _session, socket) do
    {:ok, assign(socket, editing: nil)}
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

    {:noreply,
     socket
     |> assign(
       page_title: "Catálogo",
       editing: nil,
       node: node,
       type: type,
       children: children,
       breadcrumbs: breadcrumbs,
       siblings: siblings,
       group_summary: group_summary
     )}
  end

  def handle_event("edit", %{"scope" => scope, "id" => id}, socket) do
    {:noreply, assign(socket, editing: {scope, id})}
  end

  def handle_event("switch_sibling", %{"type" => type, "id" => id}, socket) do
    {:noreply, push_patch(socket, to: catalog_path(type, id))}
  end

  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, editing: nil)}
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
      {:noreply, assign(socket, children: list_children(socket.assigns.type, socket.assigns.node, actor))}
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
     |> assign(editing: nil, node: node, group_summary: group_summary)
     |> assign(children: list_children(socket.assigns.type, node, actor))}
  end

  def handle_event("create_child", %{"name" => name}, socket) when name != "" do
    actor = socket.assigns.current_user
    create_child!(socket.assigns.child_type, socket.assigns.node, name, actor)

    {:noreply,
     socket
     |> put_flash(:info, "#{Map.get(@label, socket.assigns.child_type)} creada")
     |> assign(children: list_children(socket.assigns.type, socket.assigns.node, actor))
     |> push_event("close_modal", %{id: "new_child_modal"})}
  end

  def handle_event("create_child", _params, socket), do: {:noreply, socket}

  defp fetch!("organization", id, actor), do: Groups.get_organization!(id, actor: actor)
  defp fetch!("group", id, actor), do: Groups.get_group!(id, actor: actor)

  defp destroy!("organization", id, actor),
    do: Groups.destroy_organization!(Groups.get_organization!(id, actor: actor), actor: actor)

  defp destroy!("group", id, actor),
    do: Groups.destroy_group!(Groups.get_group!(id, actor: actor), actor: actor)

  defp update!("organization", id, name, actor),
    do:
      Groups.update_organization!(Groups.get_organization!(id, actor: actor), %{name: name}, actor: actor)

  defp update!("group", id, name, actor),
    do: Groups.update_group!(Groups.get_group!(id, actor: actor), %{name: name}, actor: actor)

  defp create_child!("organization", nil, name, actor),
    do: Groups.create_organization!(%{name: name}, actor: actor)

  defp create_child!("group", %{id: id, parent_id: parent_id, organization_id: org_id}, name, actor) do
    # If creating under an organization (no parent), parent_id is nil and we use the org's id as organization_id.
    # If creating under another group (has parent), parent_id is the group's id, org_id stays the same.
    if is_nil(parent_id) do
      # Creating under organization
      Groups.create_group!(%{type: :small_group, name: name, organization_id: id, parent_id: nil}, actor: actor)
    else
      # Creating under a group (that group itself may have a parent)
      Groups.create_group!(%{type: :small_group, name: name, organization_id: org_id, parent_id: id}, actor: actor)
    end
  end

  defp list_children(nil, nil, actor),
    do: Groups.list_organizations!(actor: actor) |> Enum.sort_by(& &1.name)

  defp list_children("organization", %{id: org_id}, actor) do
    Groups.list_groups!(actor: actor)
    |> Enum.filter(&(&1.organization_id == org_id && is_nil(&1.parent_id)))
    |> Enum.sort_by(& &1.name)
  end

  defp list_children("group", %{id: group_id}, actor) do
    Groups.list_groups!(actor: actor)
    |> Enum.filter(&(&1.parent_id == group_id))
    |> Enum.sort_by(& &1.name)
  end

  defp group_summary(%{id: group_id} = group, actor) do
    memberships =
      Groups.list_group_memberships!(
        actor: actor,
        query: [filter: [group_id: group_id]],
        load: [:profile]
      )

    {leaders, members} = Enum.split_with(memberships, &(&1.role == :leader))

    %{
      leaders: Enum.sort_by(leaders, & &1.profile.name),
      member_count: length(members),
      group: group
    }
  end

  @group_type_label %{
    network: "Red",
    zone: "Zona",
    small_group: "Grupo pequeño",
    discipleship: "Discipulado",
    ministry: "Ministerio",
    event: "Evento"
  }

  defp group_type_label(type), do: Map.get(@group_type_label, type, to_string(type))

  defp list_siblings(nil, _breadcrumbs, _actor), do: []
  defp list_siblings("organization", _breadcrumbs, _actor), do: []

  defp list_siblings(_type, breadcrumbs, actor) do
    case Enum.reverse(breadcrumbs) do
      [_current, {parent_type, parent} | _] -> list_children(parent_type, parent, actor)
      _ -> list_children(nil, nil, actor)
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

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile}>
      <div class="space-y-6">
        <nav class="breadcrumbs text-sm px-0">
          <ul>
            <li>
              <.link navigate={~p"/admin/catalog"} class="link link-hover opacity-70 hover:opacity-100">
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
                ({label(@type)}<%= if @type == "group" do %> · {group_type_label(@node.type)}<% end %>)
              </span>
            </h1>
            <div class="flex gap-2 items-center">
              <form :if={length(@siblings) > 1} phx-change="switch_sibling">
                <input type="hidden" name="type" value={@type} />
                <select id={"sibling-select-#{@node.id}"} name="id" class="select select-sm">
                  <option :for={sibling <- @siblings} value={sibling.id} selected={sibling.id == @node.id}>
                    {sibling.name}
                  </option>
                </select>
              </form>
              <button
                phx-click="edit"
                phx-value-scope={@type}
                phx-value-id={@node.id}
                class="btn btn-ghost btn-sm"
              >
                Editar
              </button>
              <button
                phx-click="delete"
                phx-value-scope={@type}
                phx-value-id={@node.id}
                data-confirm={"¿Eliminar #{label(@type) |> String.downcase()} \"#{@node.name}\"?"}
                class="btn btn-ghost btn-sm text-error"
              >
                Eliminar
              </button>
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

        <div :if={@type == "group"} class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body">
            <h2 class="card-title text-lg mb-2">Resumen</h2>

            <div class="flex flex-wrap gap-2 mb-4">
              <.link navigate={~p"/groups/#{@node.id}/dashboard"} class="btn btn-soft btn-sm">
                Panel
              </.link>
              <.link navigate={~p"/groups/#{@node.id}/members"} class="btn btn-soft btn-sm">
                Miembros ({@group_summary.member_count})
              </.link>
              <.link navigate={~p"/groups/#{@node.id}/attendance"} class="btn btn-soft btn-sm">
                Asistencia
              </.link>
            </div>

            <h3 class="font-medium mb-2">Líderes</h3>
            <p :if={@group_summary.leaders == []} class="opacity-60 text-sm">
              Sin líderes asignados
            </p>
            <ul :if={@group_summary.leaders != []} class="divide-y divide-base-200">
              <li :for={membership <- @group_summary.leaders} class="py-2">
                {membership.profile.name}
              </li>
            </ul>
          </div>
        </div>

        <div :if={@type != "organization" && @type != "group"} class="hidden">
          <!-- placeholder for future logic -->
        </div>

        <div :if={@type && @type != "organization"} class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body">
            <div class="flex items-center justify-between mb-2">
              <h2 class="card-title text-lg">{plural_label("group")}</h2>
              <button
                type="button"
                class="btn btn-primary btn-sm"
                onclick="new_child_modal.showModal()"
              >
                Agregar
              </button>
            </div>

            <p :if={@children == []} class="text-center opacity-60 py-6">
              Sin {plural_label("group") |> String.downcase()} todavía
            </p>

            <ul :if={@children != [] && !@node} class="divide-y divide-base-200">
              <li :for={child <- @children} class="py-3 flex items-center justify-between">
                <div :if={!editing?(@editing, "group", child.id)}>
                  <.link navigate={catalog_path("group", child.id)} class="link link-hover font-medium">
                    {child.name}
                  </.link>
                </div>

                <form
                  :if={editing?(@editing, "group", child.id)}
                  phx-submit="save_edit"
                  class="flex gap-2 items-center"
                >
                  <input type="hidden" name="scope" value="group" />
                  <input type="hidden" name="record_id" value={child.id} />
                  <input type="text" name="name" value={child.name} class="input input-sm" />
                  <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
                  <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">
                    Cancelar
                  </button>
                </form>

                <div :if={!editing?(@editing, "group", child.id)} class="flex gap-2">
                  <button
                    phx-click="edit"
                    phx-value-scope="group"
                    phx-value-id={child.id}
                    class="btn btn-ghost btn-xs"
                  >
                    Editar
                  </button>
                  <button
                    phx-click="delete"
                    phx-value-scope="group"
                    phx-value-id={child.id}
                    data-confirm={"¿Eliminar \"#{child.name}\"?"}
                    class="btn btn-ghost btn-xs text-error"
                  >
                    Eliminar
                  </button>
                </div>
              </li>
            </ul>

            <div :if={@children != [] && @node} class="overflow-x-auto">
              <table class="table">
                <thead>
                  <tr>
                    <th>Nombre</th>
                    <th class="text-right">Acciones</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={child <- @children}>
                    <td>
                      <div :if={!editing?(@editing, "group", child.id)}>
                        <.link navigate={catalog_path("group", child.id)} class="link link-hover">
                          {child.name}
                        </.link>
                      </div>

                      <form
                        :if={editing?(@editing, "group", child.id)}
                        phx-submit="save_edit"
                        class="flex gap-2 items-center"
                      >
                        <input type="hidden" name="scope" value="group" />
                        <input type="hidden" name="record_id" value={child.id} />
                        <input type="text" name="name" value={child.name} class="input input-sm" />
                        <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
                        <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">
                          Cancelar
                        </button>
                      </form>
                    </td>
                    <td class="text-right">
                      <div :if={!editing?(@editing, "group", child.id)} class="flex gap-2 justify-end">
                        <button
                          phx-click="edit"
                          phx-value-scope="group"
                          phx-value-id={child.id}
                          class="btn btn-ghost btn-xs"
                        >
                          Editar
                        </button>
                        <button
                          phx-click="delete"
                          phx-value-scope="group"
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
          </div>
        </div>

        <dialog :if={@type && @type != "organization"} id="new_child_modal" class="modal">
          <div class="modal-box">
            <h3 class="font-bold text-lg mb-4">Nuevo grupo</h3>

            <form phx-submit="create_child" id="create_child_form" class="flex gap-2 items-center">
              <input
                type="text"
                name="name"
                placeholder="Nombre del grupo"
                class="input flex-1"
              />
              <button type="submit" class="btn btn-primary">Agregar</button>
            </form>
          </div>
          <form method="dialog" class="modal-backdrop">
            <button>close</button>
          </form>
        </dialog>
      </div>
    </Layouts.dashboard>
    """
  end
end
