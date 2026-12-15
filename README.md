# YouTube Live Studio (macOS, live-only)

A lightweight macOS (Apple Silicon) SwiftUI app focused only on **YouTube Live**:
- Sign in with Google (YouTube account)
- Open a live room
- Create a new broadcast (title/description/privacy/latency)
- Get RTMPS ingest URL/key from YouTube API
- Configure capture input/output settings
- Go live / End stream

> Status: **MVP in progress**. Google OAuth + YouTube Live API flow is wired. The RTMPS capture/encode streaming engine is still a placeholder.

## Requirements
- macOS 14+ (Apple Silicon)
- Xcode 15/16+
- A Google Cloud project with **YouTube Data API v3** enabled

## Local setup
1. Open `Youtube Live Studio.xcodeproj` in Xcode.
2. In target **Youtube Live Studio** → **Signing & Capabilities**:
   - Select your Team
   - Keep **App Sandbox** enabled
   - Ensure **Outgoing Connections (Client)**, **Camera**, **Audio Input** are enabled
3. Create a Google OAuth client:
   - Google Cloud Console → APIs & Services → Credentials
   - Create OAuth client ID → **Desktop app**
   - Enable **YouTube Data API v3**
4. Configure local secrets (do not commit):
   ```bash
   cp "Youtube Live Studio/Secrets.example.plist" "Youtube Live Studio/Secrets.plist"
   ```
   Edit `Secrets.plist` and set:
   - `GOOGLE_CLIENT_ID`
   - `GOOGLE_CLIENT_SECRET` (if provided)
5. In Xcode, add `Secrets.plist` to the app target (so it is bundled for local config), or keep it local as needed.
6. Build and run (**⌘R**).

## Notes
- **No secrets in git**: OAuth tokens are stored in macOS Keychain; `Secrets.plist` is gitignored.
- **Public use ("anyone can log in")** requires the OAuth consent screen to be configured for external users. YouTube scopes may require Google verification before non-test users can sign in.
- **Capture card**: 1080p60 UVC capture cards should appear as camera/audio devices via AVFoundation.
- **Streaming engine (TODO)**: AVFoundation capture → H.264/AAC encode → RTMPS ingest (YouTube). This is the main remaining implementation.

## Build
```bash
xcodebuild -project "Youtube Live Studio.xcodeproj" -scheme "Youtube Live Studio" -configuration Debug -destination 'platform=macOS' build CODE_SIGNING_ALLOWED=NO
```
