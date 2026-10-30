defmodule SgAdmin.FollowUp.TaskDigestEmail do
  @moduledoc """
  Sends the daily digest email (`design_handoff_asistencia` ETAPA_9.md §5f)
  — one email per `Profile`, listing their `:pending` tasks with `due_on`
  already past and, when they owe any, the weekly case reports not yet
  delivered (ETAPA_10.md §12).
  """

  use SgAdminWeb, :verified_routes

  import Swoosh.Email, only: [to: 2, subject: 2, html_body: 2]
  alias SgAdmin.Mailer

  def send(profile, tasks, reports \\ []) do
    Mailer.new_email()
    |> to(to_string(profile.user.email))
    |> subject(subject_line(tasks, reports))
    |> html_body(body(profile, tasks, reports))
    |> Mailer.deliver!()
  end

  defp subject_line(_tasks, []), do: "Tareas pendientes vencidas"
  defp subject_line([], _reports), do: "Reportes de seguimiento por entregar"
  defp subject_line(_tasks, _reports), do: "Tareas vencidas y reportes por entregar"

  defp body(profile, tasks, reports) do
    """
    <p>Hola, #{profile.first_name || profile.name}:</p>
    #{tasks_section(tasks)}
    #{reports_section(reports)}
    <p>
      <a href="#{url(~p"/")}">Ver pendientes</a> ·
      <a href="#{url(~p"/profiles/#{profile.id}")}">Ver mi perfil</a>
    </p>
    """
  end

  defp tasks_section([]), do: ""

  defp tasks_section(tasks) do
    """
    <p>Tenés #{length(tasks)} tarea(s) pendiente(s) ya vencida(s):</p>
    <ul>
      #{Enum.map_join(tasks, "\n", &task_item/1)}
    </ul>
    """
  end

  defp reports_section([]), do: ""

  defp reports_section(reports) do
    """
    <p>Te falta entregar el reporte semanal de #{length(reports)} seguimiento(s):</p>
    <ul>
      #{Enum.map_join(reports, "\n", &"<li>#{escape(&1.profile.name)}</li>")}
    </ul>
    <p><a href="#{url(~p"/consolidation/reports")}">Entregar reportes</a></p>
    """
  end

  defp task_item(task) do
    "<li>#{task.body} — vencía el #{Calendar.strftime(task.due_on, "%d/%m/%Y")}#{task_context(task)}</li>"
  end

  defp task_context(%{profile: %{name: name}}) when not is_nil(name), do: " (sobre: #{name})"
  defp task_context(%{group: %{name: name}}) when not is_nil(name), do: " (sobre: #{name})"
  defp task_context(_task), do: ""

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
