defmodule SgAdminWeb.ConsolidationAdmin.TasksPanel do
  @moduledoc """
  The «Tareas por paso» tab: what gets done in each step. A task listed under
  a step is created by itself for every case that enters it
  (`SgAdmin.FollowUp.StageTasks`).
  """
  use SgAdminWeb, :html

  attr :stages, :list, required: true, doc: "active steps, in order"
  attr :templates, :list, required: true
  attr :form_key, :integer, required: true

  def panel(assigns) do
    ~H"""
    <section id="stage-tasks" class="flex max-w-3xl flex-col gap-4">
      <p class="text-[13px] text-base-content/70">
        Cada seguimiento que entra a un paso recibe estas tareas ya asignadas. Si no tiene
        responsable, o si va a la coordinación, se crean para cada coordinador de la ruta.
      </p>
      <p :if={@stages == []} class="text-sm text-base-content/70">
        Todavía no hay pasos. Agrégalos en la pestaña «Pasos».
      </p>

      <div
        :for={stage <- @stages}
        id={"task-stage-#{stage.id}"}
        class="rounded-lg border border-base-300 bg-base-100"
      >
        <h2 class="border-b border-base-200 px-4 py-2.5 text-sm font-semibold">{stage.name}</h2>

        <ul class="flex flex-col divide-y divide-base-200">
          <li
            :for={template <- Enum.filter(@templates, &(&1.stage_id == stage.id))}
            id={"task-template-#{template.id}"}
            class="flex flex-wrap items-center gap-x-3 gap-y-1 px-4 py-2.5 text-[13px]"
          >
            <span class="min-w-0 flex-1 font-medium">{template.body}</span>
            <span class="whitespace-nowrap text-xs text-base-content/70">
              {due_label(template.days)} · {assignee_label(template.assignee)}
            </span>
            <button
              type="button"
              phx-click="archive_task_template"
              phx-value-id={template.id}
              data-confirm={"¿Archivar «#{template.body}»? Las tareas ya creadas se conservan."}
              aria-label={"Archivar #{template.body}"}
              class="flex size-6 items-center justify-center rounded-full text-base-content/70 hover:bg-warning hover:text-primary"
            >
              ×
            </button>
          </li>
        </ul>
        <p
          :if={Enum.all?(@templates, &(&1.stage_id != stage.id))}
          class="px-4 py-3 text-[13px] text-base-content/70"
        >
          Sin tareas: entrar a este paso no crea nada.
        </p>

        <form
          id={"new-task-#{stage.id}-#{@form_key}"}
          phx-submit="create_task_template"
          class="flex flex-wrap items-end gap-2 border-t border-base-200 bg-base-200 px-4 py-2.5"
        >
          <input type="hidden" name="stage_id" value={stage.id} />
          <input
            type="text"
            name="body"
            autocomplete="off"
            maxlength="500"
            placeholder="+ Nueva tarea"
            aria-label={"Nueva tarea para #{stage.name}"}
            class="h-9 min-w-48 flex-1 rounded-[7px] border border-dashed border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
          <label class="flex items-center gap-1.5 text-xs text-base-content/70">
            Vence en
            <input
              type="number"
              name="days"
              min="0"
              max="365"
              value="0"
              aria-label="Días para vencer"
              class="h-9 w-16 rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-sm"
            /> días
          </label>
          <select
            name="assignee"
            aria-label="Para quién"
            class="select select-sm h-9 rounded-[7px]"
          >
            <option value="owner">Responsable</option>
            <option value="coordinator">Coordinación</option>
          </select>
          <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
        </form>
      </div>
    </section>
    """
  end

  defp due_label(0), do: "el mismo día"
  defp due_label(1), do: "a 1 día"
  defp due_label(days), do: "a #{days} días"

  defp assignee_label(:owner), do: "Responsable"
  defp assignee_label(:coordinator), do: "Coordinación"
end
