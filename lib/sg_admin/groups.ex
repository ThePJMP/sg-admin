defmodule SgAdmin.Groups do
  use Ash.Domain,
    otp_app: :sg_admin,
    extensions: [AshPhoenix, AshPaperTrail.Domain]

  forms do
    form :create_group, args: [:organization_id]
    form :update_group

    form :create_membership, args: [:group_id]
    form :update_membership

    form :create_organization
    form :update_organization

    form :create_group_type, args: [:organization_id]
    form :update_group_type

    form :create_group_type_nesting, args: [:parent_type_id, :child_type_id]
  end

  paper_trail do
    include_versions? true
  end

  resources do
    resource SgAdmin.Groups.Organization do
      define :get_organization, action: :read, get_by: :id
      define :list_organizations, action: :read
      define :create_organization, action: :create
      define :update_organization, action: :update
      define :destroy_organization, action: :destroy
    end

    resource SgAdmin.Groups.Group do
      define :get_group, action: :read, get_by: :id
      define :list_groups, action: :read
      define :list_groups_led_by, action: :read
      define :create_group, action: :create
      define :update_group, action: :update
      define :destroy_group, action: :destroy
      define :unarchive_group, action: :unarchive
      define :delete_group_permanently, action: :delete_permanently
      define :rotate_group_signup_token, action: :rotate_signup_token
      define :clear_group_signup_token, action: :clear_signup_token
    end

    resource SgAdmin.Groups.GroupType do
      define :get_group_type, action: :read, get_by: :id
      define :list_group_types, action: :read
      define :create_group_type, action: :create
      define :update_group_type, action: :update
      define :destroy_group_type, action: :destroy
      define :unarchive_group_type, action: :unarchive
      define :delete_group_type_permanently, action: :delete_permanently
    end

    resource SgAdmin.Groups.GroupTypeNesting do
      define :list_group_type_nestings, action: :read
      define :create_group_type_nesting, action: :create
      define :destroy_group_type_nesting, action: :destroy
    end

    resource SgAdmin.Groups.Membership do
      define :list_group_memberships, action: :read
      define :get_membership, action: :read, get_by: :id
      define :create_membership, action: :create
      define :update_membership, action: :update
      define :approve_membership, action: :approve
      define :reject_membership, action: :reject
      define :convert_guest_to_member, action: :convert_to_member
      define :destroy_membership, action: :destroy
    end

    resource SgAdmin.Groups.Meeting do
      define :get_or_create_current_meeting, action: :get_or_create_current, args: [:group_id]
      define :list_group_meetings, action: :read
      define :update_meeting, action: :update
    end

    resource SgAdmin.Groups.Attendance do
      define :list_meeting_attendances, action: :read
      define :update_attendance, action: :update
      define :set_attendance_status, action: :set_status
    end

    resource SgAdmin.Groups.MeetingAttendanceGroup do
      define :list_meeting_attendance_groups, action: :read
      define :create_meeting_attendance_group, action: :create
      define :destroy_meeting_attendance_group, action: :destroy
    end

    resource SgAdmin.Groups.MeetingAttendanceTitle do
      define :list_meeting_attendance_titles, action: :read
      define :create_meeting_attendance_title, action: :create
      define :destroy_meeting_attendance_title, action: :destroy
    end

    resource SgAdmin.Groups.Event do
      define :get_event, action: :read, get_by: :id
      define :list_events, action: :read
      define :create_event, action: :create
      define :update_event, action: :update
      define :destroy_event, action: :destroy
      define :unarchive_event, action: :unarchive
      define :delete_event_permanently, action: :delete_permanently
      define :generate_event_meeting, action: :generate_meeting, args: []
    end

    resource SgAdmin.Groups.Title do
      define :get_title, action: :read, get_by: :id
      define :list_titles, action: :read
      define :create_title, action: :create
      define :update_title, action: :update
      define :destroy_title, action: :destroy
      define :unarchive_title, action: :unarchive
      define :delete_title_permanently, action: :delete_permanently
    end

    resource SgAdmin.Groups.ProfileTitle do
      define :list_profile_titles, action: :read
      define :create_profile_title, action: :create
      define :destroy_profile_title, action: :destroy
    end

    resource SgAdmin.Groups.Activity do
      define :list_activities, action: :read
      define :list_activities_involving, action: :involving, args: [:profile_id]
      define :log_activity, action: :log
      define :add_activity_task, action: :add_task
      define :log_handoff, action: :log_handoff
      define :log_stage_change, action: :log_stage_change
      define :log_case_event, action: :log_case_event
      define :complete_activity, action: :complete
      define :reopen_activity, action: :reopen
      define :cancel_activity, action: :cancel
      define :postpone_activity, action: :postpone
      define :add_activity_participant, action: :add_participant, args: [:profile_id]
      define :remove_activity_participant, action: :remove_participant, args: [:profile_id]
      define :destroy_activity, action: :destroy
    end

    resource SgAdmin.Groups.ActivityParticipant do
      define :list_activity_participants, action: :read
    end

    resource SgAdmin.Groups.ConsolidationStage do
      define :get_consolidation_stage, action: :read, get_by: :id
      define :list_consolidation_stages, action: :ordered
      define :list_track_stages, action: :for_track, args: [:track_id]
      define :list_all_consolidation_stages, action: :all_including_archived
      define :create_consolidation_stage, action: :create
      define :update_consolidation_stage, action: :update
      define :destroy_consolidation_stage, action: :destroy
      define :unarchive_consolidation_stage, action: :unarchive
    end

    resource SgAdmin.Groups.FollowUpTrack do
      define :get_follow_up_track, action: :read, get_by: :id
      define :list_follow_up_tracks, action: :ordered
      define :list_all_follow_up_tracks, action: :all_including_archived
      define :create_follow_up_track, action: :create
      define :update_follow_up_track, action: :update
      define :destroy_follow_up_track, action: :destroy
      define :unarchive_follow_up_track, action: :unarchive
      define :set_public_signup_default, action: :set_public_signup_default
      define :clear_public_signup_default, action: :clear_public_signup_default
    end

    resource SgAdmin.Groups.ClosureReason do
      define :get_closure_reason, action: :read, get_by: :id
      define :list_closure_reasons, action: :ordered, args: [:track_id]
      define :list_all_closure_reasons, action: :all_including_archived
      define :create_closure_reason, action: :create
      define :update_closure_reason, action: :update
      define :destroy_closure_reason, action: :destroy
      define :unarchive_closure_reason, action: :unarchive
    end

    resource SgAdmin.Groups.ClosureCriterion do
      define :get_closure_criterion, action: :read, get_by: :id
      define :list_closure_criteria, action: :ordered, args: [:track_id]
      define :create_closure_criterion, action: :create
      define :update_closure_criterion, action: :update
      define :destroy_closure_criterion, action: :destroy
      define :unarchive_closure_criterion, action: :unarchive
    end

    resource SgAdmin.Groups.CaseCheck do
      define :list_case_checks, action: :read
      define :mark_case_check, action: :mark
      define :clear_case_check, action: :clear
    end

    resource SgAdmin.Groups.CaseSource do
      define :get_case_source, action: :read, get_by: :id
      define :list_case_sources, action: :ordered, args: [:track_id]
      define :create_case_source, action: :create
      define :update_case_source, action: :update
      define :destroy_case_source, action: :destroy
      define :unarchive_case_source, action: :unarchive
    end

    resource SgAdmin.Groups.TrackTeamMember do
      define :list_track_team_members, action: :read
      define :create_track_team_member, action: :create
      define :update_track_team_member, action: :update
      define :destroy_track_team_member, action: :destroy
    end

    resource SgAdmin.Groups.FollowUpCase do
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

    resource SgAdmin.Groups.AbsenceReason do
      define :get_absence_reason, action: :read, get_by: :id
      define :list_absence_reasons, action: :read
      define :create_absence_reason, action: :create
      define :update_absence_reason, action: :update
      define :destroy_absence_reason, action: :destroy
      define :unarchive_absence_reason, action: :unarchive
      define :delete_absence_reason_permanently, action: :delete_permanently
    end
  end

  @doc """
  The single organization this pilot runs under. Deterministic (oldest first)
  so an unordered read can't accidentally surface a stray/empty org row.
  """
  def current_organization!(opts \\ []) do
    SgAdmin.Groups.Organization
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read!(opts)
    |> List.first()
  end
end
