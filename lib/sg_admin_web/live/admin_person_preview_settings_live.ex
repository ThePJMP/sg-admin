defmodule SgAdminWeb.AdminPersonPreviewSettingsLive do
  @moduledoc """
  Admin-only, global config for which optional profile fields the
  person-preview panel (`SgAdminWeb.PersonPreviewComponents`) shows.
  Global rather than per-`Organization` because the panel itself is a single
  UI component shared by every authenticated `LiveView`
  (`SgAdminWeb.PersonPreviewHook`), with no organization context to key off
  of. Which *group types* show up in the panel is a separate, per-`GroupType`
  setting — see "Aparece en la vista rápida de la persona" in
  `AdminGroupTypeLive`.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Accounts

  def mount(_params, _session, socket) do
    {:ok, assign_settings(socket)}
  end

  def handle_event("toggle_setting", %{"setting" => setting}, socket) do
    actor = socket.assigns.current_user
    settings = socket.assigns.settings
    key = String.to_existing_atom(setting)

    Accounts.update_person_preview_settings!(settings, %{key => !Map.get(settings, key)},
      actor: actor
    )

    {:noreply, assign_settings(socket)}
  end

  defp assign_settings(socket) do
    actor = socket.assigns.current_user

    assign(socket,
      settings: Accounts.get_or_create_person_preview_settings(actor: actor),
      page_title: "Vista previa de persona"
    )
  end

  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title={@page_title}
      badges={@admin_health.badges}
      back={~p"/admin"}
      back_label="Salud del sistema"
    >
      <div class="card bg-base-100 shadow-sm border border-base-300">
        <div class="card-body">
          <h2 class="card-title text-lg mb-2">Campos visibles en la vista previa</h2>
          <p class="text-sm opacity-70 mb-4">
            Controla qué campos del perfil aparecen en el panel rápido que se abre al hacer clic en el nombre de una persona.
          </p>

          <ul class="divide-y divide-base-200">
            <li class="py-3 flex items-center justify-between gap-4">
              <span>Teléfono</span>
              <input
                type="checkbox"
                checked={@settings.show_phone?}
                phx-click="toggle_setting"
                phx-value-setting="show_phone?"
                class="checkbox checkbox-sm"
              />
            </li>
            <li class="py-3 flex items-center justify-between gap-4">
              <span>Ocupación</span>
              <input
                type="checkbox"
                checked={@settings.show_occupation?}
                phx-click="toggle_setting"
                phx-value-setting="show_occupation?"
                class="checkbox checkbox-sm"
              />
            </li>
            <li class="py-3 flex items-center justify-between gap-4">
              <span>Domicilio</span>
              <input
                type="checkbox"
                checked={@settings.show_address?}
                phx-click="toggle_setting"
                phx-value-setting="show_address?"
                class="checkbox checkbox-sm"
              />
            </li>
            <li class="py-3 flex items-center justify-between gap-4">
              <span>Miembro desde</span>
              <input
                type="checkbox"
                checked={@settings.show_member_since?}
                phx-click="toggle_setting"
                phx-value-setting="show_member_since?"
                class="checkbox checkbox-sm"
              />
            </li>
          </ul>

          <p class="text-sm opacity-70 mt-4">
            Los grupos que aparecen en la vista previa se controlan por tipo de grupo, en <.link
              navigate={~p"/admin/catalog"}
              class="link link-hover"
            >Catálogo → Tipos de grupo</.link>.
          </p>
        </div>
      </div>
    </Layouts.admin>
    """
  end
end
