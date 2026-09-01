defmodule SgAdminWeb.AdminTitleLive do
  @moduledoc """
  Admin-only detail view for a single `Title`: rename it, grant it to a
  `Profile` at an optional scope `Group` (creating a `ProfileTitle`), and
  revoke existing grants. Reached by clicking a title in `AdminTitlesLive`.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.Groups

  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket
     |> assign(editing: false)
     |> assign_title(id)
     |> assign_options()
     |> assign_grants()}
  end

  def handle_event("edit", _params, socket) do
    {:noreply, assign(socket, editing: true)}
  end

  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, editing: false)}
  end

  def handle_event("save", %{"name" => name}, socket) when name != "" do
    actor = socket.assigns.current_user

    Groups.update_title!(socket.assigns.title, %{name: name}, actor: actor)

    {:noreply,
     socket
     |> put_flash(:info, "Cargo actualizado")
     |> assign(editing: false)
     |> assign_title(socket.assigns.title.id)}
  end

  def handle_event("save", _params, socket), do: {:noreply, socket}

  def handle_event("grant", %{"profile_id" => profile_id} = params, socket)
      when profile_id != "" do
    actor = socket.assigns.current_user
    scope_group_id = if params["scope_group_id"] == "", do: nil, else: params["scope_group_id"]

    Groups.create_profile_title!(
      %{
        profile_id: profile_id,
        title_id: socket.assigns.title.id,
        scope_group_id: scope_group_id
      },
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Cargo otorgado")
     |> assign_grants()}
  end

  def handle_event("grant", _params, socket), do: {:noreply, socket}

  def handle_event("revoke", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    Groups.ProfileTitle
    |> Ash.get!(id, actor: actor)
    |> Groups.destroy_profile_title!(actor: actor)

    {:noreply,
     socket
     |> put_flash(:info, "Cargo revocado")
     |> assign_grants()}
  end

  defp assign_title(socket, id) do
    actor = socket.assigns.current_user
    title = Groups.get_title!(id, actor: actor)
    assign(socket, title: title, page_title: title.name)
  end

  defp assign_options(socket) do
    actor = socket.assigns.current_user
    org_id = socket.assigns.title.organization_id

    profiles =
      Accounts.list_profiles!(actor: actor)
      |> Enum.sort_by(& &1.name)

    groups =
      Groups.list_groups!(actor: actor)
      |> Enum.filter(&(&1.organization_id == org_id))
      |> Enum.sort_by(& &1.name)

    assign(socket, profiles: profiles, groups: groups)
  end

  defp assign_grants(socket) do
    actor = socket.assigns.current_user
    title_id = socket.assigns.title.id

    grants =
      Groups.ProfileTitle
      |> Ash.Query.filter(title_id == ^title_id)
      |> Ash.Query.load([:profile, :scope_group])
      |> Ash.read!(actor: actor)
      |> Enum.sort_by(& &1.profile.name)

    assign(socket, grants: grants)
  end

  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title={@page_title}
      badges={@admin_health.badges}
    >
      <div class="space-y-6">
        <.link
          navigate={~p"/admin/titles/organization/#{@title.organization_id}"}
          class="link text-sm"
        >
          &larr; Volver a cargos
        </.link>

        <div class="max-w-md">
          <div :if={!@editing} class="flex items-center justify-between">
            <h1 class="text-2xl font-bold">{@title.name}</h1>
            <button phx-click="edit" class="link text-sm">Editar</button>
          </div>

          <form :if={@editing} phx-submit="save" class="flex gap-2 items-center">
            <input type="text" name="name" value={@title.name} class="input flex-1" />
            <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
            <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">Cancelar</button>
          </form>
        </div>

        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body">
            <h2 class="card-title text-lg mb-2">Otorgar cargo</h2>

            <form phx-submit="grant" class="flex flex-wrap gap-2 items-center">
              <select name="profile_id" class="select select-sm flex-1">
                <option value="">Selecciona una persona</option>
                <option :for={profile <- @profiles} value={profile.id}>{profile.name}</option>
              </select>
              <select name="scope_group_id" class="select select-sm flex-1">
                <option value="">Toda la organización</option>
                <option :for={group <- @groups} value={group.id}>{group.name}</option>
              </select>
              <button type="submit" class="btn btn-primary btn-sm">Otorgar</button>
            </form>
          </div>
        </div>

        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body">
            <h2 class="card-title text-lg mb-2">Personas con este cargo</h2>

            <p :if={@grants == []} class="opacity-60 text-sm">
              Nadie tiene este cargo todavía
            </p>

            <ul :if={@grants != []} class="divide-y divide-base-200">
              <li :for={grant <- @grants} class="py-2 flex items-center justify-between gap-4">
                <span>
                  <.person_link profile={grant.profile} />
                  <span :if={grant.scope_group} class="opacity-60 text-sm">
                    · {grant.scope_group.name}
                  </span>
                  <span :if={!grant.scope_group} class="opacity-60 text-sm">
                    · toda la organización
                  </span>
                </span>
                <button
                  phx-click="revoke"
                  phx-value-id={grant.id}
                  data-confirm="¿Revocar este cargo?"
                  class="btn btn-ghost btn-xs text-error"
                >
                  Revocar
                </button>
              </li>
            </ul>
          </div>
        </div>
      </div>
    </Layouts.admin>
    """
  end
end
