defmodule SgAdminWeb.ProfileLive do
  @moduledoc """
  Person profile (`design_handoff_asistencia` §7): six-week attendance broken
  out per event (never blended — see `SgAdmin.Groups.PersonAttendance`), the
  leader-notes timeline (pastoral notes plus absence-reason notes from
  capture, interleaved), and a facts column. Reachable by the profile's own
  linked `User`, by leaders managing a group the profile belongs to
  (recursively), and by admins — see `Accounts.get_profile_detail` /
  `SgAdmin.Groups.Checks.ActorManagesProfileGroups`.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Accounts
  alias SgAdmin.FollowUp
  alias SgAdmin.Groups
  alias SgAdmin.Groups.PersonAttendance
  alias SgAdminWeb.ProfileComponents
  alias SgAdminWeb.Helpers.ActivityLabels

  def mount(%{"id" => id}, _session, socket) do
    actor = socket.assigns.current_user

    profile =
      Accounts.get_profile_detail!(id, actor: actor)
      |> Ash.load!([:user, :follow_up_owner, household: [:members]],
        authorize?: false
      )

    {:ok,
     socket
     |> assign(
       editing: false,
       adding_note?: false,
       adding_household?: false,
       note_kind: :note,
       profile: profile,
       attendance: PersonAttendance.by_event(profile.id, actor),
       page_title: profile.name
     )
     |> assign_memberships()
     |> assign_assignable_leaders()
     |> assign_follow_up_cases()
     |> assign_notes()}
  end

  def handle_event("edit", _params, socket), do: {:noreply, assign(socket, editing: true)}
  def handle_event("cancel_edit", _params, socket), do: {:noreply, assign(socket, editing: false)}

  # `kind` abre el formulario ya con ese tipo: «Registrar una llamada», «Dejar un
  # recordatorio», etc. Sin `kind` (o con uno desconocido) es una nota.
  @note_kinds ~w(note call visit message task)

  def handle_event("toggle_note_form", params, socket) do
    kind =
      if params["kind"] in @note_kinds, do: String.to_existing_atom(params["kind"]), else: :note

    {:noreply, assign(socket, adding_note?: !socket.assigns.adding_note?, note_kind: kind)}
  end

  def handle_event("complete-task", %{"activity" => activity_id}, socket) do
    actor = socket.assigns.current_user

    with {:ok, activity} <- FollowUp.get_activity(activity_id, actor: actor),
         {:ok, _} <- FollowUp.complete_activity(activity, actor: actor) do
      {:noreply, socket |> put_flash(:info, "Tarea completada.") |> assign_notes()}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo completar la tarea.")}
    end
  end

  def handle_event("postpone-task", %{"activity" => activity_id}, socket) do
    actor = socket.assigns.current_user

    with {:ok, activity} <- FollowUp.get_activity(activity_id, actor: actor),
         {:ok, _} <- FollowUp.postpone_activity(activity, actor: actor) do
      {:noreply, socket |> put_flash(:info, "Tarea pospuesta una semana.") |> assign_notes()}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo posponer la tarea.")}
    end
  end

  def handle_event("convert-guest", %{"id" => membership_id}, socket) do
    actor = socket.assigns.current_user

    with {:ok, membership} <- Groups.get_membership(membership_id, actor: actor),
         {:ok, _} <- Groups.convert_guest_to_member(membership, actor: actor) do
      {:noreply, socket |> put_flash(:info, "Convertido a miembro.") |> assign_memberships()}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo convertir a miembro.")}
    end
  end

  def handle_event("note_kind_changed", %{"kind" => kind}, socket) do
    {:noreply, assign(socket, note_kind: String.to_existing_atom(kind))}
  end

  def handle_event("add_note", %{"kind" => "task", "body" => body} = params, socket) do
    case String.trim(body) do
      "" ->
        {:noreply, socket}

      trimmed ->
        attrs = %{
          body: trimmed,
          profile_id: socket.assigns.profile.id,
          due_on: blank_to_nil(params["due_on"]),
          assigned_to_id: blank_to_nil(params["assigned_to_id"]),
          participant_ids: params["participant_ids"] || []
        }

        case FollowUp.add_activity_task(attrs, actor: socket.assigns.current_user) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(adding_note?: false, note_kind: :note)
             |> put_flash(:info, "Tarea creada.")
             |> assign_notes()}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "No se pudo crear la tarea.")}
        end
    end
  end

  def handle_event("add_note", %{"kind" => kind, "body" => body} = params, socket) do
    case String.trim(body) do
      "" ->
        {:noreply, socket}

      trimmed ->
        attrs =
          %{
            kind: String.to_existing_atom(kind),
            body: trimmed,
            profile_id: socket.assigns.profile.id,
            participant_ids: params["participant_ids"] || []
          }
          |> then(
            &if blank_to_nil(params["occurred_on"]),
              do: Map.put(&1, :occurred_on, params["occurred_on"]),
              else: &1
          )

        FollowUp.log_activity!(attrs, actor: socket.assigns.current_user)

        {:noreply,
         socket
         |> assign(adding_note?: false, note_kind: :note)
         |> put_flash(:info, "Actividad registrada.")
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

  def handle_event("assign_follow_up_owner", %{"owner_id" => owner_id}, socket) do
    actor = socket.assigns.current_user

    case FollowUp.assign_profile_owner(
           socket.assigns.profile,
           blank_to_nil(owner_id),
           actor: actor
         ) do
      {:ok, _profile} ->
        {:noreply,
         socket
         |> put_flash(:info, "Responsable de seguimiento actualizado.")
         |> reload_profile()
         |> assign_notes()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo asignar el responsable.")}
    end
  end

  def handle_event("toggle_photo_consent", _params, socket) do
    profile = socket.assigns.profile
    actor = socket.assigns.current_user

    updated =
      Accounts.set_photo_consent!(profile, %{photo_consent: !profile.photo_consent}, actor: actor)

    {:noreply,
     assign(socket,
       profile: %{
         profile
         | photo_consent: updated.photo_consent,
           photo_consent_at: updated.photo_consent_at
       }
     )}
  end

  def handle_event("toggle_household_form", _params, socket) do
    {:noreply, assign(socket, adding_household?: !socket.assigns.adding_household?)}
  end

  def handle_event("create_household", %{"name" => name}, socket) do
    case String.trim(name) do
      "" ->
        {:noreply, socket}

      trimmed ->
        actor = socket.assigns.current_user
        profile = socket.assigns.profile

        organization = Groups.current_organization!(authorize?: false)

        case Accounts.create_household(
               profile.id,
               %{name: trimmed, organization_id: organization.id},
               actor: actor
             ) do
          {:ok, _household} ->
            {:noreply,
             socket
             |> assign(adding_household?: false)
             |> put_flash(:info, "Hogar creado.")
             |> reload_profile()}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "No se pudo crear el hogar.")}
        end
    end
  end

  def handle_event("leave_household", _params, socket) do
    actor = socket.assigns.current_user

    case Accounts.leave_household(socket.assigns.profile, %{}, actor: actor) do
      {:ok, _profile} ->
        {:noreply,
         socket
         |> put_flash(:info, "Se quitó del hogar.")
         |> reload_profile()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo quitar del hogar.")}
    end
  end

  def handle_event("set_household_role", %{"household_role" => role}, socket) do
    actor = socket.assigns.current_user

    case Accounts.join_household(socket.assigns.profile, %{household_role: blank_to_nil(role)},
           actor: actor
         ) do
      {:ok, _profile} -> {:noreply, reload_profile(socket)}
      {:error, _} -> {:noreply, put_flash(socket, :error, "No se pudo actualizar el rol.")}
    end
  end

  # WhatsApp click-to-chat (ETAPA_9.md §5d): mismo `log-contact` que
  # `AttendanceAlertsLive`, disparado por el hook `.LogWhatsappContact`.
  def handle_event("log-contact", %{"profile" => profile_id} = params, socket) do
    kind = String.to_existing_atom(params["kind"] || "message")
    body = params["body"]

    case FollowUp.log_activity(%{kind: kind, profile_id: profile_id, body: body},
           actor: socket.assigns.current_user
         ) do
      {:ok, _activity} ->
        {:noreply,
         socket
         |> put_flash(:info, "Contacto registrado.")
         |> assign_notes()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo registrar el contacto.")}
    end
  end

  # Casos de seguimiento (ETAPA_10.md §6c): los que el actor puede ver
  # (`ActorCanSeeCase`), el no cerrado primero. El responsable se edita aquí
  # solo si no hay caso abierto — con uno abierto manda el caso.
  defp assign_follow_up_cases(socket) do
    cases =
      FollowUp.list_follow_up_cases_for_profile!(socket.assigns.profile.id,
        actor: socket.assigns.current_user,
        load: [:track, :stage, :owner, :closure_reason]
      )

    assign(socket,
      follow_up_cases: cases,
      open_case: Enum.find(cases, &(&1.status != :closed))
    )
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp reload_profile(socket) do
    profile =
      socket.assigns.profile.id
      |> Accounts.get_profile_detail!(actor: socket.assigns.current_user)
      |> Ash.load!([:user, :follow_up_owner, household: [:members]],
        authorize?: false
      )

    assign(socket, profile: profile)
  end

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

  # Candidate `assigned_to` for a task on this profile: leaders/sub-leaders/
  # coordinators of the profile's own (active) groups — always a subset the
  # actor manages too, since reaching this LiveView already requires
  # managing at least one of them (`ActorManagesProfileGroups`), so every
  # option here passes `Validations.AssignedToInScope`.
  defp assign_assignable_leaders(socket) do
    actor = socket.assigns.current_user
    group_ids = socket.assigns.memberships |> Enum.filter(& &1.active) |> Enum.map(& &1.group_id)

    leaders =
      case group_ids do
        [] ->
          []

        _ ->
          Groups.list_group_memberships!(
            actor: actor,
            query: [
              filter: [
                group_id: [in: group_ids],
                role: [in: SgAdmin.Groups.Roles.leader_roles()],
                active: true
              ],
              load: [:profile]
            ]
          )
          |> Enum.map(& &1.profile)
          |> Enum.uniq_by(& &1.id)
          |> Enum.sort_by(& &1.name)
      end

    assign(socket, assignable_leaders: leaders)
  end

  # The leader-notes timeline: `Activity` rows for this profile (notes,
  # contacts, tasks) plus every `Attendance.absence_reason_note` written
  # during capture, interleaved and newest first. Absence notes are
  # read-only here — they're edited in capture.
  defp assign_notes(socket) do
    actor = socket.assigns.current_user
    profile_id = socket.assigns.profile.id

    authored =
      FollowUp.list_activities!(
        authorize?: false,
        query: [
          filter: [profile_id: profile_id],
          load: [:created_by, :assigned_to, :participants]
        ]
      )
      |> Enum.map(fn activity ->
        %{
          id: activity.id,
          pending_task?: activity.kind == :task and activity.status == :pending,
          at: activity.occurred_on,
          author: ActivityLabels.author(activity),
          body: activity.body,
          tag: ActivityLabels.tag(activity)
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
          tag: "Ausencia · " <> ProfileComponents.event_title(att.meeting.event)
        }
      end)

    notes = Enum.sort_by(authored ++ absence, & &1.at, {:desc, Date})
    assign(socket, notes: notes)
  end

  defp blank?(nil), do: true
  defp blank?(str), do: String.trim(str) == ""

  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title={@profile.name}
      crumb="Gente"
      active={:people}
      back={~p"/people"}
    >
      <.link
        navigate={~p"/people"}
        class="text-xs font-semibold text-base-content/70 hover:text-primary"
      >
        ← Todas las personas
      </.link>

      <div class="mt-3 flex flex-wrap items-start gap-4">
        <div class="flex min-w-0 flex-1 basis-[540px] flex-col gap-4">
          <%!-- attendance: headline event + per-event breakdown --%>
          <ProfileComponents.attendance_card attendance={@attendance} />

          <%!-- leader notes --%>
          <ProfileComponents.notes_card
            adding_note?={@adding_note?}
            assignable_leaders={@assignable_leaders}
            current_profile={@current_profile}
            note_kind={@note_kind}
            notes={@notes}
          />
        </div>

        <%!-- facts --%>
        <ProfileComponents.facts_panel
          adding_household?={@adding_household?}
          assignable_leaders={@assignable_leaders}
          current_profile={@current_profile}
          editing={@editing}
          follow_up_cases={@follow_up_cases}
          memberships={@memberships}
          open_case={@open_case}
          profile={@profile}
        />
      </div>
    </Layouts.dashboard>
    """
  end
end
