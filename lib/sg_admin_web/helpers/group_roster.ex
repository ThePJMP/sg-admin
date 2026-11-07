defmodule SgAdminWeb.Helpers.GroupRoster do
  @moduledoc """
  The "Añadir personas" flow shared by `SgAdminWeb.AdminGroupLive` and
  `SgAdminWeb.MembersLive`: the catalog of everyone in the church (each tagged
  with the line that tells two homonyms apart), the add-modal search results
  and selection helpers, and the writes that follow — creating a roster-only
  `Profile` inline and *moving* someone into the group (their other active
  memberships come off; their attendance history stays untouched).
  """
  alias SgAdmin.Accounts
  alias SgAdmin.Groups
  alias SgAdminWeb.Helpers.EsDate

  def catalog(actor, organization_id) do
    current_groups =
      Groups.list_group_memberships!(
        authorize?: false,
        query: [
          filter: [
            active: true,
            approval_status: :approved,
            group: [organization_id: organization_id]
          ]
        ],
        load: [group: [:parent]]
      )
      |> Enum.group_by(& &1.profile_id, & &1.group)

    Accounts.list_profiles!(actor: actor)
    |> Enum.map(fn p ->
      %{
        id: p.id,
        name: p.name,
        norm: norm(p.name),
        type_ids: MapSet.new(current_groups[p.id] || [], & &1.group_type_id),
        meta: catalog_meta(current_groups[p.id], p)
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  def catalog_meta([_ | _] = groups, _p), do: Enum.map_join(groups, " / ", &group_label/1)

  def catalog_meta(_none, %{inserted_at: inserted_at}),
    do: "Sin grupo · alta #{EsDate.short(SgAdmin.LocalDate.from_utc(inserted_at))}"

  defp group_label(%{name: name, parent: %{name: parent_name}}), do: "#{name} · #{parent_name}"
  defp group_label(%{name: name}), do: name

  def norm(string) do
    string
    |> String.normalize(:nfd)
    |> String.replace(~r/[\x{0300}-\x{036f}]/u, "")
    |> String.downcase()
  end

  def last_attendance(group_id) do
    Groups.list_meeting_attendances!(
      authorize?: false,
      query: [filter: [meeting: [group_id: group_id], status: [in: [:present, :justified]]]],
      load: [:meeting]
    )
    |> Enum.group_by(& &1.profile_id)
    |> Map.new(fn {profile_id, rows} ->
      {profile_id, rows |> Enum.map(& &1.meeting.week_date) |> Enum.max(Date)}
    end)
  end

  def new_ref?(id), do: String.starts_with?(id, "new:")

  def resolve_profile_id(%{new?: true, name: name}, actor) do
    {first_name, last_name} =
      case String.split(String.trim(name), " ", parts: 2) do
        [first] -> {first, ""}
        [first, rest] -> {first, rest}
      end

    Accounts.create_roster_member!(
      %{first_name: first_name, paternal_last_name: last_name},
      actor: actor
    )
    |> Map.get(:id)
  end

  def resolve_profile_id(%{id: profile_id}, _actor), do: profile_id

  # Adding someone already in another group *of the same type* moves them here:
  # their other active memberships of that type come off (other types stay), and the row in this group is reactivated (or
  # created). Their attendance history stays untouched.
  def move_to_group(profile_id, group_id, actor, opts \\ []) do
    kind = Keyword.get(opts, :kind)

    group = Groups.get_group!(group_id, authorize?: false, load: [:group_type])

    existing =
      Groups.list_group_memberships!(
        authorize?: false,
        query: [filter: [profile_id: profile_id]],
        load: [:group]
      )

    for m <- existing,
        exclusive?(group),
        m.group_id != group_id,
        m.active,
        m.group.group_type_id == group.group_type_id do
      Groups.update_membership!(m, %{active: false}, actor: actor)
    end

    case Enum.find(existing, &(&1.group_id == group_id)) do
      nil ->
        Groups.create_membership!(
          Map.merge(
            %{profile_id: profile_id, group_id: group_id, role: :member},
            kind_attrs(kind)
          ),
          actor: actor
        )

      %{active: true} = membership ->
        align_kind(membership, kind, actor)

      membership ->
        membership
        |> Groups.update_membership!(%{active: true}, actor: actor)
        |> align_kind(kind, actor)
    end
  end

  # `Membership.kind` isn't editable through `update`: a guest becomes a member
  # through its own action (which also applies the group type's
  # `member_creation_mode`). A member is never demoted to guest, and without a
  # `kind` the row stays as it is.
  defp align_kind(%{kind: :guest} = membership, :member, actor),
    do: Groups.convert_guest_to_member!(membership, actor: actor)

  defp align_kind(membership, _kind, _actor), do: membership

  defp kind_attrs(nil), do: %{}
  defp kind_attrs(kind), do: %{kind: kind}

  def added_toast(1), do: "1 persona se añadió al grupo"

  def added_toast(n), do: "#{n} personas se añadieron al grupo"

  def add_cta([]), do: "Añadir al grupo"

  def add_cta([_]), do: "Añadir 1 persona al grupo"

  def add_cta(selected), do: "Añadir #{length(selected)} personas al grupo"

  # {:empty_query, catalog_size} | {:no_results, typed} | {:results, [row]}
  def add_results(assigns) do
    typed = String.trim(assigns.add_query)
    query = norm(typed)

    if query == "" do
      {:empty_query, length(assigns.catalog)}
    else
      selected_ids = MapSet.new(assigns.add_selected, & &1.id)

      rows =
        assigns.catalog
        |> Enum.filter(&String.contains?(&1.norm, query))
        |> Enum.map(fn c ->
          %{
            id: c.id,
            name: c.name,
            meta: c.meta,
            member?: MapSet.member?(assigns.member_profile_ids, c.id),
            moves?: moves?(c, assigns[:group]),
            selected?: MapSet.member?(selected_ids, c.id)
          }
        end)

      if rows == [], do: {:no_results, typed}, else: {:results, rows}
    end
  end

  # Only a group of the same *exclusive* type conflicts (`exclusive_membership?`):
  # a mentoring group and a small group aren't mutually exclusive.
  defp moves?(c, %{group_type_id: type_id} = group) when not is_nil(type_id),
    do: exclusive?(group) and MapSet.member?(c.type_ids, type_id)

  defp moves?(_c, _group), do: false

  defp exclusive?(%{group_type: %{settings: %{exclusive_membership?: true}}}), do: true
  defp exclusive?(_group), do: false

  def since_label(%DateTime{} = inserted_at) do
    date = SgAdmin.LocalDate.from_utc(inserted_at)
    if date == SgAdmin.LocalDate.today(), do: "hoy", else: EsDate.short(date)
  end
end
