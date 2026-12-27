# Backend contract (iOS, Android and Supabase)

The single source of truth for anything that crosses the network. If code and
this file disagree, one of them is a bug: fix both in the same change.

## Identity

- Free tier: no account, no network calls.
- Pro: **anonymous** Supabase identity, created silently on purchase or restore with
  `POST /auth/v1/signup` and an empty JSON body (GoTrue anonymous sign-in). No email or Apple ID.
- Pro+: the same anonymous identity works for AI. Cross-device sync needs a durable identity:
  Sign in with Apple (iOS) or Google (Android) via `POST /auth/v1/token?grant_type=id_token`.
- After any identity change, the client re-sends its purchase to `verify-purchase`.
- A trigger on `auth.users` creates the `public.users` row. Clients never insert or update `public.users`.
- Every request sends `apikey: <anon key>` and `Authorization: Bearer <user JWT>`. The anon key is never a Bearer token.
- Clients refresh with `POST /auth/v1/token?grant_type=refresh_token`, one refresh in flight at a time.
  Only a definitive 400/401 from the refresh endpoint signs the user out. Being offline never does.

## Entitlements

`POST /functions/v1/verify-purchase` (user JWT required)

Request, one of:

    {"platform": "apple", "signed_transaction": "<StoreKit 2 JWS>"}
    {"platform": "google", "product_id": "<id>", "purchase_token": "<token>"}

The Android app always sets `obfuscatedAccountId`; the server logs a missing or different one but accepts it, because restores and Play resubscriptions can carry an old one. Holding the token is the proof. No purchase: tier `free`, status `expired`, `expires_at` null.

Response 200: `{"tier": "free|pro|pro_plus", "status": "active|grace_period|expired|revoked", "expires_at": "<ISO 8601>|null"}`

- iOS sets `appAccountToken` (stable Keychain UUID) on purchase. Android signs in anonymously first, then sets `obfuscatedAccountId` to the Supabase user id.
- A purchase belongs to one user at a time. A newer verified presentation moves it (reinstall, sign-in).
- Apple Family Sharing (`inAppOwnershipType` `FAMILY_SHARED`): each family member who presents the shared transaction gets an entitlement of their own, and it never moves the purchaser's. Shared notifications update every member; the purchaser's own do not. Clients send the same request as for their own purchase.
- `subscription-webhook` (Apple) and `play-rtdn-webhook` (Google) keep the state current.
- SQL `has_entitlement(uid, min_tier)` is the only entitlement check; it considers tier, status and expiry.

## AI

`POST /functions/v1/extract-commitments`, Pro and above. Request `{"text": "...", "reference_date": "yyyy-MM-dd", "time_zone": "Europe/Berlin"}`.

- `reference_date` (optional): the screenshot's date in the user's local calendar. Relative deadlines ("Friday", "tomorrow") resolve against it. Rejected if more than two days after the server's UTC date, or before 2000.
- `time_zone` (optional): the device's IANA time zone identifier (`TimeZone.current.identifier`). Without `reference_date`, today's date in this zone is used.
- Both missing or `null`: today's date in UTC, as before. An invalid value is a 400 `invalid_request` with `fields.reference_date` or `fields.time_zone`.

Response 200:

    {"commitments": [{"text": "...", "made_by": "...", "type": "...", "deadline": "yyyy-MM-dd"|null,
                      "dollar_amount": 0.0|null, "confidence": 1-10, "reasoning": "..."}],
     "rejected": [...]}

`POST /functions/v1/generate-dispute-summary`, Pro+ only. Response `{"summary": "..."}`.

Errors, all functions: JSON `{"error": "<code>"}` where code is one of
`unauthorized` 401, `subscription_required` 403, `invalid_request` 400, `rate_limited` 429 (with `Retry-After`),
`ai_unavailable` 502, `model_output_invalid` 422, `internal` 500, `not_found` 404, `method_not_allowed` 405. `invalid_request` may add `fields`. A 200 with no commitments means the model found none; a failure is never a 200.
Commitments in the response also carry `made_to` and `category`. Dispute requests send `source` as `share_sheet` (snake case), ISO dates and at most 100 items.
Client timeouts: at least 60 s for extract, 130 s for dispute.
Clients keep the item queued and retry on 401 (after one refresh), 429, 5xx and network errors.
`model_output_invalid` 422 means the model answered but unusably (invalid output, refusal, truncation): it is final, like any other 4xx. Do not retry it automatically; offer to save the item without AI. `ai_unavailable` 502 is the AI service being unreachable or misconfigured, and is retried.

## Sync (Pro+)

PostgREST: `/rest/v1/commitments` and `/rest/v1/entities`.

- Push: `POST ...?on_conflict=id` with a JSON array and `Prefer: resolution=merge-duplicates,return=representation`.
  `user_id` defaults to `auth.uid()` and is omitted. Every nullable column is sent explicitly, `null` included,
  so clearing a field propagates. Ids are lowercase UUIDs created on the client and preserved everywhere.
- Timestamps are ISO 8601 UTC. `confidence` is 0-10. `status`: `pending|fulfilled|overdue|disputed|dismissed`.
  `source`: `auto|share_sheet|manual`. Other enum values are listed by the CHECK constraints in the migrations.
- `updated_at` is stamped by the server. After a push the client stores the returned `updated_at` as `last_synced_at`
  and clears its dirty flag only if the row has not been edited since it was sent.
- Pull: `updated_at=gt.<cursor - 60s>&order=updated_at,id&limit=500`, paged, `deleted_at` rows included. The cursor advances only when a page is fully merged.
  Apply the 60 s overlap once, at the start of a pull; page within a pull by keyset or offset, or paging can loop.
- A push without Pro+ returns 403. `workflow_id` stays null unless that workflow was pushed to `custom_workflows` first. Entity names can repeat; group by name.
- Conflict rule: a clean local row takes the remote version. A dirty local row is kept if its local `updatedAt` is newer than the remote `updated_at`, otherwise remote wins.
- Deletes are tombstones, sent separately from upserts: `PATCH ...?id=in.(<ids>)` with `{"deleted_at": "<now>"}`. The server stamps its own time. This works after a subscription lapses, when upserts return 403.
- Purged rows: after pulling rows, never before, call `GET /rest/v1/purged_ids?kind=in.(commitments,entities)&deleted_at=gt.<cursor - 60s>&select=kind,id,deleted_at&order=deleted_at,id&limit=500`
  with the cursor from before this pull, and delete those ids locally. An id that was pushed but is missing from the response was purged too: delete it locally.
- 409 with `"message": "id_taken"` (code `PT409`): give the row named in `details` a new id and resend the batch.
- An id belongs to one account forever, and a purged id is never accepted again. When a different account signs in on a device, rows it keeps get new ids before they are pushed. Remote tombstones delete locally. A deleted row is never resurrected.
- Marking dirty is part of every local create, edit, status change and delete while the tier is Pro+; on first sync, all existing rows are dirty.

## Devices and account

Fixtures for every shape above: `supabase/functions/_shared/fixtures/`. Client tests decode the same files.

- `POST /rest/v1/rpc/register_device_token` `{"p_token": "...", "p_platform": "ios|android"}`. Only iOS receives silent pushes, so Android does not register.
- `send-silent-push` wakes a device only when a synced row of its account changed or was purged since its last push, on its first run, after it changes account, and at least once a day. APNs `410 Unregistered` and `400 BadDeviceToken` remove the token; BadDeviceToken only in a run that reached some other device, so a wrong `APNS_ENVIRONMENT` removes nothing.
- `DELETE /functions/v1/delete-account`: 200 `{"deleted": true}` only when every row and the auth user are gone; otherwise 500 and the client keeps local data.
  Optional body `{"apple_authorization_code": "..."}`: a fresh code from Sign in with Apple, needed to revoke the Apple token.
