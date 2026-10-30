defmodule SgAdmin.RateLimiter do
  @moduledoc """
  Ad-hoc per-IP throttle for `SignupLive` (`design_handoff_asistencia`
  ETAPA_9.md §8: "honeypot + throttle por IP en el controller"). Sliding
  bucket in a single ETS table owned by this GenServer — this is the only
  unauthenticated write endpoint in the app, so a real rate-limiting
  dependency (`PlugAttack`/`Hammer`) isn't worth adding for one call site.

  Not meant for anything beyond this: no persistence across restarts, no
  distribution across nodes.
  """
  use GenServer

  @table __MODULE__
  @sweep_interval :timer.minutes(10)

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc """
  `true` if `key` (typically `{ip, bucket}`) has been checked fewer than
  `limit` times within `window_ms`; always records the attempt.
  """
  def check(key, limit, window_ms),
    do: GenServer.call(__MODULE__, {:check, key, limit, window_ms})

  @impl true
  def init(:ok) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    schedule_sweep()
    {:ok, %{}}
  end

  # Serialized through the GenServer so concurrent checks can't lose hits.
  @impl true
  def handle_call({:check, key, limit, window_ms}, _from, state) do
    now = System.monotonic_time(:millisecond)
    cutoff = now - window_ms

    recent =
      case :ets.lookup(@table, key) do
        [{^key, hits}] -> Enum.filter(hits, &(&1 > cutoff))
        [] -> []
      end

    :ets.insert(@table, {key, [now | recent]})
    {:reply, length(recent) < limit, state}
  end

  @impl true
  def handle_info(:sweep, state) do
    cutoff = System.monotonic_time(:millisecond) - @sweep_interval

    :ets.foldl(
      fn {key, hits}, _acc ->
        case Enum.filter(hits, &(&1 > cutoff)) do
          [] -> :ets.delete(@table, key)
          kept -> :ets.insert(@table, {key, kept})
        end

        nil
      end,
      nil,
      @table
    )

    schedule_sweep()
    {:noreply, state}
  end

  defp schedule_sweep, do: Process.send_after(self(), :sweep, @sweep_interval)
end
