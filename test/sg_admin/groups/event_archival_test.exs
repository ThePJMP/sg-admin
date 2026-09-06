defmodule SgAdmin.Groups.EventArchivalTest do
  @moduledoc """
  `Event` adopts AshArchival and drops the old `active?` flag
  (`design_handoff_admin/PLAN.md` Etapa 2b): `:destroy` archives, the default
  read hides archived events, and an archived presence-defining event no
  longer blocks a new one — but unarchiving back into a conflict fails.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Event, GroupType, Organization}

  defp admin do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp org!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
    |> Ash.create!()
  end

  defp type!(actor, org, name) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org.id, allow_root?: true},
      actor: actor
    )
    |> Ash.create!()
  end

  defp presence_event!(actor, org, type, weekday) do
    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        organization_id: org.id,
        is_recurring?: true,
        tracks_attendance?: true,
        defines_presence?: true,
        reporting_group_type_id: type.id,
        weekday: weekday
      },
      actor: actor
    )
    |> Ash.create!()
  end

  test "destroying an event archives it; default read hides it, :all_including_archived shows it" do
    actor = admin()
    org = org!(actor)
    type = type!(actor, org, "Célula")
    event = presence_event!(actor, org, type, 7)

    assert :ok = Groups.destroy_event(event, actor: actor)
    assert Groups.list_events!(actor: actor) == []

    [archived] =
      Event
      |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
      |> Ash.read!()

    assert archived.id == event.id
    assert archived.archived_at
  end

  test "an archived presence event frees the slot, and unarchiving into a conflict fails" do
    actor = admin()
    org = org!(actor)
    type = type!(actor, org, "Célula")

    first = presence_event!(actor, org, type, 7)
    :ok = Groups.destroy_event(first, actor: actor)

    # slot is free now
    _second = presence_event!(actor, org, type, 3)

    archived =
      Event
      |> Ash.Query.for_read(:archived, %{}, actor: actor)
      |> Ash.read_one!()

    assert {:error, _} = Groups.unarchive_event(archived, actor: actor)
  end

  test "delete_permanently really removes the event" do
    actor = admin()
    org = org!(actor)
    type = type!(actor, org, "Célula")
    event = presence_event!(actor, org, type, 7)

    assert :ok = Groups.delete_event_permanently(event, actor: actor)

    assert Event
           |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
           |> Ash.read!() == []
  end
end
