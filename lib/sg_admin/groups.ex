defmodule SgAdmin.Groups do
  use Ash.Domain,
    otp_app: :sg_admin,
    extensions: [AshPhoenix, AshPaperTrail.Domain]

  require Ash.Query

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
      define :update_organization_alert_settings, action: :update_attendance_alert_settings
      define :update_organization, action: :update
      define :destroy_organization, action: :destroy
    end

    resource SgAdmin.Groups.Group do
      define :get_group, action: :read, get_by: :id
      define :get_group_including_archived, action: :all_including_archived, get_by: :id
      define :list_groups_including_archived, action: :all_including_archived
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
      define :get_group_type_including_archived, action: :all_including_archived, get_by: :id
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
      define :update_meeting_attendance_group, action: :update
      define :skip_meeting_attendance_group, action: :skip
      define :restore_meeting_attendance_group, action: :restore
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
      define :get_event_including_archived, action: :all_including_archived, get_by: :id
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
      define :get_title_including_archived, action: :all_including_archived, get_by: :id
      define :list_titles, action: :read
      define :create_title, action: :create
      define :update_title, action: :update
      define :destroy_title, action: :destroy
      define :unarchive_title, action: :unarchive
      define :delete_title_permanently, action: :delete_permanently
    end

    resource SgAdmin.Groups.ProfileTitle do
      define :get_profile_title, action: :read, get_by: :id
      define :list_profile_titles, action: :read
      define :create_profile_title, action: :create
      define :destroy_profile_title, action: :destroy
    end

    resource SgAdmin.Groups.AbsenceReason do
      define :get_absence_reason, action: :read, get_by: :id
      define :get_absence_reason_including_archived, action: :all_including_archived, get_by: :id
      define :list_absence_reasons, action: :read
      define :create_absence_reason, action: :create
      define :update_absence_reason, action: :update
      define :destroy_absence_reason, action: :destroy
      define :unarchive_absence_reason, action: :unarchive
      define :delete_absence_reason_permanently, action: :delete_permanently
    end
  end

  @doc """
  How many groups (archived ones excluded, like any default read) have
  `group_type_id`. Takes the usual Ash options (`:actor`, `:authorize?`).
  """
  def count_groups_of_type!(group_type_id, opts \\ []) do
    SgAdmin.Groups.Group
    |> Ash.Query.filter(group_type_id == ^group_type_id)
    |> Ash.count!(opts)
  end

  @doc """
  Whether `profile_id` is an active, approved leader or coordinator of at
  least one group — i.e. someone for whom "take attendance" makes sense.
  """
  def leader_of_any_group?(profile_id, opts \\ []) do
    SgAdmin.Groups.Membership
    |> Ash.Query.filter(
      profile_id == ^profile_id and active == true and approval_status == :approved and
        role in ^SgAdmin.Groups.Roles.leader_roles()
    )
    |> Ash.exists?(opts)
  end

  @doc """
  The dialling prefix (`"+52"`) phone numbers are normalized with: the one of
  the organization `group_id` belongs to, or of the pilot's organization when
  no group is given. `"+52"` when there is no organization yet.
  """
  def default_country_code(group_id \\ nil) do
    organization =
      case group_id do
        nil -> current_organization!(authorize?: false)
        id -> id |> get_group(authorize?: false, load: [:organization]) |> group_organization()
      end

    case organization do
      %{default_country_code: code} when is_binary(code) -> code
      _ -> "+52"
    end
  end

  defp group_organization({:ok, group}), do: group.organization
  defp group_organization(_), do: nil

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
