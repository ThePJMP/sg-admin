defmodule SgAdminWeb.AdminGroupCreateLive do
  @moduledoc """
  Alta de un grupo (`/admin/grupos/nueva`) — `design_handoff_admin` §3,
  PLAN.md Etapa 12. Solo pide nombre, tipo y dónde vive; redirige al detalle
  (`AdminGroupLive`) para líderes, personas y el resto. Mismo patrón que el
  alta de tipo de grupo.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Group, GroupType}

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user

    organization =
      case Groups.list_organizations!(actor: actor) do
        [org | _] -> org
        _ -> nil
      end

    types =
      if organization do
        GroupType
        |> Ash.Query.filter(organization_id == ^organization.id)
        |> Ash.read!(actor: actor)
        |> Enum.sort_by(& &1.name)
      else
        []
      end

    parents =
      if organization do
        Group
        |> Ash.Query.filter(organization_id == ^organization.id)
        |> Ash.Query.load(:group_type)
        |> Ash.read!(actor: actor)
        |> Enum.map(fn g ->
          %{id: g.id, label: (g.group_type && "#{g.name} · #{g.group_type.name}") || g.name}
        end)
        |> Enum.sort_by(& &1.label)
      else
        []
      end

    {:ok,
     assign(socket,
       page_title: "Nuevo grupo",
       organization: organization,
       types: types,
       parents: parents,
       form: to_form(%{"name" => "", "group_type_id" => "", "parent_id" => ""})
     )}
  end

  @impl true
  def handle_event("form_change", params, socket) do
    {:noreply, assign(socket, form: to_form(params))}
  end

  def handle_event("save", params, socket) do
    actor = socket.assigns.current_user

    attrs = %{
      name: String.trim(params["name"] || ""),
      organization_id: socket.assigns.organization.id,
      group_type_id: blank(params["group_type_id"]),
      parent_id: blank(params["parent_id"])
    }

    case Groups.create_group(attrs, actor: actor) do
      {:ok, group} ->
        {:noreply,
         socket
         |> put_flash(:info, "Grupo creado. Ahora asígnale líderes y personas.")
         |> push_navigate(to: ~p"/admin/grupos/#{group.id}")}

      {:error, _} ->
        {:noreply,
         socket
         |> assign(form: to_form(params))
         |> put_flash(:error, "No se pudo crear: revisa el nombre y que el tipo pueda ir ahí.")}
    end
  end

  defp blank(nil), do: nil
  defp blank(""), do: nil
  defp blank(v), do: v

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      badges={@admin_health.badges}
      active={:groups}
      back={~p"/admin/grupos"}
      back_label="Grupos y líderes"
      page_title="Nuevo grupo"
      subtitle="Nombre, tipo y dónde vive. El resto —líderes, personas, eventos— se configura en el detalle."
    >
      <:primary_action>
        <button type="submit" form="group-create-form" class="btn btn-primary btn-sm">
          Crear grupo
        </button>
      </:primary_action>

      <div
        :if={!@organization}
        class="rounded-lg border border-base-300 bg-base-100 p-6 text-sm text-base-content/60"
      >
        Todavía no hay ninguna organización configurada.
      </div>

      <form
        :if={@organization}
        id="group-create-form"
        phx-change="form_change"
        phx-submit="save"
        class="max-w-md space-y-5"
      >
        <label class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
            Nombre del grupo
          </span>
          <input
            name="name"
            value={@form.params["name"]}
            autocomplete="off"
            class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
          />
        </label>

        <label class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
            Tipo de grupo
          </span>
          <select
            name="group_type_id"
            class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
          >
            <option value="">Sin tipo</option>
            <option
              :for={type <- @types}
              value={type.id}
              selected={@form.params["group_type_id"] == type.id}
            >
              {type.name}
            </option>
          </select>
          <span :if={@types == []} class="text-xs text-base-content/50">
            No hay tipos todavía. Créalos en <.link
              navigate={~p"/admin/tipos"}
              class="link link-hover font-semibold"
            >Tipos de grupo</.link>.
          </span>
        </label>

        <label class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
            Dentro de
          </span>
          <select
            name="parent_id"
            class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
          >
            <option value="">Directamente bajo la organización</option>
            <option
              :for={p <- @parents}
              value={p.id}
              selected={@form.params["parent_id"] == p.id}
            >
              {p.label}
            </option>
          </select>
          <span class="text-xs text-base-content/50">
            El tipo elegido tiene que poder anidarse bajo el del grupo padre.
          </span>
        </label>
      </form>
    </Layouts.admin>
    """
  end
end
