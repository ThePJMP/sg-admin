defmodule SgAdmin.Accounts.ContactPrivacyTest do
  @moduledoc "Field policies on `Profile` contact fields and `Group.public_signup_token`."
  use SgAdmin.DataCase, async: true

  import SgAdmin.GroupFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.Groups.Group

  setup do
    admin = admin_actor()
    org = create_organization!(admin)
    mine = create_group!(admin, org.id, "Mío")
    other = create_group!(admin, org.id, "Otro")
    {leader_user, _} = leader_of!(admin, mine)
    {stranger, own} = user_with_profile!("Extraño")
    Ash.Seed.update!(own, %{phone: "+525550000"})
    member = Ash.Seed.seed!(Profile, %{name: "Miembro", phone: "+525551234"})
    outsider = Ash.Seed.seed!(Profile, %{name: "Ajeno", phone: "+525559999"})
    add_member!(admin, mine, member)
    add_member!(admin, other, outsider)

    %{
      admin: admin,
      mine: mine,
      leader: leader_user,
      stranger: stranger,
      own: own,
      member: member,
      outsider: outsider
    }
  end

  defp phone(profile, actor) do
    Ash.get!(Profile, profile.id, actor: actor).phone
  end

  test "an unrelated user gets a forbidden field", ctx do
    assert %Ash.ForbiddenField{} = phone(ctx.member, ctx.stranger)
  end

  test "a leader sees phones in their subtree only", ctx do
    assert phone(ctx.member, ctx.leader) == "+525551234"
    assert %Ash.ForbiddenField{} = phone(ctx.outsider, ctx.leader)
  end

  test "the person and the admin see their own / every phone", ctx do
    assert phone(ctx.own, ctx.stranger) == "+525550000"
    assert phone(ctx.outsider, ctx.admin) == "+525559999"
  end

  test "the cached managed_group_ids on the actor are used", ctx do
    cached = Ash.Resource.put_metadata(ctx.stranger, :managed_group_ids, [ctx.mine.id])
    assert phone(ctx.member, cached) == "+525551234"
  end

  test "public_signup_token is hidden from those who don't manage the group", ctx do
    group = Ash.update!(ctx.mine, %{}, action: :rotate_signup_token, actor: ctx.admin)
    assert is_binary(Ash.get!(Group, group.id, actor: ctx.leader).public_signup_token)

    assert %Ash.ForbiddenField{} =
             Ash.get!(Group, group.id, actor: ctx.stranger).public_signup_token
  end
end
