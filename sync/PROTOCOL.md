# Sync protocol

How Abakus and the Apple apps keep one budget and the Kasse (specs #102 and #172, ADRs 0024–0027, 0033 and 0034): how
rows get their ids, so that every writer makes the same ones, how changes travel as messages that every writer merges
alike, how an app signs in and the API it syncs through.

## Ids

Every row of a synced table has a UUID as its id, and every column that points at such a row holds that UUID
(ADR 0025). Ids travel and are stored as text: lowercase, hyphenated, 36 characters
(`01890a5d-ac96-774b-bcce-b302099a8057`). A writer lowercases an id it did not make before storing or
comparing it.

The synced tables are the user's, `accounts`, `payees`, `payee_rename_conditions`, `transactions`, `subtransactions`,
`scheduled_transactions`, `scheduled_subtransactions`, `category_groups`, `categories`, `assignments`,
`target_versions`, `target_snoozes` and the budget owner's `kasse_reimbursement_accounts`, and the group's, the
Kasse's (see [The Kasse](#the-kasse)). Users and the
Depot keep integer ids and are not synced.

### New rows

A new row gets a UUIDv7 (RFC 9562): its first 48 bits are the Unix time in milliseconds, so ids sort roughly by
creation. Where rows are ordered by position, a tie orders by id.

### Rows with a natural key

A row that two writers could create independently for the same thing gets a name-based UUIDv5 (RFC 9562, SHA-1)
instead, so both make the same row and their changes meet in it. The namespace is

    1d70d95f-102c-4115-966f-5db73210e37c

and the name is the parts below joined by `/`, with ids as lowercase text and dates as ISO 8601 (`2026-11-01`;
a month is its first day):

| Row | Name |
| --- | --- |
| An assignment | `assignment/<category id>/<month>` |
| A target snooze | `target_snooze/<category id>/<month>` |
| A target version | `target_version/<category id>/<first month>` |
| An account's transfer payee | `transfer_payee/<account id>` |
| A transaction entered from a scheduled transaction | `entered_transaction/<scheduled transaction id>/<date>` |
| A part of an entered transaction, by its position from 0 | `entered_subtransaction/<entered transaction id>/<position>` |
| The counterpart of a transfer's side (a transaction or a part) | `transfer_counterpart/<side id>` |
| A person's share of a Kasse expense | `kasse_expense_share/<expense id>/<participant id>` |
| The Kasse's settings, a single row | `kasse_settings` |
| A manual exchange rate of the Kasse, by its currency and first day | `kasse_manual_rate/<currency>/<date>` |
| The budget account of a reimbursement, by its expense | `kasse_reimbursement_account/<expense id>` |

With the category or account `01890a5d-ac96-774b-bcce-b302099a8057`:

| Name | Id |
| --- | --- |
| `assignment/01890a5d-ac96-774b-bcce-b302099a8057/2026-11-01` | `6acb0211-c88e-59b4-baca-87f0fe072024` |
| `target_snooze/01890a5d-ac96-774b-bcce-b302099a8057/2026-11-01` | `40ec28ed-8c55-5958-9143-194ff78e701e` |
| `target_version/01890a5d-ac96-774b-bcce-b302099a8057/2026-11-01` | `dbbd70b6-fe59-5ed4-b545-d4b106935aee` |
| `transfer_payee/01890a5d-ac96-774b-bcce-b302099a8057` | `e884f20e-330e-5cd4-adbd-a7bbed724916` |
| `entered_transaction/01890a5d-ac96-774b-bcce-b302099a8057/2026-12-01` | `28bca64b-3fac-52b1-8dde-6a7a1ce968b0` |
| `entered_subtransaction/28bca64b-3fac-52b1-8dde-6a7a1ce968b0/0` | `14ba82c4-51c1-5ecd-ba82-b995012c3b39` |
| `transfer_counterpart/01890a5d-ac96-774b-bcce-b302099a8057` | `9c88c356-e185-5efa-b9f0-818a4644aebf` |
| `kasse_expense_share/01890a5d-ac96-774b-bcce-b302099a8057/01890a5d-ac96-774b-bcce-b302099a8058` | `59e3c5dc-b2f6-5e0e-b60b-c633fce6253c` |
| `kasse_settings` | `dc4d2efb-fc5e-50ce-bc28-ad7ed9468581` |
| `kasse_manual_rate/USD/2026-11-01` | `5f7a8230-a877-5aaa-be97-3c43ef7a37b5` |
| `kasse_reimbursement_account/01890a5d-ac96-774b-bcce-b302099a8057` | `34e1f6f1-ee46-574f-a595-8cf848c263c1` |

So two writers that enter the same occurrence of a split or a transfer make the same parts and counterpart, and two
that make the same side a transfer make one counterpart. A side that becomes a transfer again after its counterpart
was deleted brings that counterpart back: it writes the counterpart's fields anew and clears its `deleted_at`.

The odd cents of a Kasse expense's split go to tied people in turns by its rotation (ADR 0034): the last 32 bits of its
id as an unsigned number, the last eight hex digits, so `01890a5d-ac96-774b-bcce-b302099a8057` turns by `0x099a8057`
(161120343). The examples in `sync/examples/kasse_split.json` show it (see [Shared cases](#shared-cases)).

## Scheduled transactions

A scheduled transaction is entered on its `next_date` as an unapproved transaction with the id above, which
records `scheduled_transaction_id` and `scheduled_date`. A writer that finds that id taken does not enter the
occurrence again. Then `next_date` moves on by `repeat_every` (1 to 99) of `repeat_unit`, and one without a
`repeat_unit` happens once and is deleted. Writers must step alike, or their entered ids part:

- `week`: 7 × `repeat_every` days on.
- `month`: `repeat_every` months on, the same day of the month or the month's last day if it is shorter (January 31
  → February 28 → March 28). Monthly is 1 month and yearly 12, which takes February 29 to February 28.

No writer enters a due scheduled transaction of a closed account: it keeps its `next_date` until the account is
reopened, and then its due occurrences are entered as above.

Every writer labels them alike: „Einmalig“, „Wöchentlich“ (1 week), „Alle n Wochen“, „Monatlich“ (1 month),
„Jährlich“ (12 months) and „Alle n Monate“.

A writer that changes one of `repeat_unit` and `repeat_every` writes both, with one clock, and one that happens once
has neither. As messages merge field by field, a writer still steps a `repeat_unit` without a `repeat_every` by 1.
Likewise a target version whose `cadence` lacks what it needs (`monthly` an `amount`, `by_date` an `amount` and a
`due_on`) is no target.

## Messages

Every change of a synced row is one message per changed field:

| Field | |
| --- | --- |
| `table` | the table's name, e.g. `transactions` |
| `row_id` | the row's id |
| `column` | the column's name, e.g. `memo` |
| `value` | the new value as JSON (below) |
| `clock` | the writer's clock (below) |

The server stores them with the device and the user whose row it is, or with no user for a row of the group, and
numbers all messages in one log in order of arrival; that number is the cursor a device reads after. A device of the
budget owner reads its user's messages, and a device reads the group's while its user is an active participant of the
Kasse; a device of a user who is neither reads none. Values are JSON:
amounts in cents and other numbers as integers, dates as ISO 8601 (`2026-11-02`), moments as ISO 8601 UTC with
microseconds (`2026-11-02T10:00:00.000000Z`), ids as UUID text, enums and other texts as strings, booleans, and
`null`. An exchange rate is decimal text without exponent (`"1.0856"`, `"1.0"`), so it keeps every digit, and a
structured value, such as a Kasse template, is the text of a JSON object, so every value stays a scalar.

A synced table syncs all its columns but `id`, `user_id`, `inserted_at`, `updated_at`, `lookup_key` (each writer
derives it from `name`, see [Lookup keys](#lookup-keys)), an account's `ofx_bank_id` and `ofx_acct_id`, and a transaction's
`depot_transaction_id`. A transaction's `led_by` names the area that leads it, `kasse`, `depot` or `null` (see
[Led transactions](#led-transactions)), and its `kasse_expense_id` the Kasse expense that leads it, so an app can join
the two. A part (`subtransactions`, `scheduled_subtransactions`) belongs to the user of its parent.
Never synced: computed figures, users and tokens, origins and external ids, bank connections, linked accounts, sync
runs, bank balances, the Kasse's budget link and category mapping, the ECB rates and the Depot.

A writer that creates a row sends a message for each column that is not `null`; one that changes a row, one for
each column that changed. All messages of one change carry one clock, so a transfer's two sides, or a split with
all its parts, win or lose together. A message always has a `value`; one without is refused, as `null` is a value of
its own. A writer that creates an account creates its transfer payee with it: the id above, the name
`Transfer : <account name>` and the account as `transfer_account_id`, renamed with the account. The server creates
the transfer payee of an account a device's messages left without one.

## Clock

A hybrid logical clock: wall time in milliseconds, a counter and the device id, compared in that order. It is
written as one text that sorts like the clock: UTC time with milliseconds, the counter as four lowercase hex
digits, the device id (lowercase letters, digits and hyphens):

    2026-11-02T10:00:00.000Z-0000-server

The server is the device `server`. For a change, a writer takes its newest clock: if the wall time is later, the
clock is the wall time with counter 0, else the same time with the counter one up. The counter goes up to
`ffff`; a clock past that is the next millisecond with counter 0. A writer's newest clock is the
newest it has written or received, so receiving a newer clock moves its own past it.

## Merging

Messages for tables or columns a writer does not know are ignored. Each field has the clock of its current value. A
message changes its field only when its clock is newer; an older one is still stored. A message with the same clock
for the same table, row and column as one stored already is ignored, so a push can be repeated. A row that does not
exist yet is created from its messages, its other columns taking their defaults; on the server it belongs to the
device's user, and a message for another user's row, or with an id of another user's row as its value, is dropped.
The server takes a device's messages for the user's tables only from the budget owner's devices and drops them from
any other. A row of the group's tables belongs to the group; the server takes a device's messages for them only from
the devices of active participants and drops them from any other (see [The Kasse](#the-kasse)).

## Led transactions

A transaction is led when its own `led_by` or its transfer counterpart's is set: the Kasse or the Depot wrote it on
the server and leads it (ADR 0020). Its `account_id`, `date`, `amount`, `payee_id`, `transfer_transaction_id`,
`transfer_subtransaction_id` and `deleted_at`, and every field of its parts, follow the source; `category_id`,
`memo`, `cleared` and `approved` are the devices' like any other field. Only the server writes `led_by` and
`kasse_expense_id`, a transaction's `matched_transaction_id` (an import that may be a duplicate) and an account's
`shared_expenses` (the account the Kasse writes into).

The server does not apply a device's message for a field the source leads or only the server writes, nor one that
would join another row to a led transaction (a transaction's `transfer_transaction_id`, a part's `transaction_id` or
`transfer_transaction_id`); it stores it like an older one and writes the field's current value again with a newer
clock, so the device converges back. A part a device adds to a led transaction the server creates and deletes again.
Apps offer none of these edits.

## Rules that converge

- **Deleting is a tombstone.** A deleted row stays, with `deleted_at` set. Accounts are closed, never deleted. A
  transaction stands for its parts; a part removed from a split is deleted on its own.
- **Successors.** Deleting a category and merging payees also set `successor_id`. Whatever still points at a deleted
  category or a merged payee counts for its successor, or that one's while it is deleted too; a chain that comes
  back to a category ends at the smallest id of its cycle. The computed figures follow: a deleted category's
  transactions and assignments count for its successor, and what a category shows as assigned in a month is its
  own assignment plus those of the deleted categories that count for it. After applying messages, the server points
  what they pointed at a merged payee at the end of its chain, and moves what only it keeps, the Kasse's category
  mapping and the Depot's category for purchases, off a category they deleted.
- **Names.** No index keeps payee or category names unique, as two writers may give one name offline. After
  applying messages, the server merges the regular payees, and the categories in one group, that the messages
  created, renamed or moved and that share a lookup key with others, into the oldest, the one with the smallest id.
  It brings back a deleted category without a successor, the category a cycle of successors ends at, and a
  deleted group that still holds categories. It writes these like any writer.
- **Positions.** Concurrent moves may leave equal positions; ties order by id, and the next move renumbers its
  rows.

## The Kasse

The Kasse's rows belong to the group, not to a user (ADR 0033): they have no `user_id`, and the devices of every
active participant hold all of them. Its tables sync these columns:

| Table | Columns |
| --- | --- |
| `kasse_settings` | `group_name`; one row with the id above |
| `kasse_participants` | `name`, `archived_at` |
| `kasse_categories` | `name`, `position`, `archived_at`, `deleted_at` |
| `kasse_manual_rates` | `currency`, `date`, `rate`, `deleted_at` |
| `kasse_recurring_expenses` | `template`, `frequency`, `start_date`, `next_date`, `active`, `created_by_id`, `deleted_at` |
| `kasse_expenses` | `title`, `date`, `category_id`, `paid_by_id`, `notes`, `reimbursement`, `split_mode`, `amount_cents`, `original_amount`, `original_currency`, `fx_rate`, `fx_source`, `recurring_expense_id`, `deleted_at` |
| `kasse_expense_shares` | `expense_id`, `participant_id`, `weight`, `amount_cents`, `deleted_at` |
| `kasse_activities` | `actor_id`, `action`, `expense_id`, `details`, `inserted_at` |

The server keeps a participant's user and email address and derives an expense's case-folded title and notes; none
of them is synced. An activity entry's `inserted_at` is its moment.

- **Values.** `fx_rate` (units of the currency per 1 €) and a manual rate's `rate` are decimal text. A recurring
  expense's `template` is one value, the expense as entered without its date, and wins whole: the text of
  `{"title", "category_id", "paid_by_id", "notes", "reimbursement", "split_mode", "amount_cents",
  "original_amount", "original_currency", "fx_rate", "fx_source", "parts": [{"participant_id", "weight"}]}`, its
  `fx_rate` decimal text too, and only `category_id`, `paid_by_id`, `fx_rate`, `fx_source` and a part's
  `participant_id` may be `null`. An activity entry's `details` is the text of an object with those of `title`,
  `amount_cents`, `changes` (a list of `{"field", "old", "new"}`, as shown) and `text` that apply, texts or `null`
  but for the integer `amount_cents`; details of another shape refuse the push.
- **An expense's money wins as one block** (ADR 0034). A change of `paid_by_id`, `reimbursement`, `amount_cents`,
  `original_amount`, `original_currency`, `fx_rate`, `fx_source`, `split_mode` or a share writes all of these fields
  and the `weight`, `amount_cents` and `deleted_at` of every share row of the expense, the deleted ones included,
  with one clock. A change of only the title, date, category or notes writes only those.
- **Shares.** A share's id is named after its expense and participant (above). A participant who leaves the split
  leaves a deleted share, which comes back when they rejoin. The live shares of an expense add up to its
  `amount_cents`; they are stored and synced, never derived by a reader.
- **Deleting is a tombstone** here too: a deleted expense, recurring expense or manual rate keeps its row with
  `deleted_at`. An expense whose recurring expense is deleted no longer counts as recurring. Participants and
  categories are archived; only the server deletes a category, when it merges two of one name (below).
- **Manual rates.** A rate's id is named after its currency and first day, so a rate saved twice for one day is one
  row. A manual rate applies from its day on and wins over the ECB rates.
- **Foreign expenses.** The rate of a currency on a day, a day after today counting as today, is the newest live manual
  rate on or before it, however old, or else the ECB rate of that day or of up to ten days before; a writer without
  one asks for it by hand. An expense's `amount_cents` is its `original_amount` at `fx_rate`: the minor units divided
  by 10 to the currency's decimal places, divided by the rate, times 100, in binary64 floating point, rounded half
  away from zero. The writer that converts sends the result in the money block; an untouched rate keeps its text.
  `sync/examples/kasse_conversion.json` shows it (see [Shared cases](#shared-cases)).
- **Activity entries** are created with the change they describe and never changed. A device's entry names that
  device's participant as its `actor_id`. An entry tells what its writer did: of two concurrent money changes the
  log keeps the one that lost too, without a line for its being overridden.
- **Recurring expenses** are counted from their `start_date`, as `Abakus.Kasse.Dates` counts them. A device sets one
  up from an expense with the expense's date as `start_date` and the first occurrence after it as `next_date`, and
  the server enters those due since once it has the messages. Pausing writes `active`; resuming a rule whose
  `next_date` lies before the writer's today writes the first occurrence from that day on as `next_date` too, so the
  occurrences missed while it was paused are skipped. Updating the template writes that of the newest live
  occurrence.
- **What only the server writes:** new participants, the expenses of due recurring expenses, a category's
  `deleted_at`, the budget link's transactions and a transaction's `kasse_expense_id`. A device sets an expense's
  `recurring_expense_id` only to set up a recurring expense from it: to a rule whose `start_date` is the expense's
  date.

The server applies a device's messages for the group's tables field by field like the budget's. It drops the
messages for a participant it does not have, for a settings row with another id than above, and for a new share or
manual rate that is not well formed: a share whose id is not named after its `expense_id` and `participant_id`, a rate
whose id is not named after its `currency` and `date`, whose `currency` is not three capital letters or is `EUR`, or
whose `rate`, as a binary64 float, is not above 0 and at most 1 000 000 000. It refuses, storing it like an older one
and writing the field's current value again, a message that would make a stored share or manual rate so, a message
for an activity entry it has already, for a category's `deleted_at`, for a
participant's `name` that another participant has (regardless of ASCII case) or that two get in one push, and for an
expense's `recurring_expense_id` other than above, or one that with its `date` would give a rule two expenses on one
date, and then that `date` too, unless the expense is new. After applying the messages it writes like any writer:

- the device's participant as the `actor_id` of the new activity entries that name another or none;
- the shares of an expense whose money or shares the messages changed as its winning money block (ADR 0034) has
  them, the block whose clock the expense's `amount_cents` has: a deleted share for every live share whose
  `amount_cents` is older, as an older block added it and the winning one did not know it, and for a share the
  winning block wrote, the `deleted_at` that block wrote, live or deleted, where a newer write changed only that;
- an activity entry for a refused name;
- the merge of live categories of one name (regardless of ASCII case) into the oldest, the one with the smallest id:
  the others' expenses and the templates of recurring expenses point at it, the budget link's category mapping
  moves to it unless it has one, the others get `deleted_at`, and an activity entry tells it. An expense or template
  that later points at a merged category points at the live one of its name instead;
- the budget link's transactions of the expenses the messages changed, and of those whose budget account of a
  reimbursement they changed (below), with the budget owner's scope, reconciled ones too;

and, once committed, it catches up the recurring expenses that are due when the messages changed one.

### The budget link

The budget owner's budget holds what the Kasse changes in their Kasse balance as transactions in the shared-expenses
account, which the Kasse leads (see [Led transactions](#led-transactions)); the link itself, its start date and its
category mapping are set on the web and not synced. A device joins an expense and its transaction by the
transaction's `kasse_expense_id`, which arrives with the sync after the expense.

- **A reimbursement's budget account** is a row of the budget owner, not of the group: `kasse_reimbursement_accounts`,
  with the id named after its expense above, and `expense_id`, `account_id` and `deleted_at`. It travels only in the
  budget owner's messages and points at their account. Choosing the account for a reimbursement that involves the
  budget owner writes `expense_id` and `account_id`; leaving it open ("Noch offen") writes the row with `account_id`
  `null`, which a deleted row means too.
  The web's form, a transfer booked in the web's register and the budget owner's devices write it alike. The server
  books the reimbursement as a transfer between the shared-expenses account and the row's account, or as a
  transaction in the shared-expenses account without one; a reimbursement without a row keeps the account its
  transfer has. A row naming an account the reimbursement cannot have, one that is not an open budget account other
  than the shared-expenses account and not the one booked already, the server writes back to the booked one.
- **No transfer with the shared-expenses account on a device.** Money between the budget owner and the group is a
  reimbursement, entered in the Kasse; the apps offer no transfer with the account whose `shared_expenses` is set. The
  server takes back a device's transaction or part that its messages make such a transfer: a new one it creates and
  deletes again, an existing one keeps the `account_id`, `payee_id`, `transfer_transaction_id`,
  `transfer_subtransaction_id` (a part's `transaction_id`) and `deleted_at` it had, written again. One that was such a
  transfer already, as one booked on the web before the link's start date, changes as before.

## Lookup keys

Payees and categories are matched by a lookup key derived from their name, which every writer derives alike:

1. Bring the name to Unicode NFC.
2. Replace each emoji with a space: a keycap sequence (`0`–`9`, `#` or `*`, an optional U+FE0F, U+20E3), a
   character of the category So or with the property Extended_Pictographic, Emoji_Modifier or Regional_Indicator,
   and U+200D, U+FE0E, U+FE0F, U+20E3 and U+E0020–U+E007F.
3. Normalize: collapse every run of whitespace to one space, trim, lowercase (Unicode's full mapping) and write
   `ß` as `ss`.
4. If that leaves nothing, the name is emoji only: remove from the NFC name only U+FE0E, U+FE0F and the skin tones
   U+1F3FB–U+1F3FF and normalize; if that leaves nothing too, normalize the NFC name.

So `🛒 Lebensmittel` is `lebensmittel`, `Straße` is `strasse` and `👍🏽` is `👍`.

## Signing in

Abakus is the OAuth 2.1 authorization server of the apps (ADR 0026); its metadata (RFC 8414) is at
`/.well-known/oauth-authorization-server`. The Apple apps are one public client:

| | |
| --- | --- |
| Client id | `abakus-apple` |
| Redirect URI | `local.abakus:/oauth/callback` (the callback scheme is `local.abakus`) |
| Grant | authorization code with PKCE, `S256` only; refresh token |

1. The app opens `/oauth/authorize` in a browser sheet with `response_type=code`, `client_id`, `redirect_uri`,
   `code_challenge` (unpadded base64url of the SHA-256 of a verifier of 43 to 128 characters),
   `code_challenge_method=S256`, `state` and `device_name`, the name the device is listed under (up to 60
   characters, e.g. `MacBook`). The page needs a signed-in session, so the user signs in with their passkey
   first, then confirms; only the budget owner and the active participants of the Kasse can (ADR 0033).
2. Abakus redirects to the redirect URI with `code`, `state` and `iss` (the issuer, RFC 9207), or with `error`
   (`access_denied` when cancelled or refused, `invalid_request`, `unsupported_response_type`). An unknown client or
   another redirect URI gets no redirect.
3. The app posts the code to `/oauth/token` as a form: `grant_type=authorization_code`, `client_id`, `code`,
   `code_verifier` and, optionally, `redirect_uri`. A code is single use and lives 60 seconds; a failed exchange
   uses it up and the sign-in starts over.
4. The answer is JSON: `access_token` (valid for `expires_in`, 3600 seconds), `token_type` `Bearer`,
   `refresh_token` (valid for 90 days), `device_id`, the device id the app writes its clocks with, and who the app
   is: `participant_id`, the user's active participant of the Kasse or `null`, and `budget_owner`, whether the user
   owns the budget. The app shows the Kasse with a participant and Finanzen to the budget owner.
   A device stays signed in when its user is archived or no longer owns the budget; it then reads and writes only
   what its user still may, and with neither nothing.
5. Before the access token runs out the app posts `grant_type=refresh_token`, `client_id` and `refresh_token` and
   gets new tokens of both kinds, answered as above; the earlier ones stop working. Each refresh token works once: using one again
   signs the device out, as someone else may hold it. A device whose refresh fails signs in again, as a new device.
6. The app's own sign-out posts `client_id` and `token` (its access or refresh token) to `/oauth/revoke` (RFC 7009),
   which signs the device out and answers 200 for any token, also one that does not hold; another `client_id` gets
   401 with `invalid_client`.

Errors of the token endpoints are JSON `{"error": …}`: `invalid_grant` (400) for a code, verifier or refresh token
that does not hold, `invalid_client` (401), `unsupported_grant_type` and `invalid_request` (400). A user can also
sign their devices out under Einstellungen → Geräte.

## API

Every request carries `Authorization: Bearer <access token>` and `Abakus-Protocol: 1`, the protocol version. Without
a valid token the answer is 401 with `{"error": "invalid_token"}` and a `WWW-Authenticate: Bearer` header: the app
refreshes its tokens, or signs in again once that fails too. A version the server no longer speaks gets 400 with
`{"error": "unsupported_protocol", "supported": [1], "message": …}`, asking to update the app. Apps ignore tables,
columns and answer fields they do not know.

### Sync

`POST /api/sync` with a JSON body of the device's cursor and its pending messages, as in [Messages](#messages):

```json
{"cursor": 41, "messages": [{"table": "transactions", "row_id": "…", "column": "memo", "value": "Wocheneinkauf",
  "clock": "2026-11-02T10:05:00.000Z-0000-<device id>"}]}
```

The server applies the messages in one database transaction, all or none; their clocks must carry the device's id.
It answers with the messages after the cursor that came from other writers, the server included, in order of
arrival, at most 1000 read at a time, and the new cursor:

```json
{"cursor": 57, "messages": [{"table": "…", "row_id": "…", "column": "…", "value": …, "clock": "…"}],
 "more": false, "participant_id": "…", "budget_owner": true}
```

`participant_id` and `budget_owner` say who the device is now, as the token answer does. When they differ from what
the device holds, its user was archived, brought back or no longer owns the budget: the device takes them and loads
a fresh snapshot (below), as the rows it may hold changed.

The ECB rates, which are no messages, come with the answer for a device that converts with them: a request with
`ecb_rates_after`, the last day of the ECB rates the device holds or `null` for none, gets `ecb_rates`, those after
that day, or for `null` or a day before the last twelve months those of the last twelve months with the last one
before them, by currency and day as decimal text: `{"USD": {"2026-11-02": "1.165"}}`. So a device loads them with its first sync after signing in or after an
update, and the new ones as it syncs; it drops them when it adopts a snapshot or signs out. A device of a user who is
no active participant gets none, and a request with ECB rates to send does not wait.

With `more` true the app syncs again at once. Once the answer has come, the pushed messages are stored and the app
drops them from its outbox; a push repeated after a lost answer is harmless. A request without messages that finds
nothing new waits up to 25 seconds for another writer and answers as soon as one writes; the app sends the next
right after, so changes arrive within seconds while it is online. A waiting request of a device signed out
meanwhile answers 401 with `invalid_token` once it wakes, and one whose user was archived meanwhile answers at once,
without messages, naming who the device is now.

A push with a clock more than five minutes ahead of the server's time is refused whole with 400 and
`{"error": "clock_ahead", "clock": …, "server_time": …, "message": …}`: the app asks to set the device's clock.
Any other message the server cannot take, such as one that leaves a row pointing at a row that does not exist,
refuses the push with 400 and `{"error": "invalid_request", "detail": …}`.

### Snapshot

`GET /api/snapshot` answers a device that signs in, or reloads, with every synced row of the user while the user owns
the budget, and of the group while the user is an active participant, tombstones included, and the cursor to sync
after; a table the device gets no rows of is an empty list. For the budget owner the internal group and its Ready to
Assign category are always among them, the server creating them first, so every device has the server's ids:

```json
{"cursor": 57, "tables": {"transactions": [{"id": "…", "fields": {"memo": "Rewe", …},
  "clocks": {"memo": "2026-11-02T10:00:00.000Z-0000-server", …}}], …}}
```

`fields` holds every synced column of the row, `clocks` the clock of each field's value; a field without one has
never been changed through a message, so any message for it is newer.

An app updated to hold tables or columns it ignored so far loads a fresh snapshot at its next sync, as their
messages went past its cursor unread: it adopts the snapshot in place of its rows and keeps its unsent changes in its
outbox, to send them as before. An app signed in before the token answer named who it is refreshes its tokens first.
So the apps took the Kasse's tables and `transactions.kasse_expense_id`.

## Shared cases

`sync/cases/` holds cases every implementation runs: a case's `setup` messages, then each device's messages in
every order, must give the `rows` (the listed columns of each row, as JSON values) and the `budget` figures (per
month and category: `assigned`, `activity`, `available`), and a case of the Kasse the `balances`, each participant's
Kasse balance in cents, which add up to zero. A Kasse case names its `participants` by device (`{"anna": {"id",
"name"}}`): the server has them before the setup and takes each device's messages as its participant's, the setup
as the first one's. A case with `"server_only": true` checks a rule only the
server applies, such as merging names, and the apps leave it out. The Elixir tests run them
(`test/abakus/sync/shared_cases_test.exs`), the Swift tests too (`apple/Tests/AbakusCoreTests/SharedCasesTests.swift`).

`sync/examples/kasse_split.json` holds splits of a Kasse expense, their rotation included, that every writer
computes alike: the shares in cents by participant, or the error a split gives. `sync/examples/kasse_suggestions.json` holds the
category suggestions of an expense's title: the keys of titles, and from a history of expenses the category each
title is suggested, or none. `sync/examples/kasse_settlement.json` holds Kasse balances and their settlement: from
expenses with their live shares, each person's balance and the reimbursements that settle all balances, in their
order. `sync/examples/kasse_conversion.json` holds foreign amounts converted into euro cents, typed rates read
as decimal text and as shown, and the rate of a currency on a day from manual and ECB rates.
`sync/examples/kasse_export.json` holds the Kasse's expenses and their export for several periods, the CSV and the
JSON file byte for byte, which the apps make on the device as the web does. An expense's `created_at` and
`updated_at` in the JSON are the web's timestamps, which do not sync; a device writes the moments of the expense's
first and newest activity entry instead, or `null` without one.
