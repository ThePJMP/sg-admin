defmodule SgAdminWeb.PersonPreviewHook do
  @moduledoc """
  Wires up the global person-preview panel (`SgAdminWeb.PersonPreviewComponents`)
  on every authenticated LiveView: assigns `@person_preview` and attaches a
  `handle_event` hook for `"person_preview:show"` / `"person_preview:close"`,
  so individual views need no fetch/open/close boilerplate — they only need to
  render `<.person_link profile={...} />` wherever a person's name appears.
  """
  import Phoenix.Component
  import Phoenix.LiveView, only: [attach_hook: 4]

  alias SgAdmin.Accounts
  alias SgAdmin.Groups

  @closed %{status: :closed, name: nil, profile: nil, memberships: [], preview_settings: nil}

  def on_mount(:default, _params, _session, socket) do
    socket =
      socket
      |> assign_new(:person_preview, fn -> @closed end)
      |> assign_new(:person_preview_settings, fn -> nil end)
      |> attach_hook(:person_preview, :handle_event, &handle_event/3)
      |> attach_hook(:person_preview, :handle_info, &handle_info/2)

    {:cont, socket}
  end

  defp handle_event("person_preview:show", %{"id" => id, "name" => name}, socket) do
    actor = socket.assigns.current_user

    preview_settings =
      socket.assigns.person_preview_settings ||
        Accounts.get_or_create_person_preview_settings(actor: actor)

    send(self(), {:person_preview_fetch, id})

    {:halt,
     socket
     |> assign(:person_preview_settings, preview_settings)
     |> assign(:person_preview, %{
       status: :loading,
       name: name,
       profile: nil,
       memberships: [],
       preview_settings: preview_settings
     })}
  end

  defp handle_event("person_preview:close", _params, socket) do
    {:halt, assign(socket, :person_preview, @closed)}
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}

  defp handle_info({:person_preview_fetch, id}, socket) do
    actor = socket.assigns.current_user
    preview_settings = socket.assigns.person_preview_settings

    person_preview =
      case Accounts.get_profile_detail(id, actor: actor) do
        {:ok, profile} ->
          %{
            status: :loaded,
            name: socket.assigns.person_preview.name,
            profile: Ash.load!(profile, [:user, :admin], authorize?: false),
            memberships: visible_memberships(id, actor),
            preview_settings: preview_settings
          }

        {:error, _reason} ->
          %{
            status: :error,
            name: socket.assigns.person_preview.name,
            profile: nil,
            memberships: [],
            preview_settings: preview_settings
          }
      end

    {:halt, assign(socket, :person_preview, person_preview)}
  end

  defp handle_info(_msg, socket), do: {:cont, socket}

  defp visible_memberships(profile_id, actor) do
    Groups.list_group_memberships!(
      actor: actor,
      query: [filter: [profile_id: profile_id]],
      load: [group: :group_type]
    )
    |> Enum.filter(fn membership ->
      settings =
        membership.group && membership.group.group_type && membership.group.group_type.settings

      membership.active && settings && settings.show_in_person_preview?
    end)
    |> Enum.sort_by(& &1.group.name)
  end
end
