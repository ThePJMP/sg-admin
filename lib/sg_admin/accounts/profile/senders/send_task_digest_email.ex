defmodule SgAdmin.Accounts.Profile.Senders.SendTaskDigestEmail do
  @moduledoc """
  Sends the daily overdue-task digest email (`design_handoff_asistencia`
  ETAPA_9.md §5f) — one email per `Profile`, listing their `:pending`
  tasks with `due_on` already past.
  """

  use SgAdminWeb, :verified_routes

  import Swoosh.Email
  alias SgAdmin.Mailer

  def send(profile, tasks) do
    new()
    # TODO: Replace with your email
    |> from({"noreply", "noreply@example.com"})
    |> to(to_string(profile.user.email))
    |> subject("Tareas pendientes vencidas")
    |> html_body(body(profile, tasks))
    |> Mailer.deliver!()
  end

  defp body(profile, tasks) do
    """
    <p>Hola, #{profile.first_name || profile.name}:</p>
    <p>Tenés #{length(tasks)} tarea(s) pendiente(s) ya vencida(s):</p>
    <ul>
      #{Enum.map_join(tasks, "\n", &task_item/1)}
    </ul>
    <p>
      <a href="#{url(~p"/")}">Ver pendientes</a> ·
      <a href="#{url(~p"/profiles/#{profile.id}")}">Ver mi perfil</a>
    </p>
    """
  end

  defp task_item(task) do
    "<li>#{task.body} — vencía el #{Calendar.strftime(task.due_on, "%d/%m/%Y")}#{task_context(task)}</li>"
  end

  defp task_context(%{profile: %{name: name}}) when not is_nil(name), do: " (sobre: #{name})"
  defp task_context(%{group: %{name: name}}) when not is_nil(name), do: " (sobre: #{name})"
  defp task_context(_task), do: ""
end
