defmodule SgAdminWeb.ProfileLive do
  @moduledoc """
  Person profile (`design_handoff_asistencia` §7): a six-week attendance
  pulse, the leader-notes timeline (pastoral notes plus absence-reason notes
  from capture, interleaved), and a facts column. Reachable by the profile's
  own linked `User`, by leaders managing a group the profile belongs to
  (recursively), and by admins — see `Accounts.get_profile_detail` /
  `SgAdmin.Groups.Checks.ActorManagesProfileGroups`.
  """
  use SgAdminWeb, :live_view
  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.Groups
  alias SgAdmin.Groups.NetworkPeople
  alias SgAdminWeb.Helpers.EsDate

  def mount(%{"id" => id}, _session, socket) do
    actor = socket.assigns.current_user

    profile =
      Accounts.get_profile_detail!(id, actor: actor)
      |> Ash.load!(:user, authorize?: false)

    {:ok,
     socket
     |> assign(
       editing: false,
       adding_note?: false,
       profile: profile,
       pulse: NetworkPeople.pulse(profile.id, actor),
       page_title: profile.name
     )
     |> assign_memberships()
     |> assign_notes()}
  end

  def handle_event("edit", _params, socket), do: {:noreply, assign(socket, editing: true)}
  def handle_event("cancel_edit", _params, socket), do: {:noreply, assign(socket, editing: false)}

  def handle_event("toggle_note_form", _params, socket) do
    {:noreply, assign(socket, adding_note?: !socket.assigns.adding_note?)}
  end

  def handle_event("add_note", %{"body" => body}, socket) do
    case String.trim(body) do
      "" ->
        {:noreply, socket}

      trimmed ->
        Accounts.add_profile_note!(socket.assigns.profile.id, %{body: trimmed},
          actor: socket.assigns.current_user
        )

        {:noreply,
         socket
         |> assign(adding_note?: false)
         |> put_flash(:info, "Nota agregada.")
         |> assign_notes()}
    end
  end

  def handle_event("save", params, socket) do
    actor = socket.assigns.current_user

    profile =
      Accounts.update_profile!(
        socket.assigns.profile,
        %{
          first_name: params["first_name"],
          paternal_last_name: params["paternal_last_name"],
          maternal_last_name: params["maternal_last_name"],
          phone: params["phone"],
          date_of_birth: blank_to_nil(params["date_of_birth"]),
          occupation: params["occupation"],
          address: params["address"]
        },
        actor: actor
      )

    {:noreply,
     socket
     |> put_flash(:info, "Perfil actualizado")
     |> assign(editing: false, profile: profile, page_title: profile.name)}
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp assign_memberships(socket) do
    actor = socket.assigns.current_user

    memberships =
      Groups.list_group_memberships!(
        actor: actor,
        query: [filter: [profile_id: socket.assigns.profile.id]],
        load: [:group]
      )
      |> Enum.sort_by(&{!&1.active, &1.group.name})

    assign(socket, memberships: memberships)
  end

  # The leader-notes timeline: dedicated `ProfileNote`s plus every
  # `Attendance.absence_reason_note` written during capture, interleaved and
  # newest first. Absence notes are read-only here — they're edited in
  # capture.
  defp assign_notes(socket) do
    actor = socket.assigns.current_user
    profile_id = socket.assigns.profile.id

    authored =
      Accounts.list_profile_notes!(
        authorize?: false,
        query: [filter: [profile_id: profile_id], load: [:author_profile]]
      )
      |> Enum.map(fn note ->
        %{
          at: DateTime.to_date(note.inserted_at),
          author: note.author_profile && note.author_profile.name,
          body: note.body,
          tag: nil
        }
      end)

    absence =
      Groups.list_meeting_attendances!(
        actor: actor,
        query: [
          filter: [profile_id: profile_id, status: [in: [:absent, :justified]]],
          load: [meeting: [:event], marked_by: []]
        ]
      )
      |> Enum.reject(&blank?(&1.absence_reason_note))
      |> Enum.map(fn att ->
        %{
          at: att.meeting.week_date,
          author: att.marked_by && att.marked_by.name,
          body: att.absence_reason_note,
          tag: "Ausencia · " <> event_title(att.meeting.event)
        }
      end)

    notes = Enum.sort_by(authored ++ absence, & &1.at, {:desc, Date})
    assign(socket, notes: notes)
  end

  defp blank?(nil), do: true
  defp blank?(str), do: String.trim(str) == ""

  defp event_title(%{title: title}) when is_binary(title) and title != "", do: title
  defp event_title(_), do: "reunión"

  defp membership_label(membership) do
    role =
      case membership.role do
        r when r in [:leader, :sub_leader, :coordinator] -> "líder"
        _ -> "miembro"
      end

    "#{membership.group.name} (#{role})"
  end

  defp pulse_bar_class(:present), do: "bg-secondary"
  defp pulse_bar_class(:justified), do: "bg-[#ffe0d9]"
  defp pulse_bar_class(:absent), do: "bg-primary"
  defp pulse_bar_class(_), do: "bg-[#eae7e7]"

  defp pulse_bar_height(:present), do: "100%"
  defp pulse_bar_height(:justified), do: "60%"
  defp pulse_bar_height(:absent), do: "22%"
  defp pulse_bar_height(_), do: "10%"

  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title={@profile.name}
      crumb="Personas"
      active={:people}
    >
      <.link
        navigate={~p"/personas"}
        class="text-xs font-semibold text-base-content/60 hover:text-primary"
      >
        ← Todas las personas
      </.link>

      <div class="mt-3 flex flex-wrap items-start gap-4">
        <div class="flex min-w-0 flex-1 basis-[540px] flex-col gap-4">
          <%!-- attendance pulse --%>
          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <div class="mb-4 flex items-baseline gap-3.5">
              <div class="text-[42px] font-bold leading-none -tracking-[0.02em]">
                {(@pulse.percent && "#{@pulse.percent}%") || "—"}
              </div>
              <div class="text-[13px] leading-tight text-base-content/60">
                asistencia<br />últimas 6 semanas
              </div>
            </div>
            <div class="flex max-w-lg gap-2">
              <div
                :for={{status, date} <- Enum.zip(@pulse.strip, @pulse.week_dates)}
                class="flex flex-1 flex-col gap-1.5"
              >
                <div class="flex h-16 items-end">
                  <div
                    class={["w-full rounded-[3px]", pulse_bar_class(status)]}
                    style={"height:#{pulse_bar_height(status)}"}
                  >
                  </div>
                </div>
                <div class="text-center text-[11px] text-base-content/60">{EsDate.short(date)}</div>
              </div>
            </div>
          </div>

          <%!-- leader notes --%>
          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <div class="mb-3 flex items-center justify-between gap-2">
              <div class="text-sm font-semibold">Notas del líder</div>
            </div>

            <div class="flex flex-col gap-2.5">
              <div
                :for={note <- @notes}
                class="rounded-[7px] border border-base-200 bg-base-200 px-3 py-2.5"
              >
                <p class="text-[13px] leading-relaxed">{note.body}</p>
                <p class="mt-1.5 text-[11px] text-base-content/60">
                  <span :if={note.tag} class="font-semibold text-[#7c1405]">{note.tag} · </span>
                  {note.author || "—"} · {EsDate.short(note.at)}
                </p>
              </div>

              <p :if={@notes == []} class="py-2 text-xs text-base-content/50">
                Todavía no hay notas.
              </p>

              <form :if={@adding_note?} phx-submit="add_note" class="flex flex-col gap-2">
                <textarea
                  name="body"
                  rows="3"
                  required
                  autofocus
                  placeholder="Ej: cambió de turno, seguir la próxima semana…"
                  class="w-full rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-2 text-[13px]"
                ></textarea>
                <div class="flex gap-2">
                  <button type="submit" class="btn btn-sm btn-primary rounded-[7px]">Guardar nota</button>
                  <button
                    type="button"
                    phx-click="toggle_note_form"
                    class="btn btn-sm btn-ghost rounded-[7px]"
                  >
                    Cancelar
                  </button>
                </div>
              </form>

              <button
                :if={!@adding_note?}
                type="button"
                phx-click="toggle_note_form"
                class="self-start rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 py-2 text-[13px] font-semibold hover:bg-base-200"
              >
                Agregar una nota
              </button>
            </div>
          </div>
        </div>

        <%!-- facts --%>
        <div class="min-w-[300px] flex-1 basis-[300px] overflow-hidden rounded-lg border border-base-300 bg-base-100">
          <div class="flex items-center justify-between gap-2 border-b border-base-200 px-4 py-3">
            <div class="text-sm font-semibold">Datos</div>
            <button :if={!@editing} phx-click="edit" class="btn btn-ghost btn-xs">Editar</button>
          </div>

          <div :if={!@editing}>
            <.fact label="Teléfono">
              <a :if={@profile.phone} href={"tel:#{@profile.phone}"} class="link link-hover">
                {@profile.phone}
              </a>
              <span :if={!@profile.phone} class="text-base-content/40">—</span>
            </.fact>
            <.fact label="Cumpleaños">
              {(@profile.date_of_birth && EsDate.day_month(@profile.date_of_birth)) || "—"}
            </.fact>
            <.fact label="Ingresó">{EsDate.month_year(@profile.inserted_at)}</.fact>
            <.fact label="Ocupación">{@profile.occupation || "—"}</.fact>
            <.fact label="Domicilio">{@profile.address || "—"}</.fact>
            <.fact label="Grupos">
              <span :if={@memberships == []} class="text-base-content/40">Sin grupos</span>
              <span :for={{m, i} <- Enum.with_index(@memberships)}>
                <span :if={i > 0} class="text-base-content/40"> · </span>
                <.link navigate={~p"/groups/#{m.group_id}/dashboard"} class="link link-hover">
                  {membership_label(m)}
                </.link>
              </span>
            </.fact>
            <.fact :if={@profile.user} label="Correo">{@profile.user.email}</.fact>
          </div>

          <form :if={@editing} phx-submit="save" class="p-4">
            <.input name="first_name" value={@profile.first_name} label="Nombre(s)" required />
            <.input
              name="paternal_last_name"
              value={@profile.paternal_last_name}
              label="Apellido paterno"
              required
            />
            <.input
              name="maternal_last_name"
              value={@profile.maternal_last_name}
              label="Apellido materno"
            />
            <.input
              type="date"
              name="date_of_birth"
              value={@profile.date_of_birth}
              label="Fecha de nacimiento"
            />
            <.input name="occupation" value={@profile.occupation} label="Ocupación" />
            <.input name="phone" value={@profile.phone} label="Teléfono" />
            <.input type="textarea" name="address" value={@profile.address} label="Domicilio" />
            <div class="flex gap-2 pt-2">
              <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
              <button type="button" phx-click="cancel_edit" class="btn btn-ghost btn-sm">Cancelar</button>
            </div>
          </form>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end

  attr :label, :string, required: true
  slot :inner_block, required: true

  defp fact(assigns) do
    ~H"""
    <div class="border-b border-base-200 px-4 py-3 last:border-b-0">
      <div class="text-[11px] text-base-content/60">{@label}</div>
      <div class="mt-0.5 text-[13px] leading-snug">{render_slot(@inner_block)}</div>
    </div>
    """
  end
end
