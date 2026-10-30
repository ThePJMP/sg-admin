defmodule SgAdmin.GroupFixtures do
  @moduledoc """
  Builders for tests that need a small church: an organization, a hierarchy
  of groups with types, people with and without a login, leaders, and
  attendance-tracking events (group- or organization-scoped) with their
  generated meetings.
  """
  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Event, Group, GroupType, Membership, Organization}

  def admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  @doc "A user without a `Profile`."
  def userless_profile_actor do
    Ash.Seed.seed!(User, %{email: "plain-#{System.unique_integer()}@example.com"})
  end

  def create_organization!(actor, name \\ "Church") do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: name}, actor: actor)
    |> Ash.create!()
  end

  @doc "Options: `allow_root?` (default `false`)."
  def create_group_type!(actor, organization_id, name, opts \\ []) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      %{
        name: name,
        organization_id: organization_id,
        allow_root?: Keyword.get(opts, :allow_root?, false)
      },
      actor: actor
    )
    |> Ash.create!()
  end

  @doc "Makes a person hold at most one active membership in groups of `type`."
  def make_exclusive!(actor, type) do
    Groups.update_group_type!(type, %{settings: %{exclusive_membership?: true}}, actor: actor)
  end

  @doc "Lets groups of `child_type` hang under groups of `parent_type`."
  def allow_nesting!(actor, parent_type, child_type) do
    Groups.create_group_type_nesting!(
      %{parent_type_id: parent_type.id, child_type_id: child_type.id},
      actor: actor
    )
  end

  @doc "Options: `:parent_id`, `:group_type_id`."
  def create_group!(actor, organization_id, name, opts \\ []) do
    attrs =
      %{name: name, organization_id: organization_id}
      |> Map.merge(Map.new(Keyword.take(opts, [:parent_id, :group_type_id])))

    Group
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  @doc "A profile with no login."
  def create_profile!(name) do
    Ash.Seed.seed!(Profile, %{name: name})
  end

  @doc "A user + profile. Returns `{user, profile}`."
  def user_with_profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "#{System.unique_integer([:positive])}@example.com"})
    {user, Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})}
  end

  def add_member!(actor, group, profile, role \\ :member, opts \\ []) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      Map.merge(%{profile_id: profile.id, group_id: group.id, role: role}, Map.new(opts)),
      actor: actor
    )
    |> Ash.create!()
  end

  @doc "A user + profile leading `group`. Returns `{user, profile}`."
  def leader_of!(admin, group, name \\ "Leader") do
    {user, profile} = user_with_profile!(name)
    add_member!(admin, group, profile, :leader)
    {user, profile}
  end

  @doc """
  A recurring, attendance-tracking event meeting every day of the week the
  test runs on. Scope is the group (`group_id:`) or the organization
  (`organization_id:`); `:reporting_group_type_id` picks which groups report.
  """
  def create_tracked_event!(actor, scope, opts \\ []) do
    scope = Map.new(scope)
    opts = Map.new(opts)

    # An attendance-tracking event must say who is convened; default to a type
    # nobody uses so the event has no reporting groups of its own.
    opts =
      if Map.has_key?(opts, :reporting_group_type_id) or Map.has_key?(opts, :reporting_title_id) do
        opts
      else
        Map.put(opts, :reporting_group_type_id, unused_type!(actor, scope).id)
      end

    attrs =
      %{
        is_recurring?: true,
        tracks_attendance?: true,
        weekday: SgAdmin.LocalDate.today() |> Date.day_of_week()
      }
      |> Map.merge(scope)
      |> Map.merge(opts)

    Event
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  defp unused_type!(actor, scope) do
    organization_id =
      scope[:organization_id] ||
        Groups.get_group!(scope.group_id, authorize?: false).organization_id

    create_group_type!(actor, organization_id, "Unused #{System.unique_integer([:positive])}")
  end

  @doc "Generates (and attaches the reporting groups to) this week's meeting."
  def generate_meeting!(event, actor), do: Groups.generate_event_meeting!(event, actor: actor)

  def current_week, do: Date.beginning_of_week(SgAdmin.LocalDate.today())

  @doc """
  A church with a `Red` network over two `Grupo pequeño` groups (A and B), a
  second network with group C, an organization-scoped event reporting to the
  small-group type, and this week's meeting generated. Each small group has
  two members, and the profiles' names are prefixed with the group's letter.
  """
  def church! do
    admin = admin_actor()
    org = create_organization!(admin)
    network_type = create_group_type!(admin, org.id, "Red", allow_root?: true)
    small_type = create_group_type!(admin, org.id, "Grupo pequeño")
    allow_nesting!(admin, network_type, small_type)

    network = create_group!(admin, org.id, "Red Norte", group_type_id: network_type.id)
    other_network = create_group!(admin, org.id, "Red Sur", group_type_id: network_type.id)

    small =
      for {letter, parent} <- [{"A", network}, {"B", network}, {"C", other_network}], into: %{} do
        group =
          create_group!(admin, org.id, "Grupo #{letter}",
            parent_id: parent.id,
            group_type_id: small_type.id
          )

        for n <- 1..2, do: add_member!(admin, group, create_profile!("#{letter} Member #{n}"))
        {letter, group}
      end

    event =
      create_tracked_event!(admin, [organization_id: org.id],
        reporting_group_type_id: small_type.id
      )

    generate_meeting!(event, admin)

    %{
      admin: admin,
      org: org,
      network_type: network_type,
      small_type: small_type,
      network: network,
      other_network: other_network,
      a: small["A"],
      b: small["B"],
      c: small["C"],
      event: event
    }
  end
end
