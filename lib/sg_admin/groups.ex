defmodule SgAdmin.Groups do
  use Ash.Domain,
    otp_app: :sg_admin,
    extensions: [AshPhoenix]

  resources do
    resource SgAdmin.Groups.Organization do
      define :get_organization, action: :read, get_by: :id
      define :list_organizations, action: :read
      define :create_organization, action: :create
      define :update_organization, action: :update
      define :destroy_organization, action: :destroy
    end

    resource SgAdmin.Groups.Network do
      define :get_network, action: :read, get_by: :id
      define :list_networks, action: :read
      define :create_network, action: :create
      define :update_network, action: :update
      define :destroy_network, action: :destroy
    end

    resource SgAdmin.Groups.Zone do
      define :get_zone, action: :read, get_by: :id
      define :list_zones, action: :read
      define :create_zone, action: :create, args: [:network_id]
      define :update_zone, action: :update
      define :destroy_zone, action: :destroy
    end

    resource SgAdmin.Groups.Group do
      define :get_group, action: :read, get_by: :id
      define :list_groups, action: :read
      define :list_groups_led_by, action: :read
      define :create_group, action: :create, args: [:zone_id]
      define :update_group, action: :update
      define :destroy_group, action: :destroy
    end

    resource SgAdmin.Groups.Activity do
      define :get_activity, action: :read, get_by: :id
      define :list_activities, action: :read
      define :list_activities_led_by, action: :read
      define :create_activity, action: :create, args: [:zone_id]
      define :update_activity, action: :update
      define :destroy_activity, action: :destroy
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
      define :list_group_meetings, action: :read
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

    form :create_organization
    form :update_organization

    form :create_network, args: [:organization_id]
    form :update_network

    form :create_zone, args: [:network_id]
    form :update_zone

    form :create_group, args: [:zone_id]
    form :update_group

    form :create_activity, args: [:zone_id]
    form :update_activity
  end
end
