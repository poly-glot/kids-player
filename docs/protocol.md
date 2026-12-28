# Commands and messages

The messages that pass between a server and the app. The prompt and `POST /command` described under Commands belong to the [test server](../README.md#start-the-test-server).

## Commands

Type these at the test server's prompt:

| Command | Effect |
| --- | --- |
| `load <videoId> [position]` | Play a video, optionally from a position in seconds |
| `seek <seconds>` | Jump to a position |
| `play` / `pause` | Resume or pause |
| `next` / `previous` | Change video |
| `profile <profileId>` | Switch profile |
| `repeat one` / `repeat next` | Set the repeat mode |
| `state` | Ask the phone for its current state |
| `sync` | Ask the phone to refresh its list from the server |
| `raw <json>` | Send any JSON message |
| `help` | Show the list |

Scripts can send commands over HTTP. Only loopback addresses are accepted:

```sh
curl -X POST http://127.0.0.1:9330/command \
  -H 'Content-Type: application/json' \
  -d '{"type":"load","videoId":"dunes","position":5}'
```

The reply is the phone's answer for that command, or a 503 when no phone is connected, or a 504 after 5 seconds without a reply.

## Message format

Messages are JSON over a WebSocket at `ws://<server>:9330/remote`. Every command has an `id`. The server adds one if it is missing.

Commands from the server:

```json
{"id": 1, "type": "load", "videoId": "dunes", "position": 12}
{"id": 2, "type": "seek", "position": 3.5}
{"id": 3, "type": "play"}
{"id": 4, "type": "setProfile", "profileId": "kids"}
{"id": 5, "type": "setRepeat", "mode": "one"}
{"id": 6, "type": "getState"}
{"id": 7, "type": "sync"}
```

Types are `load`, `seek`, `play`, `pause`, `next`, `previous`, `setProfile`, `setRepeat`, `getState` and `sync`. The `state` command in the server prompt sends `getState`.

Replies from the phone:

```json
{"type": "hello", "device": "iPhone", "state": {...}}
{"type": "ok", "id": 1}
{"type": "downloading", "id": 7}
{"type": "state", "id": 6, "profileId": "kids", "profiles": [...], "repeat": "next", "videoId": "dunes", "position": 3.5, "duration": 12, "playing": true, "downloaded": ["dunes"]}
{"type": "error", "id": 1, "reason": "unknown_video"}
```

The phone sends `hello` when it connects. Errors use one of: `bad_request`, `unknown_video`, `not_in_profile`, `empty_playlist`, `unknown_profile`, `no_video`, `sync_failed`, `download_failed`, `playback_failed`, `superseded` (a newer choice replaced this one).

The server's `/info` and `/videos` routes and `/media/<file>.mp4` (with Range support) are how the app finds the server and gets its list and files.
