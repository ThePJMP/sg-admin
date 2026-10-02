defmodule SgAdminWeb.AdminDialog do
  @moduledoc """
  El diálogo de acciones destructivas del panel (`design_handoff_admin` §9,
  PLAN.md Etapa 10). Un panel de 2px sobre un velo oscuro, máx. 520px.

  Lo controla el LiveView con dos assigns: `@dialog` (nil = cerrado, o un
  mapa `%{title, body, confirm_label, event, require}`) y `@dialog_typed`
  (lo que se ha tecleado). Cuando `require` es una cadena — el nombre exacto
  del registro, o `"FUSIONAR"` — el botón de confirmación se muestra **inerte
  en gris** hasta que coincida; nunca deshabilitado con opacidad.

  El LiveView cablea tres eventos genéricos (`dialog_open` con
  `phx-value-which`, `dialog_close`, `dialog_type`) y reutiliza sus eventos
  destructivos existentes (`archive`, `delete`, `merge`) como `event`.
  """
  use Phoenix.Component

  attr :dialog, :any, required: true, doc: "nil | %{title, body, confirm_label, event, require}"
  attr :typed, :string, default: ""

  def destructive_dialog(assigns) do
    ~H"""
    <div
      :if={@dialog}
      class="fixed inset-0 z-[60] flex items-center justify-center p-4"
      style="background:rgba(32,30,29,.55)"
      phx-window-keydown="dialog_close"
      phx-key="escape"
    >
      <div class="w-full max-w-[520px] border-2 border-base-content bg-base-100 shadow-xl">
        <div class="p-5">
          <h2 class="text-lg font-extrabold tracking-tight">{@dialog.title}</h2>
          <p class="mt-2 text-sm leading-normal text-base-content/80">{@dialog.body}</p>

          <form :if={@dialog[:require]} id="admin-dialog-type" phx-change="dialog_type" class="mt-4">
            <label class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Escribe «{@dialog.require}» para confirmar
            </label>
            <input
              type="text"
              name="confirmation"
              value={@typed}
              autocomplete="off"
              autofocus
              class="mt-1 w-full border-2 border-[#bab6b6] bg-base-100 px-3 py-2 text-sm"
            />
          </form>
        </div>

        <div class="flex items-center justify-end gap-2.5 border-t-2 border-base-200 p-4">
          <button type="button" phx-click="dialog_close" class="btn btn-ghost btn-sm">
            Cancelar
          </button>
          <button
            :if={confirmable?(@dialog, @typed)}
            type="button"
            phx-click={@dialog.event}
            class="btn btn-error btn-sm"
          >
            {@dialog.confirm_label}
          </button>
          <span
            :if={!confirmable?(@dialog, @typed)}
            class="cursor-not-allowed select-none bg-[#d7d3d3] px-3 py-2 text-xs font-semibold text-base-content/70"
          >
            {@dialog.confirm_label}
          </span>
        </div>
      </div>
    </div>
    """
  end

  defp confirmable?(%{require: required}, typed) when is_binary(required),
    do: String.downcase(String.trim(typed)) == String.downcase(required)

  defp confirmable?(_dialog, _typed), do: true
end
