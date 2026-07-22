defmodule SgAdmin.Groups do
  use Ash.Domain,
    otp_app: :sg_admin,
    extensions: [AshPhoenix]

  resources do
    resource SgAdmin.Groups.Network do
      define :list_networks, action: :read
    end

    resource SgAdmin.Groups.Zone do
      define :list_zones, action: :read
    end

    resource SgAdmin.Groups.Group do
      define :get_group, action: :read, get_by: :id
      define :list_groups, action: :read
      define :list_groups_led_by, action: :read
    end

    resource SgAdmin.Groups.Member do
      define :list_group_members, action: :read
      define :get_member, action: :read, get_by: :id
      define :create_member, action: :create
      define :update_member, action: :update
    end

    resource SgAdmin.Groups.NetworkLeader do
      define :list_network_leaders, action: :read
      define :create_network_leader, action: :create
      define :destroy_network_leader, action: :destroy
    end

    resource SgAdmin.Groups.ZoneLeader do
      define :list_zone_leaders, action: :read
      define :create_zone_leader, action: :create
      define :destroy_zone_leader, action: :destroy
    end

    resource SgAdmin.Groups.GroupLeader do
      define :list_group_leaders, action: :read
      define :create_group_leader, action: :create
      define :destroy_group_leader, action: :destroy
    end

    resource SgAdmin.Groups.Meeting do
      define :get_or_create_current_meeting, action: :get_or_create_current, args: [:group_id]
      define :update_meeting, action: :update
    end

    resource SgAdmin.Groups.Attendance do
      define :list_meeting_attendances, action: :read
      define :update_attendance, action: :update
    end
  end

  forms do
    form :create_member, args: [:group_id]
    form :update_member
  end
end
