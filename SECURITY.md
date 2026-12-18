# Security

Please report vulnerabilities privately via GitHub's
[private vulnerability reporting](../../security/advisories/new) rather than a public issue.

Secrets policy:
- The OpenAI key lives only in Firebase Secret Manager (`OPENAI_API_KEY`), never in the repo.
- `Shared/GoogleService-Info.plist` is git-ignored; use `config/GoogleService-Info.example.plist` as a template.
- Signing certificates, provisioning profiles and App Store Connect API keys (`*.p8`) must never be committed.
