defmodule SgAdmin.Groups do
  use Ash.Domain,
    otp_app: :sg_admin

  resources do
    resource SgAdmin.Groups.Network
    resource SgAdmin.Groups.Zone

    resource SgAdmin.Groups.Group do
      define :get_group, action: :read, get_by: :id
      define :list_groups_led_by, action: :read
    end

    resource SgAdmin.Groups.Member do
      define :list_group_members, action: :read
    end

    resource SgAdmin.Groups.NetworkLeader
    resource SgAdmin.Groups.ZoneLeader
    resource SgAdmin.Groups.GroupLeader

    resource SgAdmin.Groups.Meeting do
      define :get_or_create_current_meeting, action: :get_or_create_current, args: [:group_id]
      define :update_meeting, action: :update
    end

    resource SgAdmin.Groups.Attendance do
      define :list_meeting_attendances, action: :read
      define :update_attendance, action: :update
    end
  end
end
