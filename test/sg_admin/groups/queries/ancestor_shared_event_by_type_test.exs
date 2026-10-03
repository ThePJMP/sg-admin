defmodule SgAdmin.Groups.Queries.AncestorSharedEventByTypeTest do
  @moduledoc """
  Characterizes `find/2` (ancestor walk from one group looking for
  matching events) and `find_with_org_fallback/3`, which falls back to
  organization-scoped `Event`s when no group-scoped ancestor event
  matches. Both return lists — a `GroupType` may legitimately feed more
  than one event at once.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Event, Group, GroupType, Organization}
  alias SgAdmin.Groups.Queries.AncestorSharedEventByType

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp create_organization!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
    |> Ash.create!()
  end

  defp create_group_type!(actor, org_id, name) do
    GroupType
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  defp create_group!(actor, opts) do
    attrs = %{
      name: Keyword.fetch!(opts, :name),
      organization_id: Keyword.fetch!(opts, :organization_id),
      parent_id: Keyword.get(opts, :parent_id),
      group_type_id: Keyword.get(opts, :group_type_id)
    }

    Group
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  defp create_recurring_event!(actor, opts) do
    attrs = %{
      group_id: Keyword.fetch!(opts, :group_id),
      is_recurring?: true,
      tracks_attendance?: true,
      reporting_group_type_id: Keyword.fetch!(opts, :reporting_group_type_id),
      weekday: Keyword.get(opts, :weekday, 7)
    }

    event =
      Event
      |> Ash.Changeset.for_create(:create, attrs, actor: actor)
      |> Ash.create!()

    if Keyword.get(opts, :archived, false) do
      Ash.destroy!(event, actor: actor)
    end

    event
  end

  describe "find/2" do
    test "finds an event on the group's own organizing group" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id
        )

      assert [found] = AncestorSharedEventByType.find(service.id, mentoring_type.id)
      assert found.id == event.id
    end

    test "finds more than one event on the group's own organizing group when the GroupType feeds several" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      event_a =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id
        )

      event_b =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id,
          weekday: 3
        )

      found = AncestorSharedEventByType.find(service.id, mentoring_type.id)
      assert Enum.map(found, & &1.id) |> Enum.sort() == Enum.sort([event_a.id, event_b.id])
    end

    test "finds an event declared on an ancestor group" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)
      network = create_group!(admin, name: "Red", organization_id: org.id, parent_id: service.id)

      mentoring =
        create_group!(admin,
          name: "Mentoria",
          organization_id: org.id,
          parent_id: network.id,
          group_type_id: mentoring_type.id
        )

      event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id
        )

      assert [found] = AncestorSharedEventByType.find(mentoring.id, mentoring_type.id)
      assert found.id == event.id
    end

    test "returns an empty list when no ancestor has a matching event" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      assert AncestorSharedEventByType.find(service.id, mentoring_type.id) == []
    end

    test "returns an empty list when the ancestor's event is archived" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      create_recurring_event!(admin,
        group_id: service.id,
        reporting_group_type_id: mentoring_type.id,
        archived: true
      )

      assert AncestorSharedEventByType.find(service.id, mentoring_type.id) == []
    end

    test "does not see an event on an unrelated group outside the ancestor chain" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)
      other_service = create_group!(admin, name: "Otro Culto", organization_id: org.id)

      create_recurring_event!(admin,
        group_id: other_service.id,
        reporting_group_type_id: mentoring_type.id
      )

      assert AncestorSharedEventByType.find(service.id, mentoring_type.id) == []
    end

    test "returns an empty list when group_id is nil" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      _ = org

      assert AncestorSharedEventByType.find(nil, mentoring_type.id) == []
    end

    test "returns an empty list when group_type_id is nil" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      assert AncestorSharedEventByType.find(service.id, nil) == []
    end
  end

  describe "find_with_org_fallback/3" do
    test "prefers a group-scoped ancestor event over the organization-scoped one" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      group_event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id
        )

      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: true,
          tracks_attendance?: true,
          reporting_group_type_id: mentoring_type.id,
          weekday: 3
        },
        actor: admin
      )
      |> Ash.create!()

      assert [found] =
               AncestorSharedEventByType.find_with_org_fallback(
                 service.id,
                 mentoring_type.id,
                 org.id
               )

      assert found.id == group_event.id
    end

    test "falls back to an organization-scoped event when no ancestor matches" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      network = create_group!(admin, name: "Red Norte", organization_id: org.id)

      mentoring =
        create_group!(admin,
          name: "Mentoria",
          organization_id: org.id,
          parent_id: network.id,
          group_type_id: mentoring_type.id
        )

      org_event =
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{
            organization_id: org.id,
            is_recurring?: true,
            tracks_attendance?: true,
            reporting_group_type_id: mentoring_type.id,
            weekday: 3
          },
          actor: admin
        )
        |> Ash.create!()

      assert [found] =
               AncestorSharedEventByType.find_with_org_fallback(
                 mentoring.id,
                 mentoring_type.id,
                 org.id
               )

      assert found.id == org_event.id
    end

    test "returns every matching organization-scoped event when no ancestor matches" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      network = create_group!(admin, name: "Red Norte", organization_id: org.id)

      mentoring =
        create_group!(admin,
          name: "Mentoria",
          organization_id: org.id,
          parent_id: network.id,
          group_type_id: mentoring_type.id
        )

      event_a =
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{
            organization_id: org.id,
            is_recurring?: true,
            tracks_attendance?: true,
            reporting_group_type_id: mentoring_type.id,
            weekday: 3
          },
          actor: admin
        )
        |> Ash.create!()

      event_b =
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{
            organization_id: org.id,
            is_recurring?: true,
            tracks_attendance?: true,
            reporting_group_type_id: mentoring_type.id,
            weekday: 7
          },
          actor: admin
        )
        |> Ash.create!()

      found =
        AncestorSharedEventByType.find_with_org_fallback(mentoring.id, mentoring_type.id, org.id)

      assert Enum.map(found, & &1.id) |> Enum.sort() == Enum.sort([event_a.id, event_b.id])
    end

    test "returns an empty list when neither a group-scoped nor an organization-scoped event matches" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      assert AncestorSharedEventByType.find_with_org_fallback(
               service.id,
               mentoring_type.id,
               org.id
             ) ==
               []
    end
  end
end
