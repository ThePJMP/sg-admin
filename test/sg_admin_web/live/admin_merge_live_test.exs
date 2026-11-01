defmodule SgAdminWeb.AdminMergeLiveTest do
  @moduledoc """
  Pantalla de fusión (`/admin/people/merge/:a/:b`) —
  `design_handoff_admin` §6, PLAN.md Etapa 11: comparar dos fichas, elegir
  cuál se conserva, fusionar. Bloqueada cuando alguna tiene usuario.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  test "compares both fichas and merges into the kept one", %{conn: conn} do
    admin = admin_actor()
    keep = Ash.Seed.seed!(Profile, %{name: "Sofía Martínez", phone: "5551842773"})
    dup = Ash.Seed.seed!(Profile, %{name: "Sofia Martinez R.", phone: "5551842773"})

    {:ok, view, html} =
      conn |> log_in_user(admin) |> live(~p"/admin/people/merge/#{dup.id}/#{keep.id}")

    assert html =~ "Sofía Martínez"
    assert html =~ "Sofia Martinez R."

    # keep the second ficha
    view |> element("button[phx-value-id='#{keep.id}']") |> render_click()
    assert render(view) =~ "Fusionar en Sofía Martínez"

    # the dialog needs the typed FUSIONAR confirmation
    render_click(view, "dialog_open")
    refute has_element?(view, "button[phx-click='merge']")

    view
    |> form("form[phx-change='dialog_type']", %{"confirmation" => "FUSIONAR"})
    |> render_change()

    render_click(view, "merge")

    assert Ash.get!(Profile, dup.id, actor: admin, not_found_error?: false) == nil
    assert Ash.get!(Profile, keep.id, actor: admin)
  end

  test "proposes keeping the ficha that already belongs to a group", %{conn: conn} do
    admin = admin_actor()

    org =
      SgAdmin.Groups.Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    group =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(:create, %{name: "Los Olivos", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    real = Ash.Seed.seed!(Profile, %{name: "Carlos Ramírez", phone: "9991234567"})
    dup = Ash.Seed.seed!(Profile, %{name: "Carlos Ramirez", phone: "9991234567"})

    SgAdmin.Groups.Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: real.id, group_id: group.id, role: :member},
      actor: admin
    )
    |> Ash.create!()

    # El duplicado va primero en la URL: antes eso lo dejaba como la ficha a conservar.
    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/admin/people/merge/#{dup.id}/#{real.id}")

    assert render(view) =~ "Fusionar en Carlos Ramírez"
  end

  test "blocks the merge when a ficha has a linked user", %{conn: conn} do
    admin = admin_actor()
    user = Ash.Seed.seed!(User, %{email: "sofia-#{System.unique_integer()}@example.com"})
    keep = Ash.Seed.seed!(Profile, %{name: "Sofía", user_id: user.id})
    dup = Ash.Seed.seed!(Profile, %{name: "Sofia R."})

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/admin/people/merge/#{dup.id}/#{keep.id}")

    assert render(view) =~ "tiene un usuario vinculado"
    assert has_element?(view, "button[phx-click='dialog_open'][disabled]")
  end

  test "a non-admin is redirected away", %{conn: conn} do
    reg = Ash.Seed.seed!(User, %{email: "reg-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Reg", user_id: reg.id})
    a = Ash.Seed.seed!(Profile, %{name: "A"})
    b = Ash.Seed.seed!(Profile, %{name: "B"})

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_user(reg) |> live(~p"/admin/people/merge/#{a.id}/#{b.id}")
  end
end
