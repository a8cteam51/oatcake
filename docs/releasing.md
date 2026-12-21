# Releasing

Bump the version and push its tag:

```sh
Scripts/version.sh patch     # or minor or major; commits VERSION and tags it (0.5.2 → v0.5.3)
git push --follow-tags
```

The Release workflow (`.github/workflows/release.yml`) has two jobs, each on a GitHub Mac runner
of its own (the `xcode-27` image, with Xcode 27.2 and its macOS 27.2 SDK, which decides how macOS
draws the app). The first runs the tests and builds the app and the recorder, with no secrets.
The second waits for its approver, takes those two programs and nothing else from the first, puts
the release certificate on its runner and signs the app, the recorder and llama.cpp's server with
it, for the hardened runtime (it stops if any of them ends up signed any other way). So nothing
of Oatcake's own code or its dependency's is built or run where the certificate and the update
key are. It zips the app, writes and signs
`latest.json` (`Scripts/sign-manifest.swift`) with the commit subjects since the previous tag as
notes, attaches the zip, `latest.json` and `install.sh` to a new GitHub release, and checks the
public feed serves that `latest.json` and `install.sh`. It stops if the tag doesn't match
`VERSION`, or if the tagged commit isn't on `trunk`. Running it by hand from the Actions tab
builds and signs without releasing.

Who can release is settled on GitHub, not in the workflow file:

- The job that signs runs in the **release** environment, which holds the secrets below, lets
  itself be used only from `trunk` and from `v*` tags, and waits for a named approver before it
  starts. Nobody else can let it through: the environment's "Allow administrators to bypass
  configured protection rules" is off. A branch can change its own copy of the workflow, but it
  can't read the secrets or sign anything. The job that tests and builds isn't in that
  environment: it starts without approval and has nothing to sign with.
- The approver is the last check that a release is `trunk`'s. The workflow's own check that the
  tag is on `trunk` is part of the tagged commit, so it catches a slip, not a tag whose commit
  has changed the workflow. Before approving, see that the tag is on `trunk`:
  `git fetch origin --tags && git merge-base --is-ancestor vX.Y.Z origin/trunk && echo "on trunk"`.
- A ruleset keeps `v*` tags from being made, moved or deleted by anyone but the repository's
  admins.
- The install line fetches `install.sh` from the latest release, so what it runs was approved
  with that release. The copy on `trunk` is the next release's.
- Every pull request is built and tested by the Test workflow (`.github/workflows/test.yml`),
  which has no secrets.

The release environment needs three secrets:

- `OATCAKE_SIGNING_P12` and `OATCAKE_SIGNING_P12_PASSWORD`: the "Oatcake Release" code-signing
  identity (a self-signed certificate valid until 2046), base64-encoded `.p12` and its password.
  It isn't from Apple, so it doesn't satisfy Gatekeeper; what matters is that every release
  carries the same one, so permissions survive updates and installed copies accept the next
  release.
- `OATCAKE_UPDATE_KEY`: the Ed25519 private key that signs `latest.json` (base64 PKCS#8 DER).
  `swift Scripts/sign-manifest.swift keygen` makes a new pair.

Keep copies of the certificate and the update key somewhere safe outside GitHub (secrets can't be
read back). If the certificate is lost, installed copies won't accept releases signed with a new
one and need the install line once; `install.sh` names the certificate by its fingerprint
(`CERTIFICATE`), so change that in the same release, or the Release workflow stops. To replace
the update key, add the new public key to `Update.publicKeys`, release, and only then sign with
the new key.

To build release-signed copies locally (so a rebuilt recorder keeps its permissions), import the
`.p12` into your login keychain; `Scripts/bundle.sh` then uses it. To try an update before
publishing it, serve a folder holding a zip and its `latest.json` and start Oatcake with
`OATCAKE_UPDATE_FEED=http://127.0.0.1:8000/latest.json`; `install.sh` takes `OATCAKE_FEED` the
same way. With either, the zip is fetched from beside the manifest.

The environment variables for trying a build are in [Development](development.md#trying-a-build).
