# Offline Capabilities & Limitations (F-007)

Infernal Web is a **connected-first** web application with targeted offline queueing for media uploads only.

## Supported Offline
- **Media upload queue:** Pending media uploads are queued locally in browser IndexedDB (`app/lib/features/media/`) and retried automatically once connectivity returns.
- **Cached media previews:** Previously loaded media assets may remain available from local browser cache while offline.

## Requires Live Connectivity (Not Supported Offline)
- **Core CRM reads & writes:** Clients, appointments, quotes, inventory, communications, and shop administration require a live connection to Supabase.
- **Authentication & authorization:** Sign-in, password reset, session refresh, and role/lifecycle checks require live Auth and database connectivity.
- **Private documents & ID scans:** Upload and download require live connectivity and authenticated capability URLs.
- **External integrations & portfolio providers:** Google Calendar/Contacts sync, SMTP testing/sending, and external portfolio storage (Google Drive, OneDrive, BYO S3/R2) require live connectivity.
