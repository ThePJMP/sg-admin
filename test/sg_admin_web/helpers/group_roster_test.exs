defmodule SgAdminWeb.Helpers.GroupRosterTest do
  use SgAdmin.DataCase, async: true

  import SgAdmin.GroupFixtures

  alias SgAdmin.Groups
  alias SgAdmin.Groups.WeekMeeting
  alias SgAdminWeb.Helpers.GroupRoster

  defp memberships_of(profile) do
    Groups.list_group_memberships!(authorize?: false, query: [filter: [profile_id: profile.id]])
  end

  describe "text helpers" do
    test "norm/1 drops accents and case" do
      assert GroupRoster.norm("Ángela Muñoz") == "angela munoz"
    end

    test "new_ref?/1 tells inline-created people from catalog ids" do
      assert GroupRoster.new_ref?("new:abc")
      refute GroupRoster.new_ref?("0f6c4b52-1f0a-4a32-8d3a-3b0d3c0b6a11")
    end

    test "added_toast/1 and add_cta/1 pluralize" do
      assert GroupRoster.added_toast(1) == "1 persona se añadió al grupo"
      assert GroupRoster.added_toast(3) == "3 personas se añadieron al grupo"
      assert GroupRoster.add_cta([]) == "Añadir al grupo"
      assert GroupRoster.add_cta([1]) == "Añadir 1 persona al grupo"
      assert GroupRoster.add_cta([1, 2]) == "Añadir 2 personas al grupo"
    end

    test "since_label/1 says «hoy» for today and a short date otherwise" do
      assert GroupRoster.since_label(DateTime.utc_now()) =~ ~r/hoy|\d/
      assert GroupRoster.since_label(~U[2024-03-05 12:00:00Z]) =~ "mar"
    end
  end

  describe "catalog/2" do
    test "tags each person with their group and its parent, or with «Sin grupo»" do
      %{admin: admin, org: org} = church!()
      loner = create_profile!("Zed Loner")

      catalog = GroupRoster.catalog(admin, org.id)
      by_name = Map.new(catalog, &{&1.name, &1})

      assert by_name["A Member 1"].meta == "Grupo A · Red Norte"
      assert by_name["Zed Loner"].meta =~ "Sin grupo · alta"
      assert by_name["Zed Loner"].id == loner.id
      assert by_name["Zed Loner"].norm == "zed loner"
      assert Enum.map(catalog, & &1.name) == Enum.sort(Enum.map(catalog, & &1.name))
    end
  end

  describe "add_results/1" do
    setup do
      catalog = [
        %{
          id: "1",
          name: "Ángela Ruiz",
          norm: "angela ruiz",
          meta: "Grupo A",
          type_ids: MapSet.new(["t"])
        },
        %{
          id: "2",
          name: "Beto Soto",
          norm: "beto soto",
          meta: "Grupo B",
          type_ids: MapSet.new(["t"])
        }
      ]

      %{
        assigns: %{
          add_query: "",
          catalog: catalog,
          add_selected: [],
          member_profile_ids: MapSet.new(["2"])
        }
      }
    end

    test "an empty query reports the catalog size", %{assigns: assigns} do
      assert GroupRoster.add_results(assigns) == {:empty_query, 2}
      assert GroupRoster.add_results(%{assigns | add_query: "   "}) == {:empty_query, 2}
    end

    test "matches ignoring accents and flags members and selected rows", %{assigns: assigns} do
      assert {:results, [row]} = GroupRoster.add_results(%{assigns | add_query: "ANGELA"})
      assert %{id: "1", member?: false, selected?: false} = row

      assigns = %{assigns | add_query: "o", add_selected: [%{id: "2"}]}
      assert {:results, rows} = GroupRoster.add_results(assigns)
      assert %{member?: true, selected?: true} = Enum.find(rows, &(&1.id == "2"))
    end

    test "reports the typed text when nothing matches", %{assigns: assigns} do
      assert GroupRoster.add_results(%{assigns | add_query: " zzz "}) == {:no_results, "zzz"}
    end
  end

  describe "add_results/1 move flag" do
    setup do
      catalog = [
        %{id: "1", name: "Ana", norm: "ana", meta: "G", type_ids: MapSet.new(["small"])}
      ]

      %{
        assigns: %{
          add_query: "ana",
          catalog: catalog,
          add_selected: [],
          member_profile_ids: MapSet.new()
        }
      }
    end

    test "moves only when the target group has a type the person already holds", %{assigns: a} do
      move = fn group ->
        {:results, [row]} = GroupRoster.add_results(Map.put(a, :group, group))
        row.moves?
      end

      exclusive = %{settings: %{exclusive_membership?: true}}

      assert move.(%{group_type_id: "small", group_type: exclusive})
      refute move.(%{group_type_id: "small", group_type: %{settings: %{}}})
      refute move.(%{group_type_id: "mentoring", group_type: exclusive})
      refute move.(%{group_type_id: nil, group_type: exclusive})
    end
  end

  describe "catalog/2 with several groups" do
    test "lists every group of a person and the types they belong to" do
      %{admin: admin, org: org, a: a} = church!()
      mentoring = create_group_type!(admin, org.id, "Mentoría", allow_root?: true)
      m = create_group!(admin, org.id, "Mentoría X", group_type_id: mentoring.id)
      person = create_profile!("Doble Grupo")

      GroupRoster.move_to_group(person.id, a.id, admin)
      GroupRoster.move_to_group(person.id, m.id, admin)

      entry = Enum.find(GroupRoster.catalog(admin, org.id), &(&1.id == person.id))

      assert entry.type_ids == MapSet.new([a.group_type_id, mentoring.id])
      assert entry.meta =~ "Grupo A"
      assert entry.meta =~ "Mentoría X"
    end
  end

  describe "last_attendance/1" do
    test "maps each profile to the latest week it was present in the group's own meetings" do
      %{admin: admin, network: network, small_type: small_type} = church!()

      event =
        create_tracked_event!(admin, [group_id: network.id],
          reporting_group_type_id: small_type.id
        )

      older = Date.add(current_week(), -7)
      {:ok, old_meeting} = WeekMeeting.create_for_week(event, network, older, admin)
      {:ok, meeting} = WeekMeeting.create_for_week(event, network, current_week(), admin)

      mark = fn meeting, status ->
        row =
          Groups.list_meeting_attendances!(
            authorize?: false,
            query: [filter: [meeting_id: meeting.id]],
            load: [:profile]
          )
          |> Enum.find(&(&1.profile.name == "A Member 1"))

        Groups.set_attendance_status!(row, %{status: status}, actor: admin)
        row.profile_id
      end

      assert GroupRoster.last_attendance(network.id) == %{}

      profile_id = mark.(old_meeting, :present)
      assert GroupRoster.last_attendance(network.id) == %{profile_id => older}

      mark.(meeting, :justified)
      assert GroupRoster.last_attendance(network.id) == %{profile_id => current_week()}
    end
  end

  describe "resolve_profile_id/2" do
    test "returns the id of someone already in the catalog" do
      assert GroupRoster.resolve_profile_id(%{id: "abc"}, admin_actor()) == "abc"
    end

    test "creates a roster-only profile for a new person, splitting the name" do
      admin = admin_actor()

      id = GroupRoster.resolve_profile_id(%{new?: true, name: "Ana Maria Lopez"}, admin)
      profile = Groups |> then(fn _ -> SgAdmin.Accounts.get_profile!(id, actor: admin) end)

      assert profile.first_name == "Ana"
      assert profile.paternal_last_name == "Maria Lopez"
      assert is_nil(profile.user_id)

      id = GroupRoster.resolve_profile_id(%{new?: true, name: "Cher"}, admin)
      assert SgAdmin.Accounts.get_profile!(id, actor: admin).first_name == "Cher"
    end
  end

  describe "move_to_group/4" do
    setup do
      world = church!()
      Map.put(world, :person, create_profile!("Mover"))
    end

    test "creates a member row in the group", %{admin: admin, a: a, person: person} do
      GroupRoster.move_to_group(person.id, a.id, admin)

      assert [%{group_id: group_id, role: :member, kind: :member, active: true}] =
               memberships_of(person)

      assert group_id == a.id
    end

    test "moving to another group takes the person off their previous one", ctx do
      make_exclusive!(ctx.admin, ctx.small_type)
      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin)
      GroupRoster.move_to_group(ctx.person.id, ctx.b.id, ctx.admin)

      by_group = Map.new(memberships_of(ctx.person), &{&1.group_id, &1.active})
      assert by_group == %{ctx.a.id => false, ctx.b.id => true}
    end

    test "a non-exclusive type keeps the person in both groups", ctx do
      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin)
      GroupRoster.move_to_group(ctx.person.id, ctx.b.id, ctx.admin)

      by_group = Map.new(memberships_of(ctx.person), &{&1.group_id, &1.active})
      assert by_group == %{ctx.a.id => true, ctx.b.id => true}
    end

    test "a group of another type doesn't take the person off their previous one", ctx do
      mentoring = create_group_type!(ctx.admin, ctx.org.id, "Mentoría", allow_root?: true)
      m = create_group!(ctx.admin, ctx.org.id, "Mentoría X", group_type_id: mentoring.id)

      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin)
      GroupRoster.move_to_group(ctx.person.id, m.id, ctx.admin)

      by_group = Map.new(memberships_of(ctx.person), &{&1.group_id, &1.active})
      assert by_group == %{ctx.a.id => true, m.id => true}
    end

    test "coming back reactivates the old row instead of creating another", ctx do
      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin)
      GroupRoster.move_to_group(ctx.person.id, ctx.b.id, ctx.admin)
      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin)

      assert length(memberships_of(ctx.person)) == 2
      assert Enum.find(memberships_of(ctx.person), &(&1.group_id == ctx.a.id)).active
    end

    test "with kind: it creates guests and promotes existing rows", ctx do
      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin, kind: :guest)
      assert [%{kind: :guest}] = memberships_of(ctx.person)

      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin, kind: :member)
      assert [%{kind: :member}] = memberships_of(ctx.person)
    end

    test "a member is never demoted to guest", ctx do
      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin)
      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin, kind: :guest)

      assert [%{kind: :member}] = memberships_of(ctx.person)
    end

    test "reactivating a row also promotes a guest when asked for a member", ctx do
      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin, kind: :guest)
      GroupRoster.move_to_group(ctx.person.id, ctx.b.id, ctx.admin)
      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin, kind: :member)

      assert %{kind: :member, active: true} =
               Enum.find(memberships_of(ctx.person), &(&1.group_id == ctx.a.id))
    end

    test "without kind: an active guest stays a guest", ctx do
      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin, kind: :guest)
      GroupRoster.move_to_group(ctx.person.id, ctx.a.id, ctx.admin)

      assert [%{kind: :guest}] = memberships_of(ctx.person)
    end
  end
end
