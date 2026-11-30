# Setting up Supabase for Folio sync

Supabase is used only as a mailbox between your phone and your Mac. A change is uploaded, your other device
downloads it, and it is then deleted from Supabase.

## One-time setup (about 10 minutes)
1. Go to supabase.com and create a free project. Pick any region and save the database password somewhere safe.
2. In the project open **SQL Editor > New query**, paste everything from `supabase-setup.sql`, and press **Run**.
3. Open **Authentication > Users > Add user**. Enter your email and a password and tick **Auto confirm user**.
4. Still in Authentication, open the sign-in settings and turn **off** "Allow new users to sign up", so nobody else can make an account.
5. Open **Project Settings > API** and copy:
   - the **Project URL**
   - the **public key** (shown as "anon" or "publishable")
   Never use the `service_role` or "secret" key in the apps.

## In the apps
- **Phone:** More > Sync. Paste the URL and public key, enter your email and password, tap Sign in.
- **Mac:** Sync in the sidebar. Same details.
- Passwords are never saved. Only a session token is kept, on the phone in the app's private storage and on the Mac in the Keychain.
- On the device that already has your notes, tap **Send everything to my other device** once. After that, edits flow both ways by themselves
  (a few seconds after you type, and every 30 seconds while the app is open).

## What you should know
- **Your devices are the only permanent copies.** Because nothing is kept on Supabase, a lost or wiped phone cannot be restored from it.
  Keep exporting backups (phone: More > Backup, Mac: File > Export Backup).
- If a device is switched off, changes for it wait on Supabase until it comes back. "Clear server buffer" in the Sync screen empties that queue.
  The optional cleanup at the end of the SQL file does it automatically after 30 days.
- While a change is waiting, Supabase can technically read it. After delivery it is deleted. Supabase's own database internals or backups
  (on paid plans) could hold a copy for a while after deletion.
- Two devices editing the same note at the same time: the newer edit wins and the other version is kept as "(conflict copy)".
- Large files: the free plan limits a single upload (about 50 MB). A bigger file will not sync, but the rest still does.
- If many items suddenly look deleted, sync pauses and asks you to confirm. This protects you from a bad import wiping both devices.
