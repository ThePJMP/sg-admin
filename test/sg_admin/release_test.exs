defmodule SgAdmin.ReleaseTest do
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.User

  test "reset_demo refuses to wipe a database that has real users" do
    Ash.Seed.seed!(User, %{email: "lider-real@iglesia.org"})

    assert {:error, message} = SgAdmin.Release.reset_demo()
    assert message =~ "usuario(s) reales"

    assert Ash.read!(User, authorize?: false)
           |> Enum.any?(&(to_string(&1.email) == "lider-real@iglesia.org"))
  end

  test "test_email sends a message from the configured sender" do
    assert {:ok, _} = SgAdmin.Release.test_email("lider@iglesia.org")

    assert_received {:email, email}
    assert [{_, "lider@iglesia.org"}] = email.to
    assert email.subject =~ "Prueba de correo"
  end
end
