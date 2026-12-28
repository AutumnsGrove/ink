# Homelab backups

A nightly backup bundles the notes and database and uploads it to R2. To restore after a failure: take the
latest bundle, unpack it, copy the vault and the blobs back, then start the server and check the
health endpoint. Drill the restore before trusting the backup.
