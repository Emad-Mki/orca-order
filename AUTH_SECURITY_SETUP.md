# Authentication security rollout

## Apps Script

1. In the Apps Script project settings, keep the existing `SPREADSHEET_ID` and add:
   - `ORCA_SECURITY_ADMIN_EMAIL`: the address that receives account-lock alerts.
   - `ORCA_APP_SECRET` (optional): a long random value used as an extra request check. It is embedded in the mobile binary and is not a confidential credential.
2. Run `setupSystem()` once as the script owner and approve its permissions. It creates the hidden security sheets, protects them against ordinary edits, and migrates legacy session tokens to SHA-256 hashes. Existing password hashes are upgraded to salted PBKDF2-SHA256 on each user's next successful password login.
3. In Google Drive, restrict the spreadsheet and Apps Script project to the owner/authorized operators. Hidden sheets and sheet protections are not an access-control boundary against spreadsheet editors.
4. Open **Deploy > Manage deployments**, edit the Web App deployment, select **New version**, and deploy. Keep the existing deployment URL when possible; if it changes, update `AppConfig.apiUrl` and rebuild the client.

The security tables (`LoginAttempts`, `Sessions`, and `SecurityLog`) are created by `setupSystem()` and are not returned by the API. `LockService` serializes the critical login/session writes. The app-secret check is disabled when its Script Property is empty.

## Flutter

Dependencies are recorded in `pubspec.yaml` and `pubspec.lock`. Android uses `USE_BIOMETRIC`, `FlutterFragmentActivity`, and `allowBackup=false`; iOS includes the Face ID usage description. Build with the matching app-secret value only if `ORCA_APP_SECRET` is configured on the server:

```powershell
flutter pub get
flutter build apk --dart-define=ORCA_APP_SECRET=<same-value>
```

The value is extractable from a distributed app, so it only discourages unsophisticated direct requests. Never use it as a substitute for server-side session and role checks.

## Verification after deployment

- Submit five wrong passwords within ten minutes; the server should return `code: "LOCKED"` and `remaining_seconds`, reject correct passwords during the lock, and send one manager email for that lock.
- Check that the login screen counts down using a monotonic timer and that login status is rechecked for the username entered.
- Sign in on a second device; the first device should be sent to login on its next online request/resume, with the session-replacement message.
- Check session termination, manual logout, password change/reset, account deactivation, biometric enable/forget, and a manager's unlock action.
- Confirm ordinary spreadsheet users cannot open the security sheets and that admin screens show only session metadata and the latest 50 security events.

## Platform limits

Apps Script Web Apps return HTTP 200 for application errors, so clients use JSON `code` values. Apps Script does not expose the caller IP to `doPost`; the limits use account, device ID, and a script-wide rate counter instead. Google Sheets has no database transaction; `LockService` protects the serialized write paths but cannot provide transactional guarantees across independent services. MailApp quotas and delivery are controlled by Google, and there is no server push here, so session replacement is detected at the next online request or app resume. Certificate pinning is intentionally not used for `script.google.com`.
