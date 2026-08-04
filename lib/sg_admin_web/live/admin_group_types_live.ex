defmodule SgAdminWeb.AdminGroupTypesLive do
  @moduledoc """
  Admin-only per-`Organization` management of `GroupType`s and the
  `GroupTypeNesting` rules between them — which types may nest under which
  others, including a type nesting under itself. Reached from
  `AdminCatalogLive`'s Organization view via a "Tipos de grupo" link.

  Toggling a checkbox in the nesting grid creates/destroys a
  `GroupTypeNesting` row directly, same idiom as the leader-toggle checkboxes
  in `AdminUserLive`.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Groups

  def mount(%{"organization_id" => organization_id}, _session, socket) do
    {:ok,
     socket
     |> assign(organization_id: organization_id)
     |> assign_organization()
     |> assign_group_types()}
  end

  def handle_event("create_group_type", %{"name" => name} = params, socket) when name != "" do
    actor = socket.assigns.current_user

    Groups.create_group_type!(
      %{
        name: name,
        organization_id: socket.assigns.organization_id,
        allow_root?: Map.has_key?(params, "allow_root?")
      },
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Tipo de grupo creado")
     |> assign_group_types()}
  end

  def handle_event("create_group_type", _params, socket), do: {:noreply, socket}

  def handle_event("toggle_allow_root", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    group_type = Groups.get_group_type!(id, actor: actor)

    Groups.update_group_type!(group_type, %{allow_root?: !group_type.allow_root?}, actor: actor)

    {:noreply, assign_group_types(socket)}
  end

  def handle_event("toggle_setting", %{"id" => id, "setting" => setting}, socket) do
    actor = socket.assigns.current_user
    group_type = Groups.get_group_type!(id, actor: actor)
    current = group_type.settings || %SgAdmin.Groups.GroupTypeSettings{}
    key = String.to_existing_atom(setting)
    updated_settings = Map.put(current, key, !Map.get(current, key))

    Groups.update_group_type!(group_type, %{settings: updated_settings}, actor: actor)

    {:noreply, assign_group_types(socket)}
  end

  def handle_event("destroy_group_type", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    group_type = Groups.get_group_type!(id, actor: actor)

    case Groups.destroy_group_type(group_type, actor: actor) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, "Tipo de grupo eliminado")
         |> assign_group_types()}

      {:error, _} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "No se puede eliminar \"#{group_type.name}\": todavía está en uso por grupos, reglas de anidamiento o horarios de eventos."
         )}
    end
  end

  def handle_event(
        "toggle_nesting",
        %{"parent-id" => parent_id, "child-id" => child_id},
        socket
      ) do
    actor = socket.assigns.current_user

    toggle_nesting(parent_id, child_id, actor)

    {:noreply, assign_group_types(socket)}
  end

  defp toggle_nesting(parent_id, child_id, actor) do
    Groups.GroupTypeNesting
    |> Ash.Query.filter(parent_type_id == ^parent_id and child_type_id == ^child_id)
    |> Ash.read_one(actor: actor)
    |> case do
      {:ok, %Groups.GroupTypeNesting{} = rule} ->
        Groups.destroy_group_type_nesting!(rule, actor: actor)

      _ ->
        Groups.create_group_type_nesting!(
          %{parent_type_id: parent_id, child_type_id: child_id},
          actor: actor
        )
    end
  end

  defp assign_organization(socket) do
    actor = socket.assigns.current_user
    org = Groups.get_organization!(socket.assigns.organization_id, actor: actor)
    assign(socket, organization: org, page_title: "Tipos de grupo · #{org.name}")
  end

  defp assign_group_types(socket) do
    actor = socket.assigns.current_user
    org_id = socket.assigns.organization_id

    group_types =
      Groups.GroupType
      |> Ash.Query.filter(organization_id == ^org_id)
      |> Ash.read!(actor: actor)
      |> Enum.sort_by(& &1.name)

    nesting_pairs =
      Groups.GroupTypeNesting
      |> Ash.Query.filter(parent_type_id in ^Enum.map(group_types, & &1.id))
      |> Ash.read!(actor: actor)
      |> MapSet.new(&{&1.parent_type_id, &1.child_type_id})

    assign(socket, group_types: group_types, nesting_pairs: nesting_pairs)
  end

  defp allowed?(nesting_pairs, parent_id, child_id),
    do: MapSet.member?(nesting_pairs, {parent_id, child_id})

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@page_title}>
      <div class="space-y-6">
        <.link
          navigate={~p"/admin/catalog/organization/#{@organization.id}"}
          class="link text-sm"
        >
          &larr; Volver a {@organization.name}
        </.link>

        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body">
            <h2 class="card-title text-lg mb-2">Tipos de grupo</h2>

            <form phx-submit="create_group_type" class="flex flex-col gap-3 mb-4">
              <input type="text" name="name" placeholder="Nombre del tipo" class="input w-full" />
              <label class="label cursor-pointer justify-start gap-2">
                <input type="checkbox" name="allow_root?" class="checkbox checkbox-sm" />
                <span class="label-text">Puede ser tipo raíz (directo bajo la organización)</span>
              </label>
              <button type="submit" class="btn btn-primary btn-sm self-end">Agregar</button>
            </form>

            <p :if={@group_types == []} class="opacity-60 text-sm">
              Sin tipos de grupo todavía
            </p>

            <ul :if={@group_types != []} class="divide-y divide-base-200">
              <li :for={group_type <- @group_types} class="py-3 flex items-center justify-between gap-4">
                <span class="font-medium">{group_type.name}</span>
                <div class="flex items-center gap-4">
                  <label class="label cursor-pointer gap-2" title="Puede crearse directamente bajo la organización">
                    <span class="label-text text-sm">Raíz</span>
                    <input
                      type="checkbox"
                      checked={group_type.allow_root?}
                      phx-click="toggle_allow_root"
                      phx-value-id={group_type.id}
                      class="checkbox checkbox-sm"
                    />
                  </label>
                  <label class="label cursor-pointer gap-2" title="Muestra miembros de todos los subgrupos de forma recursiva">
                    <span class="label-text text-sm">Ver anidados</span>
                    <input
                      type="checkbox"
                      checked={group_type.settings && group_type.settings.shows_nested_members?}
                      phx-click="toggle_setting"
                      phx-value-id={group_type.id}
                      phx-value-setting="shows_nested_members?"
                      class="checkbox checkbox-sm"
                    />
                  </label>
                  <label class="label cursor-pointer gap-2" title="Permite agregar miembros directamente al grupo">
                    <span class="label-text text-sm">Miembros directos</span>
                    <input
                      type="checkbox"
                      checked={is_nil(group_type.settings) || group_type.settings.allow_direct_members?}
                      phx-click="toggle_setting"
                      phx-value-id={group_type.id}
                      phx-value-setting="allow_direct_members?"
                      class="checkbox checkbox-sm"
                    />
                  </label>
                  <button
                    phx-click="destroy_group_type"
                    phx-value-id={group_type.id}
                    data-confirm={"¿Eliminar el tipo \"#{group_type.name}\"?"}
                    class="btn btn-ghost btn-xs text-error"
                  >
                    Eliminar
                  </button>
                </div>
              </li>
            </ul>
          </div>
        </div>

        <div :if={@group_types != []} class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body">
            <h2 class="card-title text-lg mb-2">Anidamiento permitido</h2>
            <p class="text-sm opacity-70 mb-4">
              Marca qué tipos (columnas) pueden ser hijos directos de cada tipo (filas). Un tipo puede permitirse a sí mismo.
            </p>

            <div class="overflow-x-auto">
              <table class="table">
                <thead>
                  <tr>
                    <th>Padre \ Hijo</th>
                    <th :for={child <- @group_types} class="text-center">{child.name}</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={parent <- @group_types}>
                    <th>{parent.name}</th>
                    <td :for={child <- @group_types} class="text-center">
                      <input
                        type="checkbox"
                        checked={allowed?(@nesting_pairs, parent.id, child.id)}
                        phx-click="toggle_nesting"
                        phx-value-parent-id={parent.id}
                        phx-value-child-id={child.id}
                        class="checkbox checkbox-sm"
                      />
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>
          </div>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end
end
