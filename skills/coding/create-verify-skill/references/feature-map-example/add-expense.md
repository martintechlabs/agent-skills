# Add an expense

A signed-in member records an expense with a title, amount and date. Tally rejects a
missing title or a non-positive amount, and a saved expense appears in the list and stays
there after a reload.

## Sub-features

- `expense-open` opens the **New expense** form from each entry point.
- `expense-save` saves a valid expense and shows it in the list.
- `expense-validate` rejects an empty title and an amount of `0`.
- `expense-persist` keeps the saved expense after a reload.

## How to get to it (user POV)

- Choose **New expense** on `/expenses`.
- Press `e` on `/expenses` while focus is outside a text field.

## Driving it with Playwright

Preconditions:

- Signed in as `verify@tally.test`, the way `sign-in.md` does it.
- No expense is titled `Verify coffee`.

- **Open the form.** Choose **New expense**.
  `page.getByRole("button", { name: "New expense" }).click()`. A dialog named
  `New expense` opens with focus in `Title`.
- **Keyboard entry.** Close the dialog, then press `e`. `page.keyboard.press("e")`. The
  same dialog opens and no `e` is typed anywhere.
- **Validation.** Leave `Title` empty, set `Amount` to `0`, choose **Save expense**.
  Field errors read `Title is required` and `Amount must be more than 0`; the dialog
  stays open. Screenshot `add-expense-validation.png`.
- **Save.** Fill `Title` with `Verify coffee` and `Amount` with `4.50`, choose
  **Save expense**. A status reads `Expense saved` and a row `Verify coffee` with
  `4.50` is in the `Expenses` table. Screenshot `add-expense-saved.png`.
- **Persistence.** Reload the page. The `Verify coffee` row is still there. Read it back
  from a second view: `.agents/skills/verify/scripts/sql "select amount from expenses where title = 'Verify coffee'"`
  prints `4.50`.
- **Restore.** Open the row's menu and choose **Delete**, then confirm. The row is gone.

End state that proves it: `add-expense-saved.png` shows the new row; `add-expense.md`
records the validation messages, the row after reload, and the stored amount.

## Gotchas

- Pressing `e` while a text field has focus types the letter instead of opening the form.
- Amounts are stored as numbers with two decimals. Assert `4.50`, not `4.5`.
- `Expense saved` alone is not proof. Reload and read the row back.
- The seed has no expense in a second currency, so multi-currency totals cannot be
  verified here. Report that sub-path as unreachable; do not add a currency by hand.
