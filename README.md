# Thoughts

A note-taking app for iPhone, iPad and Mac that captures thoughts by typing, voice, camera or web page,
organises them on-device, and lets you ask questions about everything you've written.

## Download for Mac

<p>
  <a href="https://github.com/Neel-Sh/Thoughts/releases/latest/download/Thoughts.dmg">
    <img src="https://img.shields.io/badge/Download_for_Mac-Thoughts.dmg-18191d?style=for-the-badge&logo=apple&logoColor=white" alt="Download Thoughts for Mac" height="44">
  </a>
</p>

Requires Apple silicon and macOS 27.0.1 or later.

Open [Thoughts.dmg](https://github.com/Neel-Sh/Thoughts/releases/latest/download/Thoughts.dmg) and drag **Thoughts** into **Applications**.

Thoughts is signed with Developer ID and notarized by Apple. [Release notes](https://github.com/Neel-Sh/Thoughts/releases)

Starting with version 1.1, Thoughts checks for updates automatically and asks before installing.
Choose **Thoughts → Check for Updates…** to check now, or turn off automatic checks in Settings.
If you have 1.0, install the latest DMG once to get the updater.

## Repository layout

| Path | What |
| --- | --- |
| `Shared/` | Code shared by both apps: models, editor, capture, on-device intelligence, assistant, sync, design |
| `Thoughts/` | iOS / iPadOS app target |
| `ThoughtsMac/` | macOS app target |
| `backend/` | Firebase Cloud Functions (TypeScript) and Firestore rules |
| `DesignSources/` | Scripts used to generate design assets (e.g. the orb texture) |
| `config/` | Templates for local configuration that is not committed |

## Requirements

- Xcode 27.2+ (iOS 27 / macOS 27 deployment targets)
- Node 22 and the Firebase CLI (backend only)

## Getting started

1. Clone the repo and open `Thoughts.xcodeproj`. Swift packages (Firebase) resolve automatically.
2. Copy `config/GoogleService-Info.example.plist` to `Shared/GoogleService-Info.plist` and fill in
   the values from your Firebase project (Project settings → Your apps). This file is git-ignored.
3. Pick the `Thoughts` (iOS) or `ThoughtsMac` scheme and run. Set your own development team under
   Signing & Capabilities if you aren't on the original team.

### Backend

```bash
cd backend/functions
npm ci
npm test
```

The OpenAI key is a Firebase secret, never stored in the repo:

```bash
firebase functions:secrets:set OPENAI_API_KEY
firebase deploy --only functions,firestore:rules
```

### Who can use OpenAI

Out of the box both apps answer on the device with Apple Intelligence. OpenAI is unlocked per person with an
access code, which the backend checks on every request, so building the app from this repo doesn't unlock it.

- The master code is the Firebase secret `ACCESS_CODE`. Set it once before deploying, and again (then
  redeploy) to change it: `firebase functions:secrets:set ACCESS_CODE`. Use 8 to 40 letters, digits and dashes.
- Send it to whoever should have OpenAI. They paste it under Settings → Unlock OpenAI.
- To give one person a code you can take back on its own, run `npm run new-code -- "Sam"` in
  `backend/functions` (or add a document by hand to the `accessCodes` collection in Firestore, with the code
  as its ID). Delete the document, or set its `enabled` field to `false`, to revoke it.

### App Check

Every backend call must come from a genuine build. Debug builds print an App Check debug token to the Xcode
console on first launch; register it in the Firebase console under App Check → Apps → Manage debug tokens.
The iOS and Mac apps share one Firebase app (same bundle ID), and each Mac or simulator has its own token.
Release builds use App Attest on iOS and DeviceCheck on macOS, both set up on the same App Check page.

## Releasing (macOS)

The Mac app is signed with Developer ID, uses the hardened runtime and app sandbox, and is notarized
before distribution. Keep certificates, provisioning profiles and App Store Connect API keys (`*.p8`)
out of the repo — they are git-ignored.

Install Xcode, create-dmg, Python 3 with Pillow, and the GitHub CLI. Store notarization credentials
under the Keychain profile `thoughts-notary` or set `NOTARY_PROFILE` to your existing profile.
Set `SPARKLE_BIN` to the absolute path of the Sparkle 2.11 tool directory (defaults to
`build/sparkle/bin`). The Keychain account `com.neelsharma.Thoughts` must contain the original
Sparkle signing key matching `SUPublicEDKey`. Keep a secure backup outside the repository.

Increase both the ThoughtsMac marketing version and integer build number, commit and push to
`main`, then run the following from a clean checkout with your release notes outside the build folder.

```bash
scripts/release-mac.sh --publish "$HOME/Downloads/Thoughts-notes.md"
```

The script notarizes and staples the app and DMG, signs the DMG and Sparkle feed, and publishes
`Thoughts.dmg`, its SHA-256 checksum, and `appcast.xml` together. Sparkle reads the latest release's
feed and downloads the version-specific DMG. Keep all three assets on each new stable release.
A source push alone does not distribute an update. Omit `--publish` and the notes path to build locally.

## Security

See [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
