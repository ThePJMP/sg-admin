defmodule SgAdmin.Groups.AuditLog do
  @moduledoc """
  Lectura combinada del paper trail de Ash para el Registro de auditoría
  (`design_handoff_admin` §8, PLAN.md Etapa 9). No es un recurso: agrega las
  tablas `*_versions` de los recursos que edita el administrador, resuelve el
  nombre actual de cada objeto, reconstruye el valor anterior de cada campo
  (el modo `:changes_only` solo guarda el nuevo) y devuelve filas listas para
  pintar, ordenadas por fecha descendente.

  Sin filtros, sin paginación, sin edición (§8). Se muestran las últimas
  `@limit` entradas.
  """
  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.Groups

  @limit 300
  @scan_cap 3000

  # {version resource, etiqueta del tipo de objeto}
  @sources [
    {SgAdmin.Groups.Event.Version, "Evento"},
    {SgAdmin.Groups.Group.Version, "Grupo"},
    {SgAdmin.Groups.GroupType.Version, "Tipo de grupo"},
    {SgAdmin.Groups.Title.Version, "Cargo"},
    {SgAdmin.Groups.ProfileTitle.Version, "Cargo asignado"},
    {SgAdmin.Groups.AbsenceReason.Version, "Motivo de ausencia"},
    {SgAdmin.Groups.Membership.Version, "Membresía"},
    {SgAdmin.Groups.Organization.Version, "Organización"},
    {SgAdmin.Accounts.Profile.Version, "Persona"},
    {SgAdmin.Accounts.User.Version, "Usuario"}
  ]

  @field_labels %{
    "name" => "nombre",
    "title" => "título",
    "description" => "descripción",
    "defines_presence?" => "define presencia",
    "tracks_attendance?" => "toma asistencia",
    "allow_visitors?" => "permite visitas",
    "is_recurring?" => "recurrente",
    "weekday" => "día",
    "date" => "fecha",
    "time" => "hora",
    "role" => "rol",
    "active" => "activo",
    "approval_status" => "aprobación",
    "archived_at" => "archivado",
    "admin" => "administrador",
    "suspended?" => "acceso suspendido",
    "email" => "correo",
    "user_id" => "usuario vinculado",
    "group_type_id" => "tipo de grupo",
    "parent_id" => "grupo padre",
    "reporting_group_type_id" => "tipo que lo reporta",
    "reporting_title_id" => "cargo que lo reporta",
    "phone" => "teléfono",
    "first_name" => "nombre(s)",
    "paternal_last_name" => "apellido paterno",
    "maternal_last_name" => "apellido materno",
    "date_of_birth" => "fecha de nacimiento",
    "occupation" => "ocupación",
    "address" => "domicilio",
    "settings" => "configuración",
    "attendance_alert_settings" => "reglas de alerta",
    "allow_root?" => "puede existir en la raíz",
    "organization_id" => "organización",
    "scope_group_id" => "ámbito",
    "title_id" => "cargo",
    "profile_id" => "persona",
    "group_id" => "grupo"
  }

  @weekdays %{
    1 => "lunes",
    2 => "martes",
    3 => "miércoles",
    4 => "jueves",
    5 => "viernes",
    6 => "sábado",
    7 => "domingo"
  }

  @doc "Las últimas entradas del registro, ya formateadas. `opts[:limit]` acota."
  def recent(actor, opts \\ []) do
    limit = opts[:limit] || @limit

    tagged =
      Enum.flat_map(@sources, fn {mod, type_label} ->
        mod
        |> Ash.Query.sort(version_inserted_at: :asc)
        |> Ash.Query.limit(@scan_cap)
        |> Ash.Query.load(:user)
        |> Ash.read!(actor: actor, authorize?: false)
        |> Enum.map(&{mod, type_label, &1})
      end)

    threaded = thread_previous_values(tagged)
    names = resolve_names(threaded)

    threaded
    |> Enum.sort_by(fn {row, _prev} -> row.version.version_inserted_at end, {:desc, DateTime})
    |> Enum.take(limit)
    |> Enum.map(&build_row(&1, names))
  end

  @doc "How many entries `recent/2` will show at most."
  def limit, do: @limit

  # --- previous-value threading --------------------------------------

  # For each object we walk its versions oldest-first, remembering the last
  # value seen for every field, so an update row can say `from → to`. `state`
  # is everything known about the object as of that version: a destroy
  # version carries no fields of its own, so a removed Membership would
  # otherwise lose its person and group.
  defp thread_previous_values(tagged) do
    tagged
    |> Enum.group_by(fn {mod, _label, v} -> {mod, v.version_source_id} end)
    |> Enum.flat_map(fn {_key, versions} ->
      versions
      |> Enum.sort_by(fn {_m, _l, v} -> v.version_inserted_at end, {:asc, DateTime})
      |> Enum.map_reduce(%{}, fn {mod, label, v}, seen ->
        changed = v.changes || %{}
        prev = Map.take(seen, Map.keys(changed))
        state = Map.merge(seen, changed)
        {{%{mod: mod, type_label: label, version: v, state: state}, prev}, state}
      end)
      |> elem(0)
    end)
  end

  # --- name resolution ----------------------------------------------

  defp resolve_names(threaded) do
    ids = collect_ids(threaded)

    %{
      groups: batch(Groups.Group, ids.groups, & &1.name, :all_including_archived),
      group_types: batch(Groups.GroupType, ids.group_types, & &1.name, :all_including_archived),
      titles: batch(Groups.Title, ids.titles, & &1.name, :all_including_archived),
      events:
        batch(
          Groups.Event,
          ids.events,
          &(&1.title || "evento sin título"),
          :all_including_archived
        ),
      orgs: batch(Groups.Organization, ids.orgs, & &1.name, :read),
      profiles: batch(Accounts.Profile, ids.profiles, & &1.name, :all_including_archived),
      reasons: batch(Groups.AbsenceReason, ids.reasons, & &1.name, :all_including_archived),
      users: batch(Accounts.User, ids.users, &to_string(&1.email), :read)
    }
  end

  defp collect_ids(threaded) do
    Enum.reduce(threaded, blank_ids(), fn {%{mod: mod, version: v, state: state}, _prev}, acc ->
      acc = add_source_id(acc, mod, v.version_source_id)
      merge_change_ids(acc, state)
    end)
  end

  defp blank_ids,
    do: %{
      groups: [],
      group_types: [],
      titles: [],
      events: [],
      orgs: [],
      profiles: [],
      reasons: [],
      users: []
    }

  defp add_source_id(acc, SgAdmin.Groups.Group.Version, id), do: push(acc, :groups, id)
  defp add_source_id(acc, SgAdmin.Groups.GroupType.Version, id), do: push(acc, :group_types, id)
  defp add_source_id(acc, SgAdmin.Groups.Title.Version, id), do: push(acc, :titles, id)
  defp add_source_id(acc, SgAdmin.Groups.Event.Version, id), do: push(acc, :events, id)
  defp add_source_id(acc, SgAdmin.Groups.Organization.Version, id), do: push(acc, :orgs, id)
  defp add_source_id(acc, SgAdmin.Accounts.Profile.Version, id), do: push(acc, :profiles, id)
  defp add_source_id(acc, SgAdmin.Accounts.User.Version, id), do: push(acc, :users, id)
  defp add_source_id(acc, SgAdmin.Groups.AbsenceReason.Version, id), do: push(acc, :reasons, id)
  defp add_source_id(acc, _mod, _id), do: acc

  defp merge_change_ids(acc, changes) do
    acc
    |> push(:profiles, changes["profile_id"])
    |> push(:groups, changes["group_id"])
    |> push(:groups, changes["parent_id"])
    |> push(:groups, changes["scope_group_id"])
    |> push(:group_types, changes["group_type_id"])
    |> push(:group_types, changes["reporting_group_type_id"])
    |> push(:titles, changes["title_id"])
    |> push(:titles, changes["reporting_title_id"])
    |> push(:orgs, changes["organization_id"])
  end

  defp push(acc, _key, nil), do: acc
  defp push(acc, key, id), do: Map.update!(acc, key, &[id | &1])

  defp batch(_resource, [], _label_fun, _action), do: %{}

  defp batch(resource, ids, label_fun, action) do
    ids = ids |> Enum.uniq()

    resource
    |> Ash.Query.for_read(action, %{})
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read!(authorize?: false)
    |> Map.new(&{&1.id, label_fun.(&1)})
  end

  # --- row building -----------------------------------------------

  defp build_row({%{mod: mod, type_label: type_label, version: v, state: state}, prev}, names) do
    action_name = to_string(v.version_action_name)

    %{
      at: v.version_inserted_at,
      who: who(v),
      verb: verb(v.version_action_type, action_name, type_label),
      object_type: type_label,
      object_label: object_label(mod, v, state, names),
      changes: change_lines(v.version_action_type, action_name, v.changes || %{}, prev, names)
    }
  end

  defp who(%{user: %{email: email}}), do: to_string(email)
  defp who(_), do: "Sistema"

  defp verb(:create, "invite", _type), do: "Invitó"
  defp verb(:create, _name, _type), do: "Creó"
  defp verb(:destroy, "delete_permanently", _type), do: "Borró definitivamente"
  defp verb(:destroy, _name, "Membresía"), do: "Quitó del grupo"
  defp verb(:destroy, _name, "Cargo asignado"), do: "Revocó"
  defp verb(:destroy, _name, "Usuario"), do: "Borró la cuenta"
  defp verb(:destroy, _name, _type), do: "Archivó"
  defp verb(:update, "unarchive", _type), do: "Restauró"
  defp verb(:update, "merge_into", _type), do: "Fusionó"
  defp verb(:update, "link_user", _type), do: "Vinculó usuario a"
  defp verb(:update, "set_admin", _type), do: "Cambió los permisos de"
  defp verb(:update, "set_suspended", _type), do: "Cambió el acceso de"
  defp verb(:update, "approve", _type), do: "Aprobó"
  defp verb(:update, "reject", _type), do: "Rechazó"
  defp verb(:update, "set_role", _type), do: "Cambió el rol en"
  defp verb(:update, "update_attendance_alert_settings", _type), do: "Ajustó"
  defp verb(:update, _name, _type), do: "Actualizó"

  defp object_label(SgAdmin.Groups.Group.Version, v, _state, names),
    do: Map.get(names.groups, v.version_source_id, "grupo")

  defp object_label(SgAdmin.Groups.GroupType.Version, v, _state, names),
    do: Map.get(names.group_types, v.version_source_id, "tipo de grupo")

  defp object_label(SgAdmin.Groups.Title.Version, v, _state, names),
    do: Map.get(names.titles, v.version_source_id, "cargo")

  defp object_label(SgAdmin.Groups.Event.Version, v, _state, names),
    do: Map.get(names.events, v.version_source_id, "evento")

  defp object_label(SgAdmin.Groups.Organization.Version, v, _state, names),
    do: Map.get(names.orgs, v.version_source_id, "organización")

  defp object_label(SgAdmin.Accounts.Profile.Version, v, _state, names),
    do: Map.get(names.profiles, v.version_source_id, "persona")

  defp object_label(SgAdmin.Groups.AbsenceReason.Version, v, _state, names),
    do: Map.get(names.reasons, v.version_source_id, "motivo")

  defp object_label(SgAdmin.Accounts.User.Version, v, _state, names) do
    Map.get(names.users, v.version_source_id) || (v.changes || %{})["email"] || "una cuenta"
  end

  defp object_label(SgAdmin.Groups.Membership.Version, _v, changes, names) do
    person = Map.get(names.profiles, changes["profile_id"], "alguien")
    group = Map.get(names.groups, changes["group_id"], "un grupo")
    "#{person} · #{group}"
  end

  defp object_label(SgAdmin.Groups.ProfileTitle.Version, _v, changes, names) do
    person = Map.get(names.profiles, changes["profile_id"], "alguien")
    title = Map.get(names.titles, changes["title_id"], "un cargo")
    "#{title} · #{person}"
  end

  # --- change lines ----------------------------------------------

  # FK / structural fields carry no reader value on their own; the object
  # label and verb already say what happened.
  @skip_fields ~w(profile_id group_id title_id organization_id id)

  # A "Creó" row's fields are all just the initial state — the verb + object
  # say it. Same for archived_at when the verb is already Archivó/Restauró/Fusionó.
  defp change_lines(:create, _name, _changes, _prev, _names), do: []

  defp change_lines(action_type, action_name, changes, prev, names) do
    skip = @skip_fields ++ archived_at_skip(action_type, action_name)

    changes
    |> Enum.reject(fn {field, _} -> field in skip end)
    |> Enum.sort_by(fn {field, _} -> field_label(field) end)
    |> Enum.map(fn {field, new_value} ->
      %{
        field: field_label(field),
        from: format_value(field, Map.get(prev, field, :__unset__), names),
        to: format_value(field, new_value, names)
      }
    end)
  end

  defp archived_at_skip(:destroy, _name), do: ["archived_at"]
  defp archived_at_skip(_type, name) when name in ~w(unarchive merge_into), do: ["archived_at"]
  defp archived_at_skip(_type, _name), do: []

  defp field_label(field), do: Map.get(@field_labels, field, field)

  defp format_value(_field, :__unset__, _names), do: nil
  defp format_value(_field, nil, _names), do: "—"
  defp format_value("archived_at", value, _names) when is_binary(value) or is_map(value), do: "sí"
  defp format_value(_field, true, _names), do: "sí"
  defp format_value(_field, false, _names), do: "no"

  defp format_value("weekday", value, _names) when is_integer(value),
    do: Map.get(@weekdays, value, to_string(value))

  defp format_value(field, value, names)
       when field in ~w(parent_id scope_group_id group_type_id reporting_group_type_id reporting_title_id user_id) do
    resolve_fk(field, value, names)
  end

  defp format_value(_field, value, _names) when is_map(value), do: "actualizada"
  defp format_value(_field, value, _names) when is_binary(value), do: value
  defp format_value(_field, value, _names) when is_number(value), do: to_string(value)
  defp format_value(_field, value, _names) when is_atom(value), do: humanize_atom(value)
  defp format_value(_field, value, _names), do: inspect(value)

  defp resolve_fk("user_id", _value, _names), do: "una cuenta"

  defp resolve_fk(field, value, names) when field in ~w(parent_id scope_group_id),
    do: Map.get(names.groups, value, "otro grupo")

  defp resolve_fk(field, value, names) when field in ~w(group_type_id reporting_group_type_id),
    do: Map.get(names.group_types, value, "otro tipo")

  defp resolve_fk("reporting_title_id", value, names),
    do: Map.get(names.titles, value, "otro cargo")

  defp humanize_atom(value) do
    value
    |> to_string()
    |> String.replace("_", " ")
  end
end
