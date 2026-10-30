defmodule SgAdminWeb.ActivityFeedComponents do
  @moduledoc """
  Read-only feed of the `Activity` rows logged against a group or an event
  (`SgAdmin.FollowUp.TargetFeed`), shown on their dashboards.
  """
  use SgAdminWeb, :html

  alias SgAdminWeb.Helpers.ActivityLabels
  alias SgAdminWeb.Helpers.EsDate

  attr :activities, :list, required: true
  attr :title, :string, default: "Actividad reciente"

  def activity_feed(assigns) do
    ~H"""
    <div id="activity-feed" class="card bg-base-100 shadow-sm border border-base-300 mb-6">
      <div class="card-body p-4">
        <h2 class="text-xs uppercase opacity-70">{@title}</h2>
        <p :if={@activities == []} class="text-sm opacity-70">Todavía no hay actividad registrada.</p>
        <ul :if={@activities != []} class="flex flex-col gap-2">
          <li
            :for={activity <- @activities}
            class="rounded-[7px] border border-base-200 bg-base-200 px-3 py-2"
          >
            <p class="text-[13px] leading-relaxed">{activity.body}</p>
            <p class="mt-1 text-[11px] text-base-content/70">
              <span :if={ActivityLabels.tag(activity)} class="font-semibold text-[#7c1405]">
                {ActivityLabels.tag(activity)} ·
              </span>
              {ActivityLabels.author(activity) || "—"} · {EsDate.short(
                DateTime.to_date(activity.inserted_at)
              )}
            </p>
          </li>
        </ul>
      </div>
    </div>
    """
  end
end
