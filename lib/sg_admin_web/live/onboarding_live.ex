defmodule SgAdminWeb.OnboardingLive do
  use SgAdminWeb, :live_view

  def mount(_params, _session, socket) do
    user = Ash.load!(socket.assigns.current_user, :profile, authorize?: false)

    if user.profile do
      {:ok, push_navigate(socket, to: ~p"/")}
    else
      form =
        SgAdmin.Accounts.form_to_create_profile(socket.assigns.current_user.id,
          actor: socket.assigns.current_user
        )
        |> to_form()

      {:ok, assign(socket, form: form)}
    end
  end

  def handle_event("validate", %{"form" => params}, socket) do
    {:noreply, assign(socket, form: AshPhoenix.Form.validate(socket.assigns.form, params))}
  end

  def handle_event("submit", %{"form" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: params) do
      {:ok, _profile} ->
        {:noreply, push_navigate(socket, to: ~p"/")}

      {:error, form} ->
        {:noreply, assign(socket, form: form)}
    end
  end

  def render(assigns) do
    ~H"""
    <div class="max-w-md mx-auto mt-16 px-4">
      <h1 class="text-xl font-semibold mb-4">Completa tu perfil</h1>
      <.form
        for={@form}
        id="onboarding-form"
        phx-change="validate"
        phx-submit="submit"
        class="space-y-4"
      >
        <.input field={@form[:first_name]} label="Nombre(s)" required />
        <.input field={@form[:paternal_last_name]} label="Apellido paterno" required />
        <.input field={@form[:maternal_last_name]} label="Apellido materno (opcional)" />
        <.input field={@form[:date_of_birth]} type="date" label="Fecha de nacimiento (opcional)" />
        <.input field={@form[:occupation]} label="Ocupación (opcional)" />
        <.input field={@form[:phone]} label="Teléfono (opcional)" />
        <.input field={@form[:address]} type="textarea" label="Domicilio (opcional)" />
        <.button variant="primary">Continuar</.button>
      </.form>

      <p class="text-sm text-center mt-6 text-base-content/60">
        ¿No eres tú?
        <.link href={~p"/sign-out"} method="delete" class="link link-hover">Cerrar sesión</.link>
      </p>
    </div>
    """
  end
end
