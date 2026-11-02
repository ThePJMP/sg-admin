defmodule SgAdmin.FollowUp do
  @moduledoc """
  Seguimiento y consolidación (Etapa 10): rutas de seguimiento, etapas,
  casos, criterios y motivos de cierre, equipo de la ruta, orígenes y las
  actividades (notas y tareas) de cada persona.

  Depende de `SgAdmin.Accounts` (`Profile`, `User`) y de `SgAdmin.Groups`
  (jerarquía y membresías, para saber quién puede ver o trabajar un caso).
  `SgAdmin.Groups` solo lo referencia desde `PublicSignup`,
  `Changes.GenerateNextRecurrence`, `GroupTypeSettings` y `OrganizationSeed`
  (ver ARCHITECTURE.md).
  """
  use Ash.Domain,
    otp_app: :sg_admin,
    extensions: [AshPhoenix, AshPaperTrail.Domain]

  require Ash.Query

  paper_trail do
    include_versions? true
  end

  resources do
    resource SgAdmin.FollowUp.Activity do
      define :get_activity, action: :read, get_by: :id
      define :list_activities, action: :read
      define :list_activities_involving, action: :involving, args: [:profile_id]
      define :log_activity, action: :log
      define :add_activity_task, action: :add_task
      define :add_template_task, action: :add_template_task
      define :log_handoff, action: :log_handoff
      define :log_stage_change, action: :log_stage_change
      define :log_case_event, action: :log_case_event
      define :set_activity_outcome, action: :set_outcome
      define :complete_activity, action: :complete
      define :reopen_activity, action: :reopen
      define :cancel_activity, action: :cancel
      define :postpone_activity, action: :postpone
      define :add_activity_participant, action: :add_participant, args: [:profile_id]
      define :remove_activity_participant, action: :remove_participant, args: [:profile_id]
      define :destroy_activity, action: :destroy
    end

    resource SgAdmin.FollowUp.ActivityParticipant do
      define :list_activity_participants, action: :read
    end

    resource SgAdmin.FollowUp.ConsolidationStage do
      define :get_consolidation_stage, action: :read, get_by: :id
      define :list_consolidation_stages, action: :ordered
      define :list_track_stages, action: :for_track, args: [:track_id]
      define :list_all_consolidation_stages, action: :all_including_archived
      define :create_consolidation_stage, action: :create
      define :update_consolidation_stage, action: :update
      define :set_consolidation_stage_kind, action: :set_kind
      define :demote_initial_stage, action: :demote_initial
      define :destroy_consolidation_stage, action: :destroy
      define :unarchive_consolidation_stage, action: :unarchive
    end

    resource SgAdmin.FollowUp.FollowUpTrack do
      define :get_follow_up_track, action: :read, get_by: :id
      define :list_follow_up_tracks, action: :ordered
      define :list_all_follow_up_tracks, action: :all_including_archived
      define :create_follow_up_track, action: :create
      define :update_follow_up_track, action: :update
      define :destroy_follow_up_track, action: :destroy
      define :unarchive_follow_up_track, action: :unarchive
      define :set_public_signup_default, action: :set_public_signup_default
      define :clear_public_signup_default, action: :clear_public_signup_default
      define :set_absence_followup, action: :set_absence_followup
      define :clear_absence_followup, action: :clear_absence_followup
    end

    resource SgAdmin.FollowUp.ClosureReason do
      define :get_closure_reason, action: :read, get_by: :id
      define :list_closure_reasons, action: :ordered, args: [:track_id]
      define :list_all_closure_reasons, action: :all_including_archived
      define :create_closure_reason, action: :create
      define :update_closure_reason, action: :update
      define :destroy_closure_reason, action: :destroy
      define :unarchive_closure_reason, action: :unarchive
    end

    resource SgAdmin.FollowUp.ClosureCriterion do
      define :get_closure_criterion, action: :read, get_by: :id
      define :list_closure_criteria, action: :ordered, args: [:track_id]
      define :create_closure_criterion, action: :create
      define :update_closure_criterion, action: :update
      define :destroy_closure_criterion, action: :destroy
      define :unarchive_closure_criterion, action: :unarchive
    end

    resource SgAdmin.FollowUp.CaseReport do
      define :list_case_reports, action: :read
      define :submit_case_report, action: :submit
    end

    resource SgAdmin.FollowUp.CaseCheck do
      define :list_case_checks, action: :read
      define :mark_case_check, action: :mark
      define :clear_case_check, action: :clear
    end

    resource SgAdmin.FollowUp.StageTaskTemplate do
      define :get_stage_task_template, action: :read, get_by: :id
      define :list_stage_task_templates, action: :for_stage, args: [:stage_id]
      define :list_all_stage_task_templates, action: :read
      define :create_stage_task_template, action: :create
      define :update_stage_task_template, action: :update
      define :destroy_stage_task_template, action: :destroy
      define :unarchive_stage_task_template, action: :unarchive
    end

    resource SgAdmin.FollowUp.CaseSource do
      define :get_case_source, action: :read, get_by: :id
      define :list_case_sources, action: :ordered, args: [:track_id]
      define :create_case_source, action: :create
      define :update_case_source, action: :update
      define :destroy_case_source, action: :destroy
      define :unarchive_case_source, action: :unarchive
    end

    resource SgAdmin.FollowUp.TrackTeamMember do
      define :list_track_team_members, action: :read
      define :create_track_team_member, action: :create
      define :update_track_team_member, action: :update
      define :destroy_track_team_member, action: :destroy
    end

    resource SgAdmin.FollowUp.FollowUpCase do
      define :get_follow_up_case, action: :read, get_by: :id
      define :list_follow_up_cases, action: :read
      define :list_open_follow_up_cases, action: :open
      define :list_follow_up_cases_for_profile, action: :for_profile, args: [:profile_id]
      define :open_follow_up_case, action: :open_case
      define :assign_case_owner, action: :assign_owner
      define :set_case_stage, action: :set_stage
      define :propose_case_closure, action: :propose_closure
      define :return_case_to_owner, action: :return_to_owner
      define :approve_case_closure, action: :approve_closure
      define :close_case_by_exception, action: :close_by_exception
      define :reopen_case, action: :reopen
      define :undo_case_capture, action: :undo_capture
    end
  end

  @doc """
  Assigns or clears the follow-up owner of a profile, applying the follow-up
  rules around it. See `SgAdmin.FollowUp.OwnerAssignment`.
  """
  defdelegate assign_profile_owner(profile, owner_id, opts \\ []),
    to: SgAdmin.FollowUp.OwnerAssignment,
    as: :assign

  @doc """
  Whether `profile_id` sits on the team of any follow-up track.
  """
  def on_any_track_team?(profile_id, opts \\ []) do
    SgAdmin.FollowUp.TrackTeamMember
    |> Ash.Query.filter(profile_id == ^profile_id)
    |> Ash.exists?(opts)
  end

  @doc """
  Whether `profile_id` is a `:coordinator` of the team of `track_id`.
  """
  def track_coordinator?(track_id, profile_id, opts \\ []) do
    SgAdmin.FollowUp.TrackTeamMember
    |> Ash.Query.filter(
      track_id == ^track_id and profile_id == ^profile_id and role == :coordinator
    )
    |> Ash.exists?(opts)
  end
end
