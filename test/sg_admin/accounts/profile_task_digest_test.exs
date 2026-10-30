defmodule SgAdmin.Accounts.ProfileTaskDigestTest do
  @moduledoc """
  Digest diario de tareas vencidas (`design_handoff_asistencia`
  ETAPA_9.md §5f) — `Profile.send_task_digest`, invocado directamente
  (sin pasar por el trigger/cron real, que `config/test.exs` deshabilita).
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  import Swoosh.TestAssertions

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.FollowUp.Activity

  defp profile_with_user!(name, opts \\ []) do
    email = "#{String.downcase(name)}-#{System.unique_integer()}@example.com"
    user = Ash.Seed.seed!(User, %{email: email})

    Ash.Seed.seed!(Profile, Map.merge(%{name: name, user_id: user.id}, Map.new(opts)))
  end

  defp roster_only_profile! do
    Ash.Seed.seed!(Profile, %{name: "Roster Only"})
  end

  defp seed_task!(attrs) do
    Ash.Seed.seed!(
      Activity,
      Map.merge(%{kind: :task, status: :pending}, attrs)
    )
  end

  defp send_digest!(profile) do
    profile
    |> Ash.Changeset.for_update(:send_task_digest, %{}, authorize?: false)
    |> Ash.update!()
  end

  test "wants_task_email? defaults to true" do
    profile = profile_with_user!("Default")
    assert profile.wants_task_email? == true
  end

  test "an overdue pending task assigned to the profile arrives in the digest" do
    profile = profile_with_user!("SubLeader")
    email_address = to_string(Ash.load!(profile, :user, authorize?: false).user.email)

    task =
      seed_task!(%{
        body: "Visitar a Juan",
        due_on: Date.add(SgAdmin.LocalDate.today(), -1),
        assigned_to_id: profile.id
      })

    send_digest!(profile)

    assert_email_sent(fn email ->
      email.to == [{"", email_address}] and email.html_body =~ task.body
    end)
  end

  test "wants_task_email?: false excludes the profile from the trigger's own query" do
    profile = profile_with_user!("OptedOut", wants_task_email?: false)

    seed_task!(%{
      body: "No debería llegar",
      due_on: Date.add(SgAdmin.LocalDate.today(), -1),
      assigned_to_id: profile.id
    })

    refute Profile
           |> Ash.Query.filter(id == ^profile.id and wants_task_email? == true)
           |> Ash.exists?(authorize?: false)
  end

  test "a task without a past due_on does not appear; a mixed case only lists the overdue one" do
    profile = profile_with_user!("Mixed")

    overdue =
      seed_task!(%{
        body: "Vencida",
        due_on: Date.add(SgAdmin.LocalDate.today(), -1),
        assigned_to_id: profile.id
      })

    seed_task!(%{
      body: "Futura",
      due_on: Date.add(SgAdmin.LocalDate.today(), 5),
      assigned_to_id: profile.id
    })

    seed_task!(%{body: "Sin vencer", due_on: nil, assigned_to_id: profile.id})

    send_digest!(profile)

    assert_email_sent(fn email ->
      email.html_body =~ overdue.body and not (email.html_body =~ "Futura") and
        not (email.html_body =~ "Sin vencer")
    end)
  end

  test "a roster-only profile with no linked user does not crash and sends nothing" do
    profile = roster_only_profile!()

    seed_task!(%{
      body: "Sin destinatario de correo",
      due_on: Date.add(SgAdmin.LocalDate.today(), -1),
      assigned_to_id: profile.id
    })

    send_digest!(profile)

    refute_email_sent()
  end

  test "done or cancelled overdue tasks are excluded" do
    profile = profile_with_user!("DoneAndCancelled")

    seed_task!(%{
      body: "Ya hecha",
      status: :done,
      due_on: Date.add(SgAdmin.LocalDate.today(), -1),
      assigned_to_id: profile.id
    })

    seed_task!(%{
      body: "Cancelada",
      status: :cancelled,
      due_on: Date.add(SgAdmin.LocalDate.today(), -1),
      assigned_to_id: profile.id
    })

    send_digest!(profile)

    refute_email_sent()
  end

  test "no pending overdue tasks means no email" do
    profile = profile_with_user!("NoTasks")

    send_digest!(profile)

    refute_email_sent()
  end

  describe "weekly case reports" do
    import SgAdmin.FollowUpFixtures,
      only: [admin_actor: 0, create_group!: 2, leader_of!: 2, track!: 2, open_case!: 4]

    defp owed_report_setup do
      admin = admin_actor()
      group = create_group!(admin, "Los Olivos")
      %{track: track} = track!(admin, group.organization_id)
      # Monday: due from the first day of the week, whatever day the suite runs.
      SgAdmin.FollowUp.update_follow_up_track!(track, %{report_weekday: 1}, actor: admin)

      {_user, owner} = leader_of!(admin, group)
      person = Ash.Seed.seed!(Profile, %{name: "Ana <b>Visita</b>"})
      follow_up = open_case!(admin, track, person, %{owner_id: owner.id})
      %{admin: admin, owner: owner, follow_up: follow_up}
    end

    test "the owner gets a reminder naming the case, with the name escaped" do
      ctx = owed_report_setup()

      send_digest!(ctx.owner)

      assert_email_sent(fn email ->
        email.subject == "Reportes de seguimiento por entregar" and
          email.html_body =~ "Ana &lt;b&gt;Visita&lt;/b&gt;" and
          email.html_body =~ "/consolidation/reports"
      end)
    end

    test "nothing is sent once the report is delivered" do
      ctx = owed_report_setup()

      SgAdmin.FollowUp.submit_case_report!(%{follow_up_case_id: ctx.follow_up.id},
        actor: ctx.admin
      )

      send_digest!(ctx.owner)

      refute_email_sent()
    end

    test "overdue tasks and owed reports share one email" do
      ctx = owed_report_setup()

      seed_task!(%{
        body: "Llamar a Luis",
        due_on: Date.add(SgAdmin.LocalDate.today(), -1),
        assigned_to_id: ctx.owner.id
      })

      send_digest!(ctx.owner)

      assert_email_sent(fn email ->
        email.subject == "Tareas vencidas y reportes por entregar" and
          email.html_body =~ "Llamar a Luis" and email.html_body =~ "Entregar reportes"
      end)
    end
  end
end
