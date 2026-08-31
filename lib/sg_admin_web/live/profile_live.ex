defmodule SgAdminWeb.ProfileLive do
  @moduledoc """
  Full profile-detail view: contact info plus which `Group`s the person
  belongs to. Reachable by the profile's own linked `User`, by leaders
  managing a group the profile belongs to (recursively), and by admins —
  see `Accounts.get_profile_detail` / `SgAdmin.Groups.Checks.ActorManagesProfileGroups`.
  For anyone else, `get_for_detail` surfaces as "not found" rather than
  "forbidden" — the policy authorizer's standard way of avoiding leaking
  whether a given profile id exists to viewers who can't see it.
  The Membership list is further scoped by `ActorManagesMembershipGroup`, so
  a leader only sees the groups within their own managed subtree even if the
  person belongs to others too.
  """
  use SgAdminWeb, :live_view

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
       profile: profile,
       pulse: NetworkPeople.pulse(profile.id, actor),
       page_title: profile.name
     )
     |> assign_memberships()}
  end

  def handle_event("edit", _params, socket) do
    {:noreply, assign(socket, editing: true)}
  end

  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, editing: false)}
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

  # A per-week attendance bar for the profile pulse: present fills, justified
  # is a tinted partial, absent a short accent stub, no-data a faint sliver.
  defp pulse_bar_class(:present), do: "bg-secondary"
  defp pulse_bar_class(:justified), do: "bg-[#ffe0d9]"
  defp pulse_bar_class(:absent), do: "bg-primary"
  defp pulse_bar_class(_), do: "bg-[#eae7e7]"

  defp pulse_bar_height(:present), do: "100%"
  defp pulse_bar_height(:justified), do: "60%"
  defp pulse_bar_height(:absent), do: "22%"
  defp pulse_bar_height(_), do: "10%"

  defp initials(name) do
    name
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take(2)
    |> Enum.map(&String.first/1)
    |> Enum.join()
    |> String.upcase()
  end

  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title={@profile.name}
      crumb="Personas"
    >
      <div class="mx-auto max-w-3xl space-y-6">
        <.link
          navigate={~p"/personas"}
          class="text-xs font-semibold text-base-content/60 hover:text-primary"
        >
          ← Todas las personas
        </.link>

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

        <div class="card bg-base-100 shadow-sm">
          <div class="card-body">
            <div class="flex items-start justify-between gap-4">
              <div class="flex items-center gap-4">
                <div class="avatar avatar-placeholder">
                  <div class="bg-neutral text-neutral-content rounded-full w-14">
                    <span class="text-xl">{initials(@profile.name)}</span>
                  </div>
                </div>
                <div>
                  <h1 class="text-xl font-bold flex items-center gap-2 flex-wrap">
                    {@profile.name}
                    <span :if={@profile.admin} class="badge badge-sm">admin</span>
                  </h1>
                  <p :if={@profile.user} class="text-sm opacity-70">{@profile.user.email}</p>
                  <p class="text-xs opacity-50">
                    Miembro desde {Calendar.strftime(@profile.inserted_at, "%B %Y")}
                  </p>
                </div>
              </div>
              <button :if={!@editing} phx-click="edit" class="btn btn-soft btn-sm">Editar</button>
            </div>

            <.list :if={!@editing}>
              <:item title="Teléfono">
                <a :if={@profile.phone} href={"tel:" <> @profile.phone} class="link link-hover">
                  {@profile.phone}
                </a>
                <span :if={!@profile.phone} class="opacity-50 italic">No especificado</span>
              </:item>
              <:item title="Fecha de nacimiento">
                <span :if={@profile.date_of_birth}>
                  {Calendar.strftime(@profile.date_of_birth, "%d/%m/%Y")}
                </span>
                <span :if={!@profile.date_of_birth} class="opacity-50 italic">No especificada</span>
              </:item>
              <:item title="Ocupación">
                <span :if={@profile.occupation}>{@profile.occupation}</span>
                <span :if={!@profile.occupation} class="opacity-50 italic">No especificada</span>
              </:item>
              <:item title="Domicilio">
                <span :if={@profile.address}>{@profile.address}</span>
                <span :if={!@profile.address} class="opacity-50 italic">No especificado</span>
              </:item>
            </.list>

            <form :if={@editing} phx-submit="save" class="mt-4">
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
                <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">Cancelar</button>
              </div>
            </form>
          </div>
        </div>

        <div>
          <p class="opacity-70 mb-3 font-medium">Grupos</p>
          <p :if={@memberships == []} class="text-center opacity-60 py-6">Sin grupos todavía</p>
          <ul :if={@memberships != []} class="space-y-2">
            <li :for={membership <- @memberships}>
              <.link
                navigate={~p"/groups/#{membership.group_id}/dashboard"}
                class="card bg-base-100 shadow-sm hover:shadow-md transition-shadow"
              >
                <div class="card-body py-3 px-4 flex-row items-center justify-between">
                  <div>
                    <p class={["font-medium", not membership.active && "opacity-50 line-through"]}>
                      {membership.group.name}
                    </p>
                    <p class="text-xs opacity-60">
                      Miembro desde {Calendar.strftime(membership.inserted_at, "%d/%m/%Y")}
                    </p>
                  </div>
                  <div class="flex gap-1">
                    <span :if={membership.role == :leader} class="badge badge-sm">líder</span>
                    <span :if={not membership.active} class="badge badge-sm badge-ghost">inactivo</span>
                    <span
                      :if={membership.approval_status == :pending}
                      class="badge badge-sm badge-warning"
                    >
                      pendiente
                    </span>
                  </div>
                </div>
              </.link>
            </li>
          </ul>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end
end
