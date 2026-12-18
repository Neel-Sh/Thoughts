# Thoughts

A note-taking app for iPhone, iPad and Mac that captures thoughts by typing, voice, camera or web page,
organises them on-device, and lets you ask questions about everything you've written.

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

## Releasing (macOS)

The Mac app is signed with Developer ID, uses the hardened runtime and app sandbox, and is notarized
before distribution. Keep certificates, provisioning profiles and App Store Connect API keys (`*.p8`)
out of the repo — they are git-ignored.

## Security

See [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
