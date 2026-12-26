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

With Docker, a password is required because the panel cannot tell which computer you are on. Keep it in a file instead of typing it into the command:

```sh
cd server
printf 'PANEL_PASSWORD=%s\n' 'choose-one' > .env
docker build -t player-server .
docker run -d --name player --restart unless-stopped -p 9330:9330 \
  -v player-data:/data --env-file .env -e SERVER_NAME='Studio Mac' player-server
```

In Docker the panel shows the container's address. Enter your computer's own address in the app instead.

### Running on Cloud Run

The `player` service, the `player-import` job, their data bucket and the password secret are defined in the `firebase-cloud` repository (`terraform/apps/player.tf`). The password lives in Secret Manager as `player-panel-password` and never appears in Terraform or in this repository. Create the secret and give it a value before the service is first applied:

```sh
terraform apply -target=module.apps.google_secret_manager_secret.player_panel_password
printf '%s' 'choose-one' | gcloud secrets versions add player-panel-password --data-file=-
terraform apply
```

Copy the `player_wif_provider` and `player_gcp_sa_email` outputs into this repository's `WIF_PROVIDER` and `GCP_SA_EMAIL` secrets. Every push to `main` that touches `server/` then builds the image and deploys it to the service and the job (`.github/workflows/deploy-server.yml`).

Each YouTube import runs as its own execution of the `player-import` job, so it keeps going when the panel is closed or the service scales to zero. The job runs `PlayerServer import <video id>`, downloads to its own scratch space and leaves the finished video in `imports/` in the bucket. The service looks there every few seconds, and when it starts, and moves what it finds into the library. Without `IMPORT_JOB` set, as in Docker on your own computer, the server does the download itself.

On Cloud Run the control panel and YouTube import work once you sign in. The iPhone app cannot use it yet: the app only connects to addresses on your own network, and the phone routes refuse any other host name unless the request comes from a signed-in panel. Uploads from the panel are limited to 32 MB there, so use YouTube import for anything larger. Signing in again is needed after the service has been idle, because sessions are kept in memory.

### Importing from YouTube

In the panel, paste a YouTube link or an 11-character video ID under **Videos** and choose **Import**. Watch, share (`youtu.be`), embed, Shorts, live and YouTube Kids links all work, and so does a pasted `<iframe>` embed snippet. The server downloads the video as an H.264 MP4 of up to 1080p, keeps YouTube's thumbnail for the panel, and adds it to the list when it is ready. `MAX_UPLOAD_MB` applies here too.

The Docker image includes `ffmpeg` and a pinned `yt-dlp` (`YT_DLP_VERSION` in `server/Dockerfile`; raise it when YouTube downloads start failing). Without Docker, install both on the computer that runs the server. Only import videos you have the right to keep a copy of.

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

The phone sends `hello` when it connects. Errors use one of: `bad_request`, `unknown_video`, `not_in_profile`, `empty_playlist`, `unknown_profile`, `no_video`, `sync_failed`, `download_failed`, `playback_failed`, `superseded` (a newer choice replaced this one).

The server's `/info` and `/videos` routes and `/media/<file>.mp4` (with Range support) are how the app finds the server and gets its list and files.

## Limits

- Remote commands work only while the app is open. iOS stops apps in the background, so the phone cannot be controlled when the app is closed or suspended.
- The first time the app looks for the server on your network, iOS asks for local network permission. Allow it, or the app cannot find the server.
- The phone and the server must be on the same network, and the server must not be blocked by a firewall on port 9330.
- The test server is for development. It has no authentication and should not be exposed beyond your own network.
- The server address must be an IP address such as 192.168.1.20, or a `.local` name. The app refuses other names, such as `nas.lan`.
- Keep the app open while videos download. Locking the phone can stop a sync; sync again to fetch what is missing.
