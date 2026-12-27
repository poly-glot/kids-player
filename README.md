# Player

An iPhone app that plays MP4 videos stored on the phone, and takes remote commands from a server on the web.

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

Open `http://localhost:9330` for the panel. The app itself connects only to a server with a public HTTPS address: in the app, tap **Offline** and enter that address and the panel password.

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
| `UPLOAD_BUCKET` | none | Cloud Storage bucket mounted at `DATA_DIR`. When set, videos go straight to and from it instead of through the server |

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

The `player` service, its data bucket and the password secret are defined in the `firebase-cloud` repository (`terraform/apps/player.tf`). The password lives in Secret Manager as `player-panel-password` and never appears in Terraform or in this repository. Create the secret and give it a value before the service is first applied:

```sh
terraform apply -target=module.apps.google_secret_manager_secret.player_panel_password
printf '%s' 'choose-one' | gcloud secrets versions add player-panel-password --data-file=-
terraform apply
```

Copy the `player_wif_provider` and `player_gcp_sa_email` outputs into this repository's `WIF_PROVIDER` and `GCP_SA_EMAIL` secrets. Every push to `main` that touches `server/` then builds the image and deploys it (`.github/workflows/deploy-server.yml`).

On Cloud Run the control panel works once you sign in. The iPhone app connects too: enter the site's name, such as `player.junaid.guru`, and the control panel password. The app keeps the password in the iPhone's Keychain. It signs in through the site, then uses the service's own `run.app` address for videos and remote commands, because Firebase Hosting cannot carry WebSockets or long downloads. Cloud Run refuses request and response bodies over 32 MB, so with `UPLOAD_BUCKET` set video bytes never pass through it. The panel sends each video straight to the data bucket and the server then checks it and adds it to the library. The video list the app reads carries a signed link to each file in the bucket, good for one day, and the app fetches it without its session cookie. The panel shows videos through `/api/videos/<id>/preview`, which redirects to the same kind of link. The service account needs `roles/iam.serviceAccountTokenCreator` on itself to sign them. Signing in again is needed after the service has been idle, because sessions are kept in memory.

**Known limit.** Videos download in the background, so they carry on while the iPhone is locked. iOS follows a redirect in a background download before the app can check it. If the server ever redirected a video to another site, that site would receive the session cookie; the app would still refuse the file. The server never redirects the video addresses it gives the app, so this is accepted. Do not add such a redirect. The panel's preview route does redirect, and the app never uses it.

### Downloading from YouTube

The server does not download from YouTube, because YouTube refuses requests from cloud servers. Download on your own computer with the Docker script, then upload the file in the panel:

```sh
tools/youtube/download 'https://youtu.be/dQw4w9WgXcQ'
```

It accepts anything `yt-dlp` does: a link, a video ID, several at once, or extra `yt-dlp` options. Each video is saved as an H.264 MP4 of up to 1080p in `downloads/` in the folder you run it from; set `YOUTUBE_DOWNLOADS` to use another folder. The first run builds a small image with `yt-dlp`, `ffmpeg` and `deno`.

**Updating.** YouTube changes often, and an old `yt-dlp` then stops working. Update it with:

```sh
tools/youtube/download -U
```

The update is kept between runs in the `player-yt-dlp` Docker volume.

**Signing in with cookies.** If YouTube answers "Sign in to confirm you're not a bot", or the video is age-restricted or private, give the script the cookies of a signed-in browser:

1. Sign in to YouTube in a private browser window and open `https://www.youtube.com/robots.txt` in that same tab.
2. Export the cookies for `youtube.com` in Netscape format to a file, for example with the "Get cookies.txt LOCALLY" extension, then close the private window so the browser does not rotate them.
3. Point the script at the file:

```sh
YOUTUBE_COOKIES=~/youtube-cookies.txt tools/youtube/download 'https://youtu.be/dQw4w9WgXcQ'
```

The cookie file gives access to that YouTube account, so keep it out of the repository and delete it when you are done. `--cookies-from-browser` does not work here, because the container cannot see your browser.

Only download videos you have the right to keep a copy of.

Things to know:

- Anyone on your network can watch the videos, because phones do not sign in there. Only the control panel is protected. On a public host name, phones need the panel password.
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
- The test server is for development. It has no authentication and should not be exposed beyond your own network.
- The app connects only to a public web address, such as `player.junaid.guru`, over HTTPS on port 443 unless you enter another, and needs the panel password. IP addresses and `.local` names are refused, so a server on your own network, including the test server, needs a public HTTPS address in front of it.
- Keep the app open while videos download. Locking the phone can stop a sync; sync again to fetch what is missing.
