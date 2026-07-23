defmodule SgAdminWeb.MembersLive do
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups

  def mount(%{"id" => group_id}, _session, socket) do
    actor = socket.assigns.current_user
    group = Groups.get_group!(group_id, actor: actor)

    {:ok,
     socket
     |> assign(group: group, editing_id: nil, page_title: "Miembros — #{group.name}")
     |> assign_members()
     |> assign_new_form()}
  end

  def handle_event("edit", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    member = Groups.get_member!(id, actor: actor)

    form =
      Groups.form_to_update_member(member, actor: actor, as: "edit_member", id: "edit-member-form")
      |> to_form()

    {:noreply, assign(socket, editing_id: id, edit_form: form)}
  end

  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, editing_id: nil)}
  end

  def handle_event("validate_new", %{"new_member" => params}, socket) do
    {:noreply, assign(socket, new_form: AshPhoenix.Form.validate(socket.assigns.new_form, params))}
  end

  def handle_event("create", %{"new_member" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.new_form, params: params) do
      {:ok, _member} ->
        {:noreply,
         socket
         |> put_flash(:info, "Miembro agregado")
         |> assign_members()
         |> assign_new_form()}

      {:error, form} ->
        {:noreply, assign(socket, new_form: form)}
    end
  end

  def handle_event("validate_edit", %{"edit_member" => params}, socket) do
    {:noreply, assign(socket, edit_form: AshPhoenix.Form.validate(socket.assigns.edit_form, params))}
  end

  def handle_event("save_edit", %{"edit_member" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.edit_form, params: params) do
      {:ok, _member} ->
        {:noreply,
         socket
         |> put_flash(:info, "Miembro actualizado")
         |> assign(editing_id: nil)
         |> assign_members()}

      {:error, form} ->
        {:noreply, assign(socket, edit_form: form)}
    end
  end

  def handle_event("toggle_active", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    member = Enum.find(socket.assigns.members, &(&1.id == id))

    Groups.update_member!(member, %{active: !member.active}, actor: actor)

    {:noreply, assign_members(socket)}
  end

  defp assign_members(socket) do
    members =
      Groups.list_group_members!(
        actor: socket.assigns.current_user,
        query: [filter: [group_id: socket.assigns.group.id]]
      )
      |> Enum.sort_by(&{!&1.active, &1.name})

    assign(socket, members: members)
  end

  defp assign_new_form(socket) do
    form =
      Groups.form_to_create_member(socket.assigns.group.id,
        actor: socket.assigns.current_user,
        as: "new_member",
        id: "new-member-form"
      )
      |> to_form()

    assign(socket, new_form: form)
  end

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@group.name}>
      <.link navigate={~p"/groups/#{@group.id}/attendance"} class="link text-sm">
        Tomar asistencia
      </.link>

      <ul class="divide-y mt-6">
        <li :for={member <- @members} class="py-2">
          <div :if={@editing_id != member.id} class="flex items-center justify-between">
            <span class={not member.active && "opacity-50 line-through"}>{member.name}</span>
            <div class="flex gap-2">
              <button phx-click="edit" phx-value-id={member.id} class="link text-sm">
                Editar
              </button>
              <button phx-click="toggle_active" phx-value-id={member.id} class="link text-sm">
                {if member.active, do: "Marcar inactivo", else: "Reactivar"}
              </button>
            </div>
          </div>

          <.form
            :if={@editing_id == member.id}
            for={@edit_form}
            id="edit-member-form"
            phx-change="validate_edit"
            phx-submit="save_edit"
            class="space-y-2"
          >
            <.input field={@edit_form[:name]} label="Nombre" required />
            <.input field={@edit_form[:phone]} label="Teléfono" />
            <.input field={@edit_form[:email]} label="Email" />
            <div class="flex gap-2">
              <.button variant="primary">Guardar</.button>
              <button type="button" phx-click="cancel_edit" class="btn btn-soft">Cancelar</button>
            </div>
          </.form>
        </li>
      </ul>

      <h2 class="text-lg font-semibold mt-8 mb-2">Agregar miembro</h2>
      <.form for={@new_form} id="new-member-form" phx-change="validate_new" phx-submit="create" class="space-y-2">
        <.input field={@new_form[:name]} label="Nombre" required />
        <.input field={@new_form[:phone]} label="Teléfono (opcional)" />
        <.input field={@new_form[:email]} label="Email (opcional)" />
        <.button variant="primary">Agregar</.button>
      </.form>
    </Layouts.dashboard>
    """
  end
end
