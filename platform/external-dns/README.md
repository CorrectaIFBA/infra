# external-dns

external-dns manages correcta.staily.dev and its service subdomains. Every
Ingress sets its target to 100.64.0.3 and disables Cloudflare proxying.
Upsert-only policy prevents this reduced stack from deleting unrelated records.
