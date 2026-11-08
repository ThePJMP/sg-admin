defmodule SgAdmin.Groups.AttendanceAlertSettings do
  @moduledoc """
  Embedded per-`Organization` configuration for the person-attendance alert
  engine (`SgAdmin.Groups.AttendanceAlerts`), stored as a single JSONB
  column on `organizations`. Add new settings here without a migration.

  The church calibrates these, not the code — a leader watches the alert
  list recompute as they change (PLAN.md Etapa 6).

  - `consecutive_absences_threshold` — how many absences in a row on an
    event before it counts as "fallen" for that person. 2 / 3 / 4.

  - `window_weeks` — how far back the engine looks. Streak and "did they
    ever attend this event" (the base line) are both evaluated inside this
    window.

  - `notify_network_leader_on_silence?` — when true, `AttendanceAlerts`
    surfaces the groups in the leader's subtree that haven't recorded any
    attendance for `window_weeks`+ weeks, so a network leader notices a
    silent group before it drifts. On by default (a stored value still wins).

  - `watch_newcomers?` — when true, someone who joined within the last two
    months and has already missed twice shows up in a separate `:newcomers`
    lane, apart from the streak-based alerts. Off by default (PLAN.md Etapa 7).

  `justified_breaks_streak?` was retired in Etapa 8 — the streak now breaks
  (or not) per `AbsenceReason.breaks_streak?`, per row.
  """
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :consecutive_absences_threshold, :integer do
      default 3
      public? true
      constraints min: 2, max: 4
    end

    attribute :window_weeks, :integer do
      default 6
      public? true
      constraints min: 3, max: 26
    end

    attribute :notify_network_leader_on_silence?, :boolean do
      default true
      public? true
    end

    attribute :watch_newcomers?, :boolean do
      default false
      public? true
    end
  end
end
