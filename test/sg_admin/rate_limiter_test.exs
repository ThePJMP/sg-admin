defmodule SgAdmin.RateLimiterTest do
  @moduledoc """
  The per-IP throttle in front of `SignupLive` (the only unauthenticated write
  endpoint): the limit, key isolation, window expiry and the periodic sweep.
  The table is global, so every test uses a unique key.
  """
  use ExUnit.Case, async: true

  alias SgAdmin.RateLimiter

  defp key, do: {"10.0.0.#{System.unique_integer([:positive])}", :signup}

  test "allows up to `limit` attempts, then refuses" do
    k = key()

    assert RateLimiter.check(k, 3, 60_000)
    assert RateLimiter.check(k, 3, 60_000)
    assert RateLimiter.check(k, 3, 60_000)
    refute RateLimiter.check(k, 3, 60_000)
  end

  test "keys are isolated from one another" do
    {a, b} = {key(), key()}

    assert RateLimiter.check(a, 1, 60_000)
    refute RateLimiter.check(a, 1, 60_000)
    assert RateLimiter.check(b, 1, 60_000)
  end

  test "attempts outside the window stop counting" do
    k = key()

    assert RateLimiter.check(k, 1, 20)
    refute RateLimiter.check(k, 1, 20)
    Process.sleep(40)
    assert RateLimiter.check(k, 1, 20)
  end

  test "the sweep drops stale keys and keeps recent ones" do
    stale = key()
    fresh = key()
    long_ago = System.monotonic_time(:millisecond) - :timer.minutes(30)

    :ets.insert(RateLimiter, {stale, [long_ago]})
    RateLimiter.check(fresh, 5, 60_000)

    send(Process.whereis(RateLimiter), :sweep)
    # a synchronous call after the message guarantees the sweep ran
    :sys.get_state(RateLimiter)

    assert :ets.lookup(RateLimiter, stale) == []
    assert [{^fresh, [_]}] = :ets.lookup(RateLimiter, fresh)
  end
end
