defmodule SgAdmin.Groups.AttendanceAlertSettings do
  @moduledoc """
  Embedded per-`Organization` configuration for the person-attendance alert
  engine (`SgAdmin.Groups.AttendanceAlerts`), stored as a single JSONB
  column on `organizations`. Add new settings here without a migration.

  The church calibrates these, not the code — a leader watches the alert
  list recompute as they change (PLAN.md Etapa 6).

  - `consecutive_absences_threshold` — how many absences in a row on an
    event before it counts as "fallen" for that person. 2 / 3 / 4.

  - `justified_breaks_streak?` — when true (default), a justified absence
    resets the streak like a present would; when false, it counts toward
    the streak like a plain absence. `:unmarked` never counts either way —
    a missing record is the leader's problem, never the person's.

  - `window_weeks` — how far back the engine looks. Streak and "did they
    ever attend this event" (the base line) are both evaluated inside this
    window.
  """
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :consecutive_absences_threshold, :integer do
      default 3
      public? true
      constraints min: 2, max: 4
    end

    attribute :justified_breaks_streak?, :boolean do
      default true
      public? true
    end

    attribute :window_weeks, :integer do
      default 6
      public? true
      constraints min: 3, max: 26
    end
  end
end
