defmodule SgAdminWeb.AdminMergeLive do
  @moduledoc """
  Fusión de duplicados (`/admin/people/merge/:a/:b`) —
  `design_handoff_admin` §6, PLAN.md Etapa 11. Se llega desde una fila
  `Duplicado` de Personas o desde el check 3 de Salud del sistema.

  Las dos fichas se comparan lado a lado con los mismos cinco datos en el
  mismo orden para que la diferencia salte por posición. Al confirmar, el
  historial de la ficha no elegida se mueve bajo la elegida
  (`SgAdmin.ProfileMerge.run/3`) y la origen queda archivada.

  **Caso simple solamente**: si cualquiera de las dos tiene un `User`
  vinculado, la fusión se bloquea — resolver qué credencial sobrevive es un
  paso que aún no está diseñado (§4).
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Accounts
  alias SgAdmin.Groups
  alias SgAdminWeb.Helpers.EsDate

  @leader_roles SgAdmin.Groups.Roles.leader_roles()

  @impl true
  def mount(%{"a" => a, "b" => b}, _session, socket) do
    actor = socket.assigns.current_user

    case load_pair(a, b, actor) do
      {:ok, [left, right]} ->
        {:ok,
         socket
         |> assign(
           page_title: "Fusionar personas",
           left: left,
           right: right,
           keep_id: default_keep(left, right).id,
           blocked?: left.has_user? or right.has_user?,
           dialog: nil,
           dialog_typed: ""
         )}

      :error ->
        {:ok,
         socket
         |> put_flash(:error, "Una de las fichas ya no existe.")
         |> push_navigate(to: ~p"/admin/people")}
    end
  end

  # La ficha que se propone conservar es la que trae más historial y, a igualdad,
  # la que ya está en un grupo: así «Fusionar» sin tocar nada no deja de lado la real.
  defp default_keep(left, right) do
    score = fn card -> {card.records, card.group != "Sin grupo"} end
    if score.(right) > score.(left), do: right, else: left
  end

  defp load_pair(a, b, _actor) when a == b, do: :error

  defp load_pair(a, b, actor) do
    with {:ok, left} <- fetch(a, actor),
         {:ok, right} <- fetch(b, actor) do
      {:ok, [card(left), card(right)]}
    else
      _ -> :error
    end
  end

  defp fetch(id, actor) do
    id
    |> Accounts.get_profile_including_archived(
      actor: actor,
      load: [:user],
      not_found_error?: false
    )
    |> case do
      {:ok, nil} -> :error
      {:ok, profile} -> {:ok, profile}
      other -> other
    end
  end

  defp card(profile) do
    attended = attended_meetings(profile.id)

    %{
      id: profile.id,
      name: profile.name,
      archived?: !!profile.archived_at,
      has_user?: not is_nil(profile.user_id),
      group: primary_group_name(profile.id),
      phone: profile.phone || "—",
      since: since_label(profile.inserted_at),
      records: length(attended),
      last_attendance: last_attendance(attended),
      access: access_label(profile)
    }
  end

  defp primary_group_name(profile_id) do
    Groups.list_group_memberships!(
      authorize?: false,
      query: [filter: [profile_id: profile_id, active: true, approval_status: :approved]],
      load: [:group]
    )
    |> Enum.min_by(&{(&1.role in @leader_roles && 1) || 0, &1.group.name}, fn -> nil end)
    |> case do
      nil -> "Sin grupo"
      membership -> membership.group.name
    end
  end

  # Marks that count as having attended, with their meeting loaded.
  defp attended_meetings(profile_id) do
    Groups.list_meeting_attendances!(
      authorize?: false,
      query: [filter: [profile_id: profile_id, status: [in: [:present, :justified]]]],
      load: [:meeting]
    )
  end

  defp since_label(inserted_at) do
    date = SgAdmin.LocalDate.from_utc(inserted_at)
    EsDate.short(date) <> " #{date.year}"
  end

  defp last_attendance(attended) do
    attended
    |> Enum.map(& &1.meeting.week_date)
    |> case do
      [] -> "Nunca"
      dates -> dates |> Enum.max(Date) |> then(&"#{EsDate.short(&1)} #{&1.year}")
    end
  end

  defp access_label(%{user_id: nil}), do: "Sin acceso"
  defp access_label(_), do: "Con acceso"

  @impl true
  def handle_event("keep", %{"id" => id}, socket) do
    {:noreply, assign(socket, keep_id: id)}
  end

  def handle_event("dialog_open", _params, socket) do
    dialog = %{
      title: "Fusionar en #{keep_name(socket.assigns)}",
      body:
        "El historial de las dos fichas queda bajo #{keep_name(socket.assigns)} y la otra se archiva. La operación queda registrada en el paper trail, pero no se deshace sola.",
      confirm_label: "Fusionar",
      event: "merge",
      require: "FUSIONAR"
    }

    {:noreply, assign(socket, dialog: dialog, dialog_typed: "")}
  end

  def handle_event("dialog_close", _params, socket), do: {:noreply, assign(socket, dialog: nil)}

  def handle_event("dialog_type", %{"confirmation" => value}, socket) do
    {:noreply, assign(socket, dialog_typed: value)}
  end

  def handle_event("merge", _params, socket) do
    actor = socket.assigns.current_user
    %{left: left, right: right, keep_id: keep_id} = socket.assigns

    {target, source} = if keep_id == left.id, do: {left, right}, else: {right, left}

    source_profile = Accounts.get_profile_including_archived!(source.id, actor: actor)

    case SgAdmin.ProfileMerge.run(source_profile, target.id, actor: actor) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "Fichas fusionadas en #{target.name}. #{source.name} quedó archivada."
         )
         |> push_navigate(to: ~p"/admin/people")}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  defp error_message(%Ash.Error.Invalid{errors: errors}) do
    errors
    |> Enum.map(fn
      %{message: message} when is_binary(message) -> message
      other -> inspect(other)
    end)
    |> Enum.uniq()
    |> Enum.join(" · ")
  end

  defp error_message(_), do: "No se pudo fusionar. Revisa las fichas."

  defp keep_name(%{left: left, right: right, keep_id: keep_id}) do
    if keep_id == left.id, do: left.name, else: right.name
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:people}
      back={~p"/admin/people"}
      back_label="Personas"
      page_title="Fusionar personas"
      subtitle="Dos fichas que parecen la misma persona. Elige cuál se conserva; el historial de la otra se une bajo ella y queda archivada."
    >
      <div class="flex items-start gap-3 rounded-lg border border-error/40 bg-error/5 px-4 py-3 text-[13px] text-base-content/80">
        <span class="mt-1 size-2 flex-none rounded-sm bg-primary"></span>
        <p class="max-w-[70ch]">
          Al fusionar, el historial de asistencia de ambas fichas se une bajo la que elijas conservar.
          La otra queda archivada y su rastro permanece intacto.
        </p>
      </div>

      <div
        :if={@blocked?}
        class="mt-4 rounded-lg border border-error/40 bg-error/5 px-4 py-3 text-sm text-error"
      >
        Una de las dos fichas tiene un usuario vinculado. Resolver qué credencial sobrevive es un paso
        que todavía no está diseñado, así que esta fusión está bloqueada.
      </div>

      <div class="mt-5 grid grid-cols-1 gap-4 sm:grid-cols-2">
        <.merge_card :for={card <- [@left, @right]} card={card} keep?={@keep_id == card.id} />
      </div>

      <div class="mt-6 flex flex-wrap items-center gap-3">
        <button
          type="button"
          phx-click="dialog_open"
          disabled={@blocked?}
          class="btn btn-primary btn-sm"
        >
          Fusionar en {keep_name(assigns)}
        </button>
        <.link navigate={~p"/admin/people"} class="btn btn-outline btn-sm">
          No son la misma persona
        </.link>
      </div>

      <.destructive_dialog dialog={@dialog} typed={@dialog_typed} />
    </Layouts.admin>
    """
  end

  attr :card, :map, required: true
  attr :keep?, :boolean, required: true

  defp merge_card(assigns) do
    ~H"""
    <div class={[
      "rounded-lg border bg-base-100 p-5",
      (@keep? && "border-primary ring-1 ring-primary") || "border-base-300"
    ]}>
      <div class="flex items-center justify-between gap-3">
        <div class="text-lg font-bold tracking-tight">{@card.name}</div>
        <span
          :if={@keep?}
          class="rounded-full bg-primary px-2 py-0.5 text-[11px] font-bold uppercase tracking-wide text-primary-content"
        >
          Conservar
        </span>
      </div>

      <dl class="mt-4 grid grid-cols-[auto_1fr] gap-x-4 gap-y-2 text-[13px]">
        <dt class="text-base-content/70">Grupo</dt>
        <dd class="font-semibold">{@card.group}</dd>
        <dt class="text-base-content/70">Teléfono</dt>
        <dd class="font-semibold">{@card.phone}</dd>
        <dt class="text-base-content/70">Alta</dt>
        <dd class="font-semibold">{@card.since}</dd>
        <dt class="text-base-content/70">Registros</dt>
        <dd class="font-semibold">{@card.records} asistencias</dd>
        <dt class="text-base-content/70">Última asistencia</dt>
        <dd class="font-semibold">{@card.last_attendance}</dd>
        <dt class="text-base-content/70">Acceso</dt>
        <dd class="font-semibold">{@card.access}</dd>
      </dl>

      <button
        type="button"
        phx-click="keep"
        phx-value-id={@card.id}
        disabled={@keep?}
        class="btn btn-outline btn-sm mt-4 w-full disabled:opacity-60"
      >
        {(@keep? && "Ficha que se conserva") || "Conservar esta ficha"}
      </button>
    </div>
    """
  end
end
