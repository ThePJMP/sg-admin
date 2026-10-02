defmodule SgAdminWeb.AdminTitleLive do
  @moduledoc """
  Cargo — alta (`/admin/cargos/nuevo`) y detalle (`/admin/cargos/:id`),
  `design_handoff_admin` §12. Una sola pantalla: renombrar, un formulario
  "Otorgar cargo" (persona + alcance — toda la organización o un grupo
  específico), la lista de personas con ese cargo y "Revocar" por fila, y
  la zona destructiva. Eliminar un cargo revoca en cascada todos sus
  otorgamientos (`ProfileTitle.title_id` tiene `on_delete: :delete` —
  ver `SgAdmin.Groups.ProfileTitle`).

  "Nuevo cargo" y el nombre de cada fila de la tabla (`AdminTitlesLive`)
  apuntan aquí, mismo patrón que Tipo de grupo / Evento.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.Groups
  alias SgAdmin.Groups.Title

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket
     |> assign(new?: false, editing: false, dialog: nil, dialog_typed: "")
     |> load(id)}
  end

  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user

    organization_id =
      case Groups.current_organization!(actor: actor) do
        %{id: id} -> id
        nil -> nil
      end

    {:ok,
     assign(socket,
       new?: true,
       editing: false,
       dialog: nil,
       dialog_typed: "",
       organization_id: organization_id,
       page_title: "Nuevo cargo",
       title: nil,
       profiles: [],
       groups: [],
       grants: []
     )}
  end

  defp load(socket, id) do
    actor = socket.assigns.current_user

    title =
      Title
      |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
      |> Ash.Query.filter(id == ^id)
      |> Ash.read_one!()

    profiles = Accounts.list_profiles!(actor: actor) |> Enum.sort_by(& &1.name)

    groups =
      Groups.list_groups!(actor: actor)
      |> Enum.filter(&(&1.organization_id == title.organization_id))
      |> Enum.sort_by(& &1.name)

    grants =
      Groups.ProfileTitle
      |> Ash.Query.filter(title_id == ^title.id)
      |> Ash.Query.load([:profile, :scope_group])
      |> Ash.read!(actor: actor)
      |> Enum.sort_by(& &1.profile.name)

    assign(socket,
      title: title,
      page_title: title.name,
      profiles: profiles,
      groups: groups,
      grants: grants
    )
  end

  @impl true
  def handle_event("edit", _params, socket) do
    {:noreply, assign(socket, editing: true)}
  end

  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, editing: false)}
  end

  def handle_event("save", %{"name" => name}, %{assigns: %{new?: true}} = socket)
      when name != "" do
    actor = socket.assigns.current_user

    case Groups.create_title(%{name: name, organization_id: socket.assigns.organization_id},
           actor: actor
         ) do
      {:ok, title} ->
        {:noreply,
         socket
         |> put_flash(:info, "Cargo creado")
         |> push_navigate(to: ~p"/admin/cargos/#{title.id}")}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, "No se pudo crear. ¿Ya existe un cargo con ese nombre?")}
    end
  end

  def handle_event("save", _params, %{assigns: %{new?: true}} = socket), do: {:noreply, socket}

  def handle_event("save", %{"name" => name}, socket) when name != "" do
    actor = socket.assigns.current_user

    case Groups.update_title(socket.assigns.title, %{name: name}, actor: actor) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Cargo actualizado")
         |> assign(editing: false)
         |> load(socket.assigns.title.id)}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, "No se pudo guardar. ¿Ya existe otro cargo con ese nombre?")}
    end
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
     |> load(socket.assigns.title.id)}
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
     |> load(socket.assigns.title.id)}
  end

  def handle_event("dialog_open", %{"which" => which}, socket) do
    {:noreply,
     assign(socket, dialog: title_dialog(which, socket.assigns.title), dialog_typed: "")}
  end

  def handle_event("dialog_close", _params, socket), do: {:noreply, assign(socket, dialog: nil)}

  def handle_event("dialog_type", %{"confirmation" => value}, socket) do
    {:noreply, assign(socket, dialog_typed: value)}
  end

  def handle_event("archive", _params, socket) do
    Groups.destroy_title!(socket.assigns.title, actor: socket.assigns.current_user)
    {:noreply, push_navigate(socket, to: ~p"/admin/cargos")}
  end

  def handle_event("unarchive", _params, socket) do
    Groups.unarchive_title!(socket.assigns.title, actor: socket.assigns.current_user)

    {:noreply,
     socket
     |> put_flash(:info, "Cargo restaurado")
     |> assign(dialog: nil)
     |> load(socket.assigns.title.id)}
  end

  def handle_event("delete", _params, socket) do
    Groups.delete_title_permanently!(socket.assigns.title, actor: socket.assigns.current_user)
    {:noreply, push_navigate(socket, to: ~p"/admin/cargos")}
  end

  defp title_dialog("archive", title) do
    %{
      title: "Archivar #{title.name}",
      body: "Sale de la lista activa de cargos. Sus otorgamientos permanecen intactos.",
      confirm_label: "Archivar",
      event: "archive"
    }
  end

  defp title_dialog("delete", title) do
    %{
      title: "Borrar #{title.name} definitivamente",
      body:
        "Se borra el cargo de forma permanente y revoca de inmediato todos sus otorgamientos. No se puede deshacer.",
      confirm_label: "Borrar definitivamente",
      event: "delete",
      require: title.name
    }
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:titles}
      back={~p"/admin/cargos"}
      back_label="Cargos"
      page_title={(@new? && "Nuevo cargo") || @title.name}
      subtitle="Cargo transversal de la iglesia, independiente del rol dentro de un grupo."
    >
      <:primary_action :if={@new?}>
        <button type="submit" form="title-form" class="btn btn-primary btn-sm">
          Crear cargo
        </button>
      </:primary_action>

      <div
        :if={!@new? && @title.archived_at}
        class="mb-5 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-error/40 bg-error/10 px-4 py-3 text-sm text-error"
      >
        <span>Este cargo está archivado.</span>
        <button phx-click="unarchive" class="btn btn-outline btn-xs">Restaurar</button>
      </div>

      <div :if={@new?} class="max-w-md">
        <form id="title-form" phx-submit="save" class="flex flex-col gap-2">
          <label class="flex flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
              Nombre del cargo
            </span>
            <input
              name="name"
              placeholder="Anciano"
              class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
            />
          </label>
        </form>
      </div>

      <div :if={!@new?} class="grid grid-cols-1 gap-6 lg:grid-cols-[minmax(0,1fr)_320px]">
        <div class="min-w-0 space-y-6">
          <div class="max-w-md">
            <div :if={!@editing} class="flex items-center justify-between">
              <h2 class="text-2xl font-bold">{@title.name}</h2>
              <button phx-click="edit" class="link text-sm">Editar</button>
            </div>

            <form :if={@editing} phx-submit="save" class="flex gap-2 items-center">
              <input
                type="text"
                name="name"
                value={@title.name}
                class="h-10 flex-1 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
              />
              <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
              <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">
                Cancelar
              </button>
            </form>
          </div>

          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <h2 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
              Otorgar cargo
            </h2>

            <form phx-submit="grant" class="mt-3 flex flex-wrap gap-2 items-center">
              <select aria-label="Persona" name="profile_id" class="select select-sm flex-1">
                <option value="">Selecciona una persona</option>
                <option :for={profile <- @profiles} value={profile.id}>{profile.name}</option>
              </select>
              <select
                aria-label="Grupo del cargo"
                name="scope_group_id"
                class="select select-sm flex-1"
              >
                <option value="">Toda la organización</option>
                <option :for={group <- @groups} value={group.id}>{group.name}</option>
              </select>
              <button type="submit" class="btn btn-primary btn-sm">Otorgar</button>
            </form>
          </div>

          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <h2 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
              Personas con este cargo
            </h2>

            <p :if={@grants == []} class="mt-3 text-sm text-base-content/60">
              Nadie tiene este cargo todavía
            </p>

            <ul :if={@grants != []} class="mt-3 divide-y divide-base-200">
              <li :for={grant <- @grants} class="py-2 flex items-center justify-between gap-4">
                <span>
                  <span class="font-medium">{grant.profile.name}</span>
                  <span class="opacity-60 text-sm">
                    · {(grant.scope_group && grant.scope_group.name) || "toda la organización"}
                  </span>
                </span>
                <button
                  phx-click="revoke"
                  phx-value-id={grant.id}
                  data-confirm="¿Revocar este cargo?"
                  class="link link-hover text-sm text-base-content/60"
                >
                  Revocar
                </button>
              </li>
            </ul>
          </div>
        </div>

        <aside class="space-y-5">
          <div class="rounded-lg border border-error/40 bg-base-100 p-4">
            <div class="mb-2 text-[11px] font-semibold uppercase tracking-wide text-error">
              Zona destructiva
            </div>
            <button
              :if={!@title.archived_at}
              phx-click="dialog_open"
              phx-value-which="archive"
              class="btn btn-outline btn-sm w-full"
            >
              Archivar cargo
            </button>
            <button
              :if={permanent_delete_enabled?()}
              phx-click="dialog_open"
              phx-value-which="delete"
              class="btn btn-outline btn-error btn-sm mt-2 w-full"
            >
              Eliminar cargo
            </button>
          </div>
        </aside>
      </div>

      <.destructive_dialog dialog={@dialog} typed={@dialog_typed} />
    </Layouts.admin>
    """
  end
end
