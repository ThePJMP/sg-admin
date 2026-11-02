defmodule SgAdmin.FollowUp.TargetFeed do
  @moduledoc """
  The activities logged against a group or an event, newest first — the feed
  on `GroupDashboardLive` / `EventDashboardLive` (`ETAPA_8.md`, deferred from
  8b).

  `Activity` reads are open to any authenticated actor, but a note about a
  group is pastoral: the feed is only for people who manage the target
  (admin, or a leader of the group or one of its ancestors — the same rule
  `ActorManagesActivityTarget` applies to writes). Everyone else gets `[]`.
  An organization-scoped event has no organizing group, so only admins see
  its feed.
  """
  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.FollowUp
  alias SgAdmin.Groups.Checks.ActorManagesGroupRecursively

  @limit 15

  @doc "Whether `actor` may see the feed of the group (or event's organizing group) `group_id`."
  def visible?(%{admin: true}, _group_id), do: true
  def visible?(_actor, nil), do: false

  def visible?(actor, group_id) do
    ActorManagesGroupRecursively.relation(group_id, ActorProfile.id(actor)) != :none
  end

  def for_group(group, actor), do: fetch(actor, group.id, group_id: group.id)
  def for_event(event, actor), do: fetch(actor, event.group_id, event_id: event.id)

  defp fetch(actor, organizing_group_id, filter) do
    if visible?(actor, organizing_group_id) do
      FollowUp.list_activities!(
        actor: actor,
        query: [
          filter: filter,
          sort: [occurred_on: :desc, inserted_at: :desc],
          limit: @limit,
          load: [:created_by, :assigned_to, :participants]
        ]
      )
    else
      []
    end
  end
end
