defmodule SgAdminWeb.GroupRosterComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias SgAdminWeb.GroupRosterComponents, as: Components

  defp leadership(user_id \\ "u1") do
    [
      {:coordinator, []},
      {:leader, [%{role: :leader, profile: %{name: "Ana Lider", user_id: user_id}}]},
      {:sub_leader, [%{role: :sub_leader, profile: %{name: "Beto Sub", user_id: nil}}]}
    ]
  end

  defp leadership_assigns(extra \\ %{}) do
    Map.merge(
      %{
        group: %{group_type: %{name: "Grupo pequeño"}},
        group_type_settings: nil,
        leadership: leadership()
      },
      extra
    )
  end

  describe "leadership_section/1" do
    test "lists each role with its people and «Sin asignar» for empty ones" do
      html = render_component(&Components.leadership_section/1, leadership_assigns())

      assert html =~ "Ana Lider"
      assert html =~ "Beto Sub"
      assert html =~ "Sin asignar"
      assert html =~ "Grupo pequeño"
    end

    test "the leader variant ends the sentence and has no pointer to the user admin" do
      html = render_component(&Components.leadership_section/1, leadership_assigns())

      refute html =~ "Usuarios y roles"
      refute html =~ "se asigna en la tabla de abajo"
    end

    test "the admin variant adds the table hint and the link to «Usuarios y roles»" do
      html =
        render_component(&Components.leadership_section/1, leadership_assigns(%{admin?: true}))

      assert html =~ "se asigna en la tabla de abajo"
      assert html =~ "Usuarios y roles"
      assert html =~ ~s(href="/admin/users")
    end

    test "falls back to «el tipo de grupo» when the group has no type" do
      html =
        render_component(
          &Components.leadership_section/1,
          leadership_assigns(%{group: %{group_type: nil}})
        )

      assert html =~ "el tipo de grupo"
    end

    test "flags a leader without an account in red" do
      leadership = [{:leader, [%{role: :leader, profile: %{name: "Sin Cuenta", user_id: nil}}]}]

      html =
        render_component(
          &Components.leadership_section/1,
          leadership_assigns(%{leadership: leadership})
        )

      assert html =~ "Sin cuenta: no puede registrar"
    end
  end

  describe "add_people_modal/1" do
    defp modal_assigns(extra) do
      Map.merge(
        %{
          add_modal_open?: true,
          add_query: "",
          add_selected: [],
          catalog: [
            %{id: "1", name: "Ana", norm: "ana", meta: "Grupo A", type_ids: MapSet.new(["t"])}
          ],
          group: %{name: "Grupo A"},
          member_profile_ids: MapSet.new()
        },
        extra
      )
    end

    test "renders nothing while closed" do
      html =
        render_component(&Components.add_people_modal/1, modal_assigns(%{add_modal_open?: false}))

      refute html =~ "close_add_modal"
    end

    test "offers the member/guest toggle only when add_kind is given" do
      without = render_component(&Components.add_people_modal/1, modal_assigns(%{}))

      with_kind =
        render_component(&Components.add_people_modal/1, modal_assigns(%{add_kind: :guest}))

      refute without =~ "set_add_kind"
      assert with_kind =~ "set_add_kind"
      assert with_kind =~ "Invitado"
    end

    test "shows search results for the typed text" do
      html = render_component(&Components.add_people_modal/1, modal_assigns(%{add_query: "an"}))

      assert html =~ "Ana"
      assert html =~ "Grupo A"
    end
  end

  describe "add_people_modal/1 accessibility and move warning" do
    test "is a labelled modal dialog whose search box takes focus on open" do
      html = render_component(&Components.add_people_modal/1, modal_assigns(%{}))

      assert html =~ ~s(role="dialog")
      assert html =~ ~s(aria-modal="true")
      assert html =~ ~s(aria-labelledby="add-people-title")
      assert html =~ ~s(id="add-people-title")
      assert html =~ "phx-mounted"
    end

    test "selected people can be removed with a labelled button" do
      html =
        render_component(
          &Components.add_people_modal/1,
          modal_assigns(%{add_selected: [%{id: "1", name: "Ana"}]})
        )

      assert html =~ ~s(aria-label="Quitar a Ana")
    end

    test "says a person will move only into an exclusive type they already hold" do
      exclusive = %{settings: %{exclusive_membership?: true}}

      non_exclusive =
        render_component(
          &Components.add_people_modal/1,
          modal_assigns(%{
            add_query: "an",
            group: %{name: "Grupo B", group_type_id: "t", group_type: %{settings: %{}}}
          })
        )

      refute non_exclusive =~ "Se moverá"

      moving =
        render_component(
          &Components.add_people_modal/1,
          modal_assigns(%{
            add_query: "an",
            group: %{name: "Grupo B", group_type_id: "t", group_type: exclusive}
          })
        )

      staying =
        render_component(
          &Components.add_people_modal/1,
          modal_assigns(%{
            add_query: "an",
            group: %{name: "Mentoría", group_type_id: "other", group_type: exclusive}
          })
        )

      assert moving =~ "Se moverá a Grupo B"
      refute staying =~ "Se moverá"
    end

    test "explains member vs guest according to the chosen kind" do
      member =
        render_component(&Components.add_people_modal/1, modal_assigns(%{add_kind: :member}))

      guest = render_component(&Components.add_people_modal/1, modal_assigns(%{add_kind: :guest}))

      assert member =~ "cuenta en las cifras"
      assert guest =~ "no cuenta en las cifras oficiales"
    end
  end

  describe "helpers" do
    test "access_label/1 names the role of someone with a login" do
      assert Components.access_label(%{role: :leader, profile: %{user_id: "u"}}) ==
               "Líder de grupo"

      assert Components.access_label(%{role: :sub_leader, profile: %{user_id: "u"}}) ==
               "Sub-líder"

      assert Components.access_label(%{role: :coordinator, profile: %{user_id: "u"}}) ==
               "Coordinador"

      assert Components.access_label(%{role: :member, profile: %{user_id: "u"}}) == "Con acceso"
      assert Components.access_label(%{role: :member, profile: %{user_id: nil}}) == nil
    end

    test "leadership_status/1 flags only a leader without an account" do
      assert {:alert, _} =
               Components.leadership_status(%{role: :leader, profile: %{user_id: nil}})

      assert {:tag, "Sin cuenta"} =
               Components.leadership_status(%{role: :sub_leader, profile: %{user_id: nil}})

      assert {:tag, "Líder de grupo"} =
               Components.leadership_status(%{role: :leader, profile: %{user_id: "u"}})
    end

    test "at_risk_date?/1 is true past 21 days and without a date" do
      today = SgAdmin.LocalDate.today()

      assert Components.at_risk_date?(nil)
      assert Components.at_risk_date?(Date.add(today, -22))
      refute Components.at_risk_date?(Date.add(today, -21))
      refute Components.at_risk_date?(today)
    end
  end
end
