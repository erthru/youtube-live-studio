# YouTube Live Studio (macOS)

Simple macOS app (Apple Silicon) for **YouTube Live** only.

- Sign in with Google (YouTube account)
- Create a new broadcast
- Select capture device + mic
- Set layout/resolution/fps/bitrate
- Go Live / End Stream (RTMPS to YouTube)

## Requirements

- macOS 14+ (Apple Silicon)
- Xcode (Command Line Tools / Xcodebuild)
- [Homebrew](https://brew.sh)
- `ffmpeg`
- Google Cloud project (YouTube Data API v3 + OAuth)

## Setup

### 1. Install ffmpeg

```bash
brew install ffmpeg
```

### 2. Create local secrets file

```bash
cp "Youtube Live Studio/Secrets.example.plist" "Youtube Live Studio/Secrets.plist"
```

Then edit `Youtube Live Studio/Secrets.plist` and fill:

- `GOOGLE_CLIENT_ID`
- `GOOGLE_CLIENT_SECRET`

> `Secrets.plist` is local only (gitignored). Do not commit it.

### 3. Setup Google Cloud Console (YouTube API)

1. Go to [Google Cloud Console](https://console.cloud.google.com/).
2. Create/select a project.
3. Enable **YouTube Data API v3**.
4. Configure **OAuth consent screen**:
   - User type: **External** (for personal testing)
   - Add your Google account as a **Test user** (while app is in Testing mode)
   - Add scopes needed for YouTube access (the app requests YouTube scope)
5. Create OAuth credentials:
   - **APIs & Services > Credentials > Create Credentials > OAuth client ID**
   - Application type: **Desktop app**
6. Copy the Desktop app **Client ID** and **Client Secret** into `Youtube Live Studio/Secrets.plist`.

## Build & Install

Run:

```bash
./build
```

This will build the app and copy it to:

- `/Applications/Youtube Live Studio.app`

(If needed, it may ask for your password to copy into `/Applications`.)

## Run

1. Open **Youtube Live Studio** from **Applications** (or Launchpad).
2. Sign in with Google.
3. Create a broadcast.
4. Select video/audio input, settings, then click **Go Live**.

## Notes

- On first run, macOS may ask for **Camera** and **Microphone** permissions.
- If Google sign-in is blocked, make sure your account is added as a **Test user** in the OAuth consent screen (when app is in Testing mode).
- `ffmpeg` must be installed and available (Homebrew install is recommended).
- The built app bundles your local `Secrets.plist`; do not share the built `.app` publicly.
