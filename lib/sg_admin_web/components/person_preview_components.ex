defmodule SgAdminWeb.PersonPreviewComponents do
  @moduledoc """
  Global "person quick view" trigger + panel, used wherever a person's name
  is displayed. Paired with `SgAdminWeb.PersonPreviewHook`, which supplies the
  `@person_preview` assign and handles the `"person_preview:show"` /
  `"person_preview:close"` events from any authenticated LiveView.
  """
  use Phoenix.Component
  use SgAdminWeb, :verified_routes

  import SgAdminWeb.CoreComponents

  alias Phoenix.LiveView.JS

  @doc """
  Renders a person's name as the trigger for the global preview panel.

  ## Examples

      <.person_link profile={membership.profile} />
  """
  attr :profile, :map, required: true
  attr :class, :string, default: "link link-hover"

  def person_link(assigns) do
    ~H"""
    <span
      class={[@class, "cursor-pointer"]}
      phx-click={
        JS.push("person_preview:show", value: %{id: @profile.id, name: @profile.name})
        |> JS.remove_attribute("hidden", to: "#person-preview")
        |> show("#person-preview")
      }
    >
      {@profile.name}
    </span>
    """
  end

  @doc """
  Renders the global person-preview panel. Rendered once, in `Layouts.dashboard/1`.
  Opened/closed entirely client-side via `Phoenix.LiveView.JS` (see `person_link/1`
  and the backdrop below) so it appears instantly instead of waiting on the
  server round-trip that fetches `@person_preview`.
  """
  attr :person_preview, :map, required: true

  def person_preview_panel(assigns) do
    ~H"""
    <div id="person-preview" class="fixed inset-0 z-50" hidden>
      <div
        class="absolute inset-0 bg-black/40"
        phx-click={
          JS.push("person_preview:close")
          |> hide("#person-preview")
          |> JS.set_attribute({"hidden", ""}, to: "#person-preview")
        }
      >
      </div>
      <div class="absolute inset-y-0 right-0 w-80 sm:w-96 bg-base-100 shadow-xl p-6 space-y-4 overflow-y-auto">
        <div :if={@person_preview.status in [:loading, :loaded]} class="space-y-4">
          <div class="flex items-center gap-4">
            <div class="avatar avatar-placeholder">
              <div class="bg-neutral text-neutral-content rounded-full w-14">
                <span :if={@person_preview.status == :loaded} class="text-xl">
                  {initials(@person_preview.profile.name)}
                </span>
              </div>
            </div>
            <div>
              <p class="text-lg font-bold flex items-center gap-2 flex-wrap">
                {@person_preview.name}
                <span
                  :if={@person_preview.status == :loaded && @person_preview.profile.admin}
                  class="badge badge-sm"
                >
                  admin
                </span>
              </p>
              <.field_value loading={@person_preview.status == :loading} class="h-4 w-40 mt-1">
                <p :if={@person_preview.profile.user} class="text-sm opacity-70">
                  {@person_preview.profile.user.email}
                </p>
              </.field_value>
            </div>
          </div>

          <.list>
            <:item :if={@person_preview.preview_settings.show_phone?} title="Teléfono">
              <.field_value loading={@person_preview.status == :loading} class="h-4 w-28">
                <a
                  :if={@person_preview.profile.phone}
                  href={"tel:" <> @person_preview.profile.phone}
                  class="link link-hover"
                >
                  {@person_preview.profile.phone}
                </a>
                <span :if={!@person_preview.profile.phone} class="opacity-50 italic">
                  No especificado
                </span>
              </.field_value>
            </:item>
            <:item :if={@person_preview.preview_settings.show_occupation?} title="Ocupación">
              <.field_value loading={@person_preview.status == :loading} class="h-4 w-36">
                <span :if={@person_preview.profile.occupation}>
                  {@person_preview.profile.occupation}
                </span>
                <span :if={!@person_preview.profile.occupation} class="opacity-50 italic">
                  No especificada
                </span>
              </.field_value>
            </:item>
            <:item :if={@person_preview.preview_settings.show_address?} title="Domicilio">
              <.field_value loading={@person_preview.status == :loading} class="h-4 w-full">
                <span :if={@person_preview.profile.address}>
                  {@person_preview.profile.address}
                </span>
                <span :if={!@person_preview.profile.address} class="opacity-50 italic">
                  No especificado
                </span>
              </.field_value>
            </:item>
          </.list>

          <div
            :if={@person_preview.status == :loading || @person_preview.memberships != []}
            class="space-y-1"
          >
            <p class="text-sm font-semibold opacity-70">Grupos</p>
            <ul :if={@person_preview.status == :loading} class="text-sm space-y-2">
              <li class="skeleton h-4 w-full"></li>
              <li class="skeleton h-4 w-3/4"></li>
            </ul>
            <ul :if={@person_preview.status == :loaded} class="text-sm space-y-1">
              <li
                :for={membership <- @person_preview.memberships}
                class="flex items-center justify-between gap-2"
              >
                <span>{membership.group.name}</span>
                <span class="badge badge-sm badge-ghost">
                  {role_label(membership_role_settings(membership), membership.role)}
                </span>
              </li>
            </ul>
          </div>

          <div :if={@person_preview.preview_settings.show_member_since?}>
            <.field_value loading={@person_preview.status == :loading} class="h-3 w-32">
              <p class="text-xs opacity-50">
                Miembro desde {Calendar.strftime(@person_preview.profile.inserted_at, "%B %Y")}
              </p>
            </.field_value>
          </div>

          <div :if={@person_preview.status == :loading} class="skeleton h-8 w-full"></div>
          <.link
            :if={@person_preview.status == :loaded}
            navigate={~p"/profiles/#{@person_preview.profile.id}"}
            class="btn btn-primary btn-sm w-full"
          >
            Ver perfil completo
          </.link>
        </div>

        <p :if={@person_preview.status == :error} class="opacity-60">
          No se pudo cargar la información de esta persona.
        </p>
      </div>
    </div>
    """
  end

  attr :loading, :boolean, required: true
  attr :class, :string, default: "h-4 w-32"
  slot :inner_block, required: true

  defp field_value(assigns) do
    ~H"""
    <%= if @loading do %>
      <span class={["skeleton inline-block", @class]}></span>
    <% else %>
      {render_slot(@inner_block)}
    <% end %>
    """
  end

  defp initials(name) do
    name
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take(2)
    |> Enum.map(&String.first/1)
    |> Enum.join()
    |> String.upcase()
  end

  @default_role_labels %{
    member: "Miembro",
    sub_leader: "Sublíder",
    leader: "Líder",
    coordinator: "Coordinador"
  }

  @doc """
  Resolves the display label for a `Membership.role`, honoring a
  per-`GroupType` override (`GroupTypeSettings.member_label` etc.) when
  `settings` provides a non-blank one, falling back to the generic Spanish
  label otherwise. `settings` may be `nil`.

  ## Examples

      role_label(group.group_type.settings, membership.role)
  """
  def role_label(settings, role) do
    custom_role_label(settings, role) || Map.get(@default_role_labels, role, to_string(role))
  end

  defp custom_role_label(nil, _role), do: nil
  defp custom_role_label(settings, :member), do: presence(settings.member_label)
  defp custom_role_label(settings, :sub_leader), do: presence(settings.sub_leader_label)
  defp custom_role_label(settings, :leader), do: presence(settings.leader_label)
  defp custom_role_label(settings, :coordinator), do: presence(settings.coordinator_label)
  defp custom_role_label(_settings, _role), do: nil

  defp presence(nil), do: nil
  defp presence(""), do: nil
  defp presence(value), do: value

  @doc """
  Pulls the `GroupTypeSettings` for a `Membership`'s group out of an already
  `group: :group_type`-loaded membership, or `nil` if not loaded/absent.
  """
  def membership_role_settings(%{group: %{group_type: %{settings: settings}}}), do: settings
  def membership_role_settings(_membership), do: nil
end
