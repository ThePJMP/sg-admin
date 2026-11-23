defmodule SgAdmin.FollowUp.MessageDraftTest do
  @moduledoc """
  Mensaje sugerido con IA para un caso de seguimiento
  (`docs/PLAN_MENSAJE_SUGERIDO_IA.md` §2.2, T4–T6c).

  Lo central es la privacidad: `prepare/2` arma un contexto por **lista blanca**
  y la prueba canario verifica, sobre el cuerpo HTTP que de verdad saldría hacia
  Anthropic, que ningún dato personal fuera de esa lista viaja.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.AI.Anthropic
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.{Activity, MessageDraft}
  alias SgAdmin.Groups.{AbsenceReason, Attendance, Event, Meeting}
  alias SgAdmin.LocalDate

  # Marcas únicas en todo lo que NUNCA debe salir del servidor.
  @canaries %{
    paternal: "Zzpaterno",
    maternal: "Zzmaterno",
    phone: "+52 998 111 2233",
    phone_digits: "9981112233",
    address: "Calle Zzcalle 123",
    email: "zzcorreo@example.com",
    occupation: "Zzocupacion",
    note: "Zznota pastoral",
    source_note: "Zzfuente nota",
    reason_note: "Zzmotivo detalle",
    custom_reason: "Zzmotivo personalizado"
  }

  @client_opts [
    api_key: "sk-test",
    model: "test-model",
    req_options: [plug: {Req.Test, Anthropic}]
  ]

  setup do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track} = track!(admin, group.organization_id, name: "Reactivación")
    {leader, leader_profile} = leader_of!(admin, group, "Pablo Lider")

    leader_profile =
      Ash.Seed.update!(leader_profile, %{first_name: "Pablo", paternal_last_name: "Lider"})

    person_user = Ash.Seed.seed!(User, %{email: @canaries.email})

    person =
      Ash.Seed.seed!(Profile, %{
        name: "Ana #{@canaries.paternal} #{@canaries.maternal}",
        first_name: "Ana",
        paternal_last_name: @canaries.paternal,
        maternal_last_name: @canaries.maternal,
        phone: @canaries.phone,
        address: @canaries.address,
        occupation: @canaries.occupation,
        date_of_birth: ~D[1998-05-17],
        user_id: person_user.id
      })

    add_member!(admin, group, person)

    source =
      FollowUp.create_case_source!(%{name: "Alerta de ausencias", track_id: track.id},
        actor: admin
      )

    follow_up =
      open_case!(admin, track, person, %{
        owner_id: leader_profile.id,
        source_id: source.id,
        source_note: @canaries.source_note
      })

    %{
      admin: admin,
      group: group,
      track: track,
      leader: leader,
      leader_profile: leader_profile,
      person: person,
      follow_up: follow_up
    }
  end

  # --- helpers ---------------------------------------------------------------

  defp monday(weeks_ago),
    do: LocalDate.today() |> Date.beginning_of_week() |> Date.add(-7 * weeks_ago)

  defp reason!(ctx, name) do
    AbsenceReason
    |> Ash.Query.filter(organization_id == ^ctx.group.organization_id and name == ^name)
    |> Ash.read_one!(authorize?: false)
  end

  defp attendance!(ctx, weeks_ago, status, attrs \\ %{}) do
    meeting = Ash.Seed.seed!(Meeting, %{group_id: ctx.group.id, week_date: monday(weeks_ago)})

    Ash.Seed.seed!(
      Attendance,
      Map.merge(%{profile_id: ctx.person.id, meeting_id: meeting.id, status: status}, attrs)
    )
  end

  # Fue 3 semanas seguidas y lleva 2 sin venir; la última falta con «Enfermedad».
  defp with_history(ctx) do
    attendance!(ctx, 5, :present)
    attendance!(ctx, 4, :present)
    attendance!(ctx, 3, :present)
    attendance!(ctx, 2, :absent, %{absence_reason_id: reason!(ctx, "Viaje").id})

    attendance!(ctx, 1, :absent, %{
      absence_reason_id: reason!(ctx, "Enfermedad").id,
      absence_reason_note: @canaries.reason_note
    })

    ctx
  end

  defp weekly_event!(ctx, title \\ "Reunión de célula") do
    Ash.Seed.seed!(Event, %{
      group_id: ctx.group.id,
      title: title,
      is_recurring?: true,
      weekday: 4,
      time: ~T[19:00:00],
      tracks_attendance?: true
    })
  end

  defp failed_call!(ctx) do
    Ash.Seed.seed!(Activity, %{
      kind: :call,
      outcome: :not_reached,
      body: @canaries.note,
      occurred_on: Date.add(LocalDate.today(), -3),
      profile_id: ctx.person.id,
      follow_up_case_id: ctx.follow_up.id
    })
  end

  defp prepare!(ctx) do
    {:ok, draft} = MessageDraft.prepare(ctx.follow_up, ctx.leader)
    draft
  end

  defp stub_answer(text) do
    test_pid = self()

    Req.Test.stub(Anthropic, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:sent, body})
      Req.Test.json(conn, %{"content" => [%{"type" => "text", "text" => text}]})
    end)
  end

  # --- T4: lista blanca --------------------------------------------------------

  describe "prepare/2 context (T4)" do
    test "has exactly the whitelisted keys", ctx do
      %MessageDraft{context: context} = ctx |> with_history() |> prepare!()

      assert context |> Map.keys() |> Enum.sort() ==
               Enum.sort([
                 :person,
                 :sender,
                 :group,
                 :history,
                 :next_meeting,
                 :origin,
                 :stage,
                 :contact,
                 :absence_reasons
               ])

      assert context.person |> Map.keys() |> Enum.sort() ==
               [:child_in_household?, :first_name, :minor?]
    end

    test "describes who the person is and who writes", ctx do
      %MessageDraft{context: context} = prepare!(ctx)

      assert context.person == %{first_name: "Ana", minor?: false, child_in_household?: false}
      assert context.sender == %{first_name: "Pablo", own_leader?: true}
      assert context.group == %{name: "Los Olivos"}
    end

    test "sender from the follow-up team is not the person's own leader", ctx do
      {_user, team_profile} = team_user!(ctx.admin, ctx.track, :coordinator, "Equipo Rut")

      follow_up =
        FollowUp.assign_case_owner!(ctx.follow_up, %{owner_id: team_profile.id}, actor: ctx.admin)

      {:ok, %MessageDraft{context: context}} = MessageDraft.prepare(follow_up, ctx.admin)
      assert context.sender.own_leader? == false
    end

    test "summarizes the attendance history", ctx do
      %MessageDraft{context: context} = ctx |> with_history() |> prepare!()

      assert context.history.membership_kind == :member
      assert context.history.months_in_group == 0
      assert context.history.present_last_12_weeks == 3
      assert context.history.consecutive_absences == 2
      assert context.history.last_present_on == monday(3)
    end

    test "absence reasons: standard names pass, custom ones become «Otro»", ctx do
      custom =
        Ash.Seed.seed!(AbsenceReason, %{
          name: @canaries.custom_reason,
          organization_id: ctx.group.organization_id
        })

      attendance!(ctx, 2, :absent, %{absence_reason_id: reason!(ctx, "Enfermedad").id})
      attendance!(ctx, 1, :absent, %{absence_reason_id: custom.id})

      %MessageDraft{context: context} = prepare!(ctx)
      assert Enum.sort(context.absence_reasons) == ["Enfermedad", "Otro"]
    end

    test "next meeting comes from the group's recurring event", ctx do
      weekly_event!(ctx)
      %MessageDraft{context: context} = prepare!(ctx)

      assert context.next_meeting == %{
               title: "Reunión de célula",
               weekday: "jueves",
               time: "19:00"
             }
    end

    test "without an event there is no next meeting", ctx do
      assert %MessageDraft{context: %{next_meeting: nil}} = prepare!(ctx)
    end

    test "origin and stage come from the case", ctx do
      %MessageDraft{context: context} = prepare!(ctx)

      assert context.origin == %{track: "Reactivación", source: "Alerta de ausencias"}
      assert %{name: "Primera visita", kind: _} = context.stage
    end

    test "previous contact is counted without its text", ctx do
      failed_call!(ctx)
      %MessageDraft{context: context} = prepare!(ctx)

      assert context.contact == %{
               failed_attempts: 1,
               last_channel: :call,
               last_contact_on: Date.add(LocalDate.today(), -3)
             }
    end
  end

  # --- T4b: menor de edad -----------------------------------------------------

  describe "minor flag (T4b)" do
    test "is true for someone under 18, and the date itself is not in the context", ctx do
      dob = LocalDate.today() |> Date.add(-15 * 365)
      Ash.Seed.update!(ctx.person, %{date_of_birth: dob, household_role: :child})

      draft = prepare!(ctx)

      assert draft.context.person.minor?
      assert draft.context.person.child_in_household?
      refute inspect(draft.context) =~ Date.to_iso8601(dob)
      assert MessageDraft.user_prompt(draft, []) =~ "menor de edad"
    end

    test "unknown birth date counts as not minor", ctx do
      Ash.Seed.update!(ctx.person, %{date_of_birth: nil})
      refute prepare!(ctx).context.person.minor?
    end
  end

  # --- T5: generate/2 ----------------------------------------------------------

  describe "generate/2 (T5)" do
    test "trims whitespace and wrapping quotes", ctx do
      stub_answer("  \"Hola Ana, ¿cómo estás? El jueves te esperamos.\"\n")

      assert {:ok, "Hola Ana, ¿cómo estás? El jueves te esperamos."} =
               ctx |> prepare!() |> MessageDraft.generate(@client_opts)
    end

    test "caps the text at 320 characters without cutting a word", ctx do
      stub_answer(String.duplicate("palabra ", 80))

      assert {:ok, text} = ctx |> prepare!() |> MessageDraft.generate(@client_opts)
      assert String.length(text) <= 320
      assert String.ends_with?(text, "palabra")
    end

    test "an empty answer is an error", ctx do
      stub_answer("   ")
      assert {:error, :empty} = ctx |> prepare!() |> MessageDraft.generate(@client_opts)
    end

    test "client errors are passed through", ctx do
      Req.Test.stub(Anthropic, &Plug.Conn.send_resp(&1, 500, "boom"))

      assert {:error, {:http, 500}} =
               ctx |> prepare!() |> MessageDraft.generate(@client_opts)
    end

    test "«otra versión» asks for a different approach", ctx do
      stub_answer("Hola Ana")
      draft = prepare!(ctx)

      {:ok, _} = MessageDraft.generate(draft, @client_opts)
      assert_received {:sent, first}

      {:ok, _} = MessageDraft.generate(draft, Keyword.put(@client_opts, :variant, 2))
      assert_received {:sent, second}

      refute first =~ "versión distinta"
      assert second =~ "versión distinta"
    end
  end

  # --- T6: prueba canario ------------------------------------------------------

  describe "privacy (T6)" do
    test "nothing outside the whitelist reaches the HTTP body", ctx do
      ctx |> with_history() |> failed_call!()
      weekly_event!(ctx)

      FollowUp.log_activity!(%{kind: :note, body: @canaries.note, profile_id: ctx.person.id},
        actor: ctx.leader
      )

      stub_answer("Hola Ana, te extrañamos.")
      assert {:ok, _} = ctx |> prepare!() |> MessageDraft.generate(@client_opts)
      assert_received {:sent, body}

      for {field, canary} <- @canaries do
        refute body =~ canary, "se filtró #{field}: #{inspect(canary)}"
      end

      refute body =~ "1998-05-17"
      refute body =~ "1998"

      # Lo que sí debe viajar
      assert body =~ "Ana"
      assert body =~ "Los Olivos"
      assert body =~ "jueves"
    end

    test "texts that do travel are scrubbed", ctx do
      weekly_event!(ctx, "Célula — informes al 998 555 0000")
      stub_answer("Hola Ana")

      assert {:ok, _} = ctx |> prepare!() |> MessageDraft.generate(@client_opts)
      assert_received {:sent, body}

      refute body =~ "555 0000"
      assert body =~ "[omitido]"
    end

    test "the system prompt forbids naming the absence reason and inventing facts" do
      prompt = MessageDraft.system_prompt()

      assert prompt =~ "No menciones el motivo"
      assert prompt =~ "No inventes"
      assert prompt =~ "320"
    end
  end

  # --- T6c: revisión de la respuesta -------------------------------------------

  describe "unsafe output (T6c)" do
    test "an answer with the person's last name is discarded", ctx do
      stub_answer("Hola Ana #{@canaries.paternal}, te esperamos.")

      assert {:error, :unsafe_output} =
               ctx |> prepare!() |> MessageDraft.generate(@client_opts)
    end

    test "an answer with a phone number is discarded", ctx do
      stub_answer("Hola Ana, márcame al 998 765 4321.")

      assert {:error, :unsafe_output} =
               ctx |> prepare!() |> MessageDraft.generate(@client_opts)
    end

    test "an answer with an email is discarded", ctx do
      stub_answer("Hola Ana, escríbeme a pablo@example.com.")

      assert {:error, :unsafe_output} =
               ctx |> prepare!() |> MessageDraft.generate(@client_opts)
    end
  end
end
