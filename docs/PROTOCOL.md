# Server protocol

What a server must do to receive the pendant's audio from this app. The app knows no server in
particular: any server that implements this document works with it. Nexus is the first
implementation.

The protocol has a **base**, which every server implements, and **additions**, which a server
declares when it supports them. A server that implements only the base receives the
conversations and nothing else; each addition turns on one more feature in the app.

| Part | Required | What the app gains |
|---|---|---|
| [Base: the audio stream](#base-the-audio-stream) | Yes | Conversations reach the server while you talk |
| [`Hello`](#hello) | No, recommended | The app knows the version and the additions, and takes the server's rules |
| [`submission`](#submission-results-back) | No | Transcripts come back to the phone |
| [`delete`](#delete) | No | A conversation can be deleted on the server from the phone |
| [`offline`](#offline-the-pendants-memory) | No | Audio recorded away from the phone reaches the server |
| [`mark`](#mark-bookmarks) | No | Bookmarks are used by the server, not only kept on the phone |

Protocol version: **1**. Additions never break the base: a server that ignores them keeps
working. A change that would break a working server or app makes a version 2.

## Conventions

- **Transport**: HTTPS and WSS only. The user types the server's name; the paths below are part
  of the protocol.
- **Authentication**: one token per user, created on the server for the pendant, sent as
  `Authorization: Bearer <token>`. For the WebSocket the server may also accept `?token=` (the
  Omi app's form); the app always uses the header, since proxies log URLs. The token reaches
  only what it created: a server never lets it read anything else.
- **Times**: ISO 8601 in UTC, as `2026-11-30T15:02:11Z`; fractions of a second are allowed.
- **JSON**: an unknown field is ignored, and so is a text message of an unknown `type`, on both
  sides. That is what lets either side add something without breaking the other.

## Base: the audio stream

One WebSocket connection carries one conversation.

| Item | Value |
|---|---|
| Endpoint | `GET /api/audio-stream/ws`, upgraded to a WebSocket |
| Query | `language`: ISO 639-1 code of the speech, optional |
| Audio | Binary messages of PCM s16le, mono, 16 kHz, in pieces of any length (the app sends half a second) |
| End | Text message `{"type":"CloseStream"}`: the conversation is over |
| Interruption | A connection that drops without `CloseStream` leaves the conversation interrupted. If a new connection opens within the server's grace (Nexus: 120 s), it continues the same conversation; after it, the conversation is closed at the last audio |
| Silence | The app sends a WebSocket ping every 20 s while the pendant is silent: some proxies close a connection after about 100 s without traffic |

The server answers the upgrade with:

| Answer | The app understands |
|---|---|
| 101 | Connected |
| 401 or 403 | Token rejected |
| No answer, or 5xx | Server unreachable: the app retries, keeping the audio on the phone |
| Anything else | Not a server of this protocol |

What the server does with a conversation (keep it, transcribe it, drop one that is too short) is
up to it.

**Connection test**: the app's Prova opens a connection and closes it without `CloseStream`, and
never while a conversation is open, since opening would continue an interrupted conversation and
`CloseStream` would end it. A server should not record anything for a connection with no audio.

## Hello

Right after the upgrade the server may introduce itself with a text message:

```json
{
  "type": "Hello",
  "protocol": 1,
  "features": ["submission", "delete", "offline"],
  "resume_grace": 120,
  "offline_url": "/api/audio-stream/offline",
  "offline_max_seconds": 1800
}
```

| Field | Meaning |
|---|---|
| `protocol` | The version of this protocol the server speaks |
| `features` | The additions it supports, by name. The app offers a feature only when it is listed |
| `resume_grace` | Seconds within which an interrupted conversation continues. The app tells the user and resumes recording by this |
| `offline_url`, `offline_max_seconds` | See [`offline`](#offline-the-pendants-memory) |

A server that sends no `Hello` speaks the base only. The app keeps the last `Hello` of a server
and shows the version in Settings, Server.

## `submission`: results back

The server returns a long-running operation for each conversation (the pattern of
"202 Accepted" with a status resource, AIP-151), so the app can read the transcript when it is
ready. A phone has no address to be called back on: the app asks.

**Announcement**: after the upgrade, after `Hello`, a text message:

```json
{"type": "Submission", "id": "3f2a…", "url": "/api/submissions/3f2a…", "expires_at": "2026-12-30T15:02:11Z"}
```

`url` may be a path or an absolute URL; without it the app uses `/api/submissions/{id}`. A
continued conversation gets the same `id` again. `expires_at` is until when the token may read
and delete it.

**Reading**: `GET <url>` with the same token. Answer `200`:

```json
{
  "id": "3f2a…",
  "status": "done",
  "expires_at": "2026-12-30T15:02:11Z",
  "result": {
    "transcript": {
      "text": "…",
      "language": "it",
      "duration": 287.0,
      "segments": [{"speaker": 0, "start": 0.0, "end": 4.2, "text": "…"}]
    }
  },
  "error": null
}
```

| Field | Meaning |
|---|---|
| `status` | `pending` (still recording or waiting), `running` (being transcribed), `done`, `failed` |
| `result` | Only with `done`. `null` when there was nothing to transcribe (too short) |
| `result.transcript.segments` | Optional. `speaker` is a number from 0 or a label, absent when speakers are not told apart; `start` and `end` are seconds from the start of the conversation. The same fields as the Omi app's segments |
| `result.transcript.text` | The whole text, for a server without segments |
| `error.message` | Only with `failed`: why, in words for the user |

While `pending` or `running` the server may add `Retry-After` (seconds): the app never asks
sooner. Without it the app asks after a minute and then more and more rarely, up to a limit it
keeps in its settings.

| Error | Meaning |
|---|---|
| 401 | Token missing or wrong |
| 404 | Unknown, outside the token's reach, or past `expires_at`: the same answer for all three, so a token learns nothing |
| 5xx | Try again later |

## `delete`

`DELETE <url>` of a submission, same token. For a user who recorded something that should not
exist: the server deletes the audio and the transcript for real, not only hides them.

| Answer | Meaning |
|---|---|
| 204 | Deleted, also when it already was (the app may repeat a request whose answer was lost) |
| 404 | Unknown, out of reach or expired: the app removes the conversation from the phone and says so |
| 409 with `Retry-After` | Still closing: the app waits and asks again, for at most a minute |
| 409 without `Retry-After` | Still being recorded |
| 401 | Token |

The app always offers, next to it, removing the conversation from the phone only.

## `offline`: the pendant's memory

Away from the phone, the pendant records to its own memory (firmware 3.0.21: only while
disconnected, so this audio never repeats the stream). When it comes back the app downloads it,
deletes what was recorded while the app was paused, and uploads the rest in pieces.

**Upload**: `POST <offline_url>` (default `/api/audio-stream/offline`), same token, with:

- `Idempotency-Key: <pendant>:<epoch of the first packet>:<seq_first>-<seq_last>`, which
  identifies the piece. The server removes duplicates by this key, not by content.
- `Content-Type: multipart/form-data` with two parts:
  - `metadata`, `application/json`:

    ```json
    {
      "device": "8B1F…",
      "seq_first": 1200,
      "seq_last": 1830,
      "started_at": "2026-11-30T15:02:11Z",
      "ended_at": "2026-11-30T15:09:40Z",
      "spans": [
        {"at": "2026-11-30T15:02:11Z", "frames": 812},
        {"at": "2026-11-30T15:03:40Z", "frames": 1404}
      ],
      "continues": "3f2a…",
      "language": "it"
    }
    ```

  - `audio`, `audio/ogg`: Ogg Opus, 16 kHz mono, 20 ms frames.

The pendant stops writing in silence. `spans` are the continuous runs, one after the other in
the Ogg file without the silences between them: each starts at `at` and lasts `frames` × 20 ms.
The server puts the silences back, so that the times in the transcript are the real ones.

`continues`, when present, is the submission of the conversation the piece fills: the pendant
went away while recording and this is what it recorded meanwhile. The server places the audio
inside that conversation at its time (transcribing it again if needed). If it cannot, the
submission is malformed, expired, deleted or failed, it makes a new conversation instead: the
upload never fails for this.

**Answer**: `201` for a new piece, `200` for a key already received, with the same body as then:

```json
{"type": "Submission", "id": "3f2a…", "url": "/api/submissions/3f2a…", "expires_at": "…", "continued": true}
```

`continued` is `true` when the piece went into the conversation it continues. The app then reads
the transcript as for any conversation. The server answers at once and may place the audio later:
a conversation already transcribed goes back to `running` until its new transcript is ready, with
the same submission id.

A key already received gets the same answer as the first time, even if the user has since deleted
the conversation: the answer names the old submission, which then reads as 404. Sending a piece
again never brings a deleted conversation back.

| Error | Meaning | The app |
|---|---|---|
| 401 | Token | Waits and tries again |
| 409 | The same key is still being processed | Tries again after `Retry-After` |
| 411 | No `Content-Length` | (the app always sends it) |
| 413 | Piece too long: over `offline_max_seconds` in real time (`ended_at - started_at`) or in audio (frames × 20 ms), or a body over the server's size limit (Nexus: 32 MB) | Keeps it as refused, for the user to delete |
| 422 | Malformed, with the reason in `{"error": {"message": …}}`: missing or too long key (over 255 characters), the same key with different metadata, an Ogg that is not Opus or whose length differs from the spans by more than a second, a time without a zone, `ended_at` not after `started_at`, `seq_last` before `seq_first`, a span outside `[started_at, ended_at]` (with a second of tolerance) | Keeps it as refused, for the user to delete |

A refused key is free again: the same piece, corrected, can be sent with it. The app keeps each
piece on the phone until it gets `200` or `201`, and cuts pieces a second under the limit.

## `mark`: bookmarks

While a conversation is open, the app sends a text message when the user marks a moment:

```json
{"type": "Mark", "at": "2026-11-30T15:04:02.250Z"}
```

Every server receives it and may ignore it. A server that uses it, for example to show the
moment in the transcript, declares `mark`; the app then tells the user that the server receives
bookmarks.

## For implementers

1. Accept the WebSocket, the token, the PCM audio and `CloseStream`: the app works.
2. Send `Hello` with `protocol: 1` and the additions you implement.
3. Add `submission` to give transcripts back, then `delete`, then `offline`, in any order:
   each stands alone.

The app's side of each item is in `ARCHITECTURE.md`; the reasons are in `DECISIONS.md`.
