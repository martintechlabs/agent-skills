# Sign in

A member signs in with email and password and lands on the team dashboard. A wrong
password keeps them on the sign-in page with an error, a protected page sends an anonymous
visitor to sign in, and signing out ends the session.

## Sub-features

- `sign-in-ok` signs in `verify@tally.test` and shows the dashboard.
- `sign-in-wrong-password` shows an error and stays on `/sign-in`.
- `sign-in-redirect` sends an anonymous visit to `/expenses` to `/sign-in`.
- `sign-out` ends the session and returns to `/sign-in`.

## How to get to it (user POV)

- Open `http://localhost:$PORT/` while signed out: the home page links to **Sign in**.
- Open any protected page, such as `/expenses`, while signed out.
- Choose **Sign out** in the account menu at the top right while signed in.

## Driving it with Playwright

Preconditions:

- `scripts/doctor` exits 0.
- The sign-in user `verify@tally.test` exists (doctor checks it).

Run from the repository root, with `PORT` and `VERIFY_EVIDENCE_DIR` set, using the
repository's own Playwright, as
`node --env-file-if-exists=.env.local --input-type=module - <<'EOF' … EOF`: `node` resolves
`playwright` from `node_modules`, and reads the password the way `launch` does.

- **Anonymous redirect.** Visit a protected page. `await page.goto(base + "/expenses")`.
  The URL ends with `/sign-in` and a heading `Sign in to Tally` is visible.
- **Wrong password.** Fill `Email` with `verify@tally.test` and `Password` with
  `not-the-password`, then choose **Sign in**.
  `page.getByRole("button", { name: "Sign in" }).click()`. An alert reads
  `Email or password is wrong` and the URL still ends with `/sign-in`. Screenshot
  `sign-in-wrong-password.png`.
- **Sign in.** Fill `Password` from `process.env.TALLY_VERIFY_PASSWORD` and choose
  **Sign in**. The URL ends with `/dashboard` and the text `Signed in as verify@tally.test`
  is visible. Screenshot `sign-in-dashboard.png`.
- **Session row.** Before and after signing in, count sessions with
  `.agents/skills/verify/scripts/sql "select count(*) from sessions"`. The count rises by one.
- **Sign out.** Open the account menu (`getByRole("button", { name: "Account" })`) and
  choose **Sign out**. The URL ends with `/sign-in`; the session count falls back; a new
  visit to `/dashboard` ends at `/sign-in`.

End state that proves it: `sign-in-dashboard.png` shows the dashboard with
`Signed in as verify@tally.test`; `sign-in.md` records the redirect target, the wrong-password
alert text, and the session count before sign-in, while signed in, and after sign-out.

## Gotchas

- The first request to each page compiles it in dev mode. Allow 60 s for the first load.
- Sign-in only accepts the host `localhost`; `127.0.0.1` fails with "Invalid origin".
- A new account cannot be made here: sign-up needs an emailed link. Use `verify@tally.test`.
- If `TALLY_VERIFY_PASSWORD` is not set, `launch` refuses. A human sets it in `.env.local`
  or the repo's Orca environment; never type a made-up password into the form.
