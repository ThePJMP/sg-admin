defmodule SgAdminWeb.CaseLiveSuggestTest do
  @moduledoc """
  «Sugerir mensaje» en la pantalla del caso (`docs/PLAN_MENSAJE_SUGERIDO_IA.md`
  §2.3, T7–T12): el líder pide un borrador a la IA, lo edita y lo abre en
  WhatsApp; el contacto queda anotado en el caso como «sugerido con IA».

  No es async: prende la IA con config global y el stub de `Req.Test` tiene que
  verse desde el proceso del LiveView y desde su `start_async`.
  """
  use SgAdminWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import SgAdmin.FollowUpFixtures

  require Ash.Query

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.AI.Anthropic
  alias SgAdmin.FollowUp.Activity

  @draft "Hola Ana, te extrañamos en Los Olivos. ¿Cómo estás? El jueves te esperamos."

  setup do
    original = Application.get_env(:sg_admin, SgAdmin.AI)
    Application.put_env(:sg_admin, SgAdmin.AI, Keyword.put(original, :api_key, "sk-test"))
    Req.Test.set_req_test_to_shared()

    on_exit(fn ->
      Application.put_env(:sg_admin, SgAdmin.AI, original)
      Req.Test.set_req_test_to_private()
    end)

    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track} = track!(admin, group.organization_id)
    {leader, leader_profile} = leader_of!(admin, group)

    person =
      Ash.Seed.seed!(Profile, %{name: "Ana Visita", first_name: "Ana", phone: "+529981234567"})

    add_member!(admin, group, person)
    follow_up = open_case!(admin, track, person, %{owner_id: leader_profile.id})

    %{original: original, leader: leader, person: person, follow_up: follow_up}
  end

  defp stub_answer(answer) do
    test_pid = self()

    Req.Test.stub(Anthropic, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:ai_request, body})

      case answer do
        {:status, status} -> Plug.Conn.send_resp(conn, status, "error")
        text -> Req.Test.json(conn, %{"content" => [%{"type" => "text", "text" => text}]})
      end
    end)
  end

  defp open_case(ctx) do
    {:ok, view, _html} =
      build_conn()
      |> log_in_user(ctx.leader)
      |> live(~p"/consolidation/cases/#{ctx.follow_up.id}")

    view
  end

  defp suggest(view) do
    view |> element("#case-contact-suggest") |> render_click()
    render_async(view)
    view
  end

  # T7
  test "without an api key there is no «Sugerir mensaje»", ctx do
    Application.put_env(:sg_admin, SgAdmin.AI, Keyword.put(ctx.original, :api_key, nil))

    view = open_case(ctx)

    refute has_element?(view, "#case-contact-suggest")
    assert has_element?(view, "#case-contact-wa")
  end

  test "a person without a phone gets no «Sugerir mensaje»", ctx do
    Ash.Seed.update!(ctx.person, %{phone: nil})

    refute ctx |> open_case() |> has_element?("#case-contact-suggest")
  end

  # T8
  test "«Sugerir mensaje» shows the AI draft in an editable box", ctx do
    stub_answer(@draft)

    view = ctx |> open_case() |> suggest()

    assert_received {:ai_request, _}
    assert has_element?(view, "#case-contact-draft textarea[name=draft]", @draft)
    assert has_element?(view, "#case-contact-draft", "Sugerido con IA")
  end

  # T9
  test "the edited text goes to WhatsApp and is logged on the case", ctx do
    stub_answer(@draft)
    view = ctx |> open_case() |> suggest()

    view
    |> form("#case-contact-draft", %{draft: "Hola Ana, el jueves te guardo lugar."})
    |> render_change()

    assert view
           |> element("#case-contact-draft-wa")
           |> render()
           |> String.contains?(URI.encode_www_form("Hola Ana, el jueves te guardo lugar."))

    view |> element("#case-contact-draft-wa") |> render_click()

    [activity] =
      Activity
      |> Ash.Query.filter(follow_up_case_id == ^ctx.follow_up.id and kind == :message)
      |> Ash.read!(authorize?: false)

    assert activity.body =~ "sugerido con IA"
    assert activity.body =~ "Hola Ana, el jueves te guardo lugar."
    assert activity.profile_id == ctx.person.id
    assert has_element?(view, "#case-timeline", "el jueves te guardo lugar")
    refute has_element?(view, "#case-contact-draft")
  end

  test "«Cancelar» closes the draft without logging anything", ctx do
    stub_answer(@draft)
    view = ctx |> open_case() |> suggest()

    view |> element("#case-contact-draft-cancel") |> render_click()

    refute has_element?(view, "#case-contact-draft")

    assert [] =
             Activity
             |> Ash.Query.filter(follow_up_case_id == ^ctx.follow_up.id and kind == :message)
             |> Ash.read!(authorize?: false)
  end

  # T10
  test "if the AI fails, the leader sees a notice and keeps the template", ctx do
    stub_answer({:status, 500})

    view = ctx |> open_case() |> suggest()

    assert has_element?(view, "#case-contact-draft-error", "No pude sugerir un mensaje")
    assert has_element?(view, "#case-contact-wa")
  end

  # T11
  test "«Otra versión» asks the AI again for a different approach", ctx do
    stub_answer(@draft)
    view = ctx |> open_case() |> suggest()
    assert_received {:ai_request, first}

    view |> element("#case-contact-draft-again") |> render_click()
    render_async(view)
    assert_received {:ai_request, second}

    refute first =~ "versión distinta"
    assert second =~ "versión distinta"
  end

  # T12
  test "over the hourly limit it does not call the AI", ctx do
    Application.put_env(
      :sg_admin,
      SgAdmin.AI,
      ctx.original
      |> Keyword.put(:api_key, "sk-test")
      |> Keyword.put(:rate_limit, {1, :timer.hours(1)})
    )

    stub_answer(@draft)
    view = ctx |> open_case() |> suggest()
    assert_received {:ai_request, _}

    view |> element("#case-contact-draft-again") |> render_click()
    render_async(view)

    refute_received {:ai_request, _}
    assert has_element?(view, "#case-contact-draft-error", "límite")
  end
end
