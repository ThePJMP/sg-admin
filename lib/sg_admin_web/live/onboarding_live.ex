defmodule SgAdminWeb.OnboardingLive do
  use SgAdminWeb, :live_view

  def mount(_params, _session, socket) do
    user = Ash.load!(socket.assigns.current_user, :profile, authorize?: false)

    if user.profile do
      {:ok, push_navigate(socket, to: ~p"/")}
    else
      form =
        AshPhoenix.Form.for_create(SgAdmin.Accounts.Profile, :create,
          actor: socket.assigns.current_user,
          params: %{user_id: socket.assigns.current_user.id}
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
    <div class="max-w-md mx-auto mt-16">
      <h1 class="text-xl font-semibold mb-4">Completa tu perfil</h1>
      <.form for={@form} phx-change="validate" phx-submit="submit" class="space-y-4">
        <.input field={@form[:name]} label="Nombre" required />
        <.input field={@form[:phone]} label="Teléfono (opcional)" />
        <.button variant="primary">Continuar</.button>
      </.form>
    </div>
    """
  end
end
