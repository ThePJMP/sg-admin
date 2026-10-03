defmodule SgAdmin.FollowUpFixtures do
  @moduledoc """
  Builders shared by the Etapa 9/10 follow-up tests: an admin, a group tree
  node, leaders, a track with stages/reasons and a coordinator or capture
  team, and a case opened on a profile.
  """
  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.FollowUp
  alias SgAdmin.Groups.{Group, Membership, Organization}

  def admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  def create_group!(actor, name, organization_id \\ nil) do
    organization_id = organization_id || create_organization!(actor).id

    Group
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: organization_id},
      actor: actor
    )
    |> Ash.create!()
  end

  def create_organization!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
    |> Ash.create!()
  end

  def add_member!(actor, group, profile, role \\ :member) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile.id, group_id: group.id, role: role},
      actor: actor
    )
    |> Ash.create!()
  end

  @doc "A user + profile leading `group`. Returns `{user, profile}`."
  def leader_of!(admin, group, name \\ "Lider Uno") do
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
    add_member!(admin, group, profile, :leader)
    {user, profile}
  end

  @doc """
  A track in `organization_id` with `stage_names` stages and one reason per
  `{name, outcome}` in `reasons`. Returns `%{track:, stages:, reasons:}`.
  """
  def track!(admin, organization_id, opts \\ []) do
    name = Keyword.get(opts, :name, "Nuevo creyente-#{System.unique_integer([:positive])}")
    stage_names = Keyword.get(opts, :stages, ["Primera visita", "Discipulado"])
    reasons = Keyword.get(opts, :reasons, [{"Integrado", :success}, {"Se mudó", :lost}])

    track =
      FollowUp.create_follow_up_track!(%{name: name, organization_id: organization_id},
        actor: admin
      )

    %{
      track: track,
      stages:
        Enum.map(
          stage_names,
          &FollowUp.create_consolidation_stage!(%{name: &1, track_id: track.id}, actor: admin)
        ),
      reasons:
        Enum.map(
          reasons,
          fn {reason, outcome} ->
            FollowUp.create_closure_reason!(
              %{name: reason, outcome: outcome, track_id: track.id},
              actor: admin
            )
          end
        )
    }
  end

  def team_member!(admin, track, profile, role) do
    FollowUp.create_track_team_member!(
      %{track_id: track.id, profile_id: profile.id, role: role},
      actor: admin
    )
  end

  @doc "A user + profile on the track's team. Returns `{user, profile}`."
  def team_user!(admin, track, role, name \\ "Equipo") do
    user = Ash.Seed.seed!(User, %{email: "team-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
    team_member!(admin, track, profile, role)
    {user, profile}
  end

  def open_case!(actor, track, profile, attrs \\ %{}) do
    FollowUp.open_follow_up_case!(
      Map.merge(%{profile_id: profile.id, track_id: track.id}, attrs),
      actor: actor
    )
  end
end
