defmodule SgAdminWeb.AdminEventLive do
  @moduledoc """
  Alta (`/admin/eventos/nuevo`) y detalle (`/admin/eventos/:id`) de un evento —
  `design_handoff_admin` §5, PLAN.md Etapa 5. Un evento agrupa registros
  comparables entre sí; cambiar quién lo reporta cambia el denominador de todos
  sus porcentajes.

  El alta solo pide nombre y cadencia y redirige al detalle para configurar el
  resto (mismo patrón que "Detalle de tipo"). En el detalle, el aside "Alcance
  resultante" se recalcula en vivo al cambiar el tipo reportador (`phx-change`),
  sin guardar. Estilo DaisyUI como el resto del panel, no las reglas de 2px del
  mockup.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Event, Group, GroupType}

  @weekday_names %{
    1 => "Lunes",
    2 => "Martes",
    3 => "Miércoles",
    4 => "Jueves",
    5 => "Viernes",
    6 => "Sábado",
    7 => "Domingo"
  }

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok, socket |> assign(event_id: id, new?: false, dialog: nil, dialog_typed: "") |> load()}
  end

  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user

    organization_id =
      case Groups.list_organizations!(actor: actor) do
        [%{id: id} | _] -> id
        _ -> nil
      end

    {:ok,
     assign(socket,
       event_id: nil,
       new?: true,
       dialog: nil,
       dialog_typed: "",
       organization_id: organization_id,
       page_title: "Nuevo evento"
     )}
  end

  defp load(socket) do
    actor = socket.assigns.current_user
    id = socket.assigns.event_id

    event =
      Event
      |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.load([:reporting_group_type, :group, :organization])
      |> Ash.read_one!()

    organization_id = event.organization_id || (event.group && event.group.organization_id)

    types =
      GroupType
      |> Ash.Query.filter(organization_id == ^organization_id)
      |> Ash.read!(actor: actor)
      |> Enum.sort_by(& &1.name)

    group_counts = group_counts_by_type(actor)

    socket
    |> assign(
      page_title: event.title || "Evento",
      event: event,
      organization_id: organization_id,
      types: types,
      group_counts: group_counts,
      # live (unsaved) form state
      defines_presence?: event.defines_presence?,
      reporting_group_type_id: event.reporting_group_type_id
    )
  end

  defp group_counts_by_type(actor) do
    Group
    |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
    |> Ash.read!()
    |> Enum.reject(& &1.archived_at)
    |> Enum.group_by(& &1.group_type_id)
    |> Map.new(fn {type_id, groups} -> {type_id, length(groups)} end)
  end

  @impl true
  def handle_event("form_change", params, socket) do
    {:noreply,
     assign(socket,
       defines_presence?: params["defines_presence?"] == "on",
       reporting_group_type_id: blank(params["reporting_group_type_id"])
     )}
  end

  def handle_event("save", params, %{assigns: %{new?: true}} = socket) do
    actor = socket.assigns.current_user

    weekday =
      case Integer.parse(params["weekday"] || "") do
        {n, _} when n in 1..7 -> n
        _ -> 7
      end

    attrs = %{
      title: blank(params["title"]),
      organization_id: socket.assigns.organization_id,
      is_recurring?: true,
      weekday: weekday,
      tracks_attendance?: false,
      defines_presence?: false
    }

    case Groups.create_event(attrs, actor: actor) do
      {:ok, event} ->
        {:noreply,
         socket
         |> put_flash(:info, "Evento creado. Ahora define quién lo reporta.")
         |> push_navigate(to: ~p"/admin/eventos/#{event.id}")}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("save", params, socket) do
    actor = socket.assigns.current_user

    attrs =
      %{
        title: blank(params["title"]),
        defines_presence?: params["defines_presence?"] == "on",
        reporting_group_type_id: blank(params["reporting_group_type_id"])
      }
      |> put_cadence(socket.assigns.event, params)

    case Groups.update_event(socket.assigns.event, attrs, actor: actor) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, "Evento guardado") |> load()}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("dialog_open", %{"which" => which}, socket) do
    {:noreply,
     assign(socket, dialog: event_dialog(which, socket.assigns.event), dialog_typed: "")}
  end

  def handle_event("dialog_close", _params, socket), do: {:noreply, assign(socket, dialog: nil)}

  def handle_event("dialog_type", %{"confirmation" => value}, socket) do
    {:noreply, assign(socket, dialog_typed: value)}
  end

  def handle_event("archive", _params, socket) do
    Groups.destroy_event!(socket.assigns.event, actor: socket.assigns.current_user)
    {:noreply, push_navigate(socket, to: ~p"/admin/eventos")}
  end

  def handle_event("unarchive", _params, socket) do
    case Groups.unarchive_event(socket.assigns.event, actor: socket.assigns.current_user) do
      {:ok, _} -> {:noreply, socket |> put_flash(:info, "Evento restaurado") |> load()}
      {:error, error} -> {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("delete", _params, socket) do
    Groups.delete_event_permanently!(socket.assigns.event, actor: socket.assigns.current_user)
    {:noreply, push_navigate(socket, to: ~p"/admin/eventos")}
  end

  defp event_dialog("archive", event) do
    %{
      title: "Archivar #{event.title || "este evento"}",
      body:
        "Deja de ofrecerse al tomar asistencia y sale del selector del Panel de red. Los registros históricos siguen consultables y puedes restaurarlo.",
      confirm_label: "Archivar",
      event: "archive"
    }
  end

  defp event_dialog("delete", event) do
    %{
      title: "Borrar #{event.title || "este evento"} definitivamente",
      body:
        "Se eliminan el evento y todos sus registros de asistencia. Los porcentajes históricos que lo incluían dejarán de cuadrar. No se puede deshacer.",
      confirm_label: "Borrar definitivamente",
      event: "delete",
      require: event.title || "este evento"
    }
  end

  defp put_cadence(attrs, %{is_recurring?: true}, params) do
    case Integer.parse(params["weekday"] || "") do
      {n, _} when n in 1..7 -> Map.put(attrs, :weekday, n)
      _ -> attrs
    end
  end

  defp put_cadence(attrs, %{is_recurring?: false}, params) do
    case Date.from_iso8601(params["date"] || "") do
      {:ok, date} -> Map.put(attrs, :date, date)
      _ -> attrs
    end
  end

  defp blank(nil), do: nil
  defp blank(""), do: nil
  defp blank(v), do: v

  defp error_message(%Ash.Error.Invalid{errors: errors}) do
    errors
    |> Enum.map(fn
      %{message: m} when is_binary(m) -> m
      other -> inspect(other)
    end)
    |> Enum.uniq()
    |> Enum.join(" · ")
  end

  defp error_message(_), do: "No se pudo guardar. Revisa los campos."

  # groups reached by the (possibly unsaved) reporting type
  defp alcance(nil, _counts), do: 0
  defp alcance(type_id, counts), do: Map.get(counts, type_id, 0)

  defp alcance_nota(true),
    do:
      "Sus registros entran en los promedios del Panel de red y alimentan las rachas de ausencia."

  defp alcance_nota(false),
    do: "No entra en promedios ni dispara alertas: se registra, pero no mide compromiso."

  defp weekday_options, do: Enum.sort_by(@weekday_names, &elem(&1, 0))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      badges={@admin_health.badges}
      active={:events}
      back={~p"/admin/eventos"}
      back_label="Eventos"
      page_title={(@new? && "Nuevo evento") || @event.title || "Evento"}
      subtitle="Un evento agrupa registros comparables entre sí. Cambiar quién lo reporta cambia el denominador de todos sus porcentajes."
    >
      <:primary_action>
        <button type="submit" form="event-form" class="btn btn-primary btn-sm">
          {(@new? && "Crear evento") || "Guardar evento"}
        </button>
      </:primary_action>

      <form
        :if={@new?}
        id="event-form"
        phx-submit="save"
        class="min-w-0 max-w-lg space-y-6"
      >
        <label class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
            Nombre del evento
          </span>
          <input
            name="title"
            class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
          />
        </label>

        <label class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
            Cadencia
          </span>
          <select
            name="weekday"
            class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
          >
            <option :for={{n, label} <- weekday_options()} value={n} selected={n == 7}>
              Semanal · {label}
            </option>
          </select>
        </label>

        <p class="max-w-[58ch] text-xs text-base-content/60">
          Guarda el evento para definir si registra asistencia, qué tipo de grupo lo reporta y si
          define presencia.
        </p>
      </form>

      <div
        :if={!@new? && @event.archived_at}
        class="mb-5 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-error/40 bg-error/10 px-4 py-3 text-sm text-error"
      >
        <span>Este evento está archivado. No se ofrece al tomar asistencia ni sale en el selector del Panel de red.</span>
        <button phx-click="unarchive" class="btn btn-outline btn-xs">Restaurar</button>
      </div>

      <div :if={!@new?} class="grid grid-cols-1 gap-6 lg:grid-cols-[minmax(0,1fr)_300px]">
        <form id="event-form" phx-change="form_change" phx-submit="save" class="min-w-0 space-y-6">
          <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
                Nombre del evento
              </span>
              <input
                name="title"
                value={@event.title}
                class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
              />
            </label>

            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
                Cadencia
              </span>
              <select
                :if={@event.is_recurring?}
                name="weekday"
                class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
              >
                <option
                  :for={{n, label} <- weekday_options()}
                  value={n}
                  selected={n == @event.weekday}
                >
                  Semanal · {label}
                </option>
              </select>
              <input
                :if={!@event.is_recurring?}
                type="date"
                name="date"
                value={@event.date && Date.to_iso8601(@event.date)}
                class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
              />
            </label>
          </div>

          <label class="flex items-start gap-3 rounded-lg border border-base-300 bg-base-100 p-4">
            <input
              type="checkbox"
              name="defines_presence?"
              checked={@defines_presence?}
              class="checkbox checkbox-sm mt-0.5"
            />
            <span>
              <span class="text-sm font-semibold">Este evento define presencia</span>
              <span class="mt-1 block text-[13px] text-base-content/60">
                La asistencia a este evento cuenta para los porcentajes del Panel de red y para las
                rachas de ausencia que disparan alertas. Desactívalo para eventos que se registran
                pero no miden compromiso, como un retiro anual.
              </span>
            </span>
          </label>

          <div>
            <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
              Tipos de grupo que lo reportan
            </h3>
            <p class="mt-1 max-w-[60ch] text-xs text-base-content/60">
              Solo los grupos de estos tipos aparecen en el Panel de red cuando el evento está
              seleccionado.
            </p>
            <div class="mt-2 divide-y divide-base-200 rounded-lg border border-base-300 bg-base-100">
              <label
                :for={type <- @types}
                class="flex cursor-pointer items-center gap-3 px-4 py-2.5"
              >
                <input
                  type="radio"
                  name="reporting_group_type_id"
                  value={type.id}
                  checked={type.id == @reporting_group_type_id}
                  class="radio radio-sm"
                />
                <span class="flex-1 text-sm font-semibold">{type.name}</span>
                <span class="text-xs text-base-content/50">
                  {Map.get(@group_counts, type.id, 0)} grupos
                </span>
              </label>
            </div>
          </div>
        </form>

        <aside class="space-y-5">
          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
              Alcance resultante
            </div>
            <div class="mt-2 text-4xl font-extrabold tracking-tight tabular-nums">
              {alcance(@reporting_group_type_id, @group_counts)}
            </div>
            <div class="mt-0.5 text-xs text-base-content/60">grupos reportarán este evento</div>
            <div class="my-4 h-px bg-base-200"></div>
            <p class="text-[13px] leading-relaxed text-base-content/60">
              {alcance_nota(@defines_presence?)}
            </p>
          </div>

          <div class="rounded-lg border border-error/40 bg-base-100 p-4">
            <div class="mb-2 text-[11px] font-semibold uppercase tracking-wide text-error">
              Zona destructiva
            </div>
            <button
              :if={!@event.archived_at}
              phx-click="dialog_open"
              phx-value-which="archive"
              class="btn btn-outline btn-sm w-full"
            >
              Archivar evento
            </button>
            <button
              :if={permanent_delete_enabled?()}
              phx-click="dialog_open"
              phx-value-which="delete"
              class="btn btn-outline btn-error btn-sm mt-2 w-full"
            >
              Borrar definitivamente
            </button>
          </div>
        </aside>
      </div>

      <.destructive_dialog dialog={@dialog} typed={@dialog_typed} />
    </Layouts.admin>
    """
  end
end
