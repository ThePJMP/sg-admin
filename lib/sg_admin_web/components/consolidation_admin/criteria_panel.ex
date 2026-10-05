defmodule SgAdminWeb.ConsolidationAdmin.CriteriaPanel do
  @moduledoc """
  The «Qué falta para cerrar» tab: criteria a case must meet before it can close,
  and the form to add one. Owns the criterion vocabulary (kinds, help texts).
  """
  use SgAdminWeb, :html

  @activity_kinds [
    {"visit", "Visita"},
    {"call", "Llamada"},
    {"message", "Mensaje"},
    {"note", "Nota"}
  ]
  @criterion_kinds [
    {:manual_check, "Casilla manual (sí / no)"},
    {:manual_count, "Contador manual con meta"},
    {:attendance, "Asistencia a eventos"},
    {:activity_count, "Contactos registrados"},
    {:membership, "Pertenece a un tipo de grupo"},
    {:time_elapsed, "Tiempo transcurrido"}
  ]
  @criterion_help %{
    manual_check: "Un líder la marca a mano (sí / no).",
    manual_count: "Un líder suma avances hasta alcanzar una meta.",
    attendance: "Se cumple con asistencias registradas a eventos.",
    activity_count: "Se cumple con visitas, llamadas u otros contactos registrados.",
    membership: "Se cumple al integrarse a un tipo de grupo.",
    time_elapsed: "Se cumple tras cierto número de días desde que se abrió el seguimiento."
  }

  @doc "The activity kinds a `:activity_count` criterion can count, as `{kind, label}`."
  def activity_kinds, do: @activity_kinds

  @doc "The criterion kinds offered by the new-criterion form, as `{kind, label}`."
  def criterion_kinds, do: @criterion_kinds

  attr :criteria, :list, required: true
  attr :criterion_kind, :atom, required: true
  attr :creating_criterion?, :boolean, required: true
  attr :form_key, :integer, required: true
  attr :events, :list, required: true
  attr :group_types, :list, required: true
  attr :criterion_kinds, :list, required: true
  attr :activity_kinds, :list, required: true

  def panel(assigns) do
    {required, optional} = Enum.split_with(assigns.criteria, & &1.required?)

    assigns =
      assigns
      |> assign(
        :groups,
        Enum.reject([{"Obligatorios", required}, {"Opcionales", optional}], fn {_, l} ->
          l == []
        end)
      )
      |> assign(:help, @criterion_help[assigns.criterion_kind])

    ~H"""
    <section id="closure-criteria" class="flex flex-col gap-4">
      <p class="max-w-xl text-[13px] text-base-content/70">
        Para pedir el cierre de un seguimiento se deben cumplir los requisitos obligatorios. La coordinación puede cerrar sin completar.
      </p>

      <div :for={{title, items} <- @groups} class="flex flex-col gap-1.5">
        <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
          {title}
        </h3>
        <div class="rounded-lg border border-base-300 bg-base-100">
          <div
            :for={c <- items}
            id={"criterion-#{c.id}"}
            class="flex flex-wrap items-center gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
          >
            <div class="min-w-48 flex-1">
              <div class="text-sm font-semibold">{c.label}</div>
              <div class="mt-0.5 text-xs text-base-content/70">
                <span class="mr-1.5 rounded-full border border-base-300 px-2 py-px">
                  {kind_label(c.kind)}
                </span>
                {criterion_summary(c, @events, @group_types)}
              </div>
            </div>
            <button
              type="button"
              phx-click="toggle_required"
              phx-value-id={c.id}
              title="Cambiar entre obligatorio y opcional"
              class={[
                "h-7 rounded-full border px-3 text-xs font-semibold",
                (c.required? && "border-neutral bg-neutral text-neutral-content") ||
                  "border-base-300 bg-base-100 text-base-content/70"
              ]}
            >
              {(c.required? && "Obligatorio") || "Opcional"}
            </button>
            <button
              type="button"
              phx-click="archive_criterion"
              phx-value-id={c.id}
              data-confirm={"¿Archivar «#{c.label}»? Los seguimientos abiertos dejan de exigirlo; los cerrados conservan lo que se exigía."}
              class="link link-hover text-sm text-base-content/70"
            >
              Archivar
            </button>
          </div>
        </div>
      </div>

      <p
        :if={@criteria == []}
        class="rounded-lg border border-base-300 bg-base-100 py-6 text-center text-sm text-base-content/70"
      >
        Sin requisitos: cualquier seguimiento puede pedir su cierre.
      </p>

      <button
        :if={!@creating_criterion?}
        type="button"
        phx-click="toggle_new_criterion"
        class="btn btn-primary btn-sm self-start"
      >
        Nuevo requisito
      </button>

      <form
        :if={@creating_criterion?}
        id={"new-criterion-#{@form_key}"}
        phx-change="criterion_kind"
        phx-submit="create_criterion"
        class="flex flex-col gap-3.5 rounded-lg border border-[#bab6b6] bg-base-100 p-4"
      >
        <h3 class="text-sm font-bold">Nuevo requisito</h3>
        <input type="hidden" name="kind" value={@criterion_kind} />

        <div class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            1. ¿Qué se va a medir?
          </span>
          <div class="flex flex-wrap gap-1.5">
            <button
              :for={{key, label} <- @criterion_kinds}
              type="button"
              phx-click="criterion_kind"
              phx-value-kind={key}
              class={[
                "rounded-[7px] border px-3 py-1.5 text-[13px]",
                (@criterion_kind == key &&
                   "border-neutral bg-neutral font-semibold text-neutral-content") ||
                  "border-[#bab6b6] bg-base-100"
              ]}
            >
              {label}
            </button>
          </div>
          <span class="text-xs text-base-content/70">{@help}</span>
        </div>

        <div class="flex flex-wrap items-end gap-3">
          <label class="flex min-w-56 flex-1 flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              2. Cómo lo verá el líder
            </span>
            <input
              type="text"
              name="label"
              autocomplete="off"
              placeholder="p. ej. Asistió a su grupo"
              class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
            />
          </label>

          <%!-- Campos propios de cada tipo: los mismos de antes --%>
          <label
            :if={@criterion_kind in [:attendance, :activity_count]}
            class="flex flex-col gap-1.5"
          >
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Cantidad
            </span>
            <input
              type="number"
              name="count"
              min="1"
              value="1"
              class="h-9 w-24 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
            />
          </label>
          <label :if={@criterion_kind == :attendance} class="flex flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              En las últimas (semanas, opcional)
            </span>
            <input
              type="number"
              name="weeks"
              min="1"
              class="h-9 w-24 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
            />
          </label>
          <label :if={@criterion_kind == :attendance} class="flex flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Eventos (vacío = los que definen presencia)
            </span>
            <select name="event_ids[]" multiple class="select select-sm min-h-20 rounded-[7px]">
              <option :for={e <- @events} value={e.id}>{e.title}</option>
            </select>
          </label>
          <label :if={@criterion_kind == :membership} class="flex flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Tipo de grupo
            </span>
            <select
              name="group_type_id"
              aria-label="Tipo de grupo"
              class="select select-sm rounded-[7px]"
            >
              <option :for={t <- @group_types} value={t.id}>{t.name}</option>
            </select>
          </label>
          <label
            :if={@criterion_kind == :membership}
            class="flex items-center gap-2 pb-2 text-[13px]"
          >
            <input type="hidden" name="include_guests?" value="false" />
            <input
              type="checkbox"
              name="include_guests?"
              value="true"
              class="checkbox checkbox-sm"
            /> Los invitados cuentan
          </label>
          <fieldset
            :if={@criterion_kind == :activity_count}
            class="flex flex-wrap items-center gap-3 pb-2"
          >
            <label
              :for={{key, label} <- @activity_kinds}
              class="flex items-center gap-1.5 text-[13px]"
            >
              <input
                type="checkbox"
                name="kinds[]"
                value={key}
                checked={key == "visit"}
                class="checkbox checkbox-sm"
              />
              {label}
            </label>
          </fieldset>
          <label :if={@criterion_kind == :time_elapsed} class="flex flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Días
            </span>
            <input
              type="number"
              name="days"
              min="1"
              value="30"
              class="h-9 w-24 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
            />
          </label>
          <label :if={@criterion_kind == :manual_count} class="flex flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Meta
            </span>
            <input
              type="number"
              name="target"
              min="1"
              value="1"
              class="h-9 w-24 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
            />
          </label>
        </div>

        <div class="flex flex-wrap items-center justify-between gap-3">
          <label class="flex items-center gap-2 text-[13px]">
            <input type="hidden" name="required?" value="false" />
            <input
              type="checkbox"
              name="required?"
              value="true"
              checked
              class="checkbox checkbox-sm"
            /> Obligatorio para pedir el cierre
          </label>
          <div class="flex gap-2">
            <button type="button" phx-click="toggle_new_criterion" class="btn btn-ghost btn-sm">
              Cancelar
            </button>
            <button type="submit" class="btn btn-primary btn-sm">Agregar requisito</button>
          </div>
        </div>
      </form>
    </section>
    """
  end

  # ── Motivos ──

  defp kind_label(kind), do: @criterion_kinds |> List.keyfind!(kind, 0) |> elem(1)

  # One line saying what the criterion demands, from its params.
  defp criterion_summary(%{kind: :manual_check}, _events, _types), do: "Un líder la marca a mano"

  defp criterion_summary(%{kind: :manual_count, params: p}, _events, _types),
    do: "Contador manual, meta #{p["target"]}"

  defp criterion_summary(%{kind: :time_elapsed, params: p}, _events, _types),
    do: "Al menos #{p["days"]} días desde que se abrió el seguimiento"

  defp criterion_summary(%{kind: :activity_count, params: p}, _events, _types) do
    kinds = Enum.map_join(p["kinds"], ", ", &(@activity_kinds |> List.keyfind(&1, 0) |> elem(1)))
    "Al menos #{p["count"]} (#{String.downcase(kinds)})"
  end

  defp criterion_summary(%{kind: :membership, params: p}, _events, types) do
    type = Enum.find(types, &(&1.id == p["group_type_id"]))
    guests = if p["include_guests?"], do: " (invitados cuentan)", else: ""
    "Pertenece a un grupo de tipo #{(type && type.name) || "—"}#{guests}"
  end

  defp criterion_summary(%{kind: :attendance, params: p}, events, _types) do
    names =
      case p["event_ids"] do
        nil -> "eventos que definen presencia"
        ids -> events |> Enum.filter(&(&1.id in ids)) |> Enum.map_join(", ", & &1.title)
      end

    window = if p["weeks"], do: " en las últimas #{p["weeks"]} semanas", else: ""
    "Al menos #{p["count"]} asistencias a #{names}#{window}"
  end
end
