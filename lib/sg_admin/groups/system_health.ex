defmodule SgAdmin.Groups.SystemHealth do
  @moduledoc """
  Read-only aggregation behind the admin landing (`design_handoff_admin`
  §2, PLAN.md Etapa 3): four base counts and the "Cosas que arreglar" list —
  the things that stop a Panel de red number from meaning anything, ordered by
  what invalidates a measurement rather than by age.

  Not an Ash resource, same pattern as `NetworkAttendancePanel` /
  `MemberAttendanceReport`. Runs with the admin actor, so the resource
  policies' admin bypass returns the whole org.

  Each issue is `%{key, severity, title, detail, action, to}` where
  `severity` is `:critical` (blocks a measurement) or `:minor` (hygiene) and
  `to` is the admin path that fixes it.
  """
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Attendance, Event, Group, GroupType, Membership}

  @doc "Everything the landing needs: `%{stats: [...], issues: [...], badges: %{}}`."
  def report(actor) do
    groups = Ash.read!(Group, actor: actor, load: [:leaders])
    group_types = Ash.read!(GroupType, actor: actor)
    events = Ash.read!(Event, actor: actor)
    profiles = Ash.read!(Profile, actor: actor, load: [:admin])
    users = Ash.read!(User, actor: actor, load: [:profile])
    memberships = Ash.read!(Membership, actor: actor)

    issues = issues(groups, group_types, events, profiles, users, memberships)

    %{
      stats: stats(profiles, groups, events, meetings_this_week_group_ids()),
      issues: issues,
      badges: badges(issues)
    }
  end

  # --- stats ----------------------------------------------------------

  defp stats(profiles, groups, events, week_group_ids) do
    reporting_type_ids =
      events
      |> Enum.filter(& &1.tracks_attendance?)
      |> Enum.map(& &1.reporting_group_type_id)
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    expected =
      Enum.filter(groups, fn g ->
        g.group_type_id && MapSet.member?(reporting_type_ids, g.group_type_id)
      end)

    reported = Enum.count(expected, &MapSet.member?(week_group_ids, &1.id))

    defining = Enum.count(events, & &1.defines_presence?)
    without_leader = Enum.count(groups, &(&1.leaders == []))

    [
      %{label: "Personas", value: length(profiles), note: "fichas registradas"},
      %{
        label: "Grupos",
        value: length(groups),
        note: leader_note(without_leader)
      },
      %{
        label: "Eventos",
        value: length(events),
        note: "#{defining} definen presencia"
      },
      %{
        label: "Registro esta semana",
        value: "#{reported}/#{length(expected)}",
        note: week_note(length(expected) - reported),
        emphasis: reported < length(expected)
      }
    ]
  end

  defp leader_note(0), do: "todos con líder"
  defp leader_note(1), do: "1 sin líder asignado"
  defp leader_note(n), do: "#{n} sin líder asignado"

  defp week_note(0), do: "todos marcaron"
  defp week_note(1), do: "1 grupo sin marcar"
  defp week_note(n), do: "#{n} grupos sin marcar"

  # Groups with at least one marked attendance this week. Reads the attendance
  # roster (not `meetings.group_id`, which is nil for shared-event meetings).
  defp meetings_this_week_group_ids do
    monday = Date.beginning_of_week(SgAdmin.LocalDate.today())

    Attendance
    |> Ash.Query.filter(
      meeting.week_date == ^monday and status in [:present, :absent, :justified]
    )
    |> Ash.Query.load(:source_meeting_attendance_group)
    |> Ash.read!(authorize?: false)
    |> Enum.flat_map(&List.wrap(&1.source_meeting_attendance_group))
    |> MapSet.new(& &1.group_id)
  end

  # --- issues --------------------------------------------------------

  defp issues(groups, group_types, events, profiles, users, memberships) do
    reporting_type_ids =
      events
      |> Enum.map(& &1.reporting_group_type_id)
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    grouped_profile_ids =
      memberships
      |> Enum.filter(&(&1.active and &1.approval_status == :approved))
      |> MapSet.new(& &1.profile_id)

    linked_user_ids = users |> Enum.filter(& &1.profile) |> MapSet.new(& &1.id)

    List.flatten([
      groups_without_leader(groups),
      types_without_events(group_types, groups, reporting_type_ids),
      duplicate_profiles(profiles),
      users_without_profile(users, linked_user_ids),
      profiles_without_group(profiles, grouped_profile_ids)
    ])
  end

  defp groups_without_leader(groups) do
    case Enum.filter(groups, &(&1.leaders == [])) do
      [] ->
        []

      without ->
        names = without |> Enum.map(& &1.name) |> Enum.sort()

        %{
          key: :groups_without_leader,
          severity: :critical,
          title: title_list(names, "no tiene líder", "no tienen líder"),
          detail:
            "Nadie puede registrar la asistencia de sus miembros hasta que se asigne un líder.",
          action: "Asignar líder",
          to: "/admin/groups"
        }
    end
  end

  # Container types (`allow_direct_members?: false`, e.g. Red, Zona) only group
  # other groups, and types with no groups yet have nothing to report: neither
  # is flagged.
  defp types_without_events(group_types, groups, reporting_type_ids) do
    type_ids_with_groups = MapSet.new(groups, & &1.group_type_id)

    unreported = fn type ->
      not container?(type) and MapSet.member?(type_ids_with_groups, type.id) and
        not MapSet.member?(reporting_type_ids, type.id)
    end

    case Enum.filter(group_types, unreported) do
      [] ->
        []

      without ->
        names = without |> Enum.map(& &1.name) |> Enum.sort()

        %{
          key: :types_without_events,
          severity: :critical,
          title: title_list(names, "no reporta ningún evento", "no reportan ningún evento"),
          detail: "Sus grupos no aparecen en el Panel de red bajo ningún evento.",
          action: "Editar tipo",
          to: "/admin/group-types"
        }
    end
  end

  defp container?(%{settings: %{allow_direct_members?: false}}), do: true
  defp container?(_group_type), do: false

  defp duplicate_profiles(profiles) do
    profiles
    |> Enum.filter(&normalized_phone(&1.phone))
    |> Enum.group_by(&normalized_phone(&1.phone))
    |> Enum.filter(fn {_phone, matches} -> length(matches) > 1 end)
    |> case do
      [] ->
        []

      groups ->
        count = length(groups)
        [first, second | _] = groups |> hd() |> elem(1)
        example = "#{first.name} y #{second.name}"

        %{
          key: :duplicate_profiles,
          severity: :critical,
          title:
            if(count == 1,
              do: "Dos fichas parecen la misma persona",
              else: "#{count} pares de fichas parecen la misma persona"
            ),
          detail: "#{example} comparten el mismo teléfono. Compara y fusiona si son la misma.",
          action: "Comparar",
          to: "/admin/people/merge/#{first.id}/#{second.id}"
        }
    end
  end

  defp users_without_profile(users, linked_user_ids) do
    # A technical administrator with no ficha is the legitimate case (§4);
    # only a profile-less *non-admin* (a leader who should appear in an
    # attendance list) is a problem.
    unlinked =
      users
      |> Enum.reject(&MapSet.member?(linked_user_ids, &1.id))
      |> Enum.reject(& &1.admin)

    case unlinked do
      [] ->
        []

      without ->
        emails = without |> Enum.map(&to_string(&1.email)) |> Enum.sort()

        %{
          key: :users_without_profile,
          severity: :minor,
          title: title_list(emails, "no tiene ficha de persona", "no tienen ficha de persona"),
          detail:
            "Pueden administrar, pero no aparecen en ninguna lista de asistencia ni reciben alertas sobre sí mismos.",
          action: "Vincular fichas",
          to: "/admin/users"
        }
    end
  end

  defp profiles_without_group(profiles, grouped_profile_ids) do
    # A technical administrator who doesn't congregate legitimately has no
    # group (§4) — only flag people who are meant to be in one.
    ungrouped =
      profiles
      |> Enum.reject(& &1.admin)
      |> Enum.reject(&MapSet.member?(grouped_profile_ids, &1.id))

    case ungrouped do
      [] ->
        []

      without ->
        names = without |> Enum.map(& &1.name) |> Enum.sort()

        %{
          key: :profiles_without_group,
          severity: :minor,
          title: title_list(names, "no pertenece a ningún grupo", "no pertenecen a ningún grupo"),
          detail: "No entran en ningún promedio del Panel de red.",
          action: "Asignar grupo",
          to: "/admin/people"
        }
    end
  end

  # --- helpers ------------------------------------------------------

  defp badges(issues) do
    %{
      health: length(issues),
      people: Enum.count(issues, &(&1.key in [:duplicate_profiles, :profiles_without_group])),
      users: Enum.count(issues, &(&1.key == :users_without_profile))
    }
    |> Enum.reject(fn {_k, v} -> v == 0 end)
    |> Map.new()
  end

  defp normalized_phone(nil), do: nil

  defp normalized_phone(phone) do
    case String.replace(phone, ~r/\D/, "") do
      "" -> nil
      digits -> digits
    end
  end

  # "A no tiene líder" · "A y B no tienen líder" · "A, B y 2 más no tienen líder"
  defp title_list([one], singular, _plural), do: "#{one} #{singular}"
  defp title_list([a, b], _singular, plural), do: "#{a} y #{b} #{plural}"

  defp title_list([a, b | rest], _singular, plural),
    do: "#{a}, #{b} y #{length(rest)} más #{plural}"
end
