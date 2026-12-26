# Player

An iPhone app that plays MP4 videos stored on the phone, and takes remote commands from a server on your local network.

## Run the app

1. Open `Player.xcodeproj` in Xcode.
2. Select the Player target, go to Signing & Capabilities and choose your team.
3. Choose your iPhone (iOS 17 or later) and press Run.

## Run the server

The server keeps your videos, sends them to the phones and hosts the control panel. It lives in `server/` and needs Xcode's Swift tools and nothing else.

```sh
cd server
PANEL_PASSWORD='choose-one' swift run -c release PlayerServer serve --env production
```

Open `http://localhost:9330`. In the app, tap **Offline** and scan, or enter the address shown on that page.

Without `PANEL_PASSWORD` the panel only opens on the computer the server runs on. Phones can still connect.

| Variable | Default | Meaning |
| --- | --- | --- |
| `PANEL_PASSWORD` | none | Password for the control panel |
| `PORT` | 9330 | Port for phones and the panel |
| `HOST` | 0.0.0.0 | Address to listen on |
| `SERVER_NAME` | computer name | Name shown in the app and the panel |
| `DATA_DIR` | `server/data` | Where videos and their list are kept. Back up this folder |
| `MAX_UPLOAD_MB` | 4096 | Largest video accepted |
| `SECURE_COOKIES` | false | Set to `true` when the panel is served over HTTPS |

With Docker, a password is required because the panel cannot tell which computer you are on:

```sh
cd server
docker build -t player-server .
docker run -d --name player --restart unless-stopped -p 9330:9330 \
  -v player-data:/data -e PANEL_PASSWORD='choose-one' -e SERVER_NAME='Studio Mac' player-server
```

In Docker the panel shows the container's address. Enter your computer's own address in the app instead.

Things to know:

- Anyone on your network can watch the videos, because the phones do not sign in. Only the control panel is protected.
- The panel uses plain HTTP. To use it outside your home network, put it behind an HTTPS proxy.
- Restarting the server signs everyone out of the panel.
- New videos reach a phone when it syncs. Add them to a profile's playlist on the phone.
- Deleting a video on the server does not delete it from phones.

Run the tests with `swift test` and `npm test` in `server/`. `npm test` needs Node 24 and installs nothing.

| Folder | Contents |
| --- | --- |
| `Sources/App/Videos` | Video list, uploads and MP4 checks |
| `Sources/App/Phones` | Phone connections and commands |
| `Sources/App/Panel` | Panel sign-in, API and live updates |
| `Public/core` | API client, live connection, shared state |
| `Public/features` | One folder per part of the panel, with its own script and styles |
| `Public/styles` | Colours, page defaults and shared controls |

## Start the test server

This smaller Node server is for developing the app.

It lives in `tools/test-server` and needs Node 24 and ffmpeg.

```sh
cd tools/test-server
npm install
./make-samples.sh        # creates six sample clips in media/
node server.mjs --port 9330 --name "Studio Mac"
```

Options: `--port` (default 9330), `--name` (shown to the app), `--media` (folder of MP4 files).

The server lists every MP4 in the media folder when it starts. Restart it after adding files.

Run its tests with `npm test`.

## Commands

Type these at the server's prompt:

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

The phone sends `hello` when it connects. Errors use one of: `bad_request`, `unknown_video`, `not_in_profile`, `empty_playlist`, `unknown_profile`, `no_video`, `sync_failed`, `download_failed`, `superseded` (a newer choice replaced this one).

The server's `/info` and `/videos` routes and `/media/<file>.mp4` (with Range support) are how the app finds the server and gets its list and files.

## Limits

- Remote commands work only while the app is open. iOS stops apps in the background, so the phone cannot be controlled when the app is closed or suspended.
- The first time the app looks for the server on your network, iOS asks for local network permission. Allow it, or the app cannot find the server.
- The phone and the server must be on the same network, and the server must not be blocked by a firewall on port 9330.
- The test server is for development. It has no authentication and should not be exposed beyond your own network.
- The server address must be on your local network: an IP address such as 192.168.1.20, or a `.local` name. Public addresses and names such as `nas.lan` are blocked by the app's network settings.
- Keep the app open while videos download. Locking the phone can stop a sync; sync again to fetch what is missing.
