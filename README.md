# kids-player

kids-player is a video player for children on an iPhone. A parent puts MP4 files on their own server, the phone downloads them and plays them offline, and each child can have a profile with its own playlist. The parent can control what's playing from a web control panel.

In this demo the iPhone app is on the left and the control panel is on the right. The panel drives the phone: you can watch it upload a video, send it to the phone, play it, skip through it and switch profile.

![Demo of kids-player: an iPhone on the left follows what is clicked in the web control panel on the right](docs/demo.gif)

## What it does

- Plays videos saved on the iPhone, so they work without a connection once downloaded.
- Keeps a playlist and a repeat setting for each profile. It starts with two, Kids and Me.
- Keeps the sound playing when the app is in the background, with controls on the lock screen.
- Lets you upload, rename and delete videos in the control panel.
- Lets you play, pause, seek, load a video, switch profile and sync the phone from the panel.

## Quick start

You need Xcode, an iPhone with iOS 17 or later, and a public HTTPS address for your server. The app refuses IP addresses and `.local` names.

1. **Run the server** and put that HTTPS address in front of it:

   ```sh
   cd server
   PANEL_PASSWORD='choose-one' swift run -c release PlayerServer serve --env production
   ```

   Open `http://localhost:9330` on that computer and upload a video or two.

2. **Build the app.** Open `Player.xcodeproj` in Xcode, choose your team under Signing & Capabilities, and press Run with your iPhone selected.
3. **Connect.** In the app, double-tap **Offline**, enter the address and the panel password, then tap **Sync video list**. Add the videos to a profile in **Profiles**, which you open by double-tapping the profile name.

The profile name and **Offline** at the top of the screen need a double tap, so a child does not open them by accident. During playback the controls stay on screen for 30 seconds.

## Run the server

The server keeps your videos, sends them to the phones and hosts the control panel. It lives in `server/` and needs Xcode's Swift tools and nothing else.

```sh
cd server
PANEL_PASSWORD='choose-one' swift run -c release PlayerServer serve --env production
```

Open `http://localhost:9330` for the panel. The app itself connects only to a server with a public HTTPS address: in the app, double-tap **Offline** and enter that address and the panel password.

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
| `UPLOAD_BUCKET` | none | Cloud Storage bucket that keeps the videos and their list instead of `DATA_DIR`. See [Keeping videos in a bucket](#keeping-videos-in-a-bucket) |
| `GOOGLE_FEDERATION_AUDIENCE` | none | Workload identity provider to sign in to Google through, as `//iam.googleapis.com/projects/…/providers/…`. Set it when the server runs outside Google Cloud |
| `GOOGLE_FEDERATION_TOKEN_FILE` | none | File with the Kubernetes token to exchange. Required with the audience |
| `GOOGLE_SIGNER_EMAIL` | none | Service account that signs the links to the videos. Required with the audience |

With Docker, a password is required because the panel cannot tell which computer you are on. Keep it in a file instead of typing it into the command:

```sh
cd server
printf 'PANEL_PASSWORD=%s\n' 'choose-one' > .env
docker build -t player-server .
docker run -d --name player --restart unless-stopped -p 9330:9330 \
  -v player-data:/data --env-file .env -e SERVER_NAME='Studio Mac' player-server
```

In Docker the panel shows the container's address. Enter your computer's own address in the app instead.

### Keeping videos in a bucket

With `UPLOAD_BUCKET` set, the bucket holds `videos.json`, `media/` and `uploads/`, and the server reaches them through the Cloud Storage API. `DATA_DIR` then only needs to be an empty writable folder with room for the largest upload, because the server copies each new video there to check it.

- **The list in the bucket is the source of truth.** The server reads `videos.json` when it starts and writes it back on every change. It starts with an empty list only when the bucket has no `videos.json`. Any other failure stops it, because its next change would overwrite the real list.
- **Run one server per bucket.** A second one would overwrite the first one's changes with its own copy of the list.
- **Clear `uploads/` with a lifecycle rule,** for example after one day. The server removes an upload once it becomes a video, and leaves refused and abandoned ones to the rule.
- The server's identity needs `roles/storage.objectUser` on the bucket and `roles/iam.serviceAccountTokenCreator` on the service account that signs the links. That service account needs to be able to read the bucket.

On Google Cloud the server signs in as the service account it runs as. On a Kubernetes cluster elsewhere, set the three `GOOGLE_` variables: the server exchanges the projected token for a Google one and uses it directly, so give the two roles to the cluster's federated identity. The bucket needs uniform bucket-level access for that. `.github/workflows/publish-server.yml` publishes an arm64 image to `ghcr.io/poly-glot/kids-player-server`.

### Running on Cloud Run

The deployment needs these:

- A Cloud Run service built from `server/`, open to the internet because the app signs in with the panel password. Run one instance of it, as sessions and connected phones are kept in memory.
- A Cloud Storage bucket named in `UPLOAD_BUCKET`.
- `PANEL_PASSWORD` supplied from Secret Manager.
- The service account holding `roles/iam.serviceAccountTokenCreator` on itself, to sign links to the videos.

To deploy from GitHub Actions with `.github/workflows/deploy-server.yml`, set these on your repository:

| Name | Kind | Meaning |
| --- | --- | --- |
| `WIF_PROVIDER` | secret | Workload Identity Federation provider the workflow signs in with |
| `GCP_SA_EMAIL` | secret | Service account the workflow signs in as |
| `GCP_PROJECT_ID` | variable | Your project. The workflow skips itself when this is unset |
| `AR_REPO` | variable | Artifact Registry repository for the image |
| `CLOUD_RUN_SERVICE` | variable, optional | Service name, `player` by default |
| `GCP_REGION` | variable, optional | Region, `europe-west2` by default |

After that, every push to `main` that touches `server/` builds the image and deploys it.

On Cloud Run the control panel works once you sign in. The iPhone app connects too: enter the site's name, such as `player.example.com`, and the control panel password. The app keeps the password in the iPhone's Keychain. It signs in through the site, then uses the service's own `run.app` address for videos and remote commands, because Firebase Hosting cannot carry WebSockets or long downloads. Cloud Run refuses request and response bodies over 32 MB, so with `UPLOAD_BUCKET` set video bytes never pass through it. The panel sends each video straight to the bucket and the server then checks it and adds it to the library. The video list the app reads carries a signed link to each file in the bucket, good for one day, and the app fetches it without its session cookie. The panel shows videos through `/api/videos/<id>/preview`, which redirects to the same kind of link. The service account needs `roles/iam.serviceAccountTokenCreator` on itself to sign them. Signing in again is needed after the service has been idle, because sessions are kept in memory.

**Known limit.** Videos download in the background, so they carry on while the iPhone is locked. iOS follows a redirect in a background download before the app can check it. If the server ever redirected a video to another site, that site would receive the session cookie; the app would still refuse the file. The server never redirects the video addresses it gives the app, so this is accepted. Do not add such a redirect. The panel's preview route does redirect, and the app never uses it.

### Downloading from YouTube

The server does not download from YouTube, so bring your own MP4s. `tools/youtube/download` is a thin Docker wrapper around `yt-dlp` that saves H.264 MP4s of up to 1080p to `downloads/`:

```sh
tools/youtube/download 'https://youtu.be/VIDEO_ID'
```

Set `YOUTUBE_DOWNLOADS` to use another folder, and run `tools/youtube/download -U` to update `yt-dlp`. Only download videos you have the right to keep a copy of.

### Things to know

- Anyone on your network can watch the videos, because phones do not sign in there. Only the control panel is protected. On a public host name, phones need the panel password.
- The panel uses plain HTTP. To use it outside your home network, put it behind an HTTPS proxy.
- Restarting the server signs everyone out of the panel.
- New videos reach a phone when it syncs. Add them to a profile's playlist on the phone.
- Deleting a video on the server does not delete it from phones.

### Tests and layout

Run the tests with `swift test` and `npm test` in `server/`. `npm test` needs Node 24 and installs nothing. Pull requests run the server tests in CI (`.github/workflows/server.yml`).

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

The commands you can type at its prompt, and the messages it sends to the app, are in [docs/protocol.md](docs/protocol.md).

## Limits

- Remote commands work only while the app is open. iOS stops apps in the background, so the phone cannot be controlled when the app is closed or suspended.
- The test server is for development. It has no authentication and should not be exposed beyond your own network.
- The app connects only to a public web address, such as `player.example.com`, over HTTPS on port 443 unless you enter another, and needs the panel password. IP addresses and `.local` names are refused, so a server on your own network, including the test server, needs a public HTTPS address in front of it.
- Keep the app open while videos download. Locking the phone can stop a sync; sync again to fetch what is missing.

## Licence

MIT, see [LICENSE](LICENSE).
