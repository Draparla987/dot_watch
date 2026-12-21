# Private Watch call setup and release

This describes the private Watch target. The iPhone voice path and the legacy
Watch protocol still support create and attach. The private Watch UI now
selects the realtime connection route. The observed service behavior is
undocumented and can change.

## Before a call

Opening the paired app in the foreground can allocate a server resource even
if the user never dials. This costs network traffic and may consume service
capacity. A successful user hangup can make the next reservation eligible.
There is no continuous background polling loop.

- The iPhone can send an encrypted, short-lived hint for an existing grant.
  It identifies a candidate conversation. The Watch checks the grant, Dot
  and thread independently. A missing hint can fall back to discovery.
- When eligible, the Watch prepares the WebRTC offer and sends it with the
  Dot context to `realtime/v1/voice/connections`. A separate room preparation
  request is best effort. Neither operation grants permission to send audio.
- Hold the reservation within the server's expiry. Pause new maintenance
  while the display is dark. On return, check the grant and remaining lifetime,
  and repeat stale identity checks. Never extend a deadline just because the
  Watch woke up. A lost process or a changed account can prevent reuse.

## From Call to voice ready

On a dial, allow system audio setup, fresh identity checks, ticket refresh and
WebRTC transport setup to overlap where possible. The UDP socket waits for
audio activation on the default path. A fresh allocation can proceed directly.
For a held ticket, a 200 refresh retains the connection and a 201 replacement
selects the new peer. Only the selected peer may send
`application.call.bootstrap` on the data channel.

Require both `session.warmed` and `session.started` for the selected call ID
before sending microphone audio. The events may arrive in either order.
A mismatched ID closes the media gate. A transport callback or an incoming
packet alone cannot open it.

## From End to confirmation

Silence local input and playback first. Let system call termination, transport
shutdown and the server stop request progress concurrently once a valid call
target is known. An in-flight allocation must settle so its result can be
released. Retain the recovery journal while release is unresolved.

To improve HTTP reuse on short calls, schedule at most five unauthenticated
`HEAD` requests to the same origin in a ten-second window. The first delay is
2.2 seconds. Later attempts wait 650 ms after a successful response. Stop on
failure or End. These requests are optional and never acknowledge a hangup.

The normal stop uses the existing session. An eligible timeout or stale
connection can trigger one automatic retry on a separate connection. For live
calls only 200 and 204 acknowledge the stop. The specific missing-route 404
is tracked separately. Unknown allocation outcomes require investigation.

## What to check on a Watch

1. Call immediately after launch, then repeat with a prepared ticket. Also
   try a dimmed display and an unavailable iPhone after initial pairing.
2. Check that preparation alone starts no microphone capture. Try ending
   during setup and retrying after a failed release.
3. Compare `tap_call` to `voice_ready` and `tap_end` to `end_confirmed`.
   Check `local_audio_closed` and `server_stop_confirmed` separately. The
   first audible reply can arrive later than voice readiness.
4. Count refresh outcomes, stop transactions and reuse. A reused connection
   can still wait for a slow response. Overlapping stage durations do not add
   up to the total. Share only aggregates, never raw diagnostic files.
