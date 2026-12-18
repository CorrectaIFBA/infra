# external-dns

external-dns manages the Cloudflare zone of the cluster domain (`domainFilters`
comes from applications/values.yaml). It reads the hosts of every Ingress and
creates DNS-only A records to the address in the Ingress status. TXT records
mark the records it owns (`txtOwnerId`); it never touches other records.

It needs the Secret `cloudflare-api-token-secret` (key `CF_API_TOKEN`) in
`correcta-platforms`, with Zone:DNS:Edit and Zone:Zone:Read on the zone.
