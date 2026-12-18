# Releasing

The `Release` workflow (`.github/workflows/release.yml`) runs when you push a tag that starts with `v`. It builds a universal (Apple silicon and Intel) `Smol.app` and attaches `Smol-<version>.zip` to a new GitHub release. GitHub generates the release notes from the changes since the previous release.

## Cut a release

Tag the commit and push the tag:

```sh
git tag v0.1.0 && git push origin v0.1.0
```

The app version comes from the tag, so `v0.1.0` ships version `0.1.0`.

## Signing secrets

With all six repository secrets below, the workflow signs the app with your Developer ID, notarizes it, and staples the ticket. With none of them, it signs ad-hoc and the release notes say the build is not notarized. If only some are set, the workflow fails and names the missing ones.

| Secret | Value |
|---|---|
| `DEVELOPER_ID_CERT_P12_BASE64` | The Developer ID Application certificate and its private key, as a base64 `.p12` |
| `DEVELOPER_ID_CERT_PASSWORD` | The password you set when you exported the `.p12` |
| `APPLE_TEAM_ID` | Your 10-character Team ID, from **Membership details** at [developer.apple.com/account](https://developer.apple.com/account) |
| `ASC_KEY_ID` | The App Store Connect API key ID |
| `ASC_ISSUER_ID` | The App Store Connect API issuer ID |
| `ASC_KEY_P8_BASE64` | The App Store Connect API private key, as a base64 `.p8` |

Add each one under **Settings > Secrets and variables > Actions > New repository secret**.

### Export the Developer ID certificate

1. If you have no Developer ID Application certificate, create one at [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/certificates/list). Only the Account Holder can create it.
2. Open Keychain Access and find **Developer ID Application: Your Name (TEAMID)** under **My Certificates**.
3. Select the certificate, choose **File > Export Items**, and save it as `cert.p12` with a strong password. That password is `DEVELOPER_ID_CERT_PASSWORD`.
4. Copy the file as base64 and paste it into `DEVELOPER_ID_CERT_P12_BASE64`:

	```sh
	base64 -i cert.p12 | pbcopy
	```

5. Delete `cert.p12`.

### Create the App Store Connect API key

1. In [App Store Connect](https://appstoreconnect.apple.com/access/integrations/api), open **Users and Access > Integrations > App Store Connect API > Team Keys**.
2. Generate a key with **Developer** access.
3. Copy the **Issuer ID** above the key list into `ASC_ISSUER_ID`, and the key's **Key ID** into `ASC_KEY_ID`.
4. Download `AuthKey_<Key ID>.p8`. App Store Connect lets you download it only once.
5. Copy the file as base64 and paste it into `ASC_KEY_P8_BASE64`:

	```sh
	base64 -i AuthKey_<Key ID>.p8 | pbcopy
	```

6. Store the `.p8` somewhere safe or delete it.

## Keep signing once you start

Ad-hoc and Developer ID builds share the bundle ID but have different signatures. When an installed copy changes from one to the other, macOS asks once for permission to access the Quick Action's container. After you add the secrets, keep them in place so every release is signed the same way.
