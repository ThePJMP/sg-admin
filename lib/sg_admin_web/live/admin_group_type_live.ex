defmodule SgAdminWeb.AdminGroupTypeLive do
  @moduledoc """
  Tipo de grupo — alta (`/admin/group-types/new`) y detalle (`/admin/group-types/:id`),
  `design_handoff_admin` "Detalle de tipo de grupo". Un tipo de grupo es una
  plantilla de comportamiento: lo que se decide aquí gobierna a todos sus
  grupos a la vez.

  "Nuevo tipo" y el nombre de cada fila de la tabla (`AdminGroupTypesTableLive`)
  apuntan aquí. El alta solo pide nombre y `allow_root?` y redirige al detalle para
  configurar el resto (mismo patrón que "Detalle de grupo"). El formulario
  "Guardar tipo" del detalle persiste el nombre, `allow_root?` y todos los
  `GroupTypeSettings` de una vez; las casillas de "Qué puede contener"
  crean/destruyen filas de `GroupTypeNesting` al instante. Reemplaza a la
  antigua `AdminGroupTypesLive` (alta + matriz de anidamiento por
  organización), ya retirada.

  Estilo DaisyUI como el resto del panel, no las reglas de 2px del mockup
  (decisión de la Etapa 1). Desviación consciente: el mockup lista cuatro
  casillas en "Quién entra en él"; aquí van cinco — se añade
  `exclusive_membership?`, que hoy solo se puede editar desde esta pantalla.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Event, Group, GroupType, GroupTypeNesting, GroupTypeSettings}

  @setting_flags [
    :allow_direct_members?,
    :shows_nested_members?,
    :allow_leader_subgroups?,
    :exclusive_membership?,
    :follow_up_assignable?
  ]

  @role_labels [:member_label, :sub_leader_label, :leader_label, :coordinator_label]

  @flag_copy %{
    allow_direct_members?: {
      "Admite miembros directos",
      "Se pueden añadir personas al grupo en sí. Sin esto el tipo solo agrupa a otros grupos y nunca aparece en una lista de asistencia."
    },
    shows_nested_members?: {
      "Cuenta a los miembros de sus subgrupos",
      "Sus listas y totales suman a todo el árbol que cuelga debajo, no solo a los suyos."
    },
    allow_leader_subgroups?: {
      "Su líder puede crear subgrupos",
      "Sin pasar por un administrador, dentro de los tipos permitidos arriba."
    },
    exclusive_membership?: {
      "Pertenencia exclusiva",
      "Una persona solo puede estar en un grupo de este tipo a la vez."
    },
    follow_up_assignable?: {
      "Sus líderes pueden dar seguimiento",
      "Aparecen como responsables posibles de los casos de seguimiento (nuevos creyentes). Quítalo en tipos como Mentoreo o en los que solo agrupan a otros grupos."
    }
  }

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket
     |> assign(
       type_id: id,
       new?: false,
       setting_flags: @setting_flags,
       flag_copy: @flag_copy,
       dialog: nil,
       dialog_typed: ""
     )
     |> load()}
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
       type_id: nil,
       new?: true,
       setting_flags: @setting_flags,
       flag_copy: @flag_copy,
       dialog: nil,
       dialog_typed: "",
       organization_id: organization_id,
       page_title: "Nuevo tipo de grupo",
       type: nil,
       siblings: [],
       allowed_child_ids: MapSet.new(),
       reporting_events: [],
       group_count: 0,
       form: to_form(%{"name" => "", "allow_root?" => false})
     )}
  end

  defp load(socket) do
    actor = socket.assigns.current_user
    id = socket.assigns.type_id

    type =
      GroupType
      |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
      |> Ash.Query.filter(id == ^id)
      |> Ash.read_one!()

    siblings =
      GroupType
      |> Ash.Query.filter(organization_id == ^type.organization_id)
      |> Ash.read!(actor: actor)
      |> Enum.sort_by(& &1.name)

    allowed_child_ids =
      GroupTypeNesting
      |> Ash.Query.filter(parent_type_id == ^id)
      |> Ash.read!(actor: actor)
      |> MapSet.new(& &1.child_type_id)

    reporting_events =
      Event
      |> Ash.Query.filter(reporting_group_type_id == ^id)
      |> Ash.read!(actor: actor)
      |> Enum.sort_by(&(&1.title || ""))

    group_count =
      Group
      |> Ash.Query.filter(group_type_id == ^id)
      |> Ash.count!(actor: actor)

    settings = type.settings || %GroupTypeSettings{}

    socket
    |> assign(
      page_title: type.name,
      type: type,
      settings: settings,
      siblings: siblings,
      allowed_child_ids: allowed_child_ids,
      reporting_events: reporting_events,
      group_count: group_count,
      form: type_form(type, settings)
    )
  end

  defp type_form(type, settings) do
    base = %{"name" => type.name, "allow_root?" => type.allow_root?}

    flags =
      Map.new(@setting_flags, fn key -> {Atom.to_string(key), Map.get(settings, key)} end)

    labels =
      Map.new(@role_labels, fn key -> {Atom.to_string(key), Map.get(settings, key) || ""} end)

    base
    |> Map.merge(flags)
    |> Map.merge(labels)
    |> Map.put("member_creation_mode", Atom.to_string(settings.member_creation_mode || :direct))
    |> to_form()
  end

  @impl true
  def handle_event("form_change", params, socket) do
    {:noreply, assign(socket, form: to_form(params))}
  end

  def handle_event("save", params, %{assigns: %{new?: true}} = socket) do
    actor = socket.assigns.current_user

    attrs = %{
      name: params["name"],
      organization_id: socket.assigns.organization_id,
      allow_root?: checked?(params, "allow_root?")
    }

    case Groups.create_group_type(attrs, actor: actor) do
      {:ok, type} ->
        {:noreply,
         socket
         |> put_flash(:info, "Tipo creado. Ahora configura su comportamiento.")
         |> push_navigate(to: ~p"/admin/group-types/#{type.id}")}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, "No se pudo crear. ¿Ya existe un tipo con ese nombre?")}
    end
  end

  def handle_event("save", params, socket) do
    actor = socket.assigns.current_user

    attrs = %{
      name: params["name"],
      allow_root?: checked?(params, "allow_root?"),
      settings: settings_from_params(params)
    }

    case Groups.update_group_type(socket.assigns.type, attrs, actor: actor) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, "Tipo guardado") |> load()}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, "No se pudo guardar. ¿Ya existe otro tipo con ese nombre?")}
    end
  end

  def handle_event("toggle_child_type", %{"child-id" => child_id}, socket) do
    actor = socket.assigns.current_user
    parent_id = socket.assigns.type_id

    GroupTypeNesting
    |> Ash.Query.filter(parent_type_id == ^parent_id and child_type_id == ^child_id)
    |> Ash.read_one(actor: actor)
    |> case do
      {:ok, %GroupTypeNesting{} = rule} ->
        Groups.destroy_group_type_nesting!(rule, actor: actor)

      _ ->
        Groups.create_group_type_nesting!(
          %{parent_type_id: parent_id, child_type_id: child_id},
          actor: actor
        )
    end

    {:noreply, load(socket)}
  end

  def handle_event("dialog_open", %{"which" => which}, socket) do
    {:noreply, assign(socket, dialog: type_dialog(which, socket.assigns.type), dialog_typed: "")}
  end

  def handle_event("dialog_close", _params, socket), do: {:noreply, assign(socket, dialog: nil)}

  def handle_event("dialog_type", %{"confirmation" => value}, socket) do
    {:noreply, assign(socket, dialog_typed: value)}
  end

  def handle_event("archive", _params, socket) do
    Groups.destroy_group_type!(socket.assigns.type, actor: socket.assigns.current_user)
    {:noreply, push_navigate(socket, to: ~p"/admin/group-types")}
  end

  def handle_event("unarchive", _params, socket) do
    Groups.unarchive_group_type!(socket.assigns.type, actor: socket.assigns.current_user)
    {:noreply, socket |> put_flash(:info, "Tipo restaurado") |> load()}
  end

  def handle_event("delete", _params, socket) do
    case Groups.delete_group_type_permanently(socket.assigns.type,
           actor: socket.assigns.current_user
         ) do
      :ok ->
        {:noreply, push_navigate(socket, to: ~p"/admin/group-types")}

      {:error, _} ->
        {:noreply,
         socket
         |> assign(dialog: nil)
         |> put_flash(
           :error,
           "No se puede borrar: todavía lo usan grupos, reglas de anidamiento o eventos."
         )}
    end
  end

  defp type_dialog("archive", type) do
    %{
      title: "Archivar #{type.name}",
      body:
        "Sus grupos salen de las listas activas y dejan de contar en promedios. El historial permanece y puedes restaurarlo cuando quieras.",
      confirm_label: "Archivar",
      event: "archive"
    }
  end

  defp type_dialog("delete", type) do
    %{
      title: "Borrar #{type.name} definitivamente",
      body:
        "Se borra el tipo de grupo de forma permanente. Solo es posible si ya no lo usa ningún grupo, regla de anidamiento ni evento. No se puede deshacer.",
      confirm_label: "Borrar definitivamente",
      event: "delete",
      require: type.name
    }
  end

  defp settings_from_params(params) do
    flags = Map.new(@setting_flags, fn key -> {key, checked?(params, Atom.to_string(key))} end)
    labels = Map.new(@role_labels, fn key -> {key, blank_to_nil(params[Atom.to_string(key)])} end)

    flags
    |> Map.merge(labels)
    |> Map.put(:member_creation_mode, parse_mode(params["member_creation_mode"]))
  end

  defp parse_mode(mode) when mode in ~w(direct requires_approval disabled),
    do: String.to_existing_atom(mode)

  defp parse_mode(_), do: :direct

  defp checked?(params, key), do: params[key] in ["true", "on", true]

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(value), do: (String.trim(value) == "" && nil) || String.trim(value)

  defp mode_label(:direct), do: "Directa"
  defp mode_label(:requires_approval), do: "Requiere aprobación"
  defp mode_label(:disabled), do: "Deshabilitada"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:group_types}
      back={~p"/admin/group-types"}
      back_label="Tipos de grupo"
      page_title={(@new? && "Nuevo tipo de grupo") || @type.name}
      subtitle="Un tipo de grupo es una plantilla de comportamiento. Lo que decidas aquí gobierna a todos sus grupos a la vez."
    >
      <:primary_action>
        <button type="submit" form="group-type-form" class="btn btn-primary btn-sm">
          {(@new? && "Crear tipo") || "Guardar tipo"}
        </button>
      </:primary_action>

      <div
        :if={!@new? && @type.archived_at}
        class="mb-5 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-error/40 bg-error/5 px-4 py-3 text-sm text-error"
      >
        <span>Este tipo está archivado. Sus grupos salen de las listas activas.</span>
        <button phx-click="unarchive" class="btn btn-outline btn-xs">Restaurar</button>
      </div>

      <div class={[
        "grid grid-cols-1 gap-6",
        !@new? && "lg:grid-cols-[minmax(0,1fr)_320px]"
      ]}>
        <form
          id="group-type-form"
          phx-change="form_change"
          phx-submit="save"
          class="min-w-0 space-y-8"
        >
          <label class="flex max-w-xs flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Nombre del tipo
            </span>
            <input
              name="name"
              value={@form.params["name"]}
              class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
            />
          </label>

          <section>
            <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Dónde vive
            </h3>
            <label class="mt-2 flex cursor-pointer items-start gap-3 border-t border-base-200 py-3">
              <input
                type="checkbox"
                name="allow_root?"
                value="true"
                checked={checked?(@form.params, "allow_root?")}
                class="checkbox checkbox-sm mt-0.5"
              />
              <span class="min-w-0">
                <span class="block text-sm font-semibold">
                  Puede existir directamente bajo la organización
                </span>
                <span class="mt-0.5 block text-xs text-base-content/70">
                  Sin esto, un grupo de este tipo siempre necesita un grupo padre.
                </span>
              </span>
            </label>
          </section>

          <p :if={@new?} class="max-w-[58ch] text-xs text-base-content/70">
            Guarda el tipo para configurar qué puede contener, quién entra en él y cómo se
            llaman sus roles.
          </p>

          <section :if={!@new?}>
            <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Qué puede contener
            </h3>
            <p class="mt-1 max-w-[58ch] text-xs text-base-content/70">
              Los tipos que pueden colgar directamente de un grupo de este tipo. Es la misma
              relación que la matriz de anidamiento, leída desde aquí. Se guarda al instante.
            </p>
            <div class="mt-2 border-t border-base-200">
              <label
                :for={sib <- @siblings}
                class="flex cursor-pointer items-center gap-3 border-b border-base-200 py-3"
              >
                <input
                  type="checkbox"
                  checked={MapSet.member?(@allowed_child_ids, sib.id)}
                  phx-click="toggle_child_type"
                  phx-value-child-id={sib.id}
                  class="checkbox checkbox-sm"
                />
                <span class="flex-1 text-sm font-semibold">{sib.name}</span>
                <span :if={sib.id == @type.id} class="text-xs text-base-content/70">
                  se anida en sí mismo
                </span>
              </label>
              <p :if={@siblings == []} class="py-3 text-xs text-base-content/70">
                No hay otros tipos en esta organización todavía.
              </p>
            </div>
          </section>

          <section :if={!@new?}>
            <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Quién entra en él
            </h3>
            <div class="mt-2 border-t border-base-200">
              <label
                :for={flag <- @setting_flags}
                class="flex cursor-pointer items-start gap-3 border-b border-base-200 py-3"
              >
                <input
                  type="checkbox"
                  name={Atom.to_string(flag)}
                  value="true"
                  checked={checked?(@form.params, Atom.to_string(flag))}
                  class="checkbox checkbox-sm mt-0.5"
                />
                <span class="min-w-0">
                  <span class="block text-sm font-semibold">{elem(@flag_copy[flag], 0)}</span>
                  <span class="mt-0.5 block text-xs text-base-content/70">
                    {elem(@flag_copy[flag], 1)}
                  </span>
                </span>
              </label>
            </div>

            <div class="pt-5">
              <div class="text-sm font-semibold">Alta de miembros por el líder</div>
              <p class="mt-1 max-w-[58ch] text-xs text-base-content/70">
                Quién puede meter personas nuevas al grupo, y si esas altas necesitan revisión.
              </p>
              <div class="mt-3 flex flex-wrap gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5">
                <label
                  :for={mode <- [:direct, :requires_approval, :disabled]}
                  class={[
                    "cursor-pointer rounded-[5px] px-3 py-1.5 text-xs transition-colors",
                    (@form.params["member_creation_mode"] == Atom.to_string(mode) &&
                       "bg-base-100 font-semibold shadow-sm") || "font-medium text-base-content/70"
                  ]}
                >
                  <input
                    type="radio"
                    name="member_creation_mode"
                    value={Atom.to_string(mode)}
                    checked={@form.params["member_creation_mode"] == Atom.to_string(mode)}
                    class="sr-only"
                  />
                  {mode_label(mode)}
                </label>
              </div>
            </div>
          </section>

          <section :if={!@new?}>
            <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Cómo se llaman sus roles
            </h3>
            <p class="mt-1 max-w-[58ch] text-xs text-base-content/70">
              Sustituye el nombre genérico del rol en toda la aplicación para los grupos de este
              tipo. Déjalo vacío para usar el genérico.
            </p>
            <div class="mt-3 grid grid-cols-2 gap-3 sm:grid-cols-4">
              <label
                :for={
                  {field, placeholder} <- [
                    {"member_label", "Miembro"},
                    {"sub_leader_label", "Sublíder"},
                    {"leader_label", "Líder"},
                    {"coordinator_label", "Coordinador"}
                  ]
                }
                class="flex flex-col gap-1.5"
              >
                <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                  {placeholder}
                </span>
                <input
                  name={field}
                  value={@form.params[field]}
                  placeholder={placeholder}
                  class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-[13px]"
                />
              </label>
            </div>
          </section>
        </form>

        <aside :if={!@new?} class="space-y-5">
          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Eventos que reporta
            </div>
            <div class="mt-3 flex flex-col gap-2">
              <.link
                :for={event <- @reporting_events}
                navigate={~p"/admin/events/#{event.id}"}
                class="rounded-[7px] border border-base-300 px-3 py-2 text-[13px] font-semibold text-base-content/70 hover:border-base-content/30"
              >
                {event.title || "Evento"}
              </.link>
              <p :if={@reporting_events == []} class="text-xs text-base-content/70">
                Ningún evento reporta este tipo. Sus grupos no aparecen en ningún panel.
              </p>
            </div>
            <.link navigate={~p"/admin/events"} class="btn btn-outline btn-sm mt-3 w-full">
              Editar desde Eventos
            </.link>
          </div>

          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Alcance
            </div>
            <div class="mt-2 text-4xl font-extrabold tracking-tight tabular-nums">
              {@group_count}
            </div>
            <div class="mt-0.5 text-xs text-base-content/70">
              {(@group_count == 1 && "grupo usa") || "grupos usan"} este tipo hoy
            </div>
            <p class="mt-3 text-xs text-base-content/70">
              Cualquier cambio aquí se aplica a todos ellos de inmediato.
            </p>
          </div>

          <div class="rounded-lg border border-error/40 bg-base-100 p-4">
            <div class="mb-2 text-[11px] font-semibold uppercase tracking-wide text-error">
              Zona destructiva
            </div>
            <button
              :if={!@type.archived_at}
              phx-click="dialog_open"
              phx-value-which="archive"
              class="btn btn-outline btn-sm w-full"
            >
              Archivar tipo
            </button>
            <button
              :if={permanent_delete_enabled?()}
              phx-click="dialog_open"
              phx-value-which="delete"
              class="btn btn-outline btn-error btn-sm mt-2 w-full"
            >
              Eliminar tipo
            </button>
          </div>
        </aside>
      </div>

      <.destructive_dialog dialog={@dialog} typed={@dialog_typed} />
    </Layouts.admin>
    """
  end
end
