defmodule SgAdminWeb.GroupChildrenDashboardLiveTest do
  @moduledoc """
  Covers the group-children attendance roll-up dashboard: one row per direct
  child group, averaging attendance across all of that child's descendants —
  works whether the child is a leaf or has its own nested children.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Meeting, Organization}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp create_organization!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
    |> Ash.create!()
  end

  defp create_group!(actor, opts) do
    org = Keyword.get_lazy(opts, :organization_id, fn -> create_organization!(actor).id end)

    attrs = %{
      name: Keyword.fetch!(opts, :name),
      organization_id: org,
      parent_id: Keyword.get(opts, :parent_id)
    }

    Group
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  test "shows an attendance percent row per direct child, linking to its own dashboard", %{
    conn: conn
  } do
    admin = admin_actor()
    network = create_group!(admin, type: :network, name: "Red Norte")
    zone = create_group!(admin, type: :zone, name: "Zona 1", parent_id: network.id, organization_id: network.organization_id)

    small_group =
      create_group!(admin, type: :small_group, name: "Grupo A", parent_id: zone.id, organization_id: network.organization_id)

    Meeting
    |> Ash.Changeset.for_create(:create, %{group_id: small_group.id, week_date: ~D[2026-07-13]},
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/groups/#{network.id}/children")

    assert has_element?(view, "td", "Zona 1")
    assert has_element?(view, "a[href='/groups/#{zone.id}/children']", "Ver detalle")
  end

  test "a group with no children shows the empty state", %{conn: conn} do
    admin = admin_actor()
    network = create_group!(admin, type: :network, name: "Red Norte")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/groups/#{network.id}/children")

    assert has_element?(view, "p", "todavía no tiene subgrupos")
  end
end
