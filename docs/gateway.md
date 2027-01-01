# Managed gateway access

**Managed sign-in is disabled.** BloodDrive has no managed login, tenant configuration, token reader or managed HTTP or WebSocket transport. The [offline policy](../src/gateway.blood) checks synthetic identity and transport evidence. Upstream support for a route does not establish access for any particular tenant, role, user or model.

The [Custom gateway (Chat Completions)](agents.md#choose-voice-and-planner) planner sends text to a trusted HTTPS endpoint using its own key. The built-in Amazon Bedrock planner and the Azure and OpenAI transcription options have separate, fixed address formats. Selecting one of these options does not enable a managed account. Keys go in the secure fields in Settings. With **Remember in Keychain** checked, **Save** stores the selected pair in the local Keychain. Keep credentials and login codes out of the bar. A signed-in client handles its own authentication.

## What a deployment must establish

A future deployment would need an administrator-approved BloodDrive sign-in flow or identity broker and a separate, private per-user policy. Keep all deployment data outside the checkout, app bundle, test fixtures and shared settings. This project ships no client registration or tenant defaults.

- **Identity.** Require the approved issuer, exact inference audience, tenant, user and role. The broker must validate the session, its validity interval and any revocation before providing a decision. Never borrow a CLI client ID, dashboard cookie, another user's session or a shared account. Keep credentials in the approved native broker. Blood sees only run-local references and monotonic deadlines.
- **Route.** Select one exact destination, model and set of allowed capabilities per role. The prototype builds the endpoint from a lowercase DNS hostname and one of the route shapes below. It accepts no port override, arbitrary path, redirect or extra query. Validate the actual request and observed destination against this pin. Require the requested and resolved model separately and reject missing or different IDs.
- **Lifetime.** Recheck on each send and callback. Expire at the earliest identity, probe or socket deadline. A new account, tenant, token, policy, socket or provider selection invalidates earlier proof. Renew through the broker with a fresh generation and repeat probes. A Stop, disconnect, lock or revocation must close streams, discard queued data and fence late callbacks. Never replay pending writes.
- **Permissions.** Each requested capability needs both role permission and current evidence from that route. An HTTP success or socket upgrade alone cannot establish image, audio, tool or cancellation support. Even a verified capability requires separate local consent and remaining budget for media. This prototype rejects video. Tool proposals still require local validation and review.
- **Denial.** Keep drafts and typed help local. Report the first reason once, such as “Gateway access expired. Reconnect through your organization.” Avoid repeated prompts, silent retries, model substitution and fallback to another provider.

The Mac connection layer gives Blood a single generation number for the voice and planner pair. Save, disconnect and automatic selection advance it, even if a Save retains the same provider. Cancel leaves it unchanged. An unavailable or exhausted generation provides no route authority. This value alone cannot establish user identity.

## Offline checks

Run from the checkout with the Blood compiler selected as described in [Contributing](../CONTRIBUTING.md).

```sh
"$BLOOD" test --offline --engine vm -k gateway
bash qa/connections.sh --build-only
```

The Blood tests use an invented hostname under `.invalid`, run-local identifiers and synthetic receipts. They exercise denial, missing or changed models, stale identity, time limits, destination changes and independent capability checks. The second command only compiles the Mac fixture. On a suitable logged-in test Mac, `bash qa/connections.sh` also runs the offscreen panel against substitutes for client discovery, system links and the clipboard.

## Staging acceptance plan

These are future checks. Run only with explicit authorization for a staging tenant, the specific test users, destinations, generated inputs and spend. Establish an admin-side view of user attribution, denials, usage and retention first. Use two test users with different allowed routes and an explicit denied case. Check each user's result against the administrator's record, including which route and model actually handled each request.

| Route | Independent evidence required |
| --- | --- |
| HTTPS `/v1/responses` | Send fixed generated text, then a generated color target in a separate approved image request. Verify the returned value and both model IDs. Confirm a text-only role cannot send the image. |
| HTTPS `/v1/chat/completions` | Verify the chat format, identity and generated text separately. A successful Responses test confers no chat access. |
| WSS `/v1/realtime?model=<approved-model>` | Confirm the authenticated upgrade, socket identity and negotiated model. Test generated PCM input and expected output, a generated still and its recognized color, one inert tool proposal and its correlated result, then cancellation and rejection of late events. Record each result separately. |

Repeat with a denied role, missing model, wrong audience, changed tenant, expired credentials, failed upgrade after HTTP success, replaced socket and unexpected destination. Require zero unapproved transmissions and no fallback. Confirm held data is discarded on expiry and Stop. Refuse promotion if any check is missing or inconclusive.

Use run-local IDs, capability names, result codes, timing and approved model labels in the restricted test report. Verify administrator-side request, media and transcript logging against the approved retention policy. Exclude tokens, cookies, account identifiers, tenant addresses, prompts, responses and media from evidence and version control.
