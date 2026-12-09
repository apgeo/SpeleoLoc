# Shipping a build with a pre-configured sync profile

[← Back to index](../README.md)

> **For maintainers, not for cavers.** Like the local test archive, this page
> is about building the app rather than using it. If you are looking for how to
> set up sync on a phone you already have, see
> [FTP / SFTP sync](../features/ftp-sync.md).

Hand-out builds (a caving-congress APK, a club test build) can ship the shared
FTP/SFTP account already configured, so nobody types a host and a password on
a phone underground. The endpoint is baked in at build time through
`--dart-define-from-file` and installed on first start by
`ensureSeededFtpProfile` (`lib/services/sync/ftp/ftp_profile_seed.dart`).

Store builds never use this: `tool/build_store_release.sh` refuses a define
file that contains any `ftp_seed_*` key.

## Build-settings keys

| key | required | default | notes |
| --- | --- | --- | --- |
| `ftp_seed_host` | yes | — | empty means "no seeded profile"; the switch for the whole feature |
| `ftp_seed_name` | no | the host | display name in *Settings → FTP sync* |
| `ftp_seed_username` | no | empty | |
| `ftp_seed_password` | no | empty | written to the OS keystore |
| `ftp_seed_protocol` | no | `ftp` | `ftp` or `sftp`; `ftps` is no longer supported and seeds no profile |
| `ftp_seed_port` | no | protocol default (21/22) | |
| `ftp_seed_remote_folder` | no | `/` | |
| `ftp_seed_host_key` | no | empty | SFTP only: the server's host-key fingerprint, `SHA256:<base64>`; see below |

A define file carrying `ftp_seed_password` is **machine-local** and git-ignored
(`build_settings.congres.json`, `build_settings.*.local.json`) — same treatment
as `android/key.properties`. Recreate it from the table above; the values for a
given hand-out build live with whoever owns that account.

## Pinning the server's host key

Without `ftp_seed_host_key`, the seeded SFTP profile trusts whichever host key
the server shows on its first connection, as a profile typed by hand does. Set
it, and the key is recorded when the profile is created, so the first
connection already checks it: a server presenting any other key is refused,
with no prompt to trust it.

Take the value from the server itself, over a channel you trust (on the
server, `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`), and copy the
`SHA256:…` part only, without the key size before it or the comment after it.
Trailing `=` padding may be left on. A fingerprint is not a secret.

A value that is not a SHA-256 fingerprint pins nothing: the profile is still
seeded, trusting on first use, and the app's log names `ftp_seed_host_key` as
malformed. The key is ignored for a plain `ftp` profile, and it is written
only when the profile is created — an install seeded by an earlier build
keeps the key it already trusts.

If the server's key changes, the seeded profile refuses to connect until the
caver uses *Forget host key* in the profile editor, or the profile is deleted.

## Behaviour on the device

- The profile is created once, under a fixed UUID, and made the active
  (default) endpoint — unless the device already has a default profile of its
  own, which stays the default. Anything the user edits afterwards — password
  included — is never overwritten.
- Seeding is re-checked on every start, so the profile comes back after a
  replace-import (test-data load, restore from backup) has swapped in a
  database without it.
- Deleting the profile keeps it gone on that device. The device remembers the
  deletion outside the synced settings, and a replace-import keeps the
  device's own answer rather than the one in the imported data, so a restore
  does not bring the shared account back either.
- A later build with *different* seed values does not update an install that
  is already seeded; the user has to edit or delete the profile first.
- A build seeded with `ftp_seed_protocol` = `ftps` creates no profile and logs
  a warning instead: the app cannot check an FTPS server's certificate, so it
  no longer connects over FTPS. Seed `sftp` (port 22) instead. An install
  already seeded with FTPS by an earlier build keeps that profile, which
  opens in the editor with instructions for moving it to SFTP.

## Security

The password is recoverable from the APK by anyone who has it. Only seed
accounts whose credentials are meant to be shared with everyone receiving the
build.
