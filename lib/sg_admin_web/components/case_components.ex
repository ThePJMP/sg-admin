defmodule SgAdminWeb.CaseComponents do
  @moduledoc """
  Pieces shared by the screens that show a `FollowUpCase`'s closing criteria
  (`CaseLive`, `ConsolidationReportsLive`). Events (`toggle_check`,
  `set_count`) go to the parent LiveView, which marks the `CaseCheck`.
  """
  use SgAdminWeb, :html

  @doc """
  The criteria checklist: ✓ / progress per criterion, with the toggle for
  manual checks and the number field for manual counts.

  `case_id` is sent along with every event so a screen that lists several
  cases can tell them apart; `scope` namespaces the DOM ids for the same
  reason (leave it `nil` when the page shows a single case).
  """
  attr :criteria, :list, required: true
  attr :case_id, :string, required: true
  attr :scope, :string, default: nil

  def criteria_list(assigns) do
    ~H"""
    <ul class="flex flex-col divide-y divide-base-200">
      <li
        :for={r <- @criteria}
        id={dom_id("criterion", @scope, r.criterion.id)}
        class="flex flex-wrap items-center gap-3 py-2.5 text-[13px]"
      >
        <span
          class={[
            "flex size-5 flex-none items-center justify-center rounded-full text-[11px] font-bold",
            (r.met? && "bg-success/20 text-success") || "bg-base-200 text-base-content/50"
          ]}
          aria-label={(r.met? && "Cumplido") || "Pendiente"}
        >
          {(r.met? && "✓") || "·"}
        </span>
        <span class="min-w-0 flex-1">
          {r.criterion.label}
          <span :if={!r.criterion.required?} class="text-[11px] text-base-content/70">
            · opcional
          </span>
        </span>
        <span :if={progress_label(r)} class="text-xs tabular-nums text-base-content/70">
          {progress_label(r)}
        </span>
        <button
          :if={r.criterion.kind == :manual_check}
          type="button"
          phx-click="toggle_check"
          phx-value-criterion_id={r.criterion.id}
          phx-value-case_id={@case_id}
          class="btn btn-ghost btn-xs"
        >
          {(r.met? && "Desmarcar") || "Marcar"}
        </button>
        <form
          :if={r.criterion.kind == :manual_count}
          id={dom_id("count-form", @scope, r.criterion.id)}
          phx-submit="set_count"
          class="flex items-center gap-1"
        >
          <input type="hidden" name="criterion_id" value={r.criterion.id} />
          <input type="hidden" name="case_id" value={@case_id} />
          <input
            type="number"
            name="value"
            min="0"
            value={r.current}
            aria-label={"Avance de #{r.criterion.label}"}
            class="h-7 w-16 rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-xs"
          />
          <button type="submit" class="btn btn-ghost btn-xs">Guardar</button>
        </form>
      </li>
    </ul>
    """
  end

  defp dom_id(prefix, nil, id), do: "#{prefix}-#{id}"
  defp dom_id(prefix, scope, id), do: "#{prefix}-#{scope}-#{id}"

  defp progress_label(%{criterion: %{kind: kind}, current: current, target: target})
       when kind in [:attendance, :activity_count, :time_elapsed, :manual_count],
       do: "#{current} de #{target}#{if kind == :time_elapsed, do: " días", else: ""}"

  defp progress_label(_result), do: nil
end
