defmodule SgAdminWeb.PendingApprovalsLiveTest do
  @moduledoc "«Por aprobar» on Hoy: the ancestor leader answers a suggestion in place."
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.Groups.{Group, Membership}

  defp setup! do
    admin = admin_actor()
    org = create_organization!(admin)
    zone = create_group!(admin, "Zona", org.id)
    cell = Ash.Seed.seed!(Group, %{name: "Celula", organization_id: org.id, parent_id: zone.id})
    {boss, _} = leader_of!(admin, zone, "Supervisor")
    {cell_leader, _} = leader_of!(admin, cell, "Lider Celula")
    person = Ash.Seed.seed!(Profile, %{name: "Ana Sugerida"})

    membership =
      Ash.Seed.seed!(Membership, %{
        profile_id: person.id,
        group_id: cell.id,
        role: :member,
        approval_status: :pending
      })

    %{admin: admin, boss: boss, cell_leader: cell_leader, membership: membership}
  end

  defp status(membership),
    do: Ash.get!(Membership, membership.id, authorize?: false).approval_status

  test "the ancestor leader sees the suggestion and approves it", %{conn: conn} do
    ctx = setup!()

    {:ok, view, _html} = conn |> log_in_user(ctx.boss) |> live(~p"/")

    assert has_element?(view, "#pending-approvals", "Ana Sugerida")
    assert has_element?(view, "#pending-approvals", "Celula")

    view |> element("#approval-#{ctx.membership.id} button", "Aprobar") |> render_click()

    refute has_element?(view, "#pending-approvals")
    assert status(ctx.membership) == :approved
  end

  test "rejecting removes it from the list and marks it rejected", %{conn: conn} do
    ctx = setup!()

    {:ok, view, _html} = conn |> log_in_user(ctx.boss) |> live(~p"/")
    view |> element("#approval-#{ctx.membership.id} button", "Rechazar") |> render_click()

    refute has_element?(view, "#pending-approvals")
    assert status(ctx.membership) == :rejected
  end

  test "the group's own leader gets no approvals card", %{conn: conn} do
    ctx = setup!()

    {:ok, view, _html} = conn |> log_in_user(ctx.cell_leader) |> live(~p"/")

    refute has_element?(view, "#pending-approvals")
  end

  test "an admin who leads no group answers from the groupless Hoy too", %{conn: conn} do
    ctx = setup!()

    {:ok, view, _html} = conn |> log_in_user(ctx.admin) |> live(~p"/")

    assert has_element?(view, "#pending-approvals", "Ana Sugerida")
    view |> element("#approval-#{ctx.membership.id} button", "Aprobar") |> render_click()
    assert status(ctx.membership) == :approved
  end
end
