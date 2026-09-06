defmodule SgAdminWeb.AdminGroupCreateLiveTest do
  @moduledoc """
  Alta de grupo (`/admin/grupos/nueva`) — PLAN.md Etapa 12: nombre + tipo +
  padre, redirige al detalle.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, GroupType, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{
        email: "admin-#{System.unique_integer([:positive])}@x.mx",
        admin: true
      })

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp org!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
    |> Ash.create!()
  end

  test "a non-admin is redirected away", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "u-#{System.unique_integer([:positive])}@x.mx"})
    Ash.Seed.seed!(Profile, %{name: "Reg", user_id: user.id})

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_user(user) |> live(~p"/admin/grupos/nueva")
  end

  test "creating a group redirects to its detail page", %{conn: conn} do
    admin = admin_actor()
    _org = org!(admin)

    # the alta form lists the types of whichever org the panel configures
    [org | _] = SgAdmin.Groups.list_organizations!(actor: admin)

    type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Célula #{System.unique_integer([:positive])}",
          organization_id: org.id,
          allow_root?: true
        },
        actor: admin
      )
      |> Ash.create!()

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/grupos/nueva")

    {:error, {:live_redirect, %{to: to}}} =
      view
      |> form("#group-create-form", %{"name" => "Célula Norte", "group_type_id" => type.id})
      |> render_submit()

    group =
      Group
      |> Ash.Query.filter(name == "Célula Norte")
      |> Ash.read_one!(actor: admin)

    assert to == "/admin/grupos/#{group.id}"
    assert group.group_type_id == type.id
  end
end
