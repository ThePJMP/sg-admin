# Minimal seed for testing the leader-onboarding flow from zero.
#
#     mix ecto.drop && mix ecto.create && mix ecto.migrate && mix run priv/repo/seeds_bare.exs
#
# Creates only:
#   - an admin User + linked Profile  (sign in via magic link at /sign-in)
#   - one Organization                (its :create seeds the 5 standard AbsenceReasons)
#
# Everything else — GroupTypes, nesting rules, Events, Groups, leaders, rosters —
# you build through /admin and the leader screens, which is the point of the test.
alias SgAdmin.Accounts.{Profile, User}
alias SgAdmin.Groups.Organization

admin_email = System.get_env("ADMIN_EMAIL") || "admin@example.com"

# Admin authority lives on User, not Profile (Profile.admin is a read-only
# calculation that mirrors user.admin).
admin_user = Ash.Seed.seed!(User, %{email: admin_email, admin: true})
Ash.Seed.seed!(Profile, %{name: "Admin", user_id: admin_user.id})

org =
  Organization
  |> Ash.Changeset.for_create(:create, %{name: "Iglesia Central"}, authorize?: false)
  |> Ash.create!()

IO.puts("""

  Bare seed listo.
    Admin:        #{admin_email}  (magic link — en dev míralo en /dev/mailbox)
    Organización: #{org.name}
""")
