defmodule SgAdmin.FollowUp.MessageDraft do
  @moduledoc """
  Mensaje de WhatsApp sugerido con IA para un caso de seguimiento
  (`docs/PLAN_MENSAJE_SUGERIDO_IA.md`).

  Dos pasos, para que la parte con base de datos corra en el proceso del
  LiveView y solo la llamada HTTP vaya a `start_async`:

    1. `prepare/2` — verifica que el actor puede ver el caso y arma el
       contexto **por lista blanca**. Nada fuera de `t:context/0` se envía:
       ni teléfono, apellidos, dirección, fecha de nacimiento, correo,
       ocupación, familia ni notas libres.
    2. `generate/2` — llama a la IA, limpia la respuesta y la descarta si
       trae datos de contacto o los apellidos de la persona.

  La IA sugiere; el líder revisa, edita y decide si lo envía.
  """

  require Ash.Query

  alias SgAdmin.AI.{Anthropic, Scrub}
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.Activity
  alias SgAdmin.Groups.{Attendance, Event, Membership}
  alias SgAdmin.Groups.Changes.SeedAbsenceReasons
  alias SgAdmin.LocalDate

  @max_length 320
  @history_weeks 12
  @contact_kinds [:call, :visit, :message]
  @leading_roles [:leader, :coordinator]
  @weekdays ~w(lunes martes miércoles jueves viernes sábado domingo)
  @months ~w(enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre)

  @type context :: %{
          person: %{first_name: String.t(), minor?: boolean(), child_in_household?: boolean()},
          sender: %{first_name: String.t() | nil, own_leader?: boolean()},
          group: %{name: String.t()} | nil,
          history: map(),
          next_meeting: map() | nil,
          origin: %{track: String.t(), source: String.t() | nil},
          stage: %{name: String.t(), kind: atom()} | nil,
          contact: map(),
          absence_reasons: [String.t()]
        }

  @enforce_keys [:context, :forbidden]
  defstruct [:context, :forbidden]

  @type t :: %__MODULE__{context: context(), forbidden: [String.t()]}

  # ---------------------------------------------------------------------------
  # 1. Contexto (lista blanca)
  # ---------------------------------------------------------------------------

  @doc """
  Arma el contexto del caso. Falla si `actor` no puede ver el caso; el resto
  de lecturas son internas y acotadas a esta persona y su grupo.
  """
  @spec prepare(struct(), struct()) :: {:ok, t()} | {:error, term()}
  def prepare(follow_up, actor) do
    with {:ok, follow_up} <- FollowUp.get_follow_up_case(follow_up.id, actor: actor),
         {:ok, follow_up} <-
           Ash.load(follow_up, [:track, :stage, :source, :owner, :profile], authorize?: false) do
      person = follow_up.profile
      membership = primary_membership(person, follow_up.owner)
      attendances = attendances(person, membership)

      context = %{
        person: %{
          first_name: first_name(person),
          minor?: minor?(person.date_of_birth),
          child_in_household?: person.household_role == :child
        },
        sender: %{
          first_name: follow_up.owner && first_name(follow_up.owner),
          own_leader?: leads_group?(follow_up.owner, membership)
        },
        group: membership && %{name: membership.group.name},
        history: history(membership, attendances),
        next_meeting: next_meeting(membership),
        origin: %{track: follow_up.track.name, source: follow_up.source && follow_up.source.name},
        stage: follow_up.stage && %{name: follow_up.stage.name, kind: follow_up.stage.kind},
        contact: contact_summary(follow_up),
        absence_reasons: absence_reasons(attendances)
      }

      {:ok, %__MODULE__{context: context, forbidden: forbidden_terms(person)}}
    end
  end

  defp first_name(%{first_name: name}) when is_binary(name) and name != "", do: name
  defp first_name(%{name: name}) when is_binary(name), do: name |> String.split() |> List.first()
  defp first_name(_profile), do: nil

  defp minor?(nil), do: false

  defp minor?(date_of_birth) do
    today = LocalDate.today()
    eighteenth = Date.shift(date_of_birth, year: 18)
    Date.compare(eighteenth, today) == :gt
  end

  defp forbidden_terms(person) do
    [person.paternal_last_name, person.maternal_last_name]
    |> Enum.filter(&(is_binary(&1) and String.length(String.trim(&1)) >= 3))
    |> Enum.map(&String.trim/1)
  end

  # Si el responsable dirige uno de los grupos de la persona, ese es «su» grupo;
  # si no, la membresía activa más reciente.
  defp primary_membership(person, owner) do
    memberships =
      Membership
      |> Ash.Query.filter(profile_id == ^person.id and active == true)
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.load(:group)
      |> Ash.read!(authorize?: false)

    Enum.find(memberships, &leads_group?(owner, &1)) || List.first(memberships)
  end

  defp leads_group?(nil, _membership), do: false
  defp leads_group?(_owner, nil), do: false

  defp leads_group?(owner, membership) do
    Membership
    |> Ash.Query.filter(
      profile_id == ^owner.id and group_id == ^membership.group_id and active == true and
        role in ^@leading_roles
    )
    |> Ash.exists?(authorize?: false)
  end

  defp attendances(_person, nil), do: []

  defp attendances(person, membership) do
    since = LocalDate.today() |> Date.beginning_of_week() |> Date.add(-7 * @history_weeks)

    Attendance
    |> Ash.Query.filter(
      profile_id == ^person.id and meeting.group_id == ^membership.group_id and
        meeting.week_date >= ^since
    )
    |> Ash.Query.load([:reason, :meeting])
    |> Ash.read!(authorize?: false)
    |> Enum.sort_by(& &1.meeting.week_date, Date)
  end

  defp history(nil, _attendances), do: nil

  defp history(membership, attendances) do
    present = Enum.filter(attendances, &(&1.status == :present))

    %{
      membership_kind: membership.kind,
      months_in_group: months_since(membership.inserted_at),
      present_last_12_weeks: length(present),
      consecutive_absences: attendances |> absence_streak() |> length(),
      last_present_on: present |> List.last() |> then(&(&1 && &1.meeting.week_date))
    }
  end

  defp months_since(nil), do: 0

  defp months_since(datetime) do
    days = Date.diff(LocalDate.today(), LocalDate.from_utc(datetime))
    max(div(days, 30), 0)
  end

  # Faltas al final del historial, de la más reciente hacia atrás, hasta la última asistencia.
  defp absence_streak(attendances) do
    attendances
    |> Enum.reverse()
    |> Enum.reject(&(&1.status == :unmarked))
    |> Enum.take_while(&(&1.status in [:absent, :justified]))
  end

  # Solo los motivos estándar viajan; uno personalizado puede decir cualquier cosa.
  defp absence_reasons(attendances) do
    standard = SeedAbsenceReasons.standard_names()

    attendances
    |> absence_streak()
    |> Enum.flat_map(fn
      %{reason: %{name: name}} -> [if(name in standard, do: name, else: "Otro")]
      _ -> []
    end)
    |> Enum.uniq()
  end

  defp next_meeting(nil), do: nil

  defp next_meeting(membership) do
    today = LocalDate.today()

    events =
      Event
      |> Ash.Query.filter(group_id == ^membership.group_id)
      |> Ash.read!(authorize?: false)

    recurring = Enum.find(events, &(&1.is_recurring? and &1.weekday))

    upcoming =
      events
      |> Enum.filter(&(not &1.is_recurring? and &1.date && Date.compare(&1.date, today) != :lt))
      |> Enum.min_by(& &1.date, Date, fn -> nil end)

    cond do
      recurring ->
        %{title: recurring.title, weekday: weekday(recurring.weekday), time: hhmm(recurring.time)}

      upcoming ->
        %{title: upcoming.title, date: upcoming.date, time: hhmm(upcoming.time)}

      true ->
        nil
    end
  end

  defp weekday(n), do: Enum.at(@weekdays, n - 1)

  defp hhmm(nil), do: nil
  defp hhmm(%Time{} = time), do: Calendar.strftime(time, "%H:%M")

  # Cuántos intentos sin respuesta desde el último contacto logrado; nunca el texto.
  defp contact_summary(follow_up) do
    contacts =
      Activity
      |> Ash.Query.filter(follow_up_case_id == ^follow_up.id and kind in ^@contact_kinds)
      |> Ash.read!(authorize?: false)
      |> Enum.sort_by(
        &{Date.to_gregorian_days(&1.occurred_on || ~D[1970-01-01]),
         DateTime.to_unix(&1.inserted_at, :microsecond)},
        :desc
      )

    last = List.first(contacts)

    %{
      failed_attempts:
        contacts
        |> Enum.take_while(&(&1.outcome != :reached))
        |> Enum.count(&(&1.outcome == :not_reached)),
      last_channel: last && last.kind,
      last_contact_on: last && last.occurred_on
    }
  end

  # ---------------------------------------------------------------------------
  # 2. Prompt
  # ---------------------------------------------------------------------------

  @system_prompt """
  Ayudas a líderes de grupos pequeños de una iglesia cristiana a escribir un mensaje de WhatsApp para alguien que ha dejado de venir o que apenas está llegando.

  Escribe un solo mensaje, en español de México, en primera persona como quien lo envía, tuteando.
  - Cálido, breve y natural, como lo escribiría un amigo: 2 o 3 oraciones, máximo 320 caracteres.
  - Sin culpa ni presión. El objetivo es que la persona se sienta recordada y bienvenida, no vigilada.
  - Si hay una próxima reunión, invítala de forma concreta (día y hora).
  - No menciones el motivo de ausencia ni cuántas veces ha faltado. Si hubo un motivo de salud, como mucho un genérico «espero que estés bien».
  - No menciones «sistema», «alertas», «registro», «asistencia» ni «faltas».
  - No inventes hechos, nombres, lugares ni planes que no estén en los datos.
  - No incluyas teléfonos, correos ni enlaces. Usa solo el nombre de pila.
  - Si es menor de edad, usa un tono apropiado para un adolescente y nada que no le dirías frente a sus papás.
  - Si ya hubo intentos sin respuesta, sé todavía más ligero: que no sienta que tiene que contestar.
  - Responde solo con el texto del mensaje, sin comillas ni explicaciones.
  """

  @doc "Instrucciones fijas para el modelo (no llevan datos de la persona)."
  def system_prompt, do: @system_prompt

  @doc """
  Mensaje de usuario con el contexto. `opts[:variant]` (> 1) pide un
  enfoque distinto para «Otra versión».
  """
  @spec user_prompt(t(), keyword()) :: String.t()
  def user_prompt(%__MODULE__{context: c}, opts) do
    [
      "Datos para el mensaje:",
      "- Para: #{c.person.first_name}" <> if(c.person.minor?, do: " (menor de edad)", else: ""),
      c.person.child_in_household? && "- Vive con sus papás (es hijo/hija en su hogar).",
      "- Lo envía: #{c.sender.first_name || "un líder"}" <>
        if(c.sender.own_leader?, do: ", su líder de grupo", else: ", del equipo de seguimiento"),
      c.group && "- Grupo: #{Scrub.text(c.group.name)}",
      history_lines(c.history),
      meeting_line(c.next_meeting),
      "- Ruta de seguimiento: #{Scrub.text(c.origin.track)}",
      c.origin.source && "- Cómo llegó a seguimiento: #{Scrub.text(c.origin.source)}",
      c.stage && "- Etapa: #{Scrub.text(c.stage.name)}",
      contact_line(c.contact),
      c.absence_reasons != [] &&
        "- Motivos de ausencia (contexto para el tono, no los menciones): " <>
          Enum.join(c.absence_reasons, ", "),
      variant_line(opts[:variant])
    ]
    |> List.flatten()
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n")
  end

  defp history_lines(nil), do: nil

  defp history_lines(h) do
    [
      "- En el grupo: #{if h.membership_kind == :guest, do: "visitante", else: "miembro"}, " <>
        "desde hace #{h.months_in_group} meses",
      "- Asistencias en las últimas #{@history_weeks} semanas: #{h.present_last_12_weeks}",
      h.consecutive_absences > 0 &&
        "- Semanas seguidas sin venir: #{h.consecutive_absences}",
      h.last_present_on && "- Última vez que vino: semana del #{long_date(h.last_present_on)}"
    ]
  end

  defp meeting_line(nil), do: nil

  defp meeting_line(%{weekday: day} = m),
    do: "- Próxima reunión: #{Scrub.text(m.title)}, cada #{day}#{at(m.time)}"

  defp meeting_line(%{date: date} = m),
    do: "- Próxima reunión: #{Scrub.text(m.title)}, el #{long_date(date)}#{at(m.time)}"

  defp at(nil), do: ""
  defp at(time), do: " a las #{time}"

  defp contact_line(%{last_channel: nil}), do: "- Contacto previo: ninguno"

  defp contact_line(c) do
    "- Contacto previo: último por #{channel(c.last_channel)} el #{long_date(c.last_contact_on)}" <>
      "; intentos sin respuesta: #{c.failed_attempts}"
  end

  defp channel(:call), do: "llamada"
  defp channel(:visit), do: "visita"
  defp channel(:message), do: "mensaje"

  defp variant_line(n) when is_integer(n) and n > 1,
    do: "\nEscribe una versión distinta de la anterior: otro enfoque y otras palabras."

  defp variant_line(_), do: nil

  defp long_date(%Date{} = d), do: "#{d.day} de #{Enum.at(@months, d.month - 1)}"

  # ---------------------------------------------------------------------------
  # 3. Generar
  # ---------------------------------------------------------------------------

  @doc """
  Pide el borrador. Opciones: `:variant` y las del cliente (`:api_key`,
  `:model`, `:req_options`; por defecto las de `SgAdmin.AI`).
  """
  @spec generate(t(), keyword()) :: {:ok, String.t()} | {:error, term()}
  def generate(%__MODULE__{} = draft, opts \\ []) do
    {variant, client_opts} = Keyword.pop(opts, :variant)

    with {:ok, text} <-
           Anthropic.complete(system_prompt(), user_prompt(draft, variant: variant), client_opts),
         {:ok, text} <- clean(text),
         :ok <- check_safe(text, draft.forbidden) do
      {:ok, cap(text)}
    end
  end

  defp clean(text) do
    text =
      text
      |> String.trim()
      |> String.trim_leading("\"")
      |> String.trim_trailing("\"")
      |> String.trim_leading("“")
      |> String.trim_trailing("”")
      |> String.trim_leading("«")
      |> String.trim_trailing("»")
      |> String.trim()

    if text == "", do: {:error, :empty}, else: {:ok, text}
  end

  defp check_safe(text, forbidden) do
    lowered = String.downcase(text)

    if Scrub.contact_data?(text) or
         Enum.any?(forbidden, &String.contains?(lowered, String.downcase(&1))),
       do: {:error, :unsafe_output},
       else: :ok
  end

  defp cap(text) do
    if String.length(text) <= @max_length do
      text
    else
      text
      |> String.slice(0, @max_length + 1)
      |> String.split(" ")
      |> Enum.drop(-1)
      |> Enum.join(" ")
      |> String.trim_trailing()
    end
  end
end
