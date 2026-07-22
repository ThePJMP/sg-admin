defmodule SgAdmin.Groups do
  use Ash.Domain,
    otp_app: :sg_admin

  resources do
    resource SgAdmin.Groups.Network
    resource SgAdmin.Groups.Zone
    resource SgAdmin.Groups.Group
    resource SgAdmin.Groups.Member
    resource SgAdmin.Groups.NetworkLeader
    resource SgAdmin.Groups.ZoneLeader
    resource SgAdmin.Groups.GroupLeader
    resource SgAdmin.Groups.Meeting
    resource SgAdmin.Groups.Attendance
  end
end
