# FormCheckBridge — Xcode Setup

## Prerequisites
- Apple Developer Program membership ($99/year) — required for HealthKit entitlement
- Xcode 15 or later
- iPhone with Apple Watch paired

## First-time Xcode setup

1. Open `FormCheckBridge.xcodeproj` in Xcode
2. Select the `FormCheckBridge` target → **Signing & Capabilities**
3. Set **Team** to your Apple Developer account
4. Set **Bundle Identifier** to something unique, e.g. `com.yourname.formcheckbridge`
5. Click **+ Capability** and add:
   - **HealthKit** (check both "Health Records" boxes if prompted)
   - **Background Modes** → tick **Audio, AirPlay, and Picture in Picture**
6. Connect your iPhone, select it as the run destination
7. Click **Run (▶)**
8. On first launch, approve the HealthKit permission prompt on your iPhone

## Each workout session

1. Open **FormCheckBridge** on your iPhone — the status screen shows the server address
2. Open Spotify (or any music app) and start your playlist
3. Press Home — FormCheckBridge stays alive in the background via silent audio
4. Start your FormCheck session on Mac as normal

## Troubleshooting

**"companion app not reachable"** in FormCheck logs:
- Make sure both iPhone and Mac are on the same WiFi network
- Make sure FormCheckBridge app is open (not force-quit)

**Heart rate not updating:**
- Apple Watch must be worn and paired to the iPhone running FormCheckBridge
- The first HR sample arrives ~10 s after workout starts

**HealthKit authorization denied:**
- Go to iPhone Settings → Privacy & Security → Health → FormCheckBridge
- Enable all permissions
