# Notarizing NewtonBridge (steps for the owner)

The app and DMG are already signed (`scripts/sign-notarize.sh`). Notarization needs an Apple ID that belongs to the signing team
(team ID `2XZYSQV4SE` for the current certificate) and an app-specific password. Nobody else should type or see that password:
`notarytool` stores it in your keychain.

1. **Create an app-specific password**: sign in at account.apple.com › Sign-In and Security › App-Specific Passwords › "+" › name it `newtonbridge`.
   Copy the generated password (format `xxxx-xxxx-xxxx-xxxx`).
2. **Store it once** in Terminal (it asks for the password; it is not written to any file):
   `xcrun notarytool store-credentials newtonbridge --apple-id <your-apple-id> --team-id 2XZYSQV4SE`
3. **Sign, build the DMG, notarize and staple**:
   `SIGN_IDENTITY="Developer ID Application: Twence BV (2XZYSQV4SE)" NOTARY_PROFILE=newtonbridge ./scripts/sign-notarize.sh`
   (the identity name matches two certificates; if codesign reports it as ambiguous, use the hash `2FF1D00B650E98EE2D5696A957F9110F71B60757`).
4. **Check**: `spctl --assess --type open --context context:primary-signature -v dist/NewtonBridge.dmg` should say "accepted, source=Notarized Developer ID".

If step 2 or the submission is refused, the team may be an Enterprise team that cannot notarize Developer ID software; ask the team's
account administrator for an App Store Connect API key (`--key`, `--key-id`, `--issuer` instead of `--apple-id`).
The adapter firmware (GPL) is not part of the app or the DMG.
